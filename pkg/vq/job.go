package vq

import (
	"encoding/json"
	"errors"
	"time"
)

type Backoff struct {
	Count  int    `json:"count"`
	Max    int    `json:"max"`
	BaseS  int    `json:"base_s"`
	Kind   string `json:"backoff"` // "exponential"
}

type Job struct {
	ID                  string          `json:"id"`
	EnqueueAt           float64         `json:"enqueue_at"`
	Retry               Backoff         `json:"retry"`
	VisibilityTimeoutS  int             `json:"visibility_timeout_s"`
	LeaseUntil          float64         `json:"lease_until,omitempty"`
	Payload             json.RawMessage `json:"payload"`
}

func (j *Job) Due(now time.Time) bool {
	return j.EnqueueAt <= float64(now.UnixNano())/1e9
}

func (j *Job) NextDelay() time.Duration {
	if j.Retry.BaseS <= 0 {
		j.Retry.BaseS = 10
	}
	// exponential: base * 2^(count-1)
	pow := 1
	if j.Retry.Count > 0 {
		pow = 1 << (j.Retry.Count - 1)
	}
	secs := j.Retry.BaseS * pow
	return time.Duration(secs) * time.Second
}

var ErrPoison = errors.New("poisoned job exceeded max retries")

