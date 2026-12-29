// okasikit-tunnel: a container's VPN or proxy. It makes a tunnel interface, which okctl has the kernel send
// everything the container's app does into (see Tools/okctl/net.m), and carries that on through a SOCKS5 or
// HTTP proxy, or WireGuard. Names are looked up at the other end too.
//
//	okasikit-tunnel run              reads "up <id> <file>" and "down <id>" lines, and answers with
//	                                 "<id> up <interface> <address> <other end>" or "<id> error <why>"; stops when its input ends
//	okasikit-tunnel parse <file>     checks a configuration: prints its kind and server
//	okasikit-tunnel check <file>     connects through it and prints the address others then see
package main

import (
	"bufio"
	"context"
	"fmt"
	"net"
	"net/http"
	"os"
	"strings"
	"sync"
	"time"
)

type tunnel struct {
	relay *relay
	gone  bool
}

func run() {
	var mu sync.Mutex
	open := map[string]*tunnel{}
	say := func(format string, a ...any) { mu.Lock(); fmt.Printf(format+"\n", a...); mu.Unlock() }
	in := bufio.NewScanner(os.Stdin)
	for in.Scan() {
		f := strings.SplitN(in.Text(), " ", 3)
		switch {
		case f[0] == "down" && len(f) == 2:
			mu.Lock()
			if t := open[f[1]]; t != nil {
				t.gone = true
				if t.relay != nil {
					go t.relay.close()
				}
				delete(open, f[1])
			}
			mu.Unlock()
		case f[0] == "up" && len(f) == 3:
			id, t := f[1], &tunnel{}
			mu.Lock()
			busy := open[id] != nil
			if !busy {
				open[id] = t
			}
			mu.Unlock()
			if busy {
				continue
			}
			go func() {
				for wait := 2 * time.Second; ; wait = min(wait*2, 30*time.Second) {
					r, name, err := start(f[2])
					mu.Lock()
					gone := t.gone
					if !gone && err == nil {
						t.relay = r
					}
					mu.Unlock()
					if gone {
						if r != nil {
							r.close()
						}
						return
					}
					if err == nil {
						say("%s up %s", id, name)
						<-r.ctx.Done()
						mu.Lock()
						t.relay, gone = nil, t.gone
						mu.Unlock()
						if gone {
							return
						}
						err = fmt.Errorf("the tunnel interface went away")
					}
					say("%s error %s", id, strings.ReplaceAll(err.Error(), "\n", " "))
					time.Sleep(wait) // offline, for one: the server's name can't be looked up
				}
			}()
		}
	}
}

func start(path string) (*relay, string, error) {
	c, err := loadConfig(path)
	if err != nil {
		return nil, "", err
	}
	out, err := newOutbound(c)
	if err != nil {
		return nil, "", err
	}
	dev, name, err := openTun()
	if err != nil {
		out.close()
		return nil, "", err
	}
	r, err := newRelay(dev, out)
	if err != nil {
		dev.Close()
		out.close()
		return nil, "", err
	}
	return r, name, nil
}

func check(c *config) error {
	out, err := newOutbound(c)
	if err != nil {
		return err
	}
	defer out.close()
	h := &http.Client{Timeout: 25 * time.Second, Transport: dohClient(out.dialTCP).Transport}
	ctx, cancel := context.WithTimeout(context.Background(), 25*time.Second)
	defer cancel()
	began := time.Now()
	req, _ := http.NewRequestWithContext(ctx, "GET", "https://1.1.1.1/cdn-cgi/trace", nil)
	resp, err := h.Do(req)
	if err != nil {
		if c.wg != nil {
			if hs, _ := out.(*wgOut).stats(); hs.Unix() <= 0 {
				return fmt.Errorf("the WireGuard server doesn't answer")
			}
		}
		return err
	}
	defer resp.Body.Close()
	took := time.Since(began)
	v := map[string]string{}
	for s := bufio.NewScanner(resp.Body); s.Scan(); {
		k, x, _ := strings.Cut(s.Text(), "=")
		v[k] = x
	}
	if net.ParseIP(v["ip"]) == nil {
		return fmt.Errorf("the connection is being changed on the way")
	}
	fmt.Printf("ip %s\ncountry %s\nms %d\n", v["ip"], v["loc"], took.Milliseconds())
	return nil
}

func main() {
	fail := func(err error) {
		// Never the whole address: it may hold a password.
		s := err.Error()
		if i := strings.LastIndex(s, "/cdn-cgi/trace\": "); i >= 0 {
			s = s[i+len("/cdn-cgi/trace\": "):]
		}
		fmt.Println("error " + s)
		os.Exit(1)
	}
	switch {
	case len(os.Args) == 2 && os.Args[1] == "run":
		run()
	case len(os.Args) == 3 && (os.Args[1] == "parse" || os.Args[1] == "check"):
		c, err := loadConfig(os.Args[2])
		if err != nil {
			fail(err)
		}
		if os.Args[1] == "parse" {
			fmt.Printf("kind %s\nserver %s\n", c.kind(), c.server())
		} else if err := check(c); err != nil {
			fail(err)
		}
	default:
		fmt.Fprintln(os.Stderr, "usage: okasikit-tunnel run | parse <file> | check <file>")
		os.Exit(2)
	}
}
