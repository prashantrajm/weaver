// Package bridge runs a device-local IP stack. By default only connection
// metadata crosses the Android boundary and TLS stays end-to-end. Decryption
// starts only after Android installs a CA through SetInterception and then
// approves each connection through Listener.Decide. No proxy port is exposed.
package bridge

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"sync"
	"sync/atomic"
	"syscall"
	"time"

	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
	"gvisor.dev/gvisor/pkg/waiter"
)

type Listener interface {
	Protect(fd int) bool
	Ready()
	Opened(id int64, protocol int, source string, sourcePort int, destination string, destinationPort int, dnsHint string)
	Progress(id, sent, received int64, closed, failed bool)
	// Decide is asked once per classified TCP stream while interception is on.
	Decide(id int64, host string) bool
	Classified(id int64, serverName, alpn string, label int)
	Head(id, exchange int64, response bool, status int64, method, url, protocol, headers string)
	// Body delivers at most the first MiB of each body. end reports the full size.
	Body(id, exchange int64, response bool, chunk []byte, total int64, end bool)
	// Message reports one WebSocket message: opcode 1 text, 2 binary, 8 close.
	// payload holds at most 64 KiB; size is the full length.
	Message(id, exchange int64, fromApp bool, opcode int, payload []byte, size int64)
}

type Engine struct {
	ctx        context.Context
	cancel     context.CancelFunc
	udpContext context.Context
	cancelUDP  context.CancelFunc
	listener   Listener
	connect    func(string, string) (net.Conn, error)
	names      atomic.Pointer[nameCache]
	next       atomic.Int64
	mu         sync.Mutex
	jobs       sync.WaitGroup
	started    atomic.Bool
	stalled    atomic.Bool
	mitm       atomic.Pointer[interceptor]
	allowQUIC  atomic.Bool
	exchanges  atomic.Int64
}

func NewEngine(listener Listener) *Engine {
	ctx, cancel := context.WithCancel(context.Background())
	engine := &Engine{ctx: ctx, cancel: cancel, listener: listener}
	engine.udpContext, engine.cancelUDP = context.WithCancel(ctx)
	engine.connect = engine.dial
	engine.ResetNames()
	return engine
}

// ResetNames invalidates old-network responses, including ones still in flight.
func (e *Engine) ResetNames() { e.names.Store(&nameCache{}) }

// UDP sockets can stay bound to a defunct route until the idle timeout.
// Retire them so the next datagram can open a fresh socket. Leave working
// TCP streams alone. Broken streams require a retry from the originating app.
func (e *Engine) NetworkChanged() {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.ctx.Err() != nil {
		return
	}
	e.ResetNames()
	e.cancelUDP()
	e.udpContext, e.cancelUDP = context.WithCancel(e.ctx)
}

// SetAllowQUIC lets clients retain HTTP/3 while inspection is enabled.
func (e *Engine) SetAllowQUIC(allow bool) { e.allowQUIC.Store(allow) }

func (e *Engine) Stalled() bool { return e.stalled.Load() }

func (e *Engine) Stop() {
	e.mu.Lock()
	defer e.mu.Unlock()
	e.cancel()
}

// Run borrows a non-blocking Android TUN descriptor until it returns.
func (e *Engine) Run(fd int) error {
	if !e.started.CompareAndSwap(false, true) {
		return errors.New("engine already used")
	}
	dup, err := syscall.Dup(fd)
	if err != nil {
		return err
	}
	syscall.CloseOnExec(dup)
	if err = syscall.SetNonblock(dup, true); err != nil {
		syscall.Close(dup)
		return err
	}
	file := os.NewFile(uintptr(dup), "weaver-tun")
	defer file.Close()
	link := channel.New(512, 1500, "")
	asyncCleanup := false
	defer func() {
		if !asyncCleanup {
			link.Close()
		}
	}()
	s := stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	defer func() {
		if !asyncCleanup {
			s.Destroy()
		}
	}()
	if err := s.CreateNIC(1, link); err != nil {
		return errors.New(err.String())
	}
	if err := s.SetPromiscuousMode(1, true); err != nil {
		return errors.New(err.String())
	}
	if err := s.SetSpoofing(1, true); err != nil {
		return errors.New(err.String())
	}
	s.SetRouteTable([]tcpip.Route{
		{Destination: header.IPv4EmptySubnet, NIC: 1},
		{Destination: header.IPv6EmptySubnet, NIC: 1},
	})
	tf := tcp.NewForwarder(s, 0, 256, func(req *tcp.ForwarderRequest) {
		id := req.ID()
		var q waiter.Queue
		ep, err := req.CreateEndpoint(&q)
		req.Complete(err != nil)
		if err == nil {
			e.accept(id, gonet.NewTCPConn(&q, ep), false)
		}
	})
	uf := udp.NewForwarder(s, func(req *udp.ForwarderRequest) bool {
		var q waiter.Queue
		ep, err := req.CreateEndpoint(&q)
		if err != nil {
			return false
		}
		e.accept(req.ID(), gonet.NewUDPConn(&q, ep), true)
		return true
	})
	s.SetTransportProtocolHandler(tcp.ProtocolNumber, tf.HandlePacket)
	s.SetTransportProtocolHandler(udp.ProtocolNumber, uf.HandlePacket)
	watch := &packetWatch{epoch: time.Now()}
	stalled := make(chan struct{})
	go watch.monitor(e.ctx, func() { close(stalled) })
	result := make(chan error, 2)
	go func() { result <- watch.ingress(file, link) }()
	go func() { result <- watch.egress(e.ctx, file, link) }()
	if e.ctx.Err() == nil {
		e.listener.Ready()
	}
	var failure error
	pending := 2
	select {
	case <-e.ctx.Done():
	case <-stalled:
		e.stalled.Store(true)
		failure = errors.New("packet loop stalled")
	case err := <-result:
		failure = fmt.Errorf("tunnel stopped: %w", err)
		pending--
	}
	e.Stop()
	file.Close()
	drain := func() {
		for ; pending > 0; pending-- {
			<-result
		}
		e.jobs.Wait()
	}
	// Return the borrowed descriptor immediately on a stall. Android can
	// restore normal routes even if a stack worker is still unwinding.
	if e.Stalled() {
		asyncCleanup = true
		go func() { drain(); s.Destroy(); link.Close() }()
	} else {
		drain()
	}
	return failure
}

func (w *packetWatch) ingress(file *os.File, link *channel.Endpoint) error {
	data := make([]byte, 65535)
	for {
		n, err := file.Read(data)
		if err != nil {
			return err
		}
		if n == 0 {
			continue
		}
		var proto tcpip.NetworkProtocolNumber
		switch data[0] >> 4 {
		case 4:
			proto = ipv4.ProtocolNumber
		case 6:
			proto = ipv6.ProtocolNumber
		default:
			continue
		}
		p := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(data[:n])})
		w.input.Store(w.now())
		link.InjectInbound(proto, p)
		w.input.Store(0)
		p.DecRef()
	}
}

func (w *packetWatch) egress(ctx context.Context, file *os.File, link *channel.Endpoint) error {
	for {
		p := link.ReadContext(ctx)
		if p == nil {
			return ctx.Err()
		}
		w.output.Store(w.now())
		view := p.ToView()
		p.DecRef()
		_, err := file.Write(view.AsSlice())
		view.Release()
		w.output.Store(0)
		if err != nil {
			return err
		}
	}
}

func (e *Engine) accept(tuple stack.TransportEndpointID, local net.Conn, datagram bool) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if e.ctx.Err() != nil {
		local.Close()
		return
	}
	names := e.names.Load()
	ctx := e.ctx
	if datagram {
		ctx = e.udpContext
	}
	e.jobs.Add(1)
	go func() {
		defer e.jobs.Done()
		defer local.Close()
		network, protocol := "tcp", 6
		if datagram {
			network, protocol = "udp", 17
		}
		id := e.next.Add(1)
		src, dst := tuple.Remote, tuple.Local
		e.listener.Opened(id, protocol, src.Addr().String(), int(src.Port()), dst.Addr().String(), int(dst.Port()), names.lookup(dst.Addr(), time.Now()))
		stats := counters{}
		failed := true
		defer func() {
			e.listener.Progress(id, stats.sent.Load(), stats.received.Load(), true, failed && ctx.Err() == nil)
		}()
		if ctx.Err() != nil || !dst.Addr().IsGlobalUnicast() || dst.Port() == 0 {
			return
		}
		if e.mitm.Load() != nil && !e.allowQUIC.Load() && datagram && dst.Port() == 443 {
			e.listener.Classified(id, "", "", LabelQUICBlocked)
			failed = false
			blackhole(ctx, local, &stats, quicIdle)
			return
		}
		if m := e.mitm.Load(); m != nil && !datagram {
			var handled bool
			local, handled, failed = e.intercept(ctx, id, m, local, dst.String(), &stats)
			if handled {
				return
			}
		}
		remote, err := e.connect(network, dst.String())
		if err != nil {
			return
		}
		defer remote.Close()
		if datagram && dst.Port() == 53 {
			dns := &dnsConn{Conn: remote, names: names}
			if e.mitm.Load() != nil && !e.allowQUIC.Load() {
				dns.reply = local.Write
			}
			remote = dns
		}
		failed = relay(ctx, local, remote, datagram, &stats, func() {
			e.listener.Progress(id, stats.sent.Load(), stats.received.Load(), false, false)
		}) != nil
	}()
}
