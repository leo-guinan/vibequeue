package main

import (
	"flag"
	"fmt"

	"github.com/you/vibequeue/pkg/vq"
)

func main() {
	base := flag.String("base", "/var/queues/my-queue", "queue base dir")
	max := flag.Int("max", 5000, "max promotions")
	flag.Parse()
	q, err := vq.NewFSQueue(*base)
	if err != nil { die(err) }
	n, err := q.Promote(*max)
	if err != nil { die(err) }
	fmt.Printf("promoted=%d\n", n)
}

func die(err error) { panic(err) }

