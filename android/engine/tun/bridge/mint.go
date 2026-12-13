package bridge

import (
	"container/list"
	"crypto"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"errors"
	"io"
	"math/big"
	"net"
	"strings"
	"sync"
	"time"
)

// CASigner is implemented on the Android side. It signs msg with
// SHA256withECDSA using the CA key held in AndroidKeyStore and returns an
// ASN.1 signature, or nil on failure. The private key never crosses into Go.
type CASigner interface {
	Sign(msg []byte) []byte
}

const leafCacheSize = 512

var errSignerFailed = errors.New("CA signer failed")

// keystoreKey lets crypto/x509 sign through the Android callback. Go hands
// whole messages to a MessageSigner, so Keystore applies SHA-256 itself.
type keystoreKey struct {
	public *ecdsa.PublicKey
	signer CASigner
}

func (k keystoreKey) Public() crypto.PublicKey { return k.public }

func (k keystoreKey) Sign(io.Reader, []byte, crypto.SignerOpts) ([]byte, error) {
	return nil, errors.New("Keystore signs whole messages only")
}

func (k keystoreKey) SignMessage(_ io.Reader, msg []byte, opts crypto.SignerOpts) ([]byte, error) {
	if opts.HashFunc() != crypto.SHA256 {
		return nil, errors.New("Keystore CA key only allows SHA-256")
	}
	signature := k.signer.Sign(msg)
	if len(signature) == 0 {
		return nil, errSignerFailed
	}
	return signature, nil
}

type pending struct {
	done chan struct{}
	cert *tls.Certificate
	err  error
}

// minter issues per-host leaves for one run. The leaf key lives only in memory.
type minter struct {
	ca       *x509.Certificate
	key      keystoreKey
	leafKey  *ecdsa.PrivateKey
	now      func() time.Time
	capacity int

	mu       sync.Mutex
	order    *list.List
	cache    map[string]*list.Element
	inflight map[string]*pending
}

type cached struct {
	name string
	cert *tls.Certificate
}

func newMinter(caDER []byte, signer CASigner, now func() time.Time) (*minter, error) {
	ca, err := x509.ParseCertificate(caDER)
	if err != nil {
		return nil, err
	}
	public, ok := ca.PublicKey.(*ecdsa.PublicKey)
	if !ok || public.Curve != elliptic.P256() {
		return nil, errors.New("CA must use an EC P-256 key")
	}
	if !ca.IsCA || !ca.BasicConstraintsValid || ca.KeyUsage&x509.KeyUsageCertSign == 0 {
		return nil, errors.New("certificate is not a signing CA")
	}
	if t := now(); t.Before(ca.NotBefore) || t.After(ca.NotAfter) {
		return nil, errors.New("CA is outside its validity period")
	}
	// Catch a signer that belongs to another key before any client sees it.
	probe := []byte("weaver CA probe")
	signature := signer.Sign(probe)
	digest := sha256.Sum256(probe)
	if len(signature) == 0 || !ecdsa.VerifyASN1(public, digest[:], signature) {
		return nil, errors.New("signer does not match the CA certificate")
	}
	leafKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return nil, err
	}
	return &minter{
		ca: ca, key: keystoreKey{public, signer}, leafKey: leafKey, now: now,
		capacity: leafCacheSize, order: list.New(),
		cache: map[string]*list.Element{}, inflight: map[string]*pending{},
	}, nil
}

// normalizeName lowercases and drops a trailing dot. An empty result is invalid.
func normalizeName(name string) string {
	return strings.TrimSuffix(strings.ToLower(strings.TrimSpace(name)), ".")
}

// certificate returns a cached leaf or signs one. Concurrent callers for the
// same name share a single Keystore operation.
func (m *minter) certificate(name string) (*tls.Certificate, error) {
	name = normalizeName(name)
	if name == "" {
		return nil, errors.New("no host name for leaf")
	}
	m.mu.Lock()
	if el, ok := m.cache[name]; ok {
		m.order.MoveToFront(el)
		m.mu.Unlock()
		return el.Value.(*cached).cert, nil
	}
	if p, ok := m.inflight[name]; ok {
		m.mu.Unlock()
		<-p.done
		return p.cert, p.err
	}
	p := &pending{done: make(chan struct{})}
	m.inflight[name] = p
	m.mu.Unlock()

	p.cert, p.err = m.issue(name)

	m.mu.Lock()
	delete(m.inflight, name)
	if p.err == nil {
		m.cache[name] = m.order.PushFront(&cached{name, p.cert})
		for m.order.Len() > m.capacity {
			oldest := m.order.Back()
			m.order.Remove(oldest)
			delete(m.cache, oldest.Value.(*cached).name)
		}
	}
	m.mu.Unlock()
	close(p.done)
	return p.cert, p.err
}

func (m *minter) issue(name string) (*tls.Certificate, error) {
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 127))
	if err != nil {
		return nil, err
	}
	now := m.now()
	notAfter := now.Add(397 * 24 * time.Hour)
	if notAfter.After(m.ca.NotAfter) {
		notAfter = m.ca.NotAfter
	}
	template := &x509.Certificate{
		SerialNumber:          serial.Add(serial, big.NewInt(1)),
		Subject:               pkix.Name{CommonName: name},
		NotBefore:             now.Add(-24 * time.Hour),
		NotAfter:              notAfter,
		KeyUsage:              x509.KeyUsageDigitalSignature,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		BasicConstraintsValid: true,
	}
	if ip := net.ParseIP(strings.Trim(name, "[]")); ip != nil {
		template.IPAddresses = []net.IP{ip}
	} else {
		template.DNSNames = []string{name}
	}
	der, err := x509.CreateCertificate(rand.Reader, template, m.ca, &m.leafKey.PublicKey, m.key)
	if err != nil {
		return nil, err
	}
	leaf, err := x509.ParseCertificate(der)
	if err != nil {
		return nil, err
	}
	return &tls.Certificate{Certificate: [][]byte{der, m.ca.Raw}, PrivateKey: m.leafKey, Leaf: leaf}, nil
}
