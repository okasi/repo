package main

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"time"

	"golang.zx2c4.com/wireguard/tun"
	"gvisor.dev/gvisor/pkg/buffer"
	"gvisor.dev/gvisor/pkg/tcpip"
	"gvisor.dev/gvisor/pkg/tcpip/adapters/gonet"
	"gvisor.dev/gvisor/pkg/tcpip/header"
	"gvisor.dev/gvisor/pkg/tcpip/link/channel"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv4"
	"gvisor.dev/gvisor/pkg/tcpip/network/ipv6"
	"gvisor.dev/gvisor/pkg/tcpip/stack"
	"gvisor.dev/gvisor/pkg/tcpip/transport/tcp"
	"gvisor.dev/gvisor/pkg/tcpip/transport/udp"
	"gvisor.dev/gvisor/pkg/waiter"
)

const (
	tunMTU = 1400
)

var udpIdle = 60 * time.Second

// Answers every connection that comes out of the tunnel interface, whatever address it's for, and carries
// it on through the outbound.
type relay struct {
	dev  tun.Device
	out  outbound
	st   *stack.Stack
	link *channel.Endpoint
	ctx  context.Context
	stop context.CancelFunc
	once sync.Once
}

func newRelay(dev tun.Device, out outbound) (*relay, error) {
	r := &relay{dev: dev, out: out, link: channel.New(1024, tunMTU, "")}
	r.ctx, r.stop = context.WithCancel(context.Background())
	r.st = stack.New(stack.Options{
		NetworkProtocols:   []stack.NetworkProtocolFactory{ipv4.NewProtocol, ipv6.NewProtocol},
		TransportProtocols: []stack.TransportProtocolFactory{tcp.NewProtocol, udp.NewProtocol},
	})
	if e := r.st.CreateNIC(1, r.link); e != nil {
		return nil, errors.New(e.String())
	}
	r.st.SetPromiscuousMode(1, true)
	r.st.SetSpoofing(1, true)
	r.st.SetRouteTable([]tcpip.Route{{Destination: header.IPv4EmptySubnet, NIC: 1}, {Destination: header.IPv6EmptySubnet, NIC: 1}})
	// Small windows: this runs on a phone, once per container.
	r.st.SetTransportProtocolOption(tcp.ProtocolNumber, &tcpip.TCPReceiveBufferSizeRangeOption{Min: 4 << 10, Default: 128 << 10, Max: 512 << 10})
	r.st.SetTransportProtocolOption(tcp.ProtocolNumber, &tcpip.TCPSendBufferSizeRangeOption{Min: 4 << 10, Default: 128 << 10, Max: 512 << 10})
	sack := tcpip.TCPSACKEnabled(true)
	r.st.SetTransportProtocolOption(tcp.ProtocolNumber, &sack)
	r.st.SetTransportProtocolHandler(tcp.ProtocolNumber, tcp.NewForwarder(r.st, 0, 512, r.tcp).HandlePacket)
	r.st.SetTransportProtocolHandler(udp.ProtocolNumber, udp.NewForwarder(r.st, r.udp).HandlePacket)
	go r.fromPhone()
	go r.toPhone()
	return r, nil
}

func (r *relay) close() {
	r.once.Do(func() {
		r.stop()
		r.dev.Close()
		r.out.close()
		r.st.Close()
	})
}

func (r *relay) fromPhone() {
	const off = 4 // utun's address family
	buf, sizes := [][]byte{make([]byte, off+65535)}, []int{0}
	for {
		n, err := r.dev.Read(buf, sizes, off)
		if err != nil {
			r.close()
			return
		}
		if n == 0 || sizes[0] == 0 {
			continue
		}
		p := buf[0][off : off+sizes[0]]
		proto := header.IPv4ProtocolNumber
		if p[0]>>4 == 6 {
			proto = header.IPv6ProtocolNumber
		}
		pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(p)})
		r.link.InjectInbound(proto, pkt)
		pkt.DecRef()
	}
}

func (r *relay) toPhone() {
	const off = 4
	buf := make([]byte, off+65535)
	for {
		pkt := r.link.ReadContext(r.ctx)
		if pkt == nil {
			return
		}
		n := off
		for _, s := range pkt.AsSlices() {
			n += copy(buf[n:], s)
		}
		pkt.DecRef()
		if _, err := r.dev.Write([][]byte{buf[:n]}, off); err != nil && r.ctx.Err() != nil {
			return
		}
	}
}

func target(id stack.TransportEndpointID) netip.AddrPort {
	a, _ := netip.AddrFromSlice(id.LocalAddress.AsSlice())
	return netip.AddrPortFrom(a.Unmap(), id.LocalPort)
}

func (r *relay) tcp(req *tcp.ForwarderRequest) {
	to := target(req.ID())
	dns := to.Port() == 53
	var up net.Conn
	if !dns {
		if to.Addr().Is6() && !r.out.ipv6() {
			req.Complete(true)
			return
		}
		// The other end first, so an app sees a refused connection as refused.
		var err error
		if up, err = r.out.dialTCP(r.ctx, to); err != nil {
			req.Complete(true)
			return
		}
	}
	var wq waiter.Queue
	ep, e := req.CreateEndpoint(&wq)
	if e != nil {
		req.Complete(true)
		if up != nil {
			up.Close()
		}
		return
	}
	req.Complete(false)
	ep.SocketOptions().SetKeepAlive(true)
	c := gonet.NewTCPConn(&wq, ep)
	if dns {
		defer c.Close()
		for {
			c.SetDeadline(time.Now().Add(30 * time.Second))
			q, err := readDNS(c)
			if err != nil {
				return
			}
			a := answerDNS(r.out, q)
			if a == nil {
				return
			}
			if _, err := c.Write(append([]byte{byte(len(a) >> 8), byte(len(a))}, a...)); err != nil {
				return
			}
		}
	}
	splice(c, up)
}

type halfCloser interface{ CloseWrite() error }

// Both directions, each closed when its sender is done.
func splice(a, b net.Conn) {
	var wg sync.WaitGroup
	one := func(dst, src net.Conn) {
		defer wg.Done()
		buf := make([]byte, 32<<10)
		_, err := io.CopyBuffer(struct{ io.Writer }{dst}, struct{ io.Reader }{src}, buf)
		h, ok := dst.(halfCloser)
		if err == nil && ok && h.CloseWrite() == nil {
			return
		}
		a.Close()
		b.Close()
	}
	wg.Add(2)
	go one(a, b)
	one(b, a)
	wg.Wait()
	a.Close()
	b.Close()
}

func (r *relay) udp(req *udp.ForwarderRequest) {
	to := target(req.ID())
	if to.Addr().Is6() && !r.out.ipv6() && to.Port() != 53 {
		return
	}
	var wq waiter.Queue
	ep, e := req.CreateEndpoint(&wq)
	if e != nil {
		return
	}
	c := gonet.NewUDPConn(&wq, ep)
	if to.Port() == 53 {
		go func() {
			defer c.Close()
			buf := make([]byte, 4096)
			for {
				c.SetReadDeadline(time.Now().Add(15 * time.Second))
				n, err := c.Read(buf)
				if err != nil {
					return
				}
				q := append([]byte(nil), buf[:n]...)
				go func() {
					if a := fitUDP(answerDNS(r.out, q), 1232); a != nil {
						c.Write(a)
					}
				}()
			}
		}()
		return
	}
	go func() {
		defer c.Close()
		up, err := r.out.dialUDP(r.ctx, to)
		if err != nil {
			return // QUIC and the like: apps then use TCP
		}
		defer up.Close()
		// Idle when neither side sends: a stream may well go one way only.
		var last atomic.Int64
		last.Store(time.Now().UnixNano())
		one := func(dst, src net.Conn) {
			buf := make([]byte, 65535)
			for {
				until := time.Unix(0, last.Load()).Add(udpIdle)
				src.SetReadDeadline(until)
				n, err := src.Read(buf)
				if err != nil {
					var t net.Error
					if errors.As(err, &t) && t.Timeout() && time.Unix(0, last.Load()).Add(udpIdle).After(until) {
						continue
					}
					break
				}
				last.Store(time.Now().UnixNano())
				if _, err := dst.Write(buf[:n]); err != nil {
					break
				}
			}
			c.Close()
			up.Close()
		}
		go one(c, up)
		one(up, c)
	}()
}
