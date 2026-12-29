package main

// The whole way, without a phone or the internet: a second network stack plays the app's side of the tunnel
// interface, and small servers here play the proxies, the WireGuard server and its DNS.
//	go test ./...

import (
	"bufio"
	"bytes"
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"golang.org/x/net/dns/dnsmessage"
	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

func must[T any](v T, err error) T {
	if err != nil {
		panic(err)
	}
	return v
}

// The app's side: connections made on the returned Net come out of the "interface".
func phone(t *testing.T, out outbound) *netstack.Net {
	dev, n, err := netstack.CreateNetTUN([]netip.Addr{netip.MustParseAddr("198.18.1.1")}, []netip.Addr{netip.MustParseAddr("192.0.2.53")}, tunMTU)
	if err != nil {
		t.Fatal(err)
	}
	r, err := newRelay(dev, out)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(r.close)
	return n
}

func echoTCP(l net.Listener) {
	for {
		c, err := l.Accept()
		if err != nil {
			return
		}
		go func() { io.Copy(c, c); c.(halfCloser).CloseWrite(); c.Close() }()
	}
}

func init() { udpIdle = time.Second }

// Answers one packet with a stream that goes on for longer than udpIdle.
func streamUDP(c net.PacketConn) {
	b := make([]byte, 1500)
	_, a, err := c.ReadFrom(b)
	for i := 0; i < 25 && err == nil; i++ {
		c.WriteTo([]byte{byte(i)}, a)
		time.Sleep(100 * time.Millisecond)
	}
}

func echoUDP(c net.PacketConn) {
	b := make([]byte, 65535)
	for {
		n, a, err := c.ReadFrom(b)
		if err != nil {
			return
		}
		c.WriteTo(b[:n], a)
	}
}

// Send a megabyte, close the sending half, and get all of it back.
func bigEcho(t *testing.T, n *netstack.Net, to netip.AddrPort) {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 15*time.Second)
	defer cancel()
	c, err := n.DialContextTCPAddrPort(ctx, to)
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	c.SetDeadline(time.Now().Add(15 * time.Second))
	sent := make([]byte, 1<<20)
	rand.Read(sent)
	go func() { c.Write(sent); c.CloseWrite() }()
	got, err := io.ReadAll(c)
	if err != nil || !bytes.Equal(sent, got) {
		t.Fatalf("got %d of %d bytes back, %v", len(got), len(sent), err)
	}
}

func smallUDP(t *testing.T, n *netstack.Net, to netip.AddrPort) {
	t.Helper()
	c := must(n.DialUDPAddrPort(netip.AddrPort{}, to))
	defer c.Close()
	c.SetDeadline(time.Now().Add(5 * time.Second))
	for _, s := range []string{"one", "two", strings.Repeat("x", 1200)} {
		c.Write([]byte(s))
		b := make([]byte, 2000)
		if k, err := c.Read(b); err != nil || string(b[:k]) != s {
			t.Fatalf("UDP: %q, %v", b[:k], err)
		}
	}
}

// Everything the proxy servers here are asked for goes to these, whatever the address.
type world struct{ tcp, udp string }

func newWorld(t *testing.T) world {
	l, u := must(net.Listen("tcp", "127.0.0.1:0")), must(net.ListenPacket("udp", "127.0.0.1:0"))
	t.Cleanup(func() { l.Close(); u.Close() })
	go echoTCP(l)
	go echoUDP(u)
	return world{l.Addr().String(), u.LocalAddr().String()}
}

var refused = netip.MustParseAddrPort("203.0.113.9:81") // the one address the proxies refuse

func socksServer(t *testing.T, w world, user, pass string) string {
	l := must(net.Listen("tcp", "127.0.0.1:0"))
	t.Cleanup(func() { l.Close() })
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				r := bufio.NewReader(c)
				h := make([]byte, 2)
				io.ReadFull(r, h)
				methods := make([]byte, h[1])
				io.ReadFull(r, methods)
				if user != "" {
					if !bytes.Contains(methods, []byte{2}) {
						c.Write([]byte{5, 0xff})
						return
					}
					c.Write([]byte{5, 2})
					io.ReadFull(r, h)
					u := make([]byte, h[1])
					io.ReadFull(r, u)
					n, _ := r.ReadByte()
					p := make([]byte, n)
					io.ReadFull(r, p)
					if string(u) != user || string(p) != pass {
						c.Write([]byte{1, 1})
						return
					}
					c.Write([]byte{1, 0})
				} else {
					c.Write([]byte{5, 0})
				}
				q := make([]byte, 3)
				io.ReadFull(r, q)
				host, port, _ := readSocksAddr(r)
				if net.JoinHostPort(host, fmt.Sprint(port)) == refused.String() {
					c.Write([]byte{5, 5, 0, 1, 0, 0, 0, 0, 0, 0})
					return
				}
				if q[1] == 3 {
					u := must(net.ListenPacket("udp", "127.0.0.1:0"))
					defer u.Close()
					a := u.LocalAddr().(*net.UDPAddr).AddrPort()
					go func() {
						b := make([]byte, 65535)
						up := must(net.Dial("udp", w.udp))
						defer up.Close()
						for {
							n, from, err := u.ReadFrom(b)
							if err != nil {
								return
							}
							head := append([]byte(nil), b[:10]...) // IPv4
							up.Write(b[10:n])
							n, _ = up.Read(b)
							u.WriteTo(append(head, b[:n]...), from)
						}
					}()
					// "Where you reached me": as many servers answer.
					c.Write(append([]byte{5, 0, 0}, socksAddr(netip.AddrPortFrom(netip.IPv4Unspecified(), a.Port()))...))
					io.Copy(io.Discard, r)
					return
				}
				up := must(net.Dial("tcp", w.tcp))
				c.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0})
				go func() { io.Copy(up, r); up.(halfCloser).CloseWrite() }()
				io.Copy(c, up)
				c.(halfCloser).CloseWrite()
			}()
		}
	}()
	return l.Addr().String()
}

func TestSOCKS(t *testing.T) {
	w := newWorld(t)
	addr := socksServer(t, w, "me@x", "p:w/1")
	n := phone(t, must(newOutbound(must(parseConfig("socks5://"+url.QueryEscape("me@x")+":"+url.QueryEscape("p:w/1")+"@"+addr)))))
	bigEcho(t, n, netip.MustParseAddrPort("203.0.113.7:443"))
	smallUDP(t, n, netip.MustParseAddrPort("203.0.113.7:3478"))
	began := time.Now()
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if c, err := n.DialContextTCPAddrPort(ctx, refused); err == nil {
		c.Close()
		t.Fatal("a refused connection was accepted")
	} else if time.Since(began) > 2*time.Second {
		t.Fatalf("refused only after %v", time.Since(began))
	}
	out := must(newOutbound(must(parseConfig("socks5://me:wrong@" + addr))))
	if _, err := out.dialTCP(ctx, netip.MustParseAddrPort("203.0.113.7:443")); err == nil || !strings.Contains(err.Error(), "refused the user name") {
		t.Fatalf("wrong password: %v", err)
	}
}

func TestHTTP(t *testing.T) {
	w := newWorld(t)
	var auth atomic.Value
	s := &http.Server{Handler: http.HandlerFunc(func(rw http.ResponseWriter, r *http.Request) {
		auth.Store(r.Header.Get("Proxy-Authorization"))
		if r.Method != "CONNECT" {
			rw.WriteHeader(400)
			return
		}
		rw.WriteHeader(200)
		c, b, _ := rw.(http.Hijacker).Hijack()
		up := must(net.Dial("tcp", w.tcp))
		go func() { io.Copy(up, b); up.(halfCloser).CloseWrite() }()
		io.Copy(c, up)
		c.Close()
		up.Close()
	})}
	l := must(net.Listen("tcp", "127.0.0.1:0"))
	go s.Serve(l)
	defer s.Close()
	n := phone(t, must(newOutbound(must(parseConfig("http://a:b@"+l.Addr().String())))))
	bigEcho(t, n, netip.MustParseAddrPort("203.0.113.7:443"))
	if auth.Load() != "Basic "+base64.StdEncoding.EncodeToString([]byte("a:b")) {
		t.Fatalf("login sent: %v", auth.Load())
	}
}

func dnsQuestion(name string, typ dnsmessage.Type) []byte {
	return must((&dnsmessage.Message{Header: dnsmessage.Header{ID: 77, RecursionDesired: true}, Questions: []dnsmessage.Question{{Name: dnsmessage.MustNewName(name), Type: typ, Class: dnsmessage.ClassINET}}}).Pack())
}

func TestWireGuard(t *testing.T) {
	key := func() (priv, pub []byte) {
		k := must(ecdh.X25519().GenerateKey(rand.Reader))
		return k.Bytes(), k.PublicKey().Bytes()
	}
	sPriv, sPub := key()
	cPriv, cPub := key()
	dns := netip.MustParseAddr("10.9.0.1")
	stun, snet, err := netstack.CreateNetTUN([]netip.Addr{dns}, nil, 1280)
	if err != nil {
		t.Fatal(err)
	}
	srv := device.NewDevice(stun, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	defer srv.Close()
	if err := srv.IpcSet(fmt.Sprintf("private_key=%s\nlisten_port=0\npublic_key=%s\nallowed_ip=10.9.0.2/32\n", hex.EncodeToString(sPriv), hex.EncodeToString(cPub))); err != nil {
		t.Fatal(err)
	}
	if err := srv.Up(); err != nil {
		t.Fatal(err)
	}
	port := ""
	for _, l := range strings.Split(must(srv.IpcGet()), "\n") {
		if v, ok := strings.CutPrefix(l, "listen_port="); ok {
			port = v
		}
	}
	go echoTCP(must(snet.ListenTCPAddrPort(netip.AddrPortFrom(dns, 443))))
	go echoUDP(must(snet.ListenUDPAddrPort(netip.AddrPortFrom(dns, 3478))))
	go streamUDP(must(snet.ListenUDPAddrPort(netip.AddrPortFrom(dns, 3479))))
	names := must(snet.ListenUDPAddrPort(netip.AddrPortFrom(dns, 53)))
	go func() {
		b := make([]byte, 1500)
		for {
			n, a, err := names.ReadFrom(b)
			if err != nil {
				return
			}
			var m dnsmessage.Message
			m.Unpack(b[:n])
			m.Response = true
			m.Answers = []dnsmessage.Resource{{Header: dnsmessage.ResourceHeader{Name: m.Questions[0].Name, Type: dnsmessage.TypeA, Class: dnsmessage.ClassINET, TTL: 60}, Body: &dnsmessage.AResource{A: [4]byte{10, 9, 0, 1}}}}
			names.WriteTo(must(m.Pack()), a)
		}
	}()
	b64 := base64.StdEncoding.EncodeToString
	c := must(parseConfig(fmt.Sprintf("[Interface]\nPrivateKey = %s\nAddress = 10.9.0.2/32 # me\nDNS = 10.9.0.1\n\n[Peer]\r\nPublicKey = %s\nEndpoint = 127.0.0.1:%s\nAllowedIPs = 0.0.0.0/0\n", b64(cPriv), b64(sPub), port)))
	n := phone(t, must(newOutbound(c)))
	bigEcho(t, n, netip.AddrPortFrom(dns, 443))
	smallUDP(t, n, netip.AddrPortFrom(dns, 3478))
	one := must(n.DialUDPAddrPort(netip.AddrPort{}, netip.AddrPortFrom(dns, 3479)))
	defer one.Close()
	one.SetDeadline(time.Now().Add(5 * time.Second))
	one.Write([]byte("go"))
	for i := 0; i < 25; i++ {
		b := make([]byte, 10)
		if k, err := one.Read(b); err != nil || k != 1 || b[0] != byte(i) {
			t.Fatalf("one-way stream ended after %d packets: %v", i, err)
		}
	}
	// By name: asked of some other DNS server's address, answered by the VPN's.
	ips, err := n.LookupHost("example.test")
	if err != nil || len(ips) != 1 || ips[0] != "10.9.0.1" {
		t.Fatalf("lookup: %v, %v", ips, err)
	}
}

type noDNS struct{ outbound }

func (noDNS) ipv6() bool                                      { return false }
func (noDNS) resolve(context.Context, []byte) ([]byte, error) { return nil, io.EOF }

func TestDNSAnswers(t *testing.T) {
	for typ, want := range map[dnsmessage.Type]dnsmessage.RCode{dnsmessage.TypeA: dnsmessage.RCodeServerFailure, dnsmessage.TypeAAAA: dnsmessage.RCodeSuccess, 65: dnsmessage.RCodeSuccess} {
		var m dnsmessage.Message
		if err := m.Unpack(answerDNS(noDNS{}, dnsQuestion("example.test.", typ))); err != nil || m.RCode != want || m.ID != 77 || len(m.Answers) != 0 {
			t.Errorf("%v: %v %v", typ, m, err)
		}
	}
	for _, junk := range [][]byte{nil, {1}, bytes.Repeat([]byte{0xff}, 40)} {
		if a := answerDNS(noDNS{}, junk); a != nil {
			t.Errorf("answered junk with %v", a)
		}
	}
	m := dnsmessage.Message{Header: dnsmessage.Header{ID: 77, Response: true}, Questions: []dnsmessage.Question{{Name: dnsmessage.MustNewName("a."), Type: dnsmessage.TypeTXT, Class: dnsmessage.ClassINET}}}
	for range 40 {
		m.Answers = append(m.Answers, dnsmessage.Resource{Header: dnsmessage.ResourceHeader{Name: m.Questions[0].Name, Type: dnsmessage.TypeTXT, Class: dnsmessage.ClassINET}, Body: &dnsmessage.TXTResource{TXT: []string{strings.Repeat("t", 100)}}})
	}
	var cut dnsmessage.Message
	if b := fitUDP(must(m.Pack()), 1232); len(b) > 1232 || cut.Unpack(b) != nil || !cut.Truncated || cut.ID != 77 {
		t.Errorf("not cut short: %d bytes", len(b))
	}
}

func TestParse(t *testing.T) {
	k := base64.StdEncoding.EncodeToString(make([]byte, 32))
	for s, want := range map[string]string{
		"socks5://h":                   "SOCKS5 h:1080",
		"http://u:p@h:3128":            "HTTP h:3128",
		"https://h":                    "HTTP h:443",
		"":                             "!",
		"h:1080":                       "!",
		"ftp://h":                      "!",
		"socks5://h:99999":             "!",
		"socks5://:secret@/":           "!",
		"hello world":                  "!",
		"[Interface]\nPrivateKey = x":  "!",
		"[Interface]\nPrivateKey=" + k: "!",
		"[Interface]\nPrivateKey=" + k + "\nAddress=10.0.0.2/32, fd00::2/128\nPostUp = rm -rf /\n[Peer]\nPublicKey=" + k + "\nEndpoint=vpn.example:51820\nAllowedIPs=0.0.0.0/0, ::/0": "WireGuard vpn.example:51820",
		"[Interface]\nPrivateKey=" + k + "\nAddress=10.0.0.2/32\n[Peer]\nPublicKey=" + k + "\nAllowedIPs=0.0.0.0/0":                                                                   "!",
	} {
		c, err := parseConfig(s)
		got := "!"
		if err == nil {
			got = c.kind() + " " + c.server()
		} else if strings.Contains(err.Error(), "secret") {
			t.Errorf("the message has the password: %v", err)
		}
		if got != want {
			t.Errorf("%q: %s (%v)", s, got, err)
		}
	}
}
