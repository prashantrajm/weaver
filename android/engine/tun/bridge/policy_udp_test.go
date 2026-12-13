package bridge

import (
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
)

func udpTuple(port uint16) stack.TransportEndpointID {
	return stack.TransportEndpointID{
		Local:  netip.AddrPortFrom(netip.MustParseAddr("198.51.100.9"), port),
		Remote: netip.AddrPortFrom(netip.MustParseAddr("10.111.222.1"), 40000),
	}
}

func dnsQuery(t *testing.T, id uint16, qtype dnsmessage.Type) []byte {
	t.Helper()
	b := dnsmessage.NewBuilder(nil, dnsmessage.Header{ID: id, RecursionDesired: true})
	b.StartQuestions()
	b.Question(dnsmessage.Question{Name: dnsmessage.MustNewName("example.com."), Type: qtype, Class: dnsmessage.ClassINET})
	out, err := b.Finish()
	if err != nil {
		t.Fatal(err)
	}
	return out
}

func TestEmptyAnswerOnlyForHTTPSAndSVCBQueries(t *testing.T) {
	answer := emptyAnswer(dnsQuery(t, 0x1234, 65))
	var p dnsmessage.Parser
	h, err := p.Start(answer)
	if err != nil || h.ID != 0x1234 || !h.Response || h.RCode != dnsmessage.RCodeSuccess || !h.RecursionDesired {
		t.Fatalf("header %+v %v", h, err)
	}
	q, err := p.Question()
	if err != nil || q.Type != 65 || q.Name.String() != "example.com." {
		t.Fatalf("question %+v %v", q, err)
	}
	p.SkipAllQuestions()
	if _, err := p.Answer(); err != dnsmessage.ErrSectionDone {
		t.Fatal("answer should be empty")
	}
	if emptyAnswer(dnsQuery(t, 1, 64)) == nil {
		t.Fatal("SVCB not answered")
	}
	for _, other := range [][]byte{dnsQuery(t, 1, dnsmessage.TypeA), dnsQuery(t, 1, dnsmessage.TypeAAAA), answer, []byte("junk")} {
		if emptyAnswer(other) != nil {
			t.Fatal("answered something other than an HTTPS or SVCB query")
		}
	}
}

func TestDecryptingAnswersHTTPSRecordsLocallyAndForwardsTheRest(t *testing.T) {
	rec := &recorder{}
	engine := NewEngine(rec)
	defer engine.Stop()
	engine.mitm.Store(&interceptor{})
	upstreamApp, upstream := net.Pipe()
	var forwarded atomic.Int64
	go func() {
		buf := make([]byte, 512)
		for {
			n, err := upstream.Read(buf)
			if err != nil {
				return
			}
			forwarded.Add(1)
			upstream.Write(buf[:n]) // echo stands in for the resolver
		}
	}()
	engine.connect = func(string, string) (net.Conn, error) { return upstreamApp, nil }
	app, local := net.Pipe()
	engine.accept(udpTuple(53), local, true)
	app.SetDeadline(time.Now().Add(3 * time.Second))
	app.Write(dnsQuery(t, 7, 65))
	buf := make([]byte, 512)
	n, err := app.Read(buf)
	if err != nil {
		t.Fatal(err)
	}
	var p dnsmessage.Parser
	if h, err := p.Start(buf[:n]); err != nil || !h.Response || h.ID != 7 {
		t.Fatalf("local answer %+v %v", h, err)
	}
	if forwarded.Load() != 0 {
		t.Fatal("HTTPS query reached the resolver")
	}
	a := dnsQuery(t, 8, dnsmessage.TypeA)
	app.Write(a)
	if n, err := app.Read(buf); err != nil || n != len(a) || forwarded.Load() != 1 {
		t.Fatalf("A query not forwarded: %v", err)
	}
	app.Close()
	engine.Stop()
	engine.jobs.Wait()
}

func TestQUICIsAbsorbedAsOneLabelledFlowOnlyWhileDecrypting(t *testing.T) {
	defer func(old time.Duration) { quicIdle = old }(quicIdle)
	quicIdle = 100 * time.Millisecond
	rec := &recorder{}
	engine := NewEngine(rec)
	defer engine.Stop()
	engine.connect = func(string, string) (net.Conn, error) {
		t.Error("blocked QUIC must not reach the network")
		return nil, net.ErrClosed
	}
	engine.mitm.Store(&interceptor{})
	app, local := net.Pipe()
	engine.accept(udpTuple(443), local, true)
	for range 3 {
		app.SetWriteDeadline(time.Now().Add(time.Second))
		if _, err := app.Write(make([]byte, 1200)); err != nil {
			t.Fatal(err)
		}
	}
	engine.jobs.Wait()
	if rec.label() != LabelQUICBlocked {
		t.Fatalf("label %d", rec.label())
	}

	engine.SetAllowQUIC(true)
	var allowed atomic.Bool
	engine.connect = func(string, string) (net.Conn, error) {
		allowed.Store(true)
		return nil, net.ErrClosed
	}
	client, server := net.Pipe()
	defer client.Close()
	engine.accept(udpTuple(443), server, true)
	engine.jobs.Wait()
	if !allowed.Load() {
		t.Fatal("explicitly allowed QUIC was blocked")
	}

	// Without interception QUIC is forwarded as before.
	plain := NewEngine(rec)
	defer plain.Stop()
	var dialled atomic.Bool
	plain.connect = func(string, string) (net.Conn, error) {
		dialled.Store(true)
		return nil, net.ErrClosed
	}
	_, other := net.Pipe()
	plain.accept(udpTuple(443), other, true)
	plain.jobs.Wait()
	if !dialled.Load() {
		t.Fatal("QUIC was blocked without decryption")
	}
}
