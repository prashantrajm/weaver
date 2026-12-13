package bridge

import (
	"net"
	"strings"
)

const wsMessageLimit = 64 * 1024

// wsParser follows RFC 6455 framing on one direction of an upgraded stream.
// It only observes bytes; relaying never waits for it.
type wsParser struct {
	emit    func(opcode int, payload []byte, size int64)
	header  []byte
	need    int64
	inFrame bool
	opcode  int
	fin     bool
	masked  bool
	mask    [4]byte
	offset  int64
	frame   []byte
	frameN  int64
	message []byte
	msgOp   int
	msgSize int64
	broken  bool
}

func (w *wsParser) feed(p []byte) {
	for len(p) > 0 && !w.broken {
		if !w.inFrame {
			w.header = append(w.header, p[0])
			p = p[1:]
			if !w.parseHeader() {
				continue
			}
			if w.need == 0 {
				w.endFrame()
			}
			continue
		}
		n := min(int64(len(p)), w.need)
		chunk := p[:n]
		p = p[n:]
		if keep := min(int64(len(chunk)), wsMessageLimit-int64(len(w.frame))); keep > 0 {
			for i := int64(0); i < keep; i++ {
				b := chunk[i]
				if w.masked {
					b ^= w.mask[(w.offset+i)%4]
				}
				w.frame = append(w.frame, b)
			}
		}
		w.offset += n
		w.frameN += n
		w.need -= n
		if w.need == 0 {
			w.endFrame()
		}
	}
}

// parseHeader returns true once a full frame header has been read.
func (w *wsParser) parseHeader() bool {
	h := w.header
	if len(h) < 2 {
		return false
	}
	size := 2
	length := int64(h[1] & 0x7f)
	switch length {
	case 126:
		size += 2
	case 127:
		size += 8
	}
	masked := h[1]&0x80 != 0
	if masked {
		size += 4
	}
	if len(h) < size {
		return false
	}
	pos := 2
	switch length {
	case 126:
		length = int64(h[2])<<8 | int64(h[3])
		pos = 4
	case 127:
		length = 0
		for _, b := range h[2:10] {
			length = length<<8 | int64(b)
		}
		pos = 10
		if length < 0 {
			w.broken = true
			return false
		}
	}
	w.fin = h[0]&0x80 != 0
	w.opcode = int(h[0] & 0x0f)
	w.masked = masked
	if masked {
		copy(w.mask[:], h[pos:pos+4])
	}
	w.need, w.offset, w.frameN = length, 0, 0
	w.frame = w.frame[:0]
	w.inFrame = true
	w.header = w.header[:0]
	return true
}

func (w *wsParser) endFrame() {
	w.inFrame = false
	switch {
	case w.opcode >= 8:
		// Ping and pong are keep-alives. Close is worth showing.
		if w.opcode == 8 {
			w.emit(8, w.frame, w.frameN)
		}
	case w.opcode == 1 || w.opcode == 2:
		w.msgOp = w.opcode
		w.message = append(w.message[:0], w.frame...)
		w.msgSize = w.frameN
	case w.opcode == 0 && w.msgOp != 0:
		if keep := wsMessageLimit - len(w.message); keep > 0 {
			w.message = append(w.message, w.frame[:min(keep, len(w.frame))]...)
		}
		w.msgSize += w.frameN
	default:
		w.broken = true
		return
	}
	if w.opcode < 8 && w.fin {
		w.emit(w.msgOp, w.message, w.msgSize)
		w.msgOp = 0
		w.message = w.message[:0]
	}
}

// wsConn reports the WebSocket messages read through it.
type wsConn struct {
	net.Conn
	parser *wsParser
}

func (c *wsConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.parser.feed(p[:n])
	return n, err
}

func (c *wsConn) CloseWrite() error {
	if half, ok := c.Conn.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return nil
}

func isWebSocket(h interface{ Get(string) string }) bool {
	return strings.EqualFold(h.Get("Upgrade"), "websocket")
}
