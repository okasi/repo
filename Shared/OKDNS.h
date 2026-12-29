// The Private DNS choices, for the pane and okctl.
#pragma once
#import <Foundation/Foundation.h>

#define OK_DNS_PATH           @"/var/jb/var/mobile/Library/OkasiKit/dns.plist"   // okctl's last result, for the pane
#define OK_NOTIFY_DNS_CHECK   "com.okasi.okasikit/dns-check"
#define OK_NOTIFY_DNS_CHANGED "com.okasi.okasikit/dns-changed"

// "url" is an https:// (DNS over HTTPS) or tls:// (DNS over TLS) address, the two
// kinds iOS speaks itself. The IP addresses save looking the resolver up first.
static inline NSArray<NSDictionary *> *OKDNSProviders(void) {
    return @[
        @{ @"id": @"system", @"name": @"Automatic", @"detail": @"The DNS of the network you're on" },
        @{ @"id": @"adguard", @"name": @"AdGuard DNS", @"detail": @"Blocks ads and trackers", @"ads": @YES,
           @"url": @"https://dns.adguard-dns.com/dns-query", @"ips": @[ @"94.140.14.14", @"94.140.15.15", @"2a10:50c0::ad1:ff", @"2a10:50c0::ad2:ff" ] },
        @{ @"id": @"controld", @"name": @"Control D", @"detail": @"Blocks ads, trackers and malware", @"ads": @YES,
           @"url": @"https://freedns.controld.com/p2", @"ips": @[ @"76.76.2.2", @"76.76.10.2", @"2606:1a40::2", @"2606:1a40:1::2" ] },
        @{ @"id": @"cloudflare", @"name": @"Cloudflare Security", @"detail": @"Blocks malware and phishing",
           @"url": @"https://security.cloudflare-dns.com/dns-query", @"ips": @[ @"1.1.1.2", @"1.0.0.2", @"2606:4700:4700::1112", @"2606:4700:4700::1002" ] },
        @{ @"id": @"cleanbrowsing", @"name": @"CleanBrowsing Security", @"detail": @"Blocks malware and phishing",
           @"url": @"tls://security-filter-dns.cleanbrowsing.org", @"ips": @[ @"185.228.168.9", @"185.228.169.9", @"2a0d:2a00:1::2", @"2a0d:2a00:2::2" ] },
        @{ @"id": @"alidns", @"name": @"AliDNS", @"detail": @"Encrypted, without blocking",
           @"url": @"https://dns.alidns.com/dns-query", @"ips": @[ @"223.5.5.5", @"223.6.6.6", @"2400:3200::1", @"2400:3200:baba::1" ] },
        @{ @"id": @"custom", @"name": @"Custom", @"detail": @"Your own resolver, such as NextDNS" },
    ];
}

static inline NSDictionary *OKDNSProvider(NSString *pid) {
    for (NSDictionary *p in OKDNSProviders()) if ([p[@"id"] isEqual:pid]) return p;
    return nil;
}

// What was typed as the custom resolver, as an https:// or tls:// address; nil if it's neither.
// A plain host name means DNS over TLS, as in Android's Private DNS.
static inline NSURL *OKDNSCustomURL(NSString *text) {
    NSString *t = [[text isKindOfClass:NSString.class] ? text : @"" stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!t.length) return nil;
    if ([t rangeOfString:@"://"].location == NSNotFound) t = [([t containsString:@"/"] ? @"https://" : @"tls://") stringByAppendingString:t];
    NSURL *u = [NSURL URLWithString:t];
    NSString *scheme = u.scheme.lowercaseString;
    if (![u.host containsString:@"."] && ![u.host containsString:@":"]) return nil;
    if ([scheme isEqual:@"https"]) return u;
    // iOS's DNS over TLS takes a host name only.
    return [scheme isEqual:@"tls"] && !u.port ? u : nil;
}
