package bridge

import (
	"crypto/x509"
	"encoding/pem"
	"net/http"
	"strings"
	"testing"
	"time"
)

func serverRootsPEM(t *testing.T, upstreamDER []byte) []byte {
	t.Helper()
	return pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: upstreamDER})
}

func TestSelfTestReturnsTheChainWeaverPresents(t *testing.T) {
	var path string
	upstream := tlsServer(t, false, func(w http.ResponseWriter, r *http.Request) {
		path = r.URL.Path
		w.WriteHeader(http.StatusNoContent)
	})
	ca := newSoftwareCA(t, time.Now().Add(-time.Hour), time.Now().Add(24*time.Hour))
	chain, err := SelfTest(ca.der, ca, serverRootsPEM(t, upstream.Certificate().Raw), upstream.Listener.Addr().String(), "example.com")
	if err != nil {
		t.Fatal(err)
	}
	var certs []*x509.Certificate
	for rest := chain; ; {
		var block *pem.Block
		block, rest = pem.Decode(rest)
		if block == nil {
			break
		}
		cert, err := x509.ParseCertificate(block.Bytes)
		if err != nil {
			t.Fatal(err)
		}
		certs = append(certs, cert)
	}
	if len(certs) != 2 || path != "/generate_204" {
		t.Fatalf("chain %d path %q", len(certs), path)
	}
	if _, err := certs[0].Verify(x509.VerifyOptions{DNSName: "example.com", Roots: ca.pool()}); err != nil {
		t.Fatal("leaf does not chain to the CA:", err)
	}
}

func TestSelfTestFailsWhenTheServerCannotBeValidated(t *testing.T) {
	upstream := tlsServer(t, false, func(http.ResponseWriter, *http.Request) {})
	ca := newSoftwareCA(t, time.Now().Add(-time.Hour), time.Now().Add(24*time.Hour))
	// The server certificate does not cover this name.
	_, err := SelfTest(ca.der, ca, serverRootsPEM(t, upstream.Certificate().Raw), upstream.Listener.Addr().String(), "wrong.test")
	if err == nil || !strings.Contains(err.Error(), "upstream TLS failed") {
		t.Fatalf("err = %v", err)
	}
	if _, err := SelfTest(ca.der, ca, []byte("none"), upstream.Listener.Addr().String(), "example.com"); err == nil {
		t.Fatal("accepted missing roots")
	}
	if _, err := SelfTest(ca.der, ca, serverRootsPEM(t, upstream.Certificate().Raw), "127.0.0.1:1", "example.com"); err == nil {
		t.Fatal("accepted an unreachable server")
	}
}
