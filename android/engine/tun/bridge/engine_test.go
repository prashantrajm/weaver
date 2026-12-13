package bridge

import (
	"context"
	"io"
	"net"
	"net/netip"
	"os"
	"syscall"
	"testing"
	"time"

	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
)

type events struct {
	ready  chan struct{}
	open   chan string
	closed chan [2]int64
}

func (l *events) Protect(int) bool { return false }
func (l *events) Ready()           { close(l.ready) }
func (l *events) Opened(_ int64, _ int, _ string, _ int, host string, _ int, _ string) {
	l.open <- host
}
func (l *events) Decide(int64, string) bool                                      { return false }
func (l *events) Classified(int64, string, string, int)                          {}
func (l *events) Head(int64, int64, bool, int64, string, string, string, string) {}
func (l *events) Message(int64, int64, bool, int, []byte, int64)                 {}
func (l *events) Body(int64, int64, bool, []byte, int64, bool)                   {}
func (l *events) Progress(_, sent, received int64, closed, _ bool) {
	if closed {
		l.closed <- [2]int64{sent, received}
	}
}

func TestTunnel(t *testing.T) {
	for _, network := range []string{"tcp", "udp"} {
		for _, addr := range []string{"192.0.2.10", "2001:db8::10"} {
			t.Run(network+addr, func(t *testing.T) { testTunnel(t, network, netip.MustParseAddr(addr)) })
		}
	}
}

// A second netstack plays the phone. A datagram socket pair preserves TUN framing.
func testTunnel(t *testing.T, network string, dest netip.Addr) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	fds, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(fds[0])
	if err := syscall.SetNonblock(fds[1], true); err != nil {
		t.Fatal(err)
	}
	device := os.NewFile(uintptr(fds[1]), "test")
	defer device.Close()
	listener := &events{make(chan struct{}), make(chan string, 1), make(chan [2]int64, 1)}
	engine := NewEngine(listener)
	engine.connect = func(_, _ string) (net.Conn, error) {
		a, b := net.Pipe()
		go func() { defer b.Close(); io.Copy(b, b) }()
		return a, nil
	}
	stopped := make(chan error, 1)
	go func() { stopped <- engine.Run(fds[0]) }()
	defer engine.Stop()
	select {
	case <-listener.ready:
	case err := <-stopped:
		t.Fatal(err)
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	}
	link := channel.New(256, 1500, "")
	s := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	defer s.Destroy()
	if err := s.CreateNIC(1, link); err != nil {
		t.Fatal(err)
	}
	proto, source := ipv4.ProtocolNumber, netip.MustParseAddr("192.0.2.1")
	if dest.Is6() {
		proto, source = ipv6.ProtocolNumber, netip.MustParseAddr("2001:db8::1")
	}
	if err := s.AddProtocolAddress(1, tcpip.ProtocolAddress{Protocol: proto, AddressWithPrefix: netip.PrefixFrom(source, source.BitLen())}, stack.AddressProperties{}); err != nil {
		t.Fatal(err)
	}
	s.SetRouteTable([]tcpip.Route{{Destination: netip.PrefixFrom(dest, 0).Masked(), NIC: 1}})
	watch := &packetWatch{epoch: time.Now()}
	go watch.ingress(device, link)
	go watch.egress(ctx, device, link)
	target := tcpip.FullAddress{NIC: 1, Addr: dest, Port: 443}
	var conn net.Conn
	if network == "tcp" {
		conn, err = gonet.DialTCPWithBind(ctx, s, tcpip.FullAddress{}, target, proto)
	} else {
		conn, err = gonet.DialUDP(s, nil, &target, proto)
	}
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	conn.SetDeadline(time.Now().Add(3 * time.Second))
	if _, err := conn.Write([]byte("test")); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 4)
	if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "test" {
		t.Fatalf("reply %q, %v", buf, err)
	}
	if host := <-listener.open; host != dest.String() {
		t.Fatalf("destination %s", host)
	}
	old := engine.names.Load()
	engine.NetworkChanged()
	if engine.names.Load() == old {
		t.Fatal("old DNS cache survived handover")
	}
	expected := [2]int64{8, 8}
	if network == "udp" {
		select {
		case counts := <-listener.closed:
			if counts != [2]int64{4, 4} {
				t.Fatal(counts)
			}
		case <-ctx.Done():
			t.Fatal("stale UDP mapping survived handover")
		}
		expected = [2]int64{4, 4}
	}
	if _, err := conn.Write([]byte("next")); err != nil {
		t.Fatal(err)
	}
	if _, err := io.ReadFull(conn, buf); err != nil || string(buf) != "next" {
		t.Fatalf("handover reply %q, %v", buf, err)
	}
	engine.Stop()
	select {
	case err := <-stopped:
		if err != nil {
			t.Fatal(err)
		}
	case <-ctx.Done():
		t.Fatal("shutdown blocked")
	}
	if counts := <-listener.closed; counts != expected {
		t.Fatal(counts)
	}
}
