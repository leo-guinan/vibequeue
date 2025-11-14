package vq

import (
	"bufio"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"syscall"
	"time"
)

type FSQueue struct {
	Base string // e.g., /var/queues/<queue_name>
	// subdirs
	ready, inprog, sched, dead, done string
}

func NewFSQueue(base string) (*FSQueue, error) {
	q := &FSQueue{
		Base:   base,
		ready:  filepath.Join(base, "ready"),
		inprog: filepath.Join(base, "in_progress"),
		sched:  filepath.Join(base, "scheduled"),
		dead:   filepath.Join(base, "dead"),
		done:   filepath.Join(base, "done"),
	}
	for _, d := range []string{q.ready, q.inprog, q.sched, q.dead, q.done} {
		if err := os.MkdirAll(d, 0o755); err != nil {
			return nil, err
		}
	}
	return q, nil
}

func nowEpoch() float64 { return float64(time.Now().UnixNano()) / 1e9 }

func randHex(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return hex.EncodeToString(b)
}

func jobName() string {
	// {epoch_ns}-{uuid}.job
	ns := time.Now().UnixNano()
	return fmt.Sprintf("%d-%s.job", ns, randHex(8))
}

func fsyncFileAndDir(file *os.File) error {
	if err := file.Sync(); err != nil {
		return err
	}
	dir := filepath.Dir(file.Name())
	df, err := os.Open(dir)
	if err != nil {
		return err
	}
	defer df.Close()
	return df.Sync()
}

func (q *FSQueue) writeJSONAtomically(dir, base string, v any) (string, error) {
	tmp := filepath.Join(dir, ".tmp-"+base)
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return "", err
	}
	enc := json.NewEncoder(f)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(v); err != nil {
		f.Close()
		return "", err
	}
	if err := fsyncFileAndDir(f); err != nil {
		f.Close()
		return "", err
	}
	if err := f.Close(); err != nil {
		return "", err
	}
	dst := filepath.Join(dir, base)
	if err := os.Rename(tmp, dst); err != nil {
		return "", err
	}
	// fsync parent to persist rename
	df, err := os.Open(dir)
	if err == nil {
		_ = df.Sync()
		df.Close()
	}
	return dst, nil
}

// Enqueue writes a job to ready/ or scheduled/ depending on enqueueAt.
func (q *FSQueue) Enqueue(payload json.RawMessage, enqueueAt time.Time, visTimeout time.Duration, maxRetries int, baseBackoff time.Duration) (string, error) {
	if visTimeout <= 0 {
		visTimeout = 2 * time.Minute
	}
	if baseBackoff <= 0 {
		baseBackoff = 10 * time.Second
	}
	j := Job{
		ID:                 randHex(16),
		EnqueueAt:          float64(enqueueAt.UnixNano()) / 1e9,
		Retry:              Backoff{Count: 0, Max: maxRetries, BaseS: int(baseBackoff.Seconds()), Kind: "exponential"},
		VisibilityTimeoutS: int(visTimeout.Seconds()),
		Payload:            payload,
	}
	name := jobName()
	dir := q.ready
	if enqueueAt.After(time.Now()) {
		dir = q.sched
	}
	_, err := q.writeJSONAtomically(dir, name, &j)
	return name, err
}

// Promote moves due jobs from scheduled/ to ready/.
func (q *FSQueue) Promote(max int) (int, error) {
	files, _ := os.ReadDir(q.sched)
	sort.Slice(files, func(i, j int) bool { return files[i].Name() < files[j].Name() })
	n := 0
	now := time.Now()
	for _, f := range files {
		if n >= max {
			break
		}
		if strings.HasPrefix(f.Name(), ".tmp-") {
			continue
		}
		path := filepath.Join(q.sched, f.Name())
		j, err := readJob(path)
		if err != nil {
			_ = os.Rename(path, filepath.Join(q.dead, f.Name()))
			continue
		}
		if !j.Due(now) {
			continue
		}
		if err := os.Rename(path, filepath.Join(q.ready, f.Name())); err == nil {
			n++
		}
	}
	return n, nil
}

func readJob(path string) (*Job, error) {
	fd, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer fd.Close()
	var j Job
	dec := json.NewDecoder(bufio.NewReader(fd))
	if err := dec.Decode(&j); err != nil {
		return nil, err
	}
	return &j, nil
}

func writeJob(path string, j *Job) error {
	f, err := os.OpenFile(path, os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	defer f.Close()
	enc := json.NewEncoder(f)
	enc.SetEscapeHTML(false)
	if err := enc.Encode(j); err != nil {
		return err
	}
	return f.Sync()
}

// LeaseOne moves a job ready/ -> in_progress/ and stamps lease_until.
// Returns destination path (in_progress/…) and the job.
func (q *FSQueue) LeaseOne(batch int) (string, *Job, error) {
	files, _ := os.ReadDir(q.ready)
	sort.Slice(files, func(i, j int) bool { return files[i].Name() < files[j].Name() })
	if batch <= 0 || batch > len(files) {
		batch = len(files)
	}
	now := time.Now()
	for _, f := range files[:batch] {
		if strings.HasPrefix(f.Name(), ".tmp-") {
			continue
		}
		src := filepath.Join(q.ready, f.Name())
		dst := filepath.Join(q.inprog, f.Name())
		if err := os.Rename(src, dst); err != nil {
			// someone else took it
			continue
		}
		j, err := readJob(dst)
		if err != nil {
			_ = os.Rename(dst, filepath.Join(q.dead, f.Name()))
			continue
		}
		leaseUntil := now.Add(time.Duration(j.VisibilityTimeoutS) * time.Second)
		j.LeaseUntil = float64(leaseUntil.UnixNano()) / 1e9
		_ = writeJob(dst, j) // best-effort
		return dst, j, nil
	}
	return "", nil, io.EOF
}

// Complete deletes job (or archives to done/ if keep is true).
func (q *FSQueue) Complete(inprogPath string, keep bool) error {
	base := filepath.Base(inprogPath)
	if keep {
		return os.Rename(inprogPath, filepath.Join(q.done, base))
	}
	return os.Remove(inprogPath)
}

// Retry moves job to scheduled/ with updated backoff, or to dead/ if poisoned.
func (q *FSQueue) Retry(inprogPath string, j *Job, errMsg string) error {
	j.Retry.Count++
	if j.Retry.Count > j.Retry.Max {
		// poison
		return moveWithAppend(inprogPath, filepath.Join(q.dead, filepath.Base(inprogPath)), j, map[string]any{"error": errMsg})
	}
	delay := j.NextDelay()
	j.EnqueueAt = float64(time.Now().Add(delay).UnixNano()) / 1e9
	// write to new file in scheduled, then remove old
	name := filepath.Base(inprogPath)
	tmp := filepath.Join(q.sched, ".tmp-"+name)
	dst := filepath.Join(q.sched, name)
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	if err := json.NewEncoder(f).Encode(j); err != nil {
		f.Close()
		return err
	}
	if err := fsyncFileAndDir(f); err != nil {
		f.Close()
		return err
	}
	_ = f.Close()
	if err := os.Rename(tmp, dst); err != nil {
		return err
	}
	_ = os.Remove(inprogPath)
	return nil
}

func moveWithAppend(src, dst string, j *Job, extra map[string]any) error {
	// append error info then move
	var m map[string]any
	b, _ := json.Marshal(j)
	_ = json.Unmarshal(b, &m)
	for k, v := range extra {
		m[k] = v
	}
	tmp := filepath.Join(filepath.Dir(dst), ".tmp-"+filepath.Base(dst))
	f, err := os.OpenFile(tmp, os.O_CREATE|os.O_WRONLY|os.O_TRUNC, 0o644)
	if err != nil {
		return err
	}
	if err := json.NewEncoder(f).Encode(m); err != nil {
		f.Close()
		return err
	}
	if err := fsyncFileAndDir(f); err != nil {
		f.Close()
		return err
	}
	_ = f.Close()
	if err := os.Rename(tmp, dst); err != nil {
		return err
	}
	return os.Remove(src)
}

// ReapExpired returns expired leases back to ready/.
func (q *FSQueue) ReapExpired(max int) (int, error) {
	files, _ := os.ReadDir(q.inprog)
	sort.Slice(files, func(i, j int) bool { return files[i].Name() < files[j].Name() })
	n := 0
	now := float64(time.Now().UnixNano()) / 1e9
	for _, f := range files {
		if n >= max {
			break
		}
		if strings.HasPrefix(f.Name(), ".tmp-") {
			continue
		}
		p := filepath.Join(q.inprog, f.Name())
		j, err := readJob(p)
		if err != nil {
			_ = os.Rename(p, filepath.Join(q.dead, f.Name()))
			continue
		}
		if j.LeaseUntil > 0 && j.LeaseUntil < now {
			if err := os.Rename(p, filepath.Join(q.ready, f.Name())); err == nil {
				n++
			}
		}
	}
	return n, nil
}

// FileCount cheap metrics.
func (q *FSQueue) FileCount() (ready, inprog, sched, dead int, _ error) {
	count := func(dir string) (int, error) {
		d, err := os.Open(dir)
		if err != nil {
			return 0, err
		}
		defer d.Close()
		names, err := d.Readdirnames(-1)
		if err != nil {
			return 0, err
		}
		n := 0
		for _, nm := range names {
			if !strings.HasPrefix(nm, ".tmp-") {
				n++
			}
		}
		return n, nil
	}
	var err error
	if ready, err = count(q.ready); err != nil { return 0,0,0,0, err }
	if inprog, err = count(q.inprog); err != nil { return 0,0,0,0, err }
	if sched, err = count(q.sched); err != nil { return 0,0,0,0, err }
	if dead, err = count(q.dead); err != nil { return 0,0,0,0, err }
	return
}

// MakeDirs ensures base exists (useful for preflight).
func (q *FSQueue) MakeDirs() error {
	return os.MkdirAll(q.Base, 0o755)
}

// Hint to OS: best effort fsync of a path's dir (NOP on some FS).
func FsyncDir(path string) error {
	df, err := os.Open(path)
	if err != nil {
		return err
	}
	defer df.Close()
	return df.Sync()
}

// Portable fs space check (optional).
func DiskOK(dir string, minFreeBytes uint64) error {
	var st syscall.Statfs_t
	if err := syscall.Statfs(dir, &st); err != nil {
		return err
	}
	free := st.Bavail * uint64(st.Bsize)
	if free < minFreeBytes {
		return errors.New("low disk space")
	}
	return nil
}

