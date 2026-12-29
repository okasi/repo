package main

import (
	"bufio"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"net/url"
	"os"
	"strconv"
	"strings"
)

// A container's connection: a proxy's address on one line, or a WireGuard configuration as VPN
// services hand them out (wg-quick's format).
type config struct {
	proxy *url.URL
	wg    *wgConfig
}

type wgConfig struct {
	key   string // hex, as wireguard-go takes them
	addrs []netip.Addr
	dns   []netip.Addr
	mtu   int
	peers []wgPeer
}

type wgPeer struct {
	key, psk  string
	endpoint  string
	allowed   []string
	keepalive int
}

func loadConfig(path string) (*config, error) {
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, err
	}
	return parseConfig(string(b))
}

func parseConfig(s string) (*config, error) {
	s = strings.TrimSpace(strings.ReplaceAll(strings.TrimPrefix(s, "\ufeff"), "\r", ""))
	if s == "" {
		return nil, errors.New("nothing entered")
	}
	if strings.HasPrefix(s, "[") || strings.Contains(strings.ToLower(s), "[interface]") {
		wg, err := parseWG(s)
		if err != nil {
			return nil, err
		}
		return &config{wg: wg}, nil
	}
	if strings.ContainsAny(s, " \n\t") {
		return nil, errors.New("neither a proxy address nor a WireGuard configuration")
	}
	if !strings.Contains(s, "://") {
		return nil, errors.New("start the address with socks5:// or http://")
	}
	u, err := url.Parse(s)
	if err != nil {
		return nil, errors.New("not a valid address") // the parser's own message would repeat the password
	}
	port := map[string]string{"socks5": "1080", "socks5h": "1080", "http": "8080", "https": "443"}[u.Scheme]
	if port == "" {
		return nil, errors.New("only socks5://, http:// and https:// proxies work")
	}
	if u.Hostname() == "" {
		return nil, errors.New("the host is missing")
	}
	if p := u.Port(); p == "" {
		u.Host = net.JoinHostPort(u.Hostname(), port)
	} else if n, err := strconv.Atoi(p); err != nil || n < 1 || n > 65535 {
		return nil, errors.New("the port isn't valid")
	}
	return &config{proxy: u}, nil
}

func wgKey(s string) (string, error) {
	b, err := base64.StdEncoding.DecodeString(s)
	if err != nil || len(b) != 32 {
		return "", errors.New("a WireGuard key isn't valid")
	}
	return hex.EncodeToString(b), nil
}

func parseWG(s string) (*wgConfig, error) {
	c := &wgConfig{mtu: 1280}
	var peer *wgPeer
	section := ""
	sc := bufio.NewScanner(strings.NewReader(s))
	for sc.Scan() {
		line, _, _ := strings.Cut(sc.Text(), "#")
		line = strings.TrimSpace(line)
		if line == "" {
			continue
		}
		if strings.HasPrefix(line, "[") {
			section = strings.ToLower(line)
			if section == "[peer]" {
				c.peers = append(c.peers, wgPeer{})
				peer = &c.peers[len(c.peers)-1]
			}
			continue
		}
		k, v, ok := strings.Cut(line, "=")
		if !ok {
			return nil, errors.New("a line of the WireGuard configuration isn't valid")
		}
		k, v = strings.ToLower(strings.TrimSpace(k)), strings.TrimSpace(v)
		var err error
		list := strings.FieldsFunc(v, func(r rune) bool { return r == ',' || r == ' ' })
		switch {
		case section == "[interface]" && k == "privatekey":
			c.key, err = wgKey(v)
		case section == "[interface]" && k == "address":
			for _, a := range list {
				ip, e := netip.ParseAddr(strings.SplitN(a, "/", 2)[0])
				if e != nil {
					return nil, fmt.Errorf("address %q isn't valid", a)
				}
				c.addrs = append(c.addrs, ip)
			}
		case section == "[interface]" && k == "dns":
			for _, a := range list {
				if ip, e := netip.ParseAddr(a); e == nil { // search domains may be listed too
					c.dns = append(c.dns, ip)
				}
			}
		case section == "[interface]" && k == "mtu":
			if c.mtu, err = strconv.Atoi(v); err == nil && (c.mtu < 1280 || c.mtu > 1500) {
				err = errors.New("the MTU isn't valid")
			}
		case section == "[peer]" && k == "publickey":
			peer.key, err = wgKey(v)
		case section == "[peer]" && k == "presharedkey":
			peer.psk, err = wgKey(v)
		case section == "[peer]" && k == "endpoint":
			if _, _, err = net.SplitHostPort(v); err != nil {
				err = errors.New("the endpoint isn't valid")
			}
			peer.endpoint = v
		case section == "[peer]" && k == "allowedips":
			for _, a := range list {
				if _, e := netip.ParsePrefix(a); e != nil {
					ip, e := netip.ParseAddr(a)
					if e != nil {
						return nil, fmt.Errorf("allowed address %q isn't valid", a)
					}
					a = netip.PrefixFrom(ip, ip.BitLen()).String()
				}
				peer.allowed = append(peer.allowed, a)
			}
		case section == "[peer]" && k == "persistentkeepalive":
			if peer.keepalive, err = strconv.Atoi(v); err != nil {
				peer.keepalive, err = 0, nil // "off"
			}
		}
		if err != nil {
			return nil, err
		}
	}
	switch {
	case c.key == "":
		return nil, errors.New("PrivateKey is missing")
	case len(c.addrs) == 0:
		return nil, errors.New("Address is missing")
	case len(c.peers) == 0:
		return nil, errors.New("[Peer] is missing")
	}
	for _, p := range c.peers {
		if p.key == "" || p.endpoint == "" || len(p.allowed) == 0 {
			return nil, errors.New("a [Peer] needs PublicKey, Endpoint and AllowedIPs")
		}
	}
	return c, nil
}

func (c *config) kind() string {
	if c.wg != nil {
		return "WireGuard"
	}
	if strings.HasPrefix(c.proxy.Scheme, "socks") {
		return "SOCKS5"
	}
	return "HTTP"
}

// The server, for the Settings page. Never the user name, password or keys.
func (c *config) server() string {
	if c.wg != nil {
		return c.wg.peers[0].endpoint
	}
	return c.proxy.Host
}
