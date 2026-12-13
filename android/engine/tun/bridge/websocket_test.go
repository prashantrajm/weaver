package bridge

import (
	"bufio"
	"bytes"
	"fmt"
	"io"
	"net/http"
	"testing"
)

type wsMessage struct {
	opcode int
	data   string
	size   int64
}

// frame builds one RFC 6455 frame, masked when a key is given.
func frame(fin bool, opcode int, payload []byte, mask []byte) []byte {
	b0 := byte(opcode)
	if fin {
		b0 |= 0x80
	}
	out := []byte{b0}
	m := byte(0)
	if mask != nil {
		m = 0x80
	}
	switch n := len(payload); {
	case n < 126:
		out = append(out, m|byte(n))
	case n < 1<<16:
		out = append(out, m|126, byte(n>>8), byte(n))
	default:
		out = append(out, m|127, 0, 0, 0, 0, byte(n>>24), byte(n>>16), byte(n>>8), byte(n))
	}
	if mask == nil {
		return append(out, payload...)
	}
	out = append(out, mask...)
	for i, b := range payload {
		out = append(out, b^mask[i%4])
	}
	return out
}

func collect(t *testing.T, wire []byte, chunk int) []wsMessage {
	t.Helper()
	var got []wsMessage
	p := &wsParser{emit: func(op int, payload []byte, size int64) {
		got = append(got, wsMessage{op, string(payload), size})
	}}
	for len(wire) > 0 {
		n := min(chunk, len(wire))
		p.feed(wire[:n])
		wire = wire[n:]
	}
	return got
}

func TestParsesFragmentedMaskedAndLargeMessages(t *testing.T) {
	mask := []byte{1, 2, 3, 4}
	big := bytes.Repeat([]byte("b"), 70000)
	medium := bytes.Repeat([]byte("m"), 300)
	var wire []byte
	wire = append(wire, frame(false, 1, []byte("hel"), mask)...)
	wire = append(wire, frame(true, 9, []byte("ping"), mask)...) // control frames may interleave
	wire = append(wire, frame(true, 0, []byte("lo"), mask)...)
	wire = append(wire, frame(true, 2, medium, nil)...)
	wire = append(wire, frame(true, 2, big, nil)...)
	wire = append(wire, frame(true, 1, nil, mask)...)
	wire = append(wire, frame(true, 8, []byte{3, 232}, mask)...)
	for _, chunk := range []int{1, 7, len(wire)} {
		got := collect(t, wire, chunk)
		want := []wsMessage{
			{1, "hello", 5}, {2, string(medium), 300}, {2, string(big[:wsMessageLimit]), 70000},
			{1, "", 0}, {8, "\x03\xe8", 2},
		}
		if len(got) != len(want) {
			t.Fatalf("chunk %d: %d messages", chunk, len(got))
		}
		for i := range want {
			if got[i] != want[i] {
				t.Fatalf("chunk %d message %d: %v", chunk, i, got[i].opcode)
			}
		}
	}
}

func TestBrokenFramingStopsParsingWithoutPanicking(t *testing.T) {
	if got := collect(t, append(frame(true, 5, []byte("x"), nil), frame(true, 1, []byte("after"), nil)...), 3); len(got) != 0 {
		t.Fatalf("parsed after a reserved opcode: %v", got)
	}
	huge := []byte{0x82, 127, 0x80, 0, 0, 0, 0, 0, 0, 0}
	collect(t, huge, 1)
	for i := range 64 {
		collect(t, bytes.Repeat([]byte{byte(i * 37)}, 200), 5)
	}
}

func TestInterceptedWebSocketRecordsMessagesWithoutCompression(t *testing.T) {
	var extensions []string
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		extensions = r.Header.Values("Sec-WebSocket-Extensions")
		conn, buf, _ := w.(http.Hijacker).Hijack()
		defer conn.Close()
		fmt.Fprint(buf, "HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: x\r\n\r\n")
		buf.Flush()
		// Echo one masked client message back unmasked.
		header := make([]byte, 6)
		io.ReadFull(buf, header)
		payload := make([]byte, header[1]&0x7f)
		io.ReadFull(buf, payload)
		for i := range payload {
			payload[i] ^= header[2+i%4]
		}
		conn.Write(frame(true, 1, append([]byte("echo:"), payload...), nil))
	})
	h := newHarness(t, upstream, true)
	conn := h.tlsClient("http/1.1")
	reader := bufio.NewReader(conn)
	fmt.Fprint(conn, "GET /socket HTTP/1.1\r\nHost: example.com\r\nUpgrade: websocket\r\nConnection: Upgrade\r\n"+
		"Sec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n"+
		"Sec-WebSocket-Extensions: permessage-deflate; client_max_window_bits\r\n\r\n")
	if resp, err := http.ReadResponse(reader, nil); err != nil || resp.StatusCode != 101 {
		t.Fatalf("upgrade %v %v", resp, err)
	}
	conn.Write(frame(true, 1, []byte("hi"), []byte{9, 8, 7, 6}))
	reply := make([]byte, 9)
	if _, err := io.ReadFull(reader, reply); err != nil || string(reply[2:]) != "echo:hi" {
		t.Fatalf("reply %q %v", reply, err)
	}
	conn.Close()
	h.wait()
	if len(extensions) != 0 {
		t.Fatalf("compression was offered upstream: %v", extensions)
	}
	var messages []event
	for _, e := range h.rec.snapshot() {
		if e.kind == "message" {
			messages = append(messages, e)
		}
	}
	if len(messages) != 2 || string(messages[0].chunk) != "hi" || messages[0].response ||
		string(messages[1].chunk) != "echo:hi" || !messages[1].response || messages[1].status != 1 {
		t.Fatalf("messages %+v", messages)
	}
}
