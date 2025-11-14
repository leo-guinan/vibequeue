package main

import (
	"bytes"
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"os/exec"

	"github.com/you/vibequeue/pkg/vq"
)

func main() {
	base := flag.String("base", "/var/queues/my-queue", "queue base dir")
	cmdStr := flag.String("cmd", "", "handler command (reads job JSON on stdin)")
	max := flag.Int("max", 200, "max jobs this run")
	batch := flag.Int("batch", 100, "how many files to consider per lease attempt")
	keepDone := flag.Bool("keep_done", false, "archive successful jobs to done/")
	flag.Parse()

	if *cmdStr == "" { die(fmt.Errorf("-cmd is required")) }

	q, err := vq.NewFSQueue(*base)
	if err != nil { die(err) }

	done := 0
	for done < *max {
		path, j, err := q.LeaseOne(*batch)
		if err != nil {
			// nothing to do
			break
		}
		// run handler
		raw, _ := json.Marshal(j)
		c := exec.Command("sh", "-c", *cmdStr)
		c.Stdin = bytes.NewReader(raw)
		out, err := c.CombinedOutput()
		if err == nil {
			// success
			if e := q.Complete(path, *keepDone); e != nil {
				fmt.Fprintf(os.Stderr, "complete error: %v\n", e)
			}
		} else {
			_ = q.Retry(path, j, string(out))
		}
		done++
	}
	// opportunistic maintenance
	_, _ = q.Promote(1000)
	_, _ = q.ReapExpired(1000)
	_ = vq.FsyncDir(*base)
}

// Simple sleep handler example (shell):
//   vq-worker -base /var/queues/emails -cmd 'jq -r .payload.seconds | xargs -I{} sleep {}'

func die(err error) { fmt.Fprintln(os.Stderr, err); os.Exit(1) }

