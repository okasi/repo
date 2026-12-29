package main

import (
	"bufio"
	"bytes"
	"context"
	"crypto/tls"
	"encoding/base64"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"

	"golang.zx2c4.com/wireguard/conn"
	"golang.zx2c4.com/wireguard/device"
	"golang.zx2c4.com/wireguard/tun/netstack"
)

const dialTimeout = 15 * time.Second

// Where a container's traffic goes.
type outbound interface {
	dialTCP(ctx context.Context, to netip.AddrPort) (net.Conn, error)
	dialUDP(ctx context.Context, to netip.AddrPort) (net.Conn, error) // errNoUDP when it can't
	resolve(ctx context.Context, query []byte) ([]byte, error)        // one DNS message
	ipv6() bool
	close()
}

var errNoUDP = errors.New("this proxy only carries TCP")

func newOutbound(c *config) (outbound, error) {
	if c.wg != nil {
		return newWG(c.wg)
	}
	p := &proxy{u: c.proxy}
	p.doh = dohClient(p.dialTCP)
	return p, nil
}

// ---- SOCKS5 and HTTP proxies

type proxy struct {
	u   *url.URL
	doh *http.Client
}

func (p *proxy) ipv6() bool { return false }
func (p *proxy) close()     { p.doh.CloseIdleConnections() }

func (p *proxy) connect(ctx context.Context) (net.Conn, error) {
	d := net.Dialer{Timeout: dialTimeout, KeepAlive: 60 * time.Second}
	c, err := d.DialContext(ctx, "tcp", p.u.Host)
	if err != nil {
		return nil, fmt.Errorf("the proxy can't be reached (%w)", err)
	}
	if p.u.Scheme == "https" {
		t := tls.Client(c, &tls.Config{ServerName: p.u.Hostname()})
		if err := t.HandshakeContext(ctx); err != nil {
			c.Close()
			return nil, err
		}
		return t, nil
	}
	return c, nil
}

func (p *proxy) dialTCP(ctx context.Context, to netip.AddrPort) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(ctx, dialTimeout)
	defer cancel()
	c, err := p.connect(ctx)
	if err != nil {
		return nil, err
	}
	dl, _ := ctx.Deadline()
	c.SetDeadline(dl)
	if strings.HasPrefix(p.u.Scheme, "socks") {
		_, err = p.socks(c, 1, to)
	} else {
		c, err = p.httpConnect(c, to)
	}
	if err != nil {
		c.Close()
		return nil, err
	}
	c.SetDeadline(time.Time{})
	return c, nil
}

func (p *proxy) httpConnect(c net.Conn, to netip.AddrPort) (net.Conn, error) {
	auth := ""
	if p.u.User != nil {
		pw, _ := p.u.User.Password()
		auth = "Proxy-Authorization: Basic " + base64.StdEncoding.EncodeToString([]byte(p.u.User.Username()+":"+pw)) + "\r\n"
	}
	if _, err := fmt.Fprintf(c, "CONNECT %s HTTP/1.1\r\nHost: %s\r\n%s\r\n", to, to, auth); err != nil {
		return c, err
	}
	r := bufio.NewReader(c)
	resp, err := http.ReadResponse(r, &http.Request{Method: "CONNECT"})
	if err != nil {
		return c, err
	}
	switch {
	case resp.StatusCode == 407:
		return c, errors.New("the proxy refused the user name or password")
	case resp.StatusCode/100 != 2:
		return c, fmt.Errorf("the proxy answered %d", resp.StatusCode)
	}
	if r.Buffered() > 0 { // a server that speaks first
		return &bufferedConn{c, r}, nil
	}
	return c, nil
}

type bufferedConn struct {
	net.Conn
	r *bufio.Reader
}

func (b *bufferedConn) Read(p []byte) (int, error) { return b.r.Read(p) }
func (b *bufferedConn) CloseWrite() error {
	if h, ok := b.Conn.(halfCloser); ok {
		return h.CloseWrite()
	}
	return errors.ErrUnsupported
}

func socksAddr(to netip.AddrPort) []byte {
	a := to.Addr().Unmap()
	t := byte(1)
	if a.Is6() {
		t = 4
	}
	return binary.BigEndian.AppendUint16(append([]byte{t}, a.AsSlice()...), to.Port())
}

func readSocksAddr(r io.Reader) (string, uint16, error) {
	var b [256]byte
	if _, err := io.ReadFull(r, b[:1]); err != nil {
		return "", 0, err
	}
	n := 4
	switch b[0] {
	case 4:
		n = 16
	case 3:
		if _, err := io.ReadFull(r, b[:1]); err != nil {
			return "", 0, err
		}
		n = int(b[0])
		if _, err := io.ReadFull(r, b[:n+2]); err != nil {
			return "", 0, err
		}
		return string(b[:n]), binary.BigEndian.Uint16(b[n:]), nil
	case 1:
	default:
		return "", 0, errors.New("the proxy's answer isn't SOCKS5")
	}
	if n+2 > len(b) {
		return "", 0, io.ErrShortBuffer
	}
	if _, err := io.ReadFull(r, b[:n+2]); err != nil {
		return "", 0, err
	}
	ip, _ := netip.AddrFromSlice(b[:n])
	return ip.String(), binary.BigEndian.Uint16(b[n:]), nil
}

// RFC 1928 and 1929. Returns the address the proxy bound (used for UDP).
func (p *proxy) socks(c net.Conn, cmd byte, to netip.AddrPort) (string, error) {
	hello := []byte{5, 1, 0}
	if p.u.User != nil {
		hello = []byte{5, 2, 0, 2}
	}
	if _, err := c.Write(hello); err != nil {
		return "", err
	}
	var r [4]byte
	if _, err := io.ReadFull(c, r[:2]); err != nil {
		return "", err
	}
	switch {
	case r[0] != 5:
		return "", errors.New("the server isn't a SOCKS5 proxy")
	case r[1] == 2 && p.u.User != nil:
		name, pw := p.u.User.Username(), ""
		pw, _ = p.u.User.Password()
		if len(name) > 255 || len(pw) > 255 {
			return "", errors.New("the user name or password is too long")
		}
		m := append([]byte{1, byte(len(name))}, name...)
		m = append(append(m, byte(len(pw))), pw...)
		if _, err := c.Write(m); err != nil {
			return "", err
		}
		if _, err := io.ReadFull(c, r[:2]); err != nil {
			return "", err
		}
		if r[1] != 0 {
			return "", errors.New("the proxy refused the user name or password")
		}
	case r[1] == 0xff || r[1] == 2:
		return "", errors.New("the proxy wants a user name and password")
	case r[1] != 0:
		return "", errors.New("the proxy wants a login this can't do")
	}
	if _, err := c.Write(append([]byte{5, cmd, 0}, socksAddr(to)...)); err != nil {
		return "", err
	}
	if _, err := io.ReadFull(c, r[:3]); err != nil {
		return "", err
	}
	if r[1] != 0 {
		why := map[byte]string{1: "failed", 2: "isn't allowed", 3: "network unreachable", 4: "host unreachable", 5: "refused", 6: "timed out", 7: "not supported", 8: "address type not supported"}[r[1]]
		return "", fmt.Errorf("the proxy: %s", why)
	}
	host, port, err := readSocksAddr(c)
	return net.JoinHostPort(host, strconv.Itoa(int(port))), err
}

// SOCKS5's UDP: datagrams with a small header, for as long as the TCP connection stays open.
type socksUDP struct {
	net.Conn // to the relay
	ctl      net.Conn
	head     []byte
}

func (p *proxy) dialUDP(ctx context.Context, to netip.AddrPort) (net.Conn, error) {
	if !strings.HasPrefix(p.u.Scheme, "socks") {
		return nil, errNoUDP
	}
	ctx, cancel := context.WithTimeout(ctx, dialTimeout)
	defer cancel()
	ctl, err := p.connect(ctx)
	if err != nil {
		return nil, err
	}
	dl, _ := ctx.Deadline()
	ctl.SetDeadline(dl)
	relay, err := p.socks(ctl, 3, netip.AddrPortFrom(netip.IPv4Unspecified(), 0))
	if err != nil {
		ctl.Close()
		return nil, err
	}
	ctl.SetDeadline(time.Time{})
	host, port, _ := net.SplitHostPort(relay)
	if ip, err := netip.ParseAddr(host); err == nil && ip.IsUnspecified() {
		host = p.u.Hostname() // "where you reached me"
	}
	c, err := (&net.Dialer{Timeout: dialTimeout}).DialContext(ctx, "udp", net.JoinHostPort(host, port))
	if err != nil {
		ctl.Close()
		return nil, err
	}
	u := &socksUDP{c, ctl, append([]byte{0, 0, 0}, socksAddr(to)...)}
	go func() { // the proxy hanging up ends it
		io.Copy(io.Discard, ctl)
		u.Close()
	}()
	return u, nil
}

func (u *socksUDP) Close() error { u.ctl.Close(); return u.Conn.Close() }
func (u *socksUDP) Write(b []byte) (int, error) {
	if _, err := u.Conn.Write(append(u.head[:len(u.head):len(u.head)], b...)); err != nil {
		return 0, err
	}
	return len(b), nil
}
func (u *socksUDP) Read(b []byte) (int, error) {
	buf := make([]byte, 65535)
	for {
		n, err := u.Conn.Read(buf)
		if err != nil {
			return 0, err
		}
		if n < 4 || buf[2] != 0 { // fragments: nobody sends them
			continue
		}
		r := bytes.NewReader(buf[3:n])
		if _, _, err := readSocksAddr(r); err != nil {
			continue
		}
		return r.Read(b)
	}
}

// Names are looked up over HTTPS through the proxy: many proxies carry no UDP, and some block port 53.
func dohClient(dial func(context.Context, netip.AddrPort) (net.Conn, error)) *http.Client {
	return &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{
		DialContext: func(ctx context.Context, _, addr string) (net.Conn, error) {
			to, err := netip.ParseAddrPort(addr)
			if err != nil {
				return nil, err
			}
			return dial(ctx, to)
		},
		ForceAttemptHTTP2: true, MaxIdleConns: 4, IdleConnTimeout: 90 * time.Second, TLSHandshakeTimeout: 10 * time.Second,
	}}
}

var dohServers = []string{"https://1.1.1.1/dns-query", "https://8.8.8.8/dns-query"}

func (p *proxy) resolve(ctx context.Context, q []byte) ([]byte, error) {
	var last error
	for _, s := range dohServers {
		req, err := http.NewRequestWithContext(ctx, "POST", s, bytes.NewReader(q))
		if err != nil {
			return nil, err
		}
		req.Header.Set("Content-Type", "application/dns-message")
		resp, err := p.doh.Do(req)
		if err != nil {
			last = err
			continue
		}
		b, err := io.ReadAll(io.LimitReader(resp.Body, 65535))
		resp.Body.Close()
		if err == nil && resp.StatusCode == 200 {
			return b, nil
		}
		last = fmt.Errorf("DNS answered %d", resp.StatusCode)
	}
	return nil, last
}

// ---- WireGuard

type wgOut struct {
	c    *wgConfig
	dev  *device.Device
	net  *netstack.Net
	dns  []netip.Addr
	v6   bool
	done chan struct{}
	once sync.Once
}

func newWG(c *wgConfig) (outbound, error) {
	w := &wgOut{c: c, dns: c.dns, done: make(chan struct{})}
	for _, a := range c.addrs {
		if a.Is6() {
			for _, p := range c.peers {
				for _, allowed := range p.allowed {
					w.v6 = w.v6 || strings.HasSuffix(allowed, "::/0") || allowed == "::/1"
				}
			}
		}
	}
	if len(w.dns) == 0 {
		w.dns = []netip.Addr{netip.MustParseAddr("1.1.1.1"), netip.MustParseAddr("8.8.8.8")}
	}
	t, n, err := netstack.CreateNetTUN(c.addrs, w.dns, c.mtu)
	if err != nil {
		return nil, err
	}
	w.net = n
	w.dev = device.NewDevice(t, conn.NewDefaultBind(), device.NewLogger(device.LogLevelSilent, ""))
	s, err := w.uapi(true)
	if err == nil {
		err = w.dev.IpcSet(s)
	}
	if err == nil {
		err = w.dev.Up()
	}
	if err != nil {
		w.dev.Close()
		return nil, err
	}
	go w.follow()
	return w, nil
}

// The settings in wireguard-go's own format. `all` false: only where the peers are now.
func (w *wgOut) uapi(all bool) (string, error) {
	var b strings.Builder
	if all {
		fmt.Fprintf(&b, "private_key=%s\n", w.c.key)
	}
	for _, p := range w.c.peers {
		host, port, _ := net.SplitHostPort(p.endpoint)
		ctx, cancel := context.WithTimeout(context.Background(), dialTimeout)
		// Also for plain addresses: on a network with only IPv6, iOS translates them here.
		ips, err := net.DefaultResolver.LookupIPAddr(ctx, host)
		cancel()
		if err != nil || len(ips) == 0 {
			return "", fmt.Errorf("the server %s can't be found", host)
		}
		ip := ips[0].IP
		for _, i := range ips {
			if i.IP.To4() != nil {
				ip = i.IP
				break
			}
		}
		fmt.Fprintf(&b, "public_key=%s\n", p.key)
		if !all {
			b.WriteString("update_only=true\n")
		}
		fmt.Fprintf(&b, "endpoint=%s\n", net.JoinHostPort(ip.String(), port))
		if !all {
			continue
		}
		if p.psk != "" {
			fmt.Fprintf(&b, "preshared_key=%s\n", p.psk)
		}
		fmt.Fprintf(&b, "persistent_keepalive_interval=%d\n", p.keepalive)
		for _, a := range p.allowed {
			fmt.Fprintf(&b, "allowed_ip=%s\n", a)
		}
	}
	return b.String(), nil
}

// Without a handshake for a while the server may have moved, or the phone may be on another kind of network.
func (w *wgOut) follow() {
	t := time.NewTicker(30 * time.Second)
	defer t.Stop()
	var tx int64
	for {
		select {
		case <-w.done:
			return
		case <-t.C:
		}
		hs, sent := w.stats()
		if sent != tx && time.Since(hs) > 3*time.Minute {
			if s, err := w.uapi(false); err == nil {
				w.dev.IpcSet(s)
			}
		}
		tx = sent
	}
}

func (w *wgOut) stats() (handshake time.Time, sent int64) {
	s, _ := w.dev.IpcGet()
	for _, l := range strings.Split(s, "\n") {
		k, v, _ := strings.Cut(l, "=")
		n, _ := strconv.ParseInt(v, 10, 64)
		if k == "last_handshake_time_sec" && n > handshake.Unix() {
			handshake = time.Unix(n, 0)
		} else if k == "tx_bytes" {
			sent += n
		}
	}
	return
}

func (w *wgOut) ipv6() bool { return w.v6 }
func (w *wgOut) close()     { w.once.Do(func() { close(w.done); w.dev.Close() }) }
func (w *wgOut) dialTCP(ctx context.Context, to netip.AddrPort) (net.Conn, error) {
	ctx, cancel := context.WithTimeout(ctx, dialTimeout)
	defer cancel()
	c, err := w.net.DialContextTCPAddrPort(ctx, to)
	if err != nil {
		return nil, err // not c: a nil *TCPConn in an interface isn't nil
	}
	return c, nil
}
func (w *wgOut) dialUDP(ctx context.Context, to netip.AddrPort) (net.Conn, error) {
	c, err := w.net.DialUDPAddrPort(netip.AddrPort{}, to)
	if err != nil {
		return nil, err
	}
	return c, nil
}

func (w *wgOut) resolve(ctx context.Context, q []byte) ([]byte, error) {
	last := errors.New("no DNS server")
	for try := 0; try < 2; try++ {
		for _, s := range w.dns {
			c, err := w.dialUDP(ctx, netip.AddrPortFrom(s, 53))
			if err != nil {
				last = err
				continue
			}
			c.SetDeadline(time.Now().Add(3 * time.Second))
			b := make([]byte, 65535)
			n := 0
			if _, err = c.Write(q); err == nil {
				n, err = c.Read(b)
			}
			c.Close()
			if err != nil || n < 12 || b[0] != q[0] || b[1] != q[1] {
				last = fmt.Errorf("DNS server %s doesn't answer", s)
				continue
			}
			if b[2]&2 == 0 { // else cut short: ask again over TCP
				return b[:n], nil
			}
			t, err := w.dialTCP(ctx, netip.AddrPortFrom(s, 53))
			if err != nil {
				return b[:n], nil
			}
			t.SetDeadline(time.Now().Add(5 * time.Second))
			full, err := dnsOverStream(t, q)
			t.Close()
			if err != nil {
				return b[:n], nil
			}
			return full, nil
		}
	}
	return nil, last
}
