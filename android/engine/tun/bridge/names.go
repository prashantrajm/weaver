package bridge

import (
	"net"
	"net/netip"
	"strings"
	"sync"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

// A DNS association is a hint, never proof of the hostname used on a socket.
// Only keep recent, unambiguous answers. No reverse lookups or resolver changes.
type nameCache struct {
	mu      sync.Mutex
	entries map[netip.Addr]nameHint
}
type nameHint struct {
	name  string
	until time.Time
}

func (c *nameCache) lookup(ip netip.Addr, now time.Time) string {
	c.mu.Lock()
	defer c.mu.Unlock()
	h := c.entries[ip]
	if !now.Before(h.until) {
		delete(c.entries, ip)
		return ""
	}
	return h.name
}

func (c *nameCache) remember(ip netip.Addr, name string, ttl uint32, now time.Time) {
	if ttl == 0 || !ip.IsGlobalUnicast() {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.entries == nil {
		c.entries = make(map[netip.Addr]nameHint)
	}
	if len(c.entries) >= 2048 {
		for key, v := range c.entries {
			if !now.Before(v.until) {
				delete(c.entries, key)
			}
		}
		if _, ok := c.entries[ip]; !ok && len(c.entries) >= 2048 {
			return
		}
	}
	until := now.Add(time.Duration(min(ttl, 300)) * time.Second)
	if old := c.entries[ip]; now.Before(old.until) && old.name != name {
		name = ""
		if old.until.After(until) {
			until = old.until
		}
	}
	c.entries[ip] = nameHint{name, until}
}

// The connected UDP socket fixes the responder. Match requests by ID and question.
type dnsConn struct {
	net.Conn
	names   *nameCache
	mu      sync.Mutex
	pending map[uint16]dnsmessage.Question
	// While decrypting, HTTPS and SVCB queries get an empty answer from Weaver
	// so clients do not learn HTTP/3 or ECH configurations. reply writes to the app.
	reply func([]byte) (int, error)
}

// emptyAnswer returns a NOERROR response with no records for an HTTPS or SVCB
// query, or nil for anything else.
func emptyAnswer(query []byte) []byte {
	var p dnsmessage.Parser
	h, err := p.Start(query)
	if err != nil || h.Response || h.OpCode != 0 {
		return nil
	}
	q, err := p.Question()
	if err != nil || q.Class != dnsmessage.ClassINET || (q.Type != 64 && q.Type != 65) {
		return nil
	}
	if _, err := p.Question(); err != dnsmessage.ErrSectionDone {
		return nil
	}
	b := dnsmessage.NewBuilder(nil, dnsmessage.Header{
		ID: h.ID, Response: true, RecursionDesired: h.RecursionDesired, RecursionAvailable: true,
	})
	if b.StartQuestions() != nil || b.Question(q) != nil {
		return nil
	}
	out, err := b.Finish()
	if err != nil {
		return nil
	}
	return out
}

func question(data []byte) (dnsmessage.Parser, dnsmessage.Header, dnsmessage.Question, bool) {
	var p dnsmessage.Parser
	h, err := p.Start(data)
	if err != nil || h.Truncated || h.OpCode != 0 || h.RCode != dnsmessage.RCodeSuccess {
		return p, h, dnsmessage.Question{}, false
	}
	q, err := p.Question()
	if err != nil || q.Class != dnsmessage.ClassINET || (q.Type != dnsmessage.TypeA && q.Type != dnsmessage.TypeAAAA) {
		return p, h, q, false
	}
	_, err = p.Question()
	return p, h, q, err == dnsmessage.ErrSectionDone
}

func (d *dnsConn) Write(b []byte) (int, error) {
	if d.reply != nil {
		if answer := emptyAnswer(b); answer != nil {
			if _, err := d.reply(answer); err != nil {
				return 0, err
			}
			return len(b), nil
		}
	}
	if _, h, q, ok := question(b); ok && !h.Response {
		d.mu.Lock()
		if d.pending == nil || len(d.pending) >= 64 {
			d.pending = make(map[uint16]dnsmessage.Question)
		}
		d.pending[h.ID] = q
		d.mu.Unlock()
	}
	return d.Conn.Write(b)
}
func (d *dnsConn) Read(b []byte) (int, error) {
	n, err := d.Conn.Read(b)
	if n > 0 {
		d.observe(b[:n], time.Now())
	}
	return n, err
}
func (d *dnsConn) observe(b []byte, now time.Time) {
	p, h, q, ok := question(b)
	if !ok || !h.Response {
		return
	}
	d.mu.Lock()
	match := d.pending[h.ID] == q
	if match {
		delete(d.pending, h.ID)
	}
	d.mu.Unlock()
	if !match {
		return
	}
	name := strings.ToLower(strings.TrimSuffix(q.Name.String(), "."))
	if name == "" || strings.IndexFunc(name, func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '.' || r == '-' || r == '_')
	}) >= 0 {
		return
	}
	alias := q.Name.String()
	ttl := uint32(300)
	for i := 0; i < 64; i++ {
		a, err := p.Answer()
		if err != nil {
			return
		}
		if a.Header.Class != dnsmessage.ClassINET || !strings.EqualFold(a.Header.Name.String(), alias) {
			continue
		}
		switch value := a.Body.(type) {
		case *dnsmessage.CNAMEResource:
			alias = value.CNAME.String()
			ttl = min(ttl, a.Header.TTL)
		case *dnsmessage.AResource:
			if q.Type == dnsmessage.TypeA {
				d.names.remember(netip.AddrFrom4(value.A), name, min(ttl, a.Header.TTL), now)
			}
		case *dnsmessage.AAAAResource:
			if q.Type == dnsmessage.TypeAAAA {
				d.names.remember(netip.AddrFrom16(value.AAAA), name, min(ttl, a.Header.TTL), now)
			}
		}
	}
}
