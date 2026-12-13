package bridge

import (
	"context"
	"testing"
	"time"
)

func TestWatchIgnoresIdleAndClearedWork(t *testing.T) {
	w := &packetWatch{epoch: time.Now()}
	if w.stalled(int64(48 * time.Hour)) {
		t.Fatal("quiet tunnel is healthy")
	}
	w.input.Store(1)
	if w.stalled(int64(time.Second)) {
		t.Fatal("too early")
	}
	if !w.stalled(1 + int64(2*time.Second)) {
		t.Fatal("missed inbound stall")
	}
	w.input.Store(0)
	if w.stalled(int64(48 * time.Hour)) {
		t.Fatal("old completed work")
	}
	w.output.Store(1)
	if !w.stalled(int64(3 * time.Second)) {
		t.Fatal("missed outbound stall")
	}
}
func TestWatchStopsOnceOnStall(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	w := &packetWatch{epoch: time.Now().Add(-5 * time.Second)}
	w.output.Store(1)
	calls := 0
	w.monitor(ctx, func() { calls++ })
	if calls != 1 {
		t.Fatalf("got %d callbacks", calls)
	}
}
