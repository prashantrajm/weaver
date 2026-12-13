package bridge

import (
	"bufio"
	"bytes"
	"crypto/tls"
	"crypto/x509"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"time"
)

// quietListener ignores events. The self-test reports through its result.
type quietListener struct{ label int }

func (*quietListener) Protect(int) bool                                    { return true }
func (*quietListener) Ready()                                              {}
func (*quietListener) Opened(int64, int, string, int, string, int, string) {}
func (*quietListener) Progress(int64, int64, int64, bool, bool)            {}
func (*quietListener) Decide(int64, string) bool                           { return true }
func (l *quietListener) Classified(_ int64, _, _ string, label int)        { l.label = label }
func (*quietListener) Head(int64, int64, bool, int64, string, string, string, string) {
}
func (*quietListener) Body(int64, int64, bool, []byte, int64, bool)   {}
func (*quietListener) Message(int64, int64, bool, int, []byte, int64) {}

const selfTestTimeout = 20 * time.Second

// SelfTest sends one request through the decryption pipeline outside the VPN.
// address is the server's IP and port, already resolved by Android, and host
// is its name. It returns the PEM chain Weaver presented, for Android to
// check with its own trust store. Errors mean the pipeline itself failed.
func SelfTest(caDER []byte, signer CASigner, rootsPEM []byte, address, host string) ([]byte, error) {
	caDER, rootsPEM = bytes.Clone(caDER), bytes.Clone(rootsPEM)
	roots := x509.NewCertPool()
	if !roots.AppendCertsFromPEM(rootsPEM) {
		return nil, errors.New("no server roots")
	}
	mint, err := newMinter(caDER, signer, time.Now)
	if err != nil {
		return nil, err
	}
	listener := &quietListener{}
	e := NewEngine(listener)
	defer e.Stop()
	e.connect = func(network, addr string) (net.Conn, error) {
		return (&net.Dialer{Timeout: 10 * time.Second}).DialContext(e.ctx, network, addr)
	}
	app, local := net.Pipe()
	defer app.Close()
	done := make(chan error, 1)
	go func() {
		defer local.Close()
		s := &session{e: e, ctx: e.ctx, id: 1, host: host}
		handled, err := s.interceptTLS(&interceptor{mint: mint, roots: roots}, local, address,
			clientHello{sni: host, alpn: []string{"http/1.1"}})
		if !handled && err == nil {
			err = fmt.Errorf("upstream TLS failed (label %d)", listener.label)
			app.Close()
		}
		done <- err
	}()
	app.SetDeadline(time.Now().Add(selfTestTimeout))
	// The chain is captured here and judged by Android, not by Go.
	client := tls.Client(app, &tls.Config{ServerName: host, InsecureSkipVerify: true, NextProtos: []string{"http/1.1"}})
	if err := client.Handshake(); err != nil {
		select {
		case upstream := <-done:
			if upstream != nil {
				return nil, upstream
			}
		default:
		}
		return nil, err
	}
	fmt.Fprintf(client, "GET /generate_204 HTTP/1.1\r\nHost: %s\r\nUser-Agent: Weaver self-test\r\nConnection: close\r\n\r\n", host)
	resp, err := http.ReadResponse(bufio.NewReader(client), nil)
	if err != nil {
		return nil, fmt.Errorf("no response through the pipeline: %w", err)
	}
	io.Copy(io.Discard, resp.Body)
	resp.Body.Close()
	var out []byte
	for _, cert := range client.ConnectionState().PeerCertificates {
		out = append(out, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: cert.Raw})...)
	}
	return out, nil
}
