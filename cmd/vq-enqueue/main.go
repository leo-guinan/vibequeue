package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"time"

	"github.com/you/vibequeue/pkg/vq"
)

func main() {
	base := flag.String("base", "/var/queues/my-queue", "queue base dir")
	vis := flag.Duration("vis", 120*time.Second, "visibility timeout")
	maxRetries := flag.Int("max_retries", 5, "max retries")
	backoff := flag.Duration("backoff", 10*time.Second, "base backoff")
	delay := flag.Duration("delay", 0, "enqueue delay")
	flag.Parse()

	var payload json.RawMessage
	dec := json.NewDecoder(os.Stdin)
	if err := dec.Decode(&payload); err != nil {
		fmt.Fprintf(os.Stderr, "read payload from stdin: %v\n", err)
		os.Exit(2)
	}

	q, err := vq.NewFSQueue(*base)
	if err != nil { die(err) }
	when := time.Now().Add(*delay)
	name, err := q.Enqueue(payload, when, *vis, *maxRetries, *backoff)
	if err != nil { die(err) }
	fmt.Println(name)
}

func die(err error) {
	fmt.Fprintln(os.Stderr, err)
	os.Exit(1)
}

