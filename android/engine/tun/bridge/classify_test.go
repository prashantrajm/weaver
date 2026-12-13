package bridge

import (
	"bytes"
	"crypto/tls"
	"io"
	"net"
	"testing"
	"time"
)

// captureHello records the exact bytes a Go TLS client sends first.
func captureHello(t testing.TB, config *tls.Config) []byte {
	t.Helper()
	client, server := net.Pipe()
	go tls.Client(client, config).Handshake()
	defer client.Close()
	defer server.Close()
	header := make([]byte, 5)
	if _, err := io.ReadFull(server, header); err != nil {
		t.Fatal(err)
	}
	body := make([]byte, int(header[3])<<8|int(header[4]))
	if _, err := io.ReadFull(server, body); err != nil {
		t.Fatal(err)
	}
	return append(header, body...)
}

// splitRecords re-frames one handshake record as several smaller records.
func splitRecords(record []byte, size int) []byte {
	payload := record[5:]
	var out []byte
	for len(payload) > 0 {
		n := min(size, len(payload))
		out = append(out, 0x16, record[1], record[2], byte(n>>8), byte(n))
		out = append(out, payload[:n]...)
		payload = payload[n:]
	}
	return out
}

// feed serves data from a pipe, optionally in small writes, then waits.
func feed(t testing.TB, data []byte, chunk int, close bool) net.Conn {
	client, server := net.Pipe()
	go func() {
		for len(data) > 0 {
			n := min(chunk, len(data))
			if _, err := client.Write(data[:n]); err != nil {
				return
			}
			data = data[n:]
		}
		if close {
			client.Close()
		}
	}()
	t.Cleanup(func() { client.Close(); server.Close() })
	return server
}

func readAll(t testing.TB, conn net.Conn, n int) []byte {
	t.Helper()
	out := make([]byte, n)
	if _, err := io.ReadFull(conn, out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestClassifiesClientHelloAcrossRecordsAndReplaysIt(t *testing.T) {
	hello := captureHello(t, &tls.Config{ServerName: "api.example.com", NextProtos: []string{"h2", "http/1.1"}})
	for _, wire := range [][]byte{hello, splitRecords(hello, 37)} {
		got, conn, err := classify(feed(t, wire, 11, false), firstBytesWait)
		if err != nil {
			t.Fatal(err)
		}
		if got.kind != kindTLS || got.hello.sni != "api.example.com" || len(got.hello.alpn) != 2 ||
			got.hello.alpn[0] != "h2" || got.hello.alpn[1] != "http/1.1" || got.hello.ech {
			t.Fatalf("unexpected %+v", got)
		}
		if replay := readAll(t, conn, len(wire)); !bytes.Equal(replay, wire) {
			t.Fatal("replay changed the bytes")
		}
	}
}

func TestHelloWithoutSNIStillClassifiesAsTLS(t *testing.T) {
	hello := captureHello(t, &tls.Config{InsecureSkipVerify: true})
	got, _, err := classify(feed(t, hello, len(hello), false), firstBytesWait)
	if err != nil || got.kind != kindTLS || got.hello.sni != "" {
		t.Fatalf("%+v %v", got, err)
	}
}

func TestDetectsECHExtension(t *testing.T) {
	// Minimal ClientHello body with only an ECH extension.
	body := append(make([]byte, 34), 0, 0, 2, 0x13, 0x01, 1, 0)
	body = append(body, 0, 4, 0xfe, 0x0d, 0, 0)
	handshake := append([]byte{1, 0, 0, byte(len(body))}, body...)
	record := append([]byte{0x16, 3, 1, 0, byte(len(handshake))}, handshake...)
	got, _, err := classify(feed(t, record, len(record), false), firstBytesWait)
	if err != nil || got.kind != kindTLS || !got.hello.ech {
		t.Fatalf("%+v %v", got, err)
	}
}

func TestDetectsPlainHTTP(t *testing.T) {
	request := []byte("GET /status HTTP/1.1\r\nHost: example.com\r\n\r\n")
	got, conn, err := classify(feed(t, request, 3, false), firstBytesWait)
	if err != nil || got.kind != kindHTTP {
		t.Fatalf("%+v %v", got, err)
	}
	if !bytes.Equal(readAll(t, conn, 8), request[:8]) {
		t.Fatal("replay changed the bytes")
	}
}

func TestSilentAndUnknownClientsAreRawWithoutLosingBytes(t *testing.T) {
	start := time.Now()
	got, _, err := classify(feed(t, nil, 1, false), 50*time.Millisecond)
	if err != nil || got.kind != kindRaw || time.Since(start) > time.Second {
		t.Fatalf("silent client: %+v %v", got, err)
	}
	ssh := []byte("SSH-2.0-OpenSSH_9.9\r\n")
	got, conn, err := classify(feed(t, ssh, len(ssh), false), 50*time.Millisecond)
	if err != nil || got.kind != kindRaw || !bytes.Equal(readAll(t, conn, len(ssh)), ssh) {
		t.Fatalf("ssh: %+v %v", got, err)
	}
	short := []byte{0x16, 3, 1}
	got, conn, err = classify(feed(t, short, 3, true), 50*time.Millisecond)
	if err != nil || got.kind != kindRaw || !bytes.Equal(readAll(t, conn, 3), short) {
		t.Fatalf("truncated: %+v %v", got, err)
	}
}

func TestEveryTruncatedHelloIsHandledSafely(t *testing.T) {
	hello := captureHello(t, &tls.Config{ServerName: "a.example", NextProtos: []string{"h2"}})
	body := hello[9:]
	for i := range body {
		parseClientHello(body[:i])
	}
	for i := range len(hello) {
		corrupt := bytes.Clone(hello)
		corrupt[i] ^= 0xff
		classify(feed(t, corrupt, len(corrupt), true), 20*time.Millisecond)
	}
}
