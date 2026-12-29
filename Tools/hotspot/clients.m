// Who is on the hotspot, from the kernel's neighbour tables and bootpd's leases.
#import "clients.h"
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <net/if_dl.h>
#include <net/route.h>
#include <netinet/in.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/sysctl.h>
#include <sys/types.h>

// bootpd's leases: MAC -> the name the device gave when it asked for an address.
NSString *OKMac(NSString *m) {   // "2:0:5e:10:0:1" -> "02:00:5e:10:00:01"
    NSMutableArray *parts = [NSMutableArray array];
    for (NSString *b in [m.lowercaseString componentsSeparatedByString:@":"]) [parts addObject:b.length == 1 ? [@"0" stringByAppendingString:b] : b];
    return [parts componentsJoinedByString:@":"];
}

static NSDictionary *OKLeaseNames(void) {
    NSString *txt = [NSString stringWithContentsOfFile:@"/var/db/dhcpd_leases" encoding:NSUTF8StringEncoding error:nil];
    NSMutableDictionary *names = [NSMutableDictionary dictionary];
    for (NSString *block in [txt componentsSeparatedByString:@"}"]) {
        NSString *name = nil, *mac = nil;
        for (NSString *raw in [block componentsSeparatedByString:@"\n"]) {
            NSString *line = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([line hasPrefix:@"name="]) name = [line substringFromIndex:5];
            if ([line hasPrefix:@"hw_address=1,"]) mac = OKMac([line substringFromIndex:13]);
        }
        if (name.length && mac) names[mac] = name;
    }
    return names;
}

// Devices on the hotspot: the ARP table's entries on bridge100 (the kernel
// drops one about 20 minutes after the device was last heard from). A device can have more than one. nil: they
// couldn't be read.
NSArray *OKHotspotClients(NSString **ownIP) {
    unsigned idx = if_nametoindex("bridge100");
    NSString *own = nil;
    struct ifaddrs *ifs = NULL;
    if (getifaddrs(&ifs) == 0) {
        for (struct ifaddrs *i = ifs; i; i = i->ifa_next)
            if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET && strcmp(i->ifa_name, "bridge100") == 0)
                own = @(inet_ntoa(((struct sockaddr_in *)i->ifa_addr)->sin_addr));
        freeifaddrs(ifs);
    }
    if (ownIP) *ownIP = own;
    if (!idx || !own) return @[];
    int mib[6] = { CTL_NET, PF_ROUTE, 0, AF_INET, NET_RT_FLAGS, RTF_LLINFO };
    size_t len = 0;
    if (sysctl(mib, 6, NULL, &len, NULL, 0) != 0) return nil;
    len += 4096;   // it may grow meanwhile
    char *buf = malloc(len);
    NSMutableArray *out = [NSMutableArray array];
    if (sysctl(mib, 6, buf, &len, NULL, 0) != 0) out = nil;
    else {
        NSDictionary *names = OKLeaseNames();
        for (char *p = buf; p < buf + len; p += ((struct rt_msghdr *)p)->rtm_msglen) {
            struct rt_msghdr *rtm = (struct rt_msghdr *)p;
            if (rtm->rtm_msglen == 0) break;
            struct sockaddr_in *sin = (struct sockaddr_in *)(rtm + 1);
            size_t sl = sin->sin_len ? (1 + ((sin->sin_len - 1) | (sizeof(uint32_t) - 1))) : sizeof(uint32_t);
            struct sockaddr_dl *sdl = (struct sockaddr_dl *)((char *)sin + sl);
            if (sdl->sdl_family != AF_LINK || sdl->sdl_index != idx || sdl->sdl_alen != 6) continue;
            const unsigned char *m = (const unsigned char *)LLADDR(sdl);
            if (m[0] & 1) continue;   // broadcast / multicast
            NSString *ip = @(inet_ntoa(sin->sin_addr));
            if ([ip isEqual:own]) continue;
            NSString *mac = [NSString stringWithFormat:@"%02x:%02x:%02x:%02x:%02x:%02x", m[0], m[1], m[2], m[3], m[4], m[5]];
            [out addObject:@{ @"ip": ip, @"mac": mac, @"name": names[mac] ?: @"", @"expire": @(rtm->rtm_rmx.rmx_expire) }];
        }
    }
    free(buf);
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"ip"] compare:b[@"ip"] options:NSNumericSearch];
    }];
    return out;
}

NSDictionary<NSString *, NSArray *> *OKHotspotIPv6(void) {
    unsigned idx = if_nametoindex("bridge100");
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    int mib[6] = { CTL_NET, PF_ROUTE, 0, AF_INET6, NET_RT_FLAGS, RTF_LLINFO };
    size_t len = 0;
    if (!idx) return out;
    if (sysctl(mib, 6, NULL, &len, NULL, 0) != 0) return nil;
    // The phone's own addresses are in there too.
    unsigned char own[6] = { 0 };
    struct ifaddrs *ifs = NULL;
    if (getifaddrs(&ifs) == 0) {
        for (struct ifaddrs *i = ifs; i; i = i->ifa_next) {
            if (!i->ifa_addr || i->ifa_addr->sa_family != AF_LINK || strcmp(i->ifa_name, "bridge100")) continue;
            struct sockaddr_dl *l = (struct sockaddr_dl *)i->ifa_addr;
            if (l->sdl_alen == 6) memcpy(own, LLADDR(l), 6);
        }
        freeifaddrs(ifs);
    }
    len += 4096;   // it may grow meanwhile
    char *buf = malloc(len);
    if (sysctl(mib, 6, buf, &len, NULL, 0) != 0) out = nil;
    else
        for (char *p = buf; p + sizeof(struct rt_msghdr) <= buf + len; p += ((struct rt_msghdr *)p)->rtm_msglen) {
            struct rt_msghdr *rtm = (struct rt_msghdr *)p;
            if (rtm->rtm_msglen == 0) break;
            struct sockaddr_in6 *sin = (struct sockaddr_in6 *)(rtm + 1);
            struct sockaddr_dl *sdl = (struct sockaddr_dl *)((char *)sin + (1 + ((sin->sin6_len - 1) | (sizeof(uint32_t) - 1))));
            if (sin->sin6_family != AF_INET6 || sdl->sdl_family != AF_LINK || sdl->sdl_index != idx || sdl->sdl_alen != 6) continue;
            if (IN6_IS_ADDR_LINKLOCAL(&sin->sin6_addr) || IN6_IS_ADDR_MULTICAST(&sin->sin6_addr)) continue;
            const unsigned char *m = (const unsigned char *)LLADDR(sdl);
            if (m[0] & 1 || !memcmp(m, own, 6)) continue;
            char a[INET6_ADDRSTRLEN] = "";
            inet_ntop(AF_INET6, &sin->sin6_addr, a, sizeof a);
            NSString *mac = [NSString stringWithFormat:@"%02x:%02x:%02x:%02x:%02x:%02x", m[0], m[1], m[2], m[3], m[4], m[5]];
            out[mac] = [out[mac] ?: @[] arrayByAddingObject:@(a)];
        }
    free(buf);
    return out;
}
