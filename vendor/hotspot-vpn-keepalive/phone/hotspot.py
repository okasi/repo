# Shared helpers: find the Personal Hotspot bridge interface and its IPv4 network.
# The interface name is bridge100 on every iOS version seen so far; override with HOTSPOT_IF.
import fcntl, ipaddress, os, select, socket, struct, time

IFACE = os.environ.get('HOTSPOT_IF', 'bridge100')
SIOCGIFADDR = 0xc0206921     # Darwin: _IOWR('i', 33, struct ifreq)
SIOCGIFNETMASK = 0xc0206925  # Darwin: _IOWR('i', 37, struct ifreq)


def exists():
    try:
        return any(n == IFACE for _, n in socket.if_nameindex())
    except Exception:
        return False


class Changes:
    """Waits for an IPv4 address to come or go on any interface (kernel events), so nobody has to look every few seconds."""

    def __init__(self):
        self.s = None
        try:
            s = socket.socket(32, socket.SOCK_RAW, 1)                     # PF_SYSTEM, SYSPROTO_EVENT
            fcntl.ioctl(s.fileno(), 0x800c6502, struct.pack('III', 1, 1, 1))  # SIOCSKEVFILT: Apple, network, IPv4
            s.setblocking(False)
            self.s = s
        except Exception:
            pass

    def wait(self, seconds, blind):
        """Returns after a change, or after `seconds`; after `blind` seconds if the kernel's events can't be had."""
        if self.s is None:
            time.sleep(blind)
            return
        if not select.select([self.s], [], [], seconds)[0]:
            return
        time.sleep(1)   # several come at once
        try:
            while self.s.recv(4096):
                pass
        except BlockingIOError:
            pass
        except OSError:
            self.s = None


def _ioctl_addr(req):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    try:
        r = fcntl.ioctl(s.fileno(), req, struct.pack('16s16x', IFACE.encode()))
    finally:
        s.close()
    return socket.inet_ntoa(r[20:24])


def address():
    """IPv4 address of the hotspot interface (the phone's gateway address), or None."""
    try:
        return _ioctl_addr(SIOCGIFADDR)
    except Exception:
        return None


def network():
    """ipaddress.IPv4Network of the hotspot interface, or None while the hotspot is off."""
    try:
        return ipaddress.ip_network('%s/%s' % (_ioctl_addr(SIOCGIFADDR), _ioctl_addr(SIOCGIFNETMASK)), strict=False)
    except Exception:
        return None
