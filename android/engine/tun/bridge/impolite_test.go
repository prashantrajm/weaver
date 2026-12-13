package bridge

// The impolite-client suite (plan §8, L12): clients that pipeline, stall,
// reset and fragment the way real devices do, not the way test clients do.

import (
	"bufio"
	"bytes"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"net/http"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/http2"
)

func TestPipelinedRequestsAreAnsweredInOrder(t *testing.T) {
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path == "/slow" {
			time.Sleep(50 * time.Millisecond)
		}
		io.WriteString(w, r.URL.Path)
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	// Both requests leave before any response is read.
	fmt.Fprint(conn, "GET /slow HTTP/1.1\r\nHost: example.com\r\n\r\nGET /fast HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
	reader := bufio.NewReader(conn)
	for _, want := range []string{"/slow", "/fast"} {
		resp, err := http.ReadResponse(reader, nil)
		if err != nil {
			t.Fatal(err)
		}
		if body, _ := io.ReadAll(resp.Body); string(body) != want {
			t.Fatalf("got %q want %q", body, want)
		}
	}
	h.wait()
	if heads := h.rec.heads(); len(heads) != 4 {
		t.Fatalf("heads %d", len(heads))
	}
}

func TestHalfCloseStillDeliversTheResponse(t *testing.T) {
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "after half-close") })
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	fmt.Fprint(conn, "GET / HTTP/1.1\r\nHost: example.com\r\n\r\n")
	// net.Pipe has no buffer; a kernel socket would hold the close_notify.
	closed := make(chan error, 1)
	go func() { closed <- conn.CloseWrite() }()
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatal(err)
	}
	if body, _ := io.ReadAll(resp.Body); string(body) != "after half-close" {
		t.Fatalf("body %q", body)
	}
	if err := <-closed; err != nil {
		t.Fatal(err)
	}
	h.wait()
}

func TestEarlyCloseMidBodyReleasesBothSides(t *testing.T) {
	released := make(chan struct{})
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		io.ReadAll(r.Body)
		close(released)
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	fmt.Fprint(conn, "POST / HTTP/1.1\r\nHost: example.com\r\nContent-Length: 1000\r\n\r\nonly ten b")
	conn.Close()
	h.wait()
	select {
	case <-released:
	case <-time.After(5 * time.Second):
		t.Fatal("upstream was left waiting for the rest of the body")
	}
	captured, _, ended := h.rec.body(h.rec.heads()[0].exchange, false)
	if string(captured) != "only ten b" || !ended {
		t.Fatalf("captured %q ended %v", captured, ended)
	}
}

func TestResetMidHandshakeIsAProtocolErrorNotPinning(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	h := newHarness(t, upstream, true)
	go func() {
		h.app.Write(captureHello(t, &tls.Config{ServerName: "example.com", NextProtos: []string{"http/1.1"}}))
		// Read the start of the server flight, then vanish.
		buf := make([]byte, 64)
		h.app.Read(buf)
		h.app.Close()
	}()
	if handled, failed := h.wait(); !handled || !failed {
		t.Fatalf("handled=%v failed=%v", handled, failed)
	}
	if got := h.rec.label(); got != LabelDecrypted && got != LabelProtocolError {
		t.Fatalf("first label %d", got)
	}
	for _, e := range h.rec.snapshot() {
		if e.label == LabelCARejected || e.label == LabelSuspectedPinning {
			t.Fatalf("reset was labelled %d", e.label)
		}
	}
}

func TestSlowReaderGetsEveryByte(t *testing.T) {
	payload := bytes.Repeat([]byte("0123456789abcdef"), 256*1024) // 4 MiB
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) { w.Write(payload) })
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	fmt.Fprint(conn, "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatal(err)
	}
	var got bytes.Buffer
	buf := make([]byte, 3000)
	for i := 0; ; i++ {
		n, err := resp.Body.Read(buf)
		got.Write(buf[:n])
		if err != nil {
			break
		}
		if i%64 == 0 {
			time.Sleep(time.Millisecond)
		}
	}
	if !bytes.Equal(got.Bytes(), payload) {
		t.Fatalf("got %d bytes", got.Len())
	}
	h.wait()
}

// zeroReads returns (0, nil) before every real read.
type zeroReads struct {
	net.Conn
	flip atomic.Bool
}

func (z *zeroReads) Read(p []byte) (int, error) {
	if !z.flip.Swap(!z.flip.Load()) {
		return 0, nil
	}
	return z.Conn.Read(p)
}

func TestZeroByteReadsAreHarmless(t *testing.T) {
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) { io.WriteString(w, "ok") })
	h := newHarness(t, upstream, true, func(c net.Conn) net.Conn { return &zeroReads{Conn: c} })
	conn := h.tlsClient("http/1.1")
	fmt.Fprint(conn, "GET / HTTP/1.1\r\nHost: example.com\r\nConnection: close\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatal(err)
	}
	if body, _ := io.ReadAll(resp.Body); string(body) != "ok" {
		t.Fatalf("body %q", body)
	}
	h.wait()
}

func TestHTTP2StreamsAreMultiplexedIndependently(t *testing.T) {
	upstream := tlsServer(t, true, func(w http.ResponseWriter, r *http.Request) {
		// Later streams answer first.
		var n int
		fmt.Sscanf(strings.TrimPrefix(r.URL.Path, "/"), "%d", &n)
		time.Sleep(time.Duration(20-n) * 5 * time.Millisecond)
		io.WriteString(w, r.URL.Path)
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("h2")
	cc, err := (&http2.Transport{}).NewClientConn(conn)
	if err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	for i := range 20 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			req, _ := http.NewRequest("GET", fmt.Sprintf("https://example.com/%d", i), nil)
			resp, err := cc.RoundTrip(req)
			if err != nil {
				t.Error(err)
				return
			}
			defer resp.Body.Close()
			if body, _ := io.ReadAll(resp.Body); string(body) != fmt.Sprintf("/%d", i) {
				t.Errorf("stream %d got %q", i, body)
			}
		}()
	}
	wg.Wait()
	cc.Close()
	conn.Close()
	h.wait()
	if heads := h.rec.heads(); len(heads) != 40 {
		t.Fatalf("heads %d", len(heads))
	}
}

func TestClientHelloSplitAtEveryByteBoundary(t *testing.T) {
	hello := captureHello(t, &tls.Config{ServerName: "split.example", NextProtos: []string{"h2"}})
	for cut := 1; cut < len(hello); cut++ {
		client, server := net.Pipe()
		go func() {
			client.Write(hello[:cut])
			time.Sleep(time.Millisecond)
			client.Write(hello[cut:])
		}()
		got, conn, err := classify(server, time.Second)
		if err != nil || got.kind != kindTLS || got.hello.sni != "split.example" {
			t.Fatalf("cut %d: %+v %v", cut, got, err)
		}
		if replay := readAll(t, conn, len(hello)); !bytes.Equal(replay, hello) {
			t.Fatalf("cut %d: replay changed", cut)
		}
		client.Close()
		server.Close()
	}
}

func TestLargeMultiRecordClientHello(t *testing.T) {
	// Post-quantum key shares and padding push hellos past one record.
	name := "large.example"
	sni := append([]byte{0, byte(len(name) + 3), 0, 0, byte(len(name))}, name...)
	padding := make([]byte, 20000)
	var ext []byte
	ext = append(ext, 0, 0, byte(len(sni)>>8), byte(len(sni)))
	ext = append(ext, sni...)
	ext = append(ext, 0, 21, byte(len(padding)>>8), byte(len(padding)))
	ext = append(ext, padding...)
	body := append(make([]byte, 34), 0, 0, 2, 0x13, 0x01, 1, 0, byte(len(ext)>>8), byte(len(ext)))
	body = append(body, ext...)
	handshake := append([]byte{1, 0, byte(len(body) >> 8), byte(len(body))}, body...)
	record := append([]byte{0x16, 3, 1, byte(len(handshake) >> 8), byte(len(handshake))}, handshake...)
	wire := splitRecords(record, 16384)
	got, conn, err := classify(feed(t, wire, 1500, false), firstBytesWait)
	if err != nil || got.kind != kindTLS || got.hello.sni != name {
		t.Fatalf("%+v %v", got, err)
	}
	if replay := readAll(t, conn, len(wire)); !bytes.Equal(replay, wire) {
		t.Fatal("replay changed")
	}
}

func TestHTTP1ChunkedBodiesKeepTheirTrailers(t *testing.T) {
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		w.Header().Set("Trailer", "X-Checksum")
		w.Write(body)
		w.(http.Flusher).Flush()
		w.Write([]byte("|" + r.Trailer.Get("X-Sent")))
		w.Header().Set("X-Checksum", "abc")
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	fmt.Fprint(conn, "POST / HTTP/1.1\r\nHost: example.com\r\nTransfer-Encoding: chunked\r\nTrailer: X-Sent\r\nConnection: close\r\n\r\n"+
		"5\r\nhello\r\n6\r\n world\r\n0\r\nX-Sent: yes\r\n\r\n")
	resp, err := http.ReadResponse(bufio.NewReader(conn), nil)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(resp.Body)
	if string(body) != "hello world|yes" || resp.Trailer.Get("X-Checksum") != "abc" {
		t.Fatalf("body %q trailer %v", body, resp.Trailer)
	}
	h.wait()
	captured, total, _ := h.rec.body(h.rec.heads()[0].exchange, false)
	if string(captured) != "hello world" || total != 11 {
		t.Fatalf("captured %q total %d", captured, total)
	}
}

func TestStoppingReleasesRequestsWaitingOnTheServer(t *testing.T) {
	release := make(chan struct{})
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) { <-release })
	t.Cleanup(func() { close(release) }) // runs before the server's Close
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	fmt.Fprint(conn, "GET /long-poll HTTP/1.1\r\nHost: example.com\r\n\r\n")
	for len(h.rec.heads()) == 0 {
		time.Sleep(5 * time.Millisecond)
	}
	h.cancel()
	h.wait()
}
