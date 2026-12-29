package main

import (
	"fmt"
	"net"
	"net/netip"
	"os"
	"unsafe"

	"golang.org/x/net/route"
	"golang.org/x/sys/unix"
	"golang.zx2c4.com/wireguard/tun"
)

// struct ifaliasreq
type aliasReq struct {
	name            [unix.IFNAMSIZ]byte
	addr, dst, mask unix.RawSockaddrInet4
}

func inet4(a [4]byte) unix.RawSockaddrInet4 {
	return unix.RawSockaddrInet4{Len: unix.SizeofSockaddrInet4, Family: unix.AF_INET, Addr: a}
}

// A new utun interface with an address and its own default route, which only traffic sent to this very
// interface takes. IPv4 only on the phone's side; what's reached through it can still be IPv6.
func openTun() (tun.Device, string, error) { // the string: interface, its address, the other end's
	dev, err := tun.CreateTUN("utun", tunMTU)
	if err != nil {
		return nil, "", fmt.Errorf("no tunnel interface: %w", err)
	}
	name, _ := dev.Name()
	i, err := net.InterfaceByName(name)
	if err == nil {
		name, err = setUp(name, i.Index)
	}
	if err != nil {
		dev.Close()
		return nil, "", fmt.Errorf("%s: %w", name, err)
	}
	go func() {
		for range dev.Events() {
		}
	}()
	return dev, name, nil
}

func setUp(name string, index int) (string, error) {
	s, err := unix.Socket(unix.AF_INET, unix.SOCK_DGRAM, 0)
	if err != nil {
		return name, err
	}
	defer unix.Close(s)
	// 198.18.0.0/15 is set aside for tests, so it's on no real network.
	me, peer := [4]byte{198, 18, byte(index), 1}, [4]byte{198, 18, byte(index), 2}
	r := aliasReq{addr: inet4(me), dst: inet4(peer), mask: inet4([4]byte{255, 255, 255, 255})}
	copy(r.name[:], name)
	if _, _, e := unix.Syscall(unix.SYS_IOCTL, uintptr(s), unix.SIOCAIFADDR, uintptr(unsafe.Pointer(&r))); e != 0 {
		return name, fmt.Errorf("address: %w", e)
	}
	m := route.RouteMessage{
		Version: unix.RTM_VERSION, Type: unix.RTM_ADD, Index: index, ID: uintptr(os.Getpid()), Seq: 1,
		Flags: unix.RTF_UP | unix.RTF_GATEWAY | unix.RTF_STATIC | unix.RTF_IFSCOPE,
		Addrs: []route.Addr{unix.RTAX_DST: &route.Inet4Addr{}, unix.RTAX_GATEWAY: &route.Inet4Addr{IP: peer}, unix.RTAX_NETMASK: &route.Inet4Addr{}},
	}
	b, err := m.Marshal()
	if err != nil {
		return name, err
	}
	rs, err := unix.Socket(unix.AF_ROUTE, unix.SOCK_RAW, unix.AF_UNSPEC)
	if err != nil {
		return name, err
	}
	defer unix.Close(rs)
	if _, err = unix.Write(rs, b); err != nil && err != unix.EEXIST {
		return name, fmt.Errorf("route: %w", err)
	}
	return fmt.Sprintf("%s %s %s", name, netip.AddrFrom4(me), netip.AddrFrom4(peer)), nil
}
