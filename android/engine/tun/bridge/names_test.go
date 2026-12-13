package bridge

import (
	"net/netip"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

func TestNamesExpireAndAmbiguousNamesAreHidden(t *testing.T) {
	c := &nameCache{}
	now := time.Now()
	ip := netip.MustParseAddr("2001:db8::10")
	c.remember(ip, "a.example", 15, now)
	if c.lookup(ip, now) != "a.example" {
		t.Fatal("no match")
	}
	c.remember(ip, "b.example", 30, now)
	if c.lookup(ip, now) != "" {
		t.Fatal("shared address")
	}
	c.remember(ip, "a.example", 60, now.Add(time.Minute))
	if c.lookup(ip, now.Add(2*time.Minute)) != "" {
		t.Fatal("stale match")
	}
}
func TestAnswerRequiresMatchingQuestionAndHonorsAliasTTL(t *testing.T) {
	q := dnsmessage.Question{Name: dnsmessage.MustNewName("API.example."), Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET}
	alias := dnsmessage.MustNewName("cdn.example.")
	msg := dnsmessage.Message{Header: dnsmessage.Header{ID: 17, Response: true}, Questions: []dnsmessage.Question{q}, Answers: []dnsmessage.Resource{
		{Header: dnsmessage.ResourceHeader{Name: q.Name, Class: q.Class, TTL: 8}, Body: &dnsmessage.CNAMEResource{CNAME: alias}},
		{Header: dnsmessage.ResourceHeader{Name: alias, Class: q.Class, TTL: 90}, Body: &dnsmessage.AResource{A: [4]byte{192, 0, 2, 20}}},
	}}
	b, err := msg.Pack()
	if err != nil {
		t.Fatal(err)
	}
	ip := netip.MustParseAddr("192.0.2.20")
	now := time.Now()
	d := dnsConn{names: &nameCache{}, pending: map[uint16]dnsmessage.Question{7: q}}
	d.observe(b, now)
	if d.names.lookup(ip, now) != "" {
		t.Fatal("unsolicited")
	}
	d.pending[17] = q
	d.observe(b, now)
	if d.names.lookup(ip, now) != "api.example" || d.names.lookup(ip, now.Add(9*time.Second)) != "" {
		t.Fatal("alias or expiry")
	}
}
