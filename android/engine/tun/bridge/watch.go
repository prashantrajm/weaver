package bridge

import (
	"context"
	"sync/atomic"
	"time"
)

// Measure only work in progress. Quiet networks, idle reads and waiting for
// the next outbound packet are all healthy, including with the screen off.
type packetWatch struct {
	input, output atomic.Int64
	epoch         time.Time
}

func (w *packetWatch) now() int64 { return int64(time.Since(w.epoch)) + 1 }

func (w *packetWatch) stalled(now int64) bool {
	for _, pending := range []*atomic.Int64{&w.input, &w.output} {
		if since := pending.Load(); since > 0 && now-since >= int64(2*time.Second) {
			return true
		}
	}
	return false
}

func (w *packetWatch) monitor(ctx context.Context, abort func()) {
	tick := time.NewTicker(500 * time.Millisecond)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			if w.stalled(w.now()) {
				abort()
				return
			}
		}
	}
}
