package bridge

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"log"
	"net"
	"net/http"
	"slices"
	"sort"
	"strings"
	"sync/atomic"
	"time"

	"golang.org/x/net/http2"
)

// Labels reported through Listener.Classified. Kotlin maps them to ConnectionLabel.
const (
	LabelDecrypted           = 1
	LabelHTTP                = 2
	LabelPassthrough         = 3
	LabelCARejected          = 4
	LabelSuspectedPinning    = 5
	LabelProtocolError       = 6
	LabelUpstreamCertInvalid = 7
	LabelUpstreamTLSFailed   = 8
	LabelQUICBlocked         = 9
)

// quicIdle bounds a blocked QUIC flow. Clients fall back to TCP well before this.
var quicIdle = 30 * time.Second

// blackhole absorbs datagrams without answering until the flow goes quiet.
// Keeping one endpoint open stops every retry from opening another row.
func blackhole(ctx context.Context, local net.Conn, stats *counters, idle time.Duration) {
	buf := make([]byte, 65535)
	for ctx.Err() == nil {
		local.SetReadDeadline(time.Now().Add(idle))
		n, err := local.Read(buf)
		stats.sent.Add(int64(n))
		if err != nil {
			return
		}
	}
}

const (
	bodyCaptureLimit = 1 << 20
	handshakeTimeout = 10 * time.Second
)

// interceptor is installed only after the user enables decryption.
type interceptor struct {
	mint  *minter
	roots *x509.CertPool
}

// SetInterception enables decryption for new connections. caDER is the public
// CA certificate, signer holds its Keystore key, and rootsPEM holds the
// system CAs used to validate servers, as a default-configured app would.
//
// gomobile lends Java byte arrays only for the duration of the call, and a
// parsed certificate keeps pointing into its input, so both are copied.
func (e *Engine) SetInterception(caDER []byte, signer CASigner, rootsPEM []byte) error {
	caDER, rootsPEM = bytes.Clone(caDER), bytes.Clone(rootsPEM)
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(rootsPEM) {
		return errors.New("no server roots")
	}
	mint, err := newMinter(caDER, signer, time.Now)
	if err != nil {
		return err
	}
	e.mitm.Store(&interceptor{mint: mint, roots: roots})
	return nil
}

// ClearInterception returns new connections to metadata-only forwarding.
func (e *Engine) ClearInterception() { e.mitm.Store(nil) }

// countingConn tallies app-side bytes, matching the metadata-only counters.
type countingConn struct {
	net.Conn
	stats *counters
}

func (c *countingConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.stats.sent.Add(int64(n))
	return n, err
}

func (c *countingConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	c.stats.received.Add(int64(n))
	return n, err
}

func (c *countingConn) CloseWrite() error {
	if half, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return nil
}

// bufferedConn reads through a bufio.Reader that may hold bytes already read.
type bufferedConn struct {
	net.Conn
	r *bufio.Reader
}

func (c *bufferedConn) Read(p []byte) (int, error) { return c.r.Read(p) }
func (c *bufferedConn) CloseWrite() error {
	if half, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return nil
}

// session carries one intercepted TCP connection.
type session struct {
	e    *Engine
	ctx  context.Context
	id   int64
	host string
}

// offeredProtocols keeps the client's order and drops what Weaver cannot relay.
// ok is false when the client offered ALPN but none of it is HTTP.
func offeredProtocols(alpn []string) (protocols []string, ok bool) {
	if len(alpn) == 0 {
		return nil, true
	}
	for _, p := range alpn {
		if p == "h2" || p == "http/1.1" {
			protocols = append(protocols, p)
		}
	}
	return protocols, len(protocols) > 0
}

func upstreamName(sni string, dst net.Addr) string {
	if sni != "" {
		return sni
	}
	host, _, _ := net.SplitHostPort(dst.String())
	return host
}

// interceptTLS terminates TLS from the app and re-originates it to the real
// server. Returns handled=false when nothing was sent to the app yet and the
// caller should pass the connection through unchanged instead.
func (s *session) interceptTLS(m *interceptor, client net.Conn, dst string, hello clientHello) (handled bool, err error) {
	protocols, ok := offeredProtocols(hello.alpn)
	if _, port, _ := net.SplitHostPort(dst); len(hello.alpn) == 0 && port != "443" {
		// Without ALPN only the port hints at HTTP. Elsewhere it is more likely
		// DNS over TLS (853), push (5228) or another protocol Weaver cannot relay.
		ok = false
	}
	if !ok {
		s.e.listener.Classified(s.id, hello.sni, strings.Join(hello.alpn, ","), LabelPassthrough)
		return false, nil
	}
	addr, _ := net.ResolveTCPAddr("tcp", dst)
	name := upstreamName(hello.sni, addr)
	raw, err := s.e.connect("tcp", dst)
	if err != nil {
		return true, err
	}
	upstream := tls.Client(raw, &tls.Config{ServerName: name, NextProtos: protocols, RootCAs: m.roots})
	hctx, cancel := context.WithTimeout(s.ctx, handshakeTimeout)
	err = upstream.HandshakeContext(hctx)
	cancel()
	if err != nil {
		raw.Close()
		label := LabelUpstreamTLSFailed
		var invalid *tls.CertificateVerificationError
		if errors.As(err, &invalid) {
			label = LabelUpstreamCertInvalid
		}
		// Let the app see the real server and decide for itself.
		s.e.listener.Classified(s.id, hello.sni, strings.Join(hello.alpn, ","), label)
		return false, nil
	}
	defer upstream.Close()
	// Stopping capture must not wait for a server that is slow to answer.
	defer context.AfterFunc(s.ctx, func() { raw.Close() })()
	negotiated := upstream.ConnectionState().NegotiatedProtocol
	var serve []string
	switch {
	case negotiated != "":
		serve = []string{negotiated}
	case len(protocols) > 0:
		// The server ignored ALPN, which implies HTTP/1.1.
		if !slices.Contains(protocols, "http/1.1") {
			s.e.listener.Classified(s.id, hello.sni, strings.Join(hello.alpn, ","), LabelPassthrough)
			return false, nil
		}
		serve = []string{"http/1.1"}
	}
	leafName := name
	server := tls.Server(client, &tls.Config{
		NextProtos: serve,
		GetCertificate: func(*tls.ClientHelloInfo) (*tls.Certificate, error) {
			return m.mint.certificate(leafName)
		},
	})
	hctx, cancel = context.WithTimeout(s.ctx, handshakeTimeout)
	err = server.HandshakeContext(hctx)
	cancel()
	if err != nil {
		// The reason only, never the host, for diagnosing labels on a device.
		log.Printf("weaver: app TLS handshake failed: %v", err)
		s.e.listener.Classified(s.id, hello.sni, negotiated, handshakeLabel(err))
		return true, err
	}
	s.e.listener.Classified(s.id, hello.sni, negotiated, LabelDecrypted)
	s.host = name
	app := &readCounter{Conn: server}
	accepted := time.Now()
	if negotiated == "h2" {
		err = s.serveHTTP2(app, upstream)
	} else {
		err = s.serveHTTP1(app, upstream, "https")
	}
	if app.read.Load() == 0 && time.Since(accepted) < pinningWindow {
		// TLS succeeded, then the app hung up without a request: typical of
		// pinning in the app. It stays a suspicion, never a certainty.
		s.e.listener.Classified(s.id, hello.sni, negotiated, LabelSuspectedPinning)
		return true, errSuspectedPinning
	}
	return true, err
}

// pinningWindow is how soon after the handshake a silent close counts as suspected pinning.
var pinningWindow = 2 * time.Second

var errSuspectedPinning = errors.New("app closed after the TLS handshake without sending data")

// readCounter records whether the app sent any application data.
type readCounter struct {
	net.Conn
	read atomic.Int64
}

func (c *readCounter) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.read.Add(int64(n))
	return n, err
}

// handshakeLabel separates CA rejection from Weaver's own protocol failures.
func handshakeLabel(err error) int {
	text := err.Error()
	// Go's names for alerts 48, 42 and 46. Android apps that do not trust
	// user CAs send 46 (certificate_unknown).
	for _, alert := range []string{"unknown certificate authority", "bad certificate", "unknown certificate"} {
		if strings.Contains(text, "remote error: tls: "+alert) {
			return LabelCARejected
		}
	}
	return LabelProtocolError
}

// interceptHTTP records cleartext HTTP/1.x.
func (s *session) interceptHTTP(client net.Conn, dst string) error {
	upstream, err := s.e.connect("tcp", dst)
	if err != nil {
		return err
	}
	defer upstream.Close()
	// Stopping capture must not wait for a server that is slow to answer.
	defer context.AfterFunc(s.ctx, func() { upstream.Close() })()
	s.e.listener.Classified(s.id, "", "", LabelHTTP)
	host, _, _ := net.SplitHostPort(dst)
	s.host = host
	return s.serveHTTP1(client, upstream, "http")
}

func headerText(h http.Header) string {
	var b strings.Builder
	keys := make([]string, 0, len(h))
	for k := range h {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	for _, k := range keys {
		for _, v := range h[k] {
			b.WriteString(k)
			b.WriteString(": ")
			b.WriteString(v)
			b.WriteByte('\n')
		}
	}
	return b.String()
}

// stripH3 removes HTTP/3 offers so clients stay on TCP, where Weaver can see them.
func stripH3(h http.Header) {
	values := h.Values("Alt-Svc")
	if len(values) == 0 {
		return
	}
	var keep []string
	for _, value := range values {
		for _, entry := range strings.Split(value, ",") {
			entry = strings.TrimSpace(entry)
			if entry == "" || strings.HasPrefix(strings.ToLower(entry), "h3") {
				continue
			}
			keep = append(keep, entry)
		}
	}
	h.Del("Alt-Svc")
	if len(keep) > 0 {
		h.Set("Alt-Svc", strings.Join(keep, ", "))
	}
}

// tap reports the first bodyCaptureLimit bytes as they stream past.
type tap struct {
	body     io.ReadCloser
	s        *session
	exchange int64
	response bool
	stored   int64
	total    int64
	ended    atomic.Bool
	failed   atomic.Bool // the source broke before the body was complete
}

func (s *session) tap(body io.ReadCloser, exchange int64, response bool) *tap {
	if body == nil {
		body = http.NoBody
	}
	return &tap{body: body, s: s, exchange: exchange, response: response}
}

func (t *tap) Read(p []byte) (int, error) {
	n, err := t.body.Read(p)
	if n > 0 {
		t.total += int64(n)
		if keep := min(int64(n), bodyCaptureLimit-t.stored); keep > 0 {
			t.s.e.listener.Body(t.s.id, t.exchange, t.response, p[:keep], t.total, false)
			t.stored += keep
		}
	}
	if err == io.EOF {
		t.end()
	} else if err != nil {
		t.failed.Store(true)
	}
	return n, err
}

func (t *tap) end() {
	if t.ended.CompareAndSwap(false, true) {
		t.s.e.listener.Body(t.s.id, t.exchange, t.response, nil, t.total, true)
	}
}

func (t *tap) Close() error {
	t.end()
	return t.body.Close()
}

func (s *session) request(r *http.Request, scheme string) int64 {
	exchange := s.e.exchanges.Add(1)
	host := r.Host
	if host == "" {
		host = s.host
	}
	url := scheme + "://" + host + r.URL.RequestURI()
	s.e.listener.Head(s.id, exchange, false, 0, r.Method, url, r.Proto, headerText(r.Header))
	return exchange
}

func (s *session) response(exchange int64, resp *http.Response) {
	s.e.listener.Head(s.id, exchange, true, int64(resp.StatusCode), "", "", resp.Proto, headerText(resp.Header))
}

// keepUserAgent stops Go from adding its own User-Agent when the app sent none.
func keepUserAgent(h http.Header) {
	if _, ok := h["User-Agent"]; !ok {
		h["User-Agent"] = []string{""}
	}
}

// serveHTTP1 relays requests in order. Bodies stream in both directions.
func (s *session) serveHTTP1(client, upstream net.Conn, scheme string) error {
	cr := bufio.NewReader(client)
	ur := bufio.NewReader(upstream)
	for {
		req, err := http.ReadRequest(cr)
		if err != nil {
			if errors.Is(err, io.EOF) || errors.Is(err, net.ErrClosed) {
				return nil
			}
			return err
		}
		exchange := s.request(req, scheme)
		keepUserAgent(req.Header)
		websocket := isWebSocket(req.Header)
		if websocket {
			// Without compression extensions, frames can be read as sent.
			req.Header.Del("Sec-WebSocket-Extensions")
		}
		body := s.tap(req.Body, exchange, false)
		req.Body = body
		written := make(chan error, 1)
		go func() {
			err := req.Write(upstream)
			if err != nil && body.failed.Load() {
				// The app went away mid-body; a server still waiting for the
				// rest would otherwise hold the response forever.
				upstream.Close()
			}
			written <- err
		}()
		var resp *http.Response
		for {
			resp, err = http.ReadResponse(ur, req)
			if err != nil {
				body.end()
				return err
			}
			if resp.StatusCode >= 100 && resp.StatusCode < 200 && resp.StatusCode != http.StatusSwitchingProtocols {
				// Interim responses such as 100 Continue go straight to the app.
				if err := resp.Write(client); err != nil {
					return err
				}
				continue
			}
			break
		}
		if !s.e.allowQUIC.Load() {
			stripH3(resp.Header)
		}
		s.response(exchange, resp)
		if resp.StatusCode == http.StatusSwitchingProtocols {
			if err := resp.Write(client); err != nil {
				return err
			}
			if err := <-written; err != nil {
				return err
			}
			body.end()
			var app, server net.Conn = &bufferedConn{client, cr}, &bufferedConn{upstream, ur}
			if websocket && isWebSocket(resp.Header) {
				app = &wsConn{app, &wsParser{emit: func(op int, payload []byte, size int64) {
					s.e.listener.Message(s.id, exchange, true, op, payload, size)
				}}}
				server = &wsConn{server, &wsParser{emit: func(op int, payload []byte, size int64) {
					s.e.listener.Message(s.id, exchange, false, op, payload, size)
				}}}
			}
			// Other upgrades continue as an opaque byte stream.
			return relay(s.ctx, app, server, false, &counters{}, func() {})
		}
		resp.Body = s.tap(resp.Body, exchange, true)
		err = resp.Write(client)
		resp.Body.Close()
		if err != nil {
			return err
		}
		if err := <-written; err != nil {
			return err
		}
		body.end()
		if resp.Close || req.Close {
			return nil
		}
	}
}

// serveHTTP2 relays each stream as its own round trip over one upstream connection.
func (s *session) serveHTTP2(client, upstream net.Conn) error {
	transport := &http2.Transport{DisableCompression: true}
	cc, err := transport.NewClientConn(upstream)
	if err != nil {
		return err
	}
	defer cc.Close()
	server := &http2.Server{}
	server.ServeConn(client, &http2.ServeConnOpts{
		Context: s.ctx,
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			exchange := s.request(r, "https")
			out := r.Clone(r.Context())
			out.URL.Scheme = "https"
			out.URL.Host = r.Host
			out.RequestURI = ""
			out.Trailer = r.Trailer
			keepUserAgent(out.Header)
			body := s.tap(r.Body, exchange, false)
			out.Body = body
			if r.ContentLength == 0 {
				out.Body = http.NoBody
				body.end()
			}
			resp, err := cc.RoundTrip(out)
			if err != nil {
				body.end()
				w.WriteHeader(http.StatusBadGateway)
				return
			}
			defer resp.Body.Close()
			if !s.e.allowQUIC.Load() {
				stripH3(resp.Header)
			}
			s.response(exchange, resp)
			for k, vv := range resp.Header {
				w.Header()[k] = vv
			}
			for k := range resp.Trailer {
				w.Header().Add("Trailer", k)
			}
			w.WriteHeader(resp.StatusCode)
			flusher, _ := w.(http.Flusher)
			reader := s.tap(resp.Body, exchange, true)
			buf := make([]byte, 32*1024)
			for {
				n, err := reader.Read(buf)
				if n > 0 {
					if _, werr := w.Write(buf[:n]); werr != nil {
						reader.end()
						return
					}
					if flusher != nil {
						flusher.Flush()
					}
				}
				if err != nil {
					break
				}
			}
			reader.end()
			for k, vv := range resp.Trailer {
				w.Header()[http.TrailerPrefix+k] = vv
			}
		}),
	})
	return nil
}

// intercept classifies a TCP stream and decrypts it when Android approves.
// When it declines, it returns a connection that replays the peeked bytes
// for ordinary forwarding.
func (e *Engine) intercept(ctx context.Context, id int64, m *interceptor, local net.Conn, dst string, stats *counters) (net.Conn, bool, bool) {
	kind, replay, err := classify(local, firstBytesWait)
	if err != nil {
		return replay, true, true
	}
	host, _, _ := net.SplitHostPort(dst)
	switch kind.kind {
	case kindTLS:
		if kind.hello.sni != "" {
			host = kind.hello.sni
		}
	case kindHTTP:
	default:
		return replay, false, false
	}
	if !e.listener.Decide(id, host) {
		e.listener.Classified(id, kind.hello.sni, strings.Join(kind.hello.alpn, ","), LabelPassthrough)
		return replay, false, false
	}
	s := &session{e: e, ctx: ctx, id: id, host: host}
	counted := &countingConn{Conn: replay, stats: stats}
	stop := make(chan struct{})
	defer close(stop)
	go func() {
		tick := time.NewTicker(time.Second)
		defer tick.Stop()
		var total int64
		for {
			select {
			case <-stop:
				return
			case <-ctx.Done():
				local.Close()
				return
			case <-tick.C:
				if sum := stats.sent.Load() + stats.received.Load(); sum != total {
					total = sum
					e.listener.Progress(id, stats.sent.Load(), stats.received.Load(), false, false)
				}
			}
		}
	}()
	if kind.kind == kindHTTP {
		return replay, true, s.interceptHTTP(counted, dst) != nil
	}
	handled, err := s.interceptTLS(m, counted, dst, kind.hello)
	if !handled {
		// Nothing was read from the app beyond the replayable peek.
		return replay, false, false
	}
	return replay, true, err != nil
}
