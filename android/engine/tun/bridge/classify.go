package bridge

import (
	"bytes"
	"errors"
	"io"
	"net"
	"os"
	"time"
)

type streamKind int

const (
	kindRaw streamKind = iota
	kindTLS
	kindHTTP
)

// clientHello holds what the first TLS flight reveals before any decryption.
type clientHello struct {
	sni  string
	alpn []string
	ech  bool
}

type classified struct {
	kind  streamKind
	hello clientHello
}

const (
	maxHelloBytes  = 64 * 1024
	firstBytesWait = 300 * time.Millisecond
)

var httpMethods = [][]byte{
	[]byte("GET "), []byte("POST "), []byte("PUT "), []byte("HEAD "), []byte("DELETE "),
	[]byte("OPTIONS "), []byte("PATCH "), []byte("TRACE "), []byte("CONNECT "),
}

// replayConn returns the peeked bytes before reading from the connection.
type replayConn struct {
	net.Conn
	pending []byte
}

func (c *replayConn) Read(p []byte) (int, error) {
	if len(c.pending) > 0 {
		n := copy(p, c.pending)
		c.pending = c.pending[n:]
		return n, nil
	}
	return c.Conn.Read(p)
}

func (c *replayConn) CloseWrite() error {
	if half, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return errors.New("half-close unsupported")
}

// classify peeks at the client's first bytes. The returned connection replays
// them intact. A client that stays silent is raw: server-speaks-first
// protocols must not be held up for long.
func classify(conn net.Conn, wait time.Duration) (classified, net.Conn, error) {
	var buf []byte
	read := func(min int, deadline time.Time) error {
		conn.SetReadDeadline(deadline)
		chunk := make([]byte, 16*1024)
		for len(buf) < min {
			n, err := conn.Read(chunk)
			buf = append(buf, chunk[:n]...)
			if err != nil {
				return err
			}
		}
		return nil
	}
	deadline := time.Now().Add(wait)
	err := read(1, deadline)
	result := classified{kind: kindRaw}
	if err == nil {
		switch {
		case buf[0] == 0x16:
			// The ClientHello may span several records. Allow a little longer.
			result, err = readHello(&buf, read, time.Now().Add(4*wait))
		default:
			err = read(8, deadline)
			for _, method := range httpMethods {
				if bytes.HasPrefix(buf, method) {
					result.kind = kindHTTP
				}
			}
		}
	}
	conn.SetReadDeadline(time.Time{})
	if errors.Is(err, os.ErrDeadlineExceeded) {
		err = nil
	}
	if errors.Is(err, io.EOF) && len(buf) > 0 {
		err = nil
	}
	return result, &replayConn{Conn: conn, pending: buf}, err
}

func readHello(buf *[]byte, read func(int, time.Time) error, deadline time.Time) (classified, error) {
	var handshake []byte
	offset := 0
	for {
		if err := read(offset+5, deadline); err != nil {
			return classified{kind: kindRaw}, err
		}
		header := (*buf)[offset : offset+5]
		if header[0] != 0x16 || header[1] != 0x03 {
			return classified{kind: kindRaw}, nil
		}
		length := int(header[3])<<8 | int(header[4])
		if length == 0 || offset+5+length > maxHelloBytes {
			return classified{kind: kindRaw}, nil
		}
		if err := read(offset+5+length, deadline); err != nil {
			return classified{kind: kindRaw}, err
		}
		handshake = append(handshake, (*buf)[offset+5:offset+5+length]...)
		offset += 5 + length
		if len(handshake) >= 4 {
			if handshake[0] != 1 {
				return classified{kind: kindRaw}, nil
			}
			size := int(handshake[1])<<16 | int(handshake[2])<<8 | int(handshake[3])
			if len(handshake) >= 4+size {
				hello, ok := parseClientHello(handshake[4 : 4+size])
				if !ok {
					return classified{kind: kindRaw}, nil
				}
				return classified{kind: kindTLS, hello: hello}, nil
			}
		}
	}
}

// reader is a bounds-checked cursor. Any overrun marks it failed.
type reader struct {
	data []byte
	ok   bool
}

func (r *reader) take(n int) []byte {
	if !r.ok || n < 0 || n > len(r.data) {
		r.ok = false
		return nil
	}
	out := r.data[:n]
	r.data = r.data[n:]
	return out
}

func (r *reader) number(width int) int {
	value := 0
	for _, b := range r.take(width) {
		value = value<<8 | int(b)
	}
	return value
}

func (r *reader) vector(width int) *reader {
	n := r.number(width)
	return &reader{data: r.take(n), ok: r.ok}
}

func parseClientHello(body []byte) (clientHello, bool) {
	var hello clientHello
	r := &reader{data: body, ok: true}
	r.take(2 + 32) // legacy_version, random
	r.vector(1)    // legacy_session_id
	r.vector(2)    // cipher_suites
	r.vector(1)    // legacy_compression_methods
	if !r.ok {
		return hello, false
	}
	if len(r.data) == 0 {
		return hello, true
	}
	extensions := r.vector(2)
	for extensions.ok && len(extensions.data) > 0 {
		kind := extensions.number(2)
		data := extensions.vector(2)
		if !extensions.ok || !data.ok {
			return hello, false
		}
		switch kind {
		case 0x0000: // server_name
			names := data.vector(2)
			for names.ok && len(names.data) > 0 {
				nameType := names.number(1)
				name := names.vector(2)
				if nameType == 0 && name.ok {
					hello.sni = string(name.data)
				}
			}
		case 0x0010: // application_layer_protocol_negotiation
			protocols := data.vector(2)
			for protocols.ok && len(protocols.data) > 0 {
				if p := protocols.vector(1); p.ok && len(p.data) > 0 {
					hello.alpn = append(hello.alpn, string(p.data))
				}
			}
		case 0xfe0d: // encrypted_client_hello
			hello.ech = true
		}
	}
	return hello, extensions.ok && r.ok
}
