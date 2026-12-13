package bridge

import (
	"context"
	"io"
	"net"
	"testing"
	"time"
)

// The origin sends a reply only after reading EOF. A full close on the first
// EOF would lose that reply.
func TestHalfCloseKeepsResponsePath(t *testing.T) {
	left, client := tcpPair(t)
	right, origin := tcpPair(t)
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	var stats counters
	done := make(chan error, 1)
	go func() { done <- relay(ctx, left, right, false, &stats, func() {}) }()
	if _, err := client.Write([]byte("hello")); err != nil {
		t.Fatal(err)
	}
	if err := client.CloseWrite(); err != nil {
		t.Fatal(err)
	}
	if b, err := io.ReadAll(origin); err != nil || string(b) != "hello" {
		t.Fatalf("request %q: %v", b, err)
	}
	if _, err := origin.Write([]byte("response")); err != nil {
		t.Fatal(err)
	}
	if err := origin.CloseWrite(); err != nil {
		t.Fatal(err)
	}
	if b, err := io.ReadAll(client); err != nil || string(b) != "response" {
		t.Fatalf("reply %q: %v", b, err)
	}
	if err := <-done; err != nil {
		t.Fatal(err)
	}
	if stats.sent.Load() != 5 || stats.received.Load() != 8 {
		t.Fatal("incorrect byte totals")
	}
}

func tcpPair(t *testing.T) (*net.TCPConn, *net.TCPConn) {
	t.Helper()
	l, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	a, err := net.DialTCP("tcp4", nil, l.Addr().(*net.TCPAddr))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { a.Close() })
	b, err := l.AcceptTCP()
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { b.Close() })
	a.SetDeadline(time.Now().Add(5 * time.Second))
	b.SetDeadline(time.Now().Add(5 * time.Second))
	return a, b
}

func TestUnprotectedSocketsAreRejected(t *testing.T) {
	e := NewEngine(&events{})
	defer e.Stop()
	for _, network := range []string{"tcp", "udp"} {
		conn, err := e.dial(network, "127.0.0.1:12345")
		if err == nil {
			conn.Close()
			t.Fatalf("unprotected %s dial succeeded", network)
		}
		if op, ok := err.(*net.OpError); !ok || op.Err.Error() != "VPN socket protection failed" {
			t.Fatalf("unexpected error: %v", err)
		}
	}
}
