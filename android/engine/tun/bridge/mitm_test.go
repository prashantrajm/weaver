package bridge

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"

	"golang.org/x/net/http2"
)

type event struct {
	kind     string
	exchange int64
	response bool
	status   int64
	method   string
	url      string
	headers  string
	chunk    []byte
	total    int64
	end      bool
	label    int
	sni      string
	alpn     string
}

// recorder implements Listener for interception tests.
type recorder struct {
	mu      sync.Mutex
	events  []event
	decrypt bool
}

func (r *recorder) add(e event) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.events = append(r.events, e)
}

func (r *recorder) Protect(int) bool                                    { return true }
func (r *recorder) Ready()                                              {}
func (r *recorder) Opened(int64, int, string, int, string, int, string) {}
func (r *recorder) Progress(int64, int64, int64, bool, bool)            {}
func (r *recorder) Decide(int64, string) bool                           { return r.decrypt }
func (r *recorder) Classified(_ int64, sni, alpn string, label int) {
	r.add(event{kind: "classified", sni: sni, alpn: alpn, label: label})
}
func (r *recorder) Head(_, exchange int64, response bool, status int64, method, url, _, headers string) {
	r.add(event{kind: "head", exchange: exchange, response: response, status: status, method: method, url: url, headers: headers})
}
func (r *recorder) Body(_, exchange int64, response bool, chunk []byte, total int64, end bool) {
	r.add(event{kind: "body", exchange: exchange, response: response, chunk: bytes.Clone(chunk), total: total, end: end})
}

func (r *recorder) Message(_, exchange int64, fromApp bool, opcode int, payload []byte, size int64) {
	r.add(event{kind: "message", exchange: exchange, response: !fromApp, status: int64(opcode), chunk: bytes.Clone(payload), total: size})
}

func (r *recorder) snapshot() []event {
	r.mu.Lock()
	defer r.mu.Unlock()
	return slicesClone(r.events)
}

func slicesClone(in []event) []event { return append([]event(nil), in...) }

func (r *recorder) label() int {
	for _, e := range r.snapshot() {
		if e.kind == "classified" {
			return e.label
		}
	}
	return 0
}

// body joins captured chunks and returns the reported final size.
func (r *recorder) body(exchange int64, response bool) ([]byte, int64, bool) {
	var out []byte
	var total int64
	ended := false
	for _, e := range r.snapshot() {
		if e.kind == "body" && e.exchange == exchange && e.response == response {
			out = append(out, e.chunk...)
			if e.end {
				total, ended = e.total, true
			}
		}
	}
	return out, total, ended
}

func (r *recorder) heads() []event {
	var out []event
	for _, e := range r.snapshot() {
		if e.kind == "head" {
			out = append(out, e)
		}
	}
	return out
}

type harness struct {
	t       *testing.T
	engine  *Engine
	rec     *recorder
	ca      *softwareCA
	app     net.Conn
	done    chan [2]bool
	replay  chan net.Conn
	cancel  context.CancelFunc
	appRoot *x509.CertPool
}

// newHarness intercepts one app connection to upstream, a real test server.
func newHarness(t *testing.T, upstream *httptest.Server, decrypt bool, wrap ...func(net.Conn) net.Conn) *harness {
	t.Helper()
	return newHarnessAt(t, upstream, decrypt, "198.51.100.7:443", wrap...)
}

// newHarnessAt is newHarness for an app connecting to dst.
func newHarnessAt(t *testing.T, upstream *httptest.Server, decrypt bool, dst string, wrap ...func(net.Conn) net.Conn) *harness {
	t.Helper()
	m, ca := newTestMinter(t)
	m.now = time.Now
	rec := &recorder{decrypt: decrypt}
	engine := NewEngine(rec)
	addr := upstream.Listener.Addr().String()
	engine.connect = func(network, _ string) (net.Conn, error) { return net.Dial(network, addr) }
	roots := x509.NewCertPool()
	if upstream.TLS != nil {
		roots.AddCert(upstream.Certificate())
	}
	app, raw := net.Pipe()
	var local net.Conn = raw
	for _, w := range wrap {
		local = w(local)
	}
	ctx, cancel := context.WithCancel(context.Background())
	h := &harness{t: t, engine: engine, rec: rec, ca: ca, app: app, done: make(chan [2]bool, 1),
		replay: make(chan net.Conn, 1), cancel: cancel, appRoot: ca.pool()}
	go func() {
		conn, handled, failed := engine.intercept(ctx, 1, &interceptor{mint: m, roots: roots}, local, dst, &counters{})
		h.replay <- conn
		h.done <- [2]bool{handled, failed}
		if handled {
			local.Close()
		}
	}()
	t.Cleanup(func() { cancel(); app.Close(); local.Close() })
	return h
}

func (h *harness) tlsClient(protos ...string) *tls.Conn {
	conn := tls.Client(h.app, &tls.Config{ServerName: "example.com", RootCAs: h.appRoot, NextProtos: protos})
	if err := conn.Handshake(); err != nil {
		h.t.Fatal(err)
	}
	return conn
}

func (h *harness) wait() (handled, failed bool) {
	select {
	case r := <-h.done:
		return r[0], r[1]
	case <-time.After(5 * time.Second):
		h.t.Fatal("intercept did not finish")
		return
	}
}

func tlsServer(t *testing.T, h2 bool, handler http.HandlerFunc) *httptest.Server {
	server := httptest.NewUnstartedServer(handler)
	server.EnableHTTP2 = h2
	server.StartTLS()
	t.Cleanup(server.Close)
	return server
}

func TestDecryptsHTTP1AndStripsHTTP3Offers(t *testing.T) {
	var seenUA []string
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		seenUA = r.Header.Values("User-Agent")
		w.Header().Set("Alt-Svc", `h3=":443"; ma=86400, h3-29=":443", h2=":443"; ma=60`)
		io.WriteString(w, "hello "+r.URL.Path)
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("h2", "http/1.1")
	if conn.ConnectionState().NegotiatedProtocol != "http/1.1" {
		t.Fatal("app should follow the server's protocol")
	}
	if conn.ConnectionState().PeerCertificates[0].Issuer.CommonName != "Weaver CA — test" {
		t.Fatal("app did not receive a Weaver leaf")
	}
	fmt.Fprint(conn, "GET /a?q=1 HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	if string(body) != "hello /a" || resp.Header.Get("Alt-Svc") != `h2=":443"; ma=60` {
		t.Fatalf("body %q alt-svc %q", body, resp.Header.Get("Alt-Svc"))
	}
	if handled, failed := h.wait(); !handled || failed {
		t.Fatalf("handled=%v failed=%v", handled, failed)
	}
	if len(seenUA) != 0 {
		t.Fatalf("Weaver added a User-Agent: %q", seenUA)
	}
	heads := h.rec.heads()
	if len(heads) != 2 || heads[0].method != "GET" || heads[0].url != "https://example.com/a?q=1" ||
		heads[1].status != 200 || strings.Contains(heads[1].headers, "h3") {
		t.Fatalf("heads %+v", heads)
	}
	captured, total, ended := h.rec.body(heads[0].exchange, true)
	if string(captured) != "hello /a" || total != 8 || !ended {
		t.Fatalf("captured %q total %d", captured, total)
	}
	if h.rec.label() != LabelDecrypted {
		t.Fatalf("label %d", h.rec.label())
	}
}

func TestDecryptsHTTP2WithStreamingAndTrailers(t *testing.T) {
	release := make(chan struct{})
	upstream := tlsServer(t, true, func(w http.ResponseWriter, r *http.Request) {
		posted, _ := io.ReadAll(r.Body)
		w.Header().Set("Trailer", "Grpc-Status")
		w.WriteHeader(201)
		fmt.Fprintf(w, "first:%s\n", posted)
		w.(http.Flusher).Flush()
		<-release
		io.WriteString(w, "second\n")
		w.Header().Set("Grpc-Status", "0")
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("h2", "http/1.1")
	if conn.ConnectionState().NegotiatedProtocol != "h2" {
		t.Fatal("expected h2")
	}
	cc, err := (&http2.Transport{}).NewClientConn(conn)
	if err != nil {
		t.Fatal(err)
	}
	req, _ := http.NewRequest("POST", "https://example.com/stream", strings.NewReader("ping"))
	resp, err := cc.RoundTrip(req)
	if err != nil {
		t.Fatal(err)
	}
	reader := bufio.NewReader(resp.Body)
	line, err := reader.ReadString('\n')
	if err != nil || line != "first:ping\n" || resp.StatusCode != 201 {
		t.Fatalf("first chunk %q %v status %d", line, err, resp.StatusCode)
	}
	close(release) // The first chunk arrived while the server was still writing.
	rest, _ := io.ReadAll(reader)
	if string(rest) != "second\n" || resp.Trailer.Get("Grpc-Status") != "0" {
		t.Fatalf("rest %q trailer %v", rest, resp.Trailer)
	}
	resp.Body.Close()
	cc.Close()
	conn.Close()
	h.wait()
	heads := h.rec.heads()
	if len(heads) != 2 || heads[0].url != "https://example.com/stream" || heads[1].status != 201 {
		t.Fatalf("heads %+v", heads)
	}
	sent, _, _ := h.rec.body(heads[0].exchange, false)
	received, total, ended := h.rec.body(heads[0].exchange, true)
	if string(sent) != "ping" || string(received) != "first:ping\nsecond\n" || total != 18 || !ended {
		t.Fatalf("sent %q received %q", sent, received)
	}
}

func TestExpectContinueAndUpgrade(t *testing.T) {
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Upgrade") == "echo" {
			conn, buf, _ := w.(http.Hijacker).Hijack()
			defer conn.Close()
			fmt.Fprint(buf, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: echo\r\nConnection: Upgrade\r\n\r\n")
			buf.Flush()
			io.Copy(conn, buf)
			return
		}
		posted, _ := io.ReadAll(r.Body)
		w.Write(posted)
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	reader := bufio.NewReader(conn)
	fmt.Fprint(conn, "POST /up HTTP/1.1\r\nHost: example.com\r\nContent-Length: 5\r\nExpect: 100-continue\r\n\r\n")
	interim, err := http.ReadResponse(reader, nil)
	if err != nil || interim.StatusCode != 100 {
		t.Fatalf("interim %v %v", interim, err)
	}
	fmt.Fprint(conn, "12345")
	final, err := http.ReadResponse(reader, nil)
	if err != nil {
		t.Fatal(err)
	}
	if body, _ := io.ReadAll(final.Body); string(body) != "12345" {
		t.Fatalf("body %q", body)
	}
	fmt.Fprint(conn, "GET /ws HTTP/1.1\r\nHost: example.com\r\nUpgrade: echo\r\nConnection: Upgrade\r\n\r\n")
	switched, err := http.ReadResponse(reader, nil)
	if err != nil || switched.StatusCode != 101 {
		t.Fatalf("upgrade %v %v", switched, err)
	}
	fmt.Fprint(conn, "frame")
	echo := make([]byte, 5)
	if _, err := io.ReadFull(reader, echo); err != nil || string(echo) != "frame" {
		t.Fatalf("echo %q %v", echo, err)
	}
	conn.Close()
	h.wait()
	if len(h.rec.heads()) != 4 {
		t.Fatalf("heads %+v", h.rec.heads())
	}
}

func TestBodyCaptureStopsAtTheLimitButRelaysEverything(t *testing.T) {
	big := bytes.Repeat([]byte("x"), 3*bodyCaptureLimit)
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) { w.Write(big) })
	h := newHarness(t, upstream, true)
	conn := h.tlsClient()
	fmt.Fprint(conn, "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatal(err)
	}
	got, _ := io.ReadAll(resp.Body)
	h.wait()
	captured, total, _ := h.rec.body(h.rec.heads()[0].exchange, true)
	if len(got) != len(big) || len(captured) != bodyCaptureLimit || total != int64(len(big)) {
		t.Fatalf("relayed %d captured %d total %d", len(got), len(captured), total)
	}
}

func TestUpstreamCertificateFailureFallsBackBeforeTouchingTheApp(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, true)
	h.engine.connect = func(network, _ string) (net.Conn, error) { return net.Dial(network, upstream.Listener.Addr().String()) }
	// The app connects to a name the upstream certificate does not cover.
	hello := captureHello(t, &tls.Config{ServerName: "other.test", NextProtos: []string{"http/1.1"}})
	go h.app.Write(hello)
	replay := <-h.replay
	if handled, _ := h.wait(); handled {
		t.Fatal("expected passthrough")
	}
	again := make([]byte, len(hello))
	if _, err := io.ReadFull(replay, again); err != nil || !bytes.Equal(again, hello) {
		t.Fatal("app bytes were consumed")
	}
	if h.rec.label() != LabelUpstreamCertInvalid {
		t.Fatalf("label %d", h.rec.label())
	}
}

func TestAppRejectingTheCAIsLabelled(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, true)
	conn := tls.Client(h.app, &tls.Config{ServerName: "example.com", RootCAs: x509.NewCertPool()})
	if err := conn.Handshake(); err == nil {
		t.Fatal("app should reject the Weaver CA")
	}
	if handled, failed := h.wait(); !handled || !failed {
		t.Fatalf("handled=%v failed=%v", handled, failed)
	}
	if h.rec.label() != LabelCARejected {
		t.Fatalf("label %d", h.rec.label())
	}
}

func TestDeclinedConnectionsPassThroughWithTheirName(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, false)
	hello := captureHello(t, &tls.Config{ServerName: "bank.example", NextProtos: []string{"h2"}})
	go h.app.Write(hello)
	if handled, _ := h.wait(); handled {
		t.Fatal("declined connection was intercepted")
	}
	events := h.rec.snapshot()
	if len(events) != 1 || events[0].sni != "bank.example" || events[0].alpn != "h2" || events[0].label != LabelPassthrough {
		t.Fatalf("events %+v", events)
	}
}

func TestNonHTTPALPNPassesThrough(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, true)
	go h.app.Write(captureHello(t, &tls.Config{ServerName: "example.com", NextProtos: []string{"imap"}}))
	if handled, _ := h.wait(); handled || h.rec.label() != LabelPassthrough {
		t.Fatalf("handled=%v label=%d", handled, h.rec.label())
	}
}

func TestRecordsCleartextHTTP(t *testing.T) {
	upstream := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		io.WriteString(w, "plain")
	}))
	t.Cleanup(upstream.Close)
	h := newHarness(t, upstream, true)
	fmt.Fprint(h.app, "GET /p HTTP/1.1\r\nHost: plain.example\r\nConnection: close\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(h.app), nil)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	h.wait()
	heads := h.rec.heads()
	if string(body) != "plain" || heads[0].url != "http://plain.example/p" || h.rec.label() != LabelHTTP {
		t.Fatalf("body %q heads %+v", body, heads)
	}
}

func TestStripH3(t *testing.T) {
	for in, want := range map[string]string{
		`h3=":443"`:                         "",
		`h3-29=":443", H3=":8443"; ma=1`:    "",
		`h2=":443", h3=":443"`:              `h2=":443"`,
		`clear`:                             `clear`,
		`h2="alt.example:443"; ma=5, h3=""`: `h2="alt.example:443"; ma=5`,
	} {
		h := http.Header{}
		h.Set("Alt-Svc", in)
		stripH3(h)
		if got := h.Get("Alt-Svc"); got != want {
			t.Errorf("%q: got %q want %q", in, got, want)
		}
	}
}

func TestSilentCloseAfterHandshakeIsSuspectedPinning(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	conn.Close()
	if handled, failed := h.wait(); !handled || !failed {
		t.Fatalf("handled=%v failed=%v", handled, failed)
	}
	events := h.rec.snapshot()
	if last := events[len(events)-1]; last.kind != "classified" || last.label != LabelSuspectedPinning {
		t.Fatalf("events %+v", events)
	}
}

func TestIdleConnectionsClosedLaterAreNotCalledPinning(t *testing.T) {
	defer func(old time.Duration) { pinningWindow = old }(pinningWindow)
	pinningWindow = 50 * time.Millisecond
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	time.Sleep(100 * time.Millisecond)
	conn.Close()
	h.wait()
	for _, e := range h.rec.snapshot() {
		if e.label == LabelSuspectedPinning {
			t.Fatal("a preconnected socket closed late was labelled pinning")
		}
	}
}

// gomobile frees Java byte arrays after the call returns. Interception must
// not keep pointing into them, or every later leaf is built from garbage.
func TestInterceptionCopiesBorrowedBytes(t *testing.T) {
	ca := newSoftwareCA(t, time.Now().Add(-time.Hour), time.Now().Add(time.Hour*24*365))
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	der := bytes.Clone(ca.der)
	roots := pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: upstream.Certificate().Raw})
	engine := NewEngine(&recorder{})
	if err := engine.SetInterception(der, ca, roots); err != nil {
		t.Fatal(err)
	}
	for i := range der {
		der[i] = 0xAA
	}
	for i := range roots {
		roots[i] = 0
	}
	leaf, err := engine.mitm.Load().mint.certificate("example.com")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := leaf.Leaf.Verify(x509.VerifyOptions{DNSName: "example.com", Roots: ca.pool()}); err != nil {
		t.Fatal(err)
	}
}

func TestTLSWithoutALPNOffPort443PassesThrough(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	for _, dst := range []string{"198.51.100.7:853", "198.51.100.7:5228"} {
		h := newHarnessAt(t, upstream, true, dst)
		go h.app.Write(captureHello(t, &tls.Config{ServerName: "dns.example"}))
		if handled, _ := h.wait(); handled || h.rec.label() != LabelPassthrough {
			t.Fatalf("%s: handled=%v label=%d", dst, handled, h.rec.label())
		}
	}
	// On 443 a hello without ALPN is still HTTPS and is decrypted.
	h := newHarness(t, upstream, true)
	conn := h.tlsClient()
	fmt.Fprint(conn, "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
	if _, err := http.ReadResponse(bufio.NewReader(conn), nil); err != nil {
		t.Fatal(err)
	}
	h.wait()
	if h.rec.label() != LabelDecrypted {
		t.Fatalf("label %d", h.rec.label())
	}
}

func TestHandshakeLabelUsesGoAlertNames(t *testing.T) {
	for alert, want := range map[string]int{
		"unknown certificate authority": LabelCARejected,
		"bad certificate":               LabelCARejected,
		"unknown certificate":           LabelCARejected, // 46, sent by Android apps
		"handshake failure":             LabelProtocolError,
	} {
		err := &net.OpError{Op: "remote error", Err: fmt.Errorf("tls: %s", alert)}
		if got := handshakeLabel(err); got != want {
			t.Errorf("%s: got %d want %d (%v)", alert, got, want, err)
		}
	}
}
