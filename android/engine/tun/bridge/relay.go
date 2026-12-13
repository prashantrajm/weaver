package bridge

import (
	"context"
	"errors"
	"io"
	"net"
	"sync/atomic"
	"syscall"
	"time"
)

func (e *Engine) dial(network, address string) (net.Conn, error) {
	d := net.Dialer{Timeout: 12 * time.Second, Control: func(_, _ string, raw syscall.RawConn) error {
		var ok bool
		if err := raw.Control(func(fd uintptr) { ok = e.listener.Protect(int(fd)) }); err != nil {
			return err
		}
		if !ok {
			return errors.New("VPN socket protection failed")
		}
		return nil
	}}
	return d.DialContext(e.ctx, network, address)
}

type counters struct{ sent, received atomic.Int64 }

func relay(ctx context.Context, local, remote net.Conn, udp bool, stats *counters, changed func()) error {
	done := make(chan error, 2)
	pump := func(dst, src net.Conn, count *atomic.Int64) {
		buf := make([]byte, 32768)
		if udp {
			buf = make([]byte, 65535)
		}
		for {
			n, readErr := src.Read(buf)
			if n > 0 || (udp && readErr == nil) {
				wrote, err := dst.Write(buf[:n])
				count.Add(int64(wrote))
				if err != nil {
					done <- err
					return
				}
				if wrote != n {
					done <- io.ErrShortWrite
					return
				}
			}
			if readErr != nil {
				if errors.Is(readErr, io.EOF) && !udp {
					if half, ok := dst.(interface{ CloseWrite() error }); ok {
						half.CloseWrite()
					}
					readErr = nil
				}
				done <- readErr
				return
			}
		}
	}
	go pump(remote, local, &stats.sent)
	go pump(local, remote, &stats.received)
	tick := time.NewTicker(time.Second)
	defer tick.Stop()
	last := time.Now()
	var total int64
	pending := 2
	var failure error
	for pending > 0 {
		select {
		case <-ctx.Done():
		case err := <-done:
			pending--
			if err == nil && !udp {
				continue
			}
			failure = err
		case now := <-tick.C:
			sum := stats.sent.Load() + stats.received.Load()
			if sum != total {
				total = sum
				last = now
				changed()
			}
			if !udp || now.Sub(last) < 90*time.Second {
				continue
			}
		}
		local.Close()
		remote.Close()
		for ; pending > 0; pending-- {
			<-done
		}
	}
	return failure
}
