package main

import (
	"context"
	"encoding/binary"
	"io"
	"time"

	"golang.org/x/net/dns/dnsmessage"
)

func dnsOverStream(c io.ReadWriter, q []byte) ([]byte, error) {
	if _, err := c.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(q))), q...)); err != nil {
		return nil, err
	}
	return readDNS(c)
}

func readDNS(r io.Reader) ([]byte, error) {
	var l [2]byte
	if _, err := io.ReadFull(r, l[:]); err != nil {
		return nil, err
	}
	b := make([]byte, binary.BigEndian.Uint16(l[:]))
	_, err := io.ReadFull(r, b)
	return b, err
}

// Whatever DNS server an app or iOS asks, the question is answered from the other end of the tunnel.
// nil when there's nothing to say.
func answerDNS(out outbound, q []byte) []byte {
	var p dnsmessage.Parser
	h, err := p.Start(q)
	if err != nil || h.Response {
		return nil
	}
	qs, err := p.AllQuestions()
	if err != nil {
		return nil
	}
	reply := func(code dnsmessage.RCode) []byte {
		m := dnsmessage.Message{Header: dnsmessage.Header{ID: h.ID, Response: true, OpCode: h.OpCode, RecursionDesired: h.RecursionDesired, RecursionAvailable: true, RCode: code}, Questions: qs}
		b, _ := m.Pack()
		return b
	}
	if len(qs) == 1 && !out.ipv6() {
		switch qs[0].Type {
		case dnsmessage.TypeAAAA, 64, 65: // SVCB and HTTPS records carry IPv6 addresses too, and offer HTTP/3
			return reply(dnsmessage.RCodeSuccess)
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 12*time.Second)
	defer cancel()
	b, err := out.resolve(ctx, q)
	if err != nil || len(b) < 12 {
		return reply(dnsmessage.RCodeServerFailure)
	}
	b[0], b[1] = q[0], q[1]
	return b
}

// An answer that fits a UDP packet: iOS asks again over TCP when it's marked as cut short.
func fitUDP(b []byte, limit int) []byte {
	if len(b) <= limit {
		return b
	}
	var p dnsmessage.Parser
	h, err := p.Start(b)
	if err != nil {
		return nil
	}
	qs, _ := p.AllQuestions()
	h.Truncated = true
	m := dnsmessage.Message{Header: h, Questions: qs}
	s, _ := m.Pack()
	return s
}
