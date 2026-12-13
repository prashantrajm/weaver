package bridge

import (
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/x509"
	"crypto/x509/pkix"
	"math/big"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// softwareCA mirrors the Android CA: P-256, CA:true, path length 0.
type softwareCA struct {
	key   *ecdsa.PrivateKey
	der   []byte
	cert  *x509.Certificate
	signs atomic.Int64
	fail  atomic.Bool
}

func newSoftwareCA(t testing.TB, notBefore, notAfter time.Time) *softwareCA {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{
		SerialNumber:          big.NewInt(7),
		Subject:               pkix.Name{CommonName: "Weaver CA — test"},
		NotBefore:             notBefore,
		NotAfter:              notAfter,
		IsCA:                  true,
		BasicConstraintsValid: true,
		MaxPathLen:            0,
		MaxPathLenZero:        true,
		KeyUsage:              x509.KeyUsageCertSign | x509.KeyUsageCRLSign,
	}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	cert, _ := x509.ParseCertificate(der)
	return &softwareCA{key: key, der: der, cert: cert}
}

func (c *softwareCA) Sign(msg []byte) []byte {
	if c.fail.Load() {
		return nil
	}
	c.signs.Add(1)
	digest := sha256.Sum256(msg)
	signature, err := ecdsa.SignASN1(rand.Reader, c.key, digest[:])
	if err != nil {
		return nil
	}
	return signature
}

func (c *softwareCA) pool() *x509.CertPool {
	pool := x509.NewCertPool()
	pool.AddCert(c.cert)
	return pool
}

var testNow = time.Date(2026, 12, 13, 12, 0, 0, 0, time.UTC)

func newTestMinter(t testing.TB) (*minter, *softwareCA) {
	ca := newSoftwareCA(t, testNow.Add(-time.Hour), testNow.Add(3650*24*time.Hour))
	m, err := newMinter(ca.der, ca, func() time.Time { return testNow })
	if err != nil {
		t.Fatal(err)
	}
	return m, ca
}

func TestLeafChainsToTheCAForHostsAndAddresses(t *testing.T) {
	m, ca := newTestMinter(t)
	for _, tc := range []struct{ name, verify string }{
		{"Example.COM.", "example.com"},
		{"203.0.113.9", "203.0.113.9"},
		{"2001:db8::1", "2001:db8::1"},
	} {
		cert, err := m.certificate(tc.name)
		if err != nil {
			t.Fatal(tc.name, err)
		}
		leaf := cert.Leaf
		_, err = leaf.Verify(x509.VerifyOptions{
			DNSName: tc.verify, Roots: ca.pool(), CurrentTime: testNow,
			KeyUsages: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		})
		if err != nil {
			t.Fatalf("%s: %v", tc.name, err)
		}
		if leaf.IsCA || leaf.NotAfter.Sub(testNow) != 397*24*time.Hour || testNow.Sub(leaf.NotBefore) != 24*time.Hour {
			t.Fatalf("%s: unexpected leaf constraints", tc.name)
		}
		if ip := net.ParseIP(tc.verify); ip != nil && (len(leaf.IPAddresses) != 1 || len(leaf.DNSNames) != 0) {
			t.Fatalf("%s: expected an IP SAN", tc.name)
		}
		if len(cert.Certificate) != 2 || string(cert.Certificate[1]) != string(ca.der) {
			t.Fatal("chain should carry the CA")
		}
	}
}

func TestLeavesAreCachedAndShareOneKeyPerRun(t *testing.T) {
	m, ca := newTestMinter(t)
	first, _ := m.certificate("api.example.com")
	before := ca.signs.Load()
	again, _ := m.certificate("API.example.com.")
	other, _ := m.certificate("cdn.example.com")
	if first != again || ca.signs.Load() != before+1 {
		t.Fatal("expected one Keystore signature per host")
	}
	if first.PrivateKey != other.PrivateKey {
		t.Fatal("leaves should share the run key")
	}
}

func TestConcurrentRequestsShareOneSignature(t *testing.T) {
	m, ca := newTestMinter(t)
	before := ca.signs.Load()
	var wg sync.WaitGroup
	results := make([]any, 32)
	for i := range results {
		wg.Add(1)
		go func() {
			defer wg.Done()
			cert, err := m.certificate("busy.example")
			if err != nil {
				t.Error(err)
			}
			results[i] = cert
		}()
	}
	wg.Wait()
	for _, r := range results {
		if r != results[0] {
			t.Fatal("callers received different leaves")
		}
	}
	if got := ca.signs.Load() - before; got != 1 {
		t.Fatalf("signatures = %d", got)
	}
}

func TestCacheEvictsLeastRecentlyUsed(t *testing.T) {
	m, ca := newTestMinter(t)
	m.capacity = 2
	a, _ := m.certificate("a.example")
	m.certificate("b.example")
	m.certificate("a.example")
	m.certificate("c.example")
	before := ca.signs.Load()
	if again, _ := m.certificate("a.example"); again != a {
		t.Fatal("recently used leaf was evicted")
	}
	m.certificate("b.example")
	if ca.signs.Load() != before+1 {
		t.Fatal("least recently used leaf should have been re-signed")
	}
}

func TestLeafNeverOutlivesTheCA(t *testing.T) {
	ca := newSoftwareCA(t, testNow.Add(-time.Hour), testNow.Add(10*24*time.Hour))
	m, err := newMinter(ca.der, ca, func() time.Time { return testNow })
	if err != nil {
		t.Fatal(err)
	}
	cert, _ := m.certificate("short.example")
	if !cert.Leaf.NotAfter.Equal(ca.cert.NotAfter) {
		t.Fatal("leaf extends beyond the CA")
	}
}

func TestSignerFailureIsReportedAndNotCached(t *testing.T) {
	m, ca := newTestMinter(t)
	ca.fail.Store(true)
	if _, err := m.certificate("down.example"); err == nil {
		t.Fatal("expected failure")
	}
	ca.fail.Store(false)
	if _, err := m.certificate("down.example"); err != nil {
		t.Fatal("failure should not be cached:", err)
	}
	if _, err := m.certificate(" . "); err == nil {
		t.Fatal("empty names need a fallback address")
	}
}

func TestRejectsUnusableAuthorities(t *testing.T) {
	ca := newSoftwareCA(t, testNow.Add(-time.Hour), testNow.Add(time.Hour))
	other := newSoftwareCA(t, testNow.Add(-time.Hour), testNow.Add(time.Hour))
	now := func() time.Time { return testNow }
	if _, err := newMinter(ca.der, other, now); err == nil {
		t.Fatal("accepted a signer for another key")
	}
	if _, err := newMinter(ca.der, ca, func() time.Time { return testNow.Add(2 * time.Hour) }); err == nil {
		t.Fatal("accepted an expired CA")
	}
	if _, err := newMinter([]byte("junk"), ca, now); err == nil {
		t.Fatal("accepted malformed DER")
	}
	leafCA, _ := newTestMinter(t)
	leaf, _ := leafCA.certificate("not-a-ca.example")
	if _, err := newMinter(leaf.Certificate[0], ca, now); err == nil {
		t.Fatal("accepted a leaf as CA")
	}
	ca.fail.Store(true)
	if _, err := newMinter(ca.der, ca, now); err == nil {
		t.Fatal("accepted a failing signer")
	}
}
