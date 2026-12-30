// Share Private Relay: a SOCKS5 and HTTP proxy whose connections leave through iCloud Private Relay.
//
// iOS decides per connection: Safari's go through the relay, an app's encrypted ones don't. So each connection is
// opened in Safari's name, by iOS's own networking; the relay's tokens and protocol stay iOS's business. One that
// iOS wouldn't send through the relay isn't opened at all, or it would show the phone's own address.
//
// okctl starts it (Remote Access → Share Private Relay). It listens on the phone's own address, where Tailscale and
// USB deliver, and on the local network when that's allowed too. Everybody needs the password: other apps on the
// phone reach this port as well. It runs as mobile, and logs neither who connects where nor how often.
//
// usage: okasikit-relay local|lan [port]
#import <Foundation/Foundation.h>
#import <Network/Network.h>
#include <arpa/inet.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <notify.h>
#include <signal.h>
#include "../../Shared/OKPrefs.h"
#include "../../Shared/OKRelay.h"

#define WEAK __attribute__((weak_import))
extern void nw_parameters_set_source_application_by_bundle_id(nw_parameters_t, const char *) WEAK;
extern void nw_parameters_set_privacy_proxy_fail_closed(nw_parameters_t, bool) WEAK;
extern NSObject *nw_path_create_evaluator_for_endpoint(nw_endpoint_t, nw_parameters_t) WEAK NS_RETURNS_RETAINED;
extern nw_path_t nw_path_evaluator_copy_path(NSObject *) WEAK NS_RETURNS_RETAINED;
extern NSObject *nw_path_copy_proxy_configs(nw_path_t) WEAK NS_RETURNS_RETAINED;   // an nw_array, nil: straight there
extern size_t nw_array_get_count(NSObject *) WEAK;
extern NSObject *nw_array_get_object_at_index(NSObject *, size_t) WEAK;
extern bool nw_proxy_config_is_privacy_proxy(NSObject *) WEAK;
extern int IOPMAssertionCreateWithName(CFStringRef type, uint32_t level, CFStringRef name, uint32_t *assertion);
extern int IOPMAssertionRelease(uint32_t assertion);

#define MAX_OPEN   256
#define MAX_HEAD   16384
#define HEAD_TIME  15         // s for a client to log in and say where to
#define DIAL_TIME  20
#define IDLE_TIME  600        // s without traffic until a connection is closed
#define AWAKE_TIME 60         // s after the last traffic that the phone is kept from sleeping
#define PIECE      262144

static void RLog(NSString *fmt, ...) NS_FORMAT_FUNCTION(1, 2);
static void RLog(NSString *fmt, ...) {
    va_list ap; va_start(ap, fmt);
    NSString *m = [[NSString alloc] initWithFormat:fmt arguments:ap];
    va_end(ap);
    char when[32]; time_t t = time(NULL); struct tm tm;
    strftime(when, sizeof when, "%Y-%m-%d %H:%M:%S", localtime_r(&t, &tm));
    fprintf(stderr, "%s %s\n", when, m.UTF8String);
}
static double RNow(void) { return clock_gettime_nsec_np(CLOCK_MONOTONIC) / 1e9; }

#pragma mark - The relay

static nw_parameters_t RParameters(void) {
    nw_parameters_t p = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, ^(nw_protocol_options_t o) { nw_tcp_options_set_no_delay(o, true); });
    nw_parameters_set_source_application_by_bundle_id(p, "com.apple.mobilesafari");
    nw_parameters_set_privacy_proxy_fail_closed(p, true);
    return p;
}

// Asked before anything is sent. A proxy from the Wi-Fi settings doesn't count.
static BOOL RRelayed(nw_endpoint_t e, nw_parameters_t p) {
    NSObject *v = nw_path_create_evaluator_for_endpoint(e, p);
    nw_path_t path = v ? nw_path_evaluator_copy_path(v) : nil;
    NSObject *proxies = path ? nw_path_copy_proxy_configs(path) : nil;
    size_t n = proxies ? nw_array_get_count(proxies) : 0;
    for (size_t i = 0; i < n; i++) if (!nw_proxy_config_is_privacy_proxy(nw_array_get_object_at_index(proxies, i))) return NO;
    return n > 0;
}

static void RCheckRelay(void) {   // on gState
    static int was = -1;
    BOOL is = RRelayed(nw_endpoint_create_host("www.apple.com", "443"), RParameters());
    if (is == was) return;
    was = is;
    RLog(is ? @"Private Relay is available" : @"Private Relay isn't available: connections are refused");
    [@{ @"available": @(is) } writeToFile:OK_RELAY_PATH atomically:YES];
}

// This phone, its networks and names only they know. iOS would go there directly.
static BOOL RPrivate4(uint32_t a) {   // host order
    return a >> 24 == 0 || a >> 24 == 10 || a >> 24 == 127 || a >> 16 == 0xA9FE || a >> 20 == 0xAC1 || a >> 16 == 0xC0A8 || a >> 22 == 0x191 || a >> 28 >= 14;
}
static BOOL RPrivate(NSString *host) {
    struct in_addr a; struct in6_addr b;
    while ([host hasSuffix:@"."]) host = [host substringToIndex:host.length - 1];
    if (inet_aton(host.UTF8String, &a)) return RPrivate4(ntohl(a.s_addr));   // also "127.1" and "2130706433"
    if (inet_pton(AF_INET6, host.UTF8String, &b) == 1) {
        if (IN6_IS_ADDR_V4MAPPED(&b) || IN6_IS_ADDR_V4COMPAT(&b)) return YES;
        return (b.s6_addr[0] & 0xE0) != 0x20;   // everything public is in 2000::/3
    }
    NSString *h = host.lowercaseString;
    if (![h containsString:@"."] || [h containsString:@":"] || [h containsString:@"%"]) return YES;
    for (NSString *s in @[ @".local", @".localhost", @".lan", @".internal", @".home.arpa" ]) if ([h hasSuffix:s]) return YES;
    return NO;
}

#pragma mark - The password

@interface RTries : NSObject
@property int n;
@property double until, last;
@end
@implementation RTries
@end

static dispatch_queue_t gAuth;   // one try at a time
static NSString *gIs, *gStored;
static NSData *gKnown;           // the right password, once seen: PBKDF2 for every connection would take 0.1 s each
static uint8_t gKey[32];
static NSMutableDictionary<NSString *, RTries *> *gTries;

static BOOL RCheckPassword(NSString *password, NSString *peer) {   // on gAuth
    NSData *p = [password dataUsingEncoding:NSUTF8StringEncoding];
    if (!p.length || p.length > 256 || !gStored.length) return NO;
    NSMutableData *mac = [NSMutableData dataWithLength:32];
    CCHmac(kCCHmacAlgSHA256, gKey, sizeof gKey, p.bytes, p.length, mac.mutableBytes);
    if (gKnown && timingsafe_bcmp(gKnown.bytes, mac.bytes, 32) == 0) return YES;
    double now = RNow();
    for (NSString *k in gTries.allKeys) if (now - gTries[k].last > 7200) [gTries removeObjectForKey:k];
    RTries *t = gTries[peer];
    if (t.until > now) return NO;
    if (OKDashCheck(password, gStored)) { gKnown = mac; [gTries removeObjectForKey:peer]; return YES; }
    if (!t) t = gTries[peer] = [RTries new];
    t.last = now;
    if (++t.n >= 5) {
        double pause = MIN(900, 30 * pow(2, t.n - 5));
        t.until = now + pause;
        RLog(@"%d wrong passwords from %@: locked for %.0f s", t.n, peer, pause);
    }
    return NO;
}

#pragma mark - Connections

@class RTunnel;
static dispatch_queue_t gState;                 // gOpen, the timer and the assertion
static NSMutableSet<RTunnel *> *gOpen;
static dispatch_source_t gTimer;
static uint32_t gAwake;

@interface RTunnel : NSObject
- (instancetype)initWithClient:(nw_connection_t)c;
- (void)close;
@property (readonly) double last;
@end

static void RTidy(void) {   // on gState, once a minute while connections are open
    double now = RNow(), last = 0;
    for (RTunnel *t in gOpen.allObjects) { double l = t.last; if (now - l > IDLE_TIME) [t close]; else last = MAX(last, l); }
    BOOL awake = gOpen.count && now - last < AWAKE_TIME;
    if (awake && !gAwake) { if (IOPMAssertionCreateWithName(CFSTR("PreventUserIdleSystemSleep"), 255, CFSTR("OkasiKit: Share Private Relay"), &gAwake)) gAwake = 0; }
    else if (!awake && gAwake) { IOPMAssertionRelease(gAwake); gAwake = 0; }
    if (gOpen.count && !gTimer) {
        gTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gState);
        dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, 60 * NSEC_PER_SEC), 60 * NSEC_PER_SEC, 5 * NSEC_PER_SEC);
        dispatch_source_set_event_handler(gTimer, ^{ RTidy(); });
        dispatch_resume(gTimer);
    } else if (!gOpen.count && !gAwake && gTimer) { dispatch_source_cancel(gTimer); gTimer = nil; }
}

// Which of the phone's interfaces a client came in on. The cellular one never counts as local network.
static BOOL RLocalInterface(nw_connection_t c) {
    nw_path_t path = nw_connection_copy_current_path(c);
    nw_endpoint_t at = path ? nw_path_copy_effective_local_endpoint(path) : nil;
    const struct sockaddr *sa = at && nw_endpoint_get_type(at) == nw_endpoint_type_address ? nw_endpoint_get_address(at) : NULL;
    struct ifaddrs *all, *i;
    if (!sa || sa->sa_family != AF_INET || getifaddrs(&all) != 0) return NO;
    BOOL ok = NO;
    for (i = all; i; i = i->ifa_next)
        if (i->ifa_addr && i->ifa_addr->sa_family == AF_INET && ((struct sockaddr_in *)i->ifa_addr)->sin_addr.s_addr == ((const struct sockaddr_in *)sa)->sin_addr.s_addr
            && (!strncmp(i->ifa_name, "lo", 2) || !strncmp(i->ifa_name, "en", 2) || !strncmp(i->ifa_name, "bridge", 6))) ok = YES;
    freeifaddrs(all);
    return ok;
}

typedef NS_ENUM(int, RStep) { RHello, RLogin, RRequest, RBusy };
typedef NS_ENUM(int, RAnswer) { ROK = 0, RFailed = 1, RNotAllowed = 2, RUnreachable = 4, RRefused = 5, RNoCommand = 7, RNoAddress = 8 };   // SOCKS5's numbers

@implementation RTunnel {
    nw_connection_t _client, _remote;
    dispatch_queue_t _q;
    NSMutableData *_in;
    NSString *_peer;
    RStep _step;
    BOOL _http, _plain, _closed, _dialed, _open;
    unsigned long long _body;   // _plain: what is left of the request's body
    int _ended;
    _Atomic double _last;
}
- (double)last { return _last; }

- (instancetype)initWithClient:(nw_connection_t)c {
    if (!(self = [super init])) return nil;
    _client = c; _in = [NSMutableData data]; _last = RNow();
    _q = dispatch_queue_create("com.okasi.okasikit.relay.connection", DISPATCH_QUEUE_SERIAL);
    nw_endpoint_t e = nw_connection_copy_endpoint(c);
    _peer = @((nw_endpoint_get_type(e) == nw_endpoint_type_address ? nw_endpoint_get_hostname(e) : NULL) ?: "?");
    nw_connection_set_queue(c, _q);
    __weak RTunnel *weak = self;
    nw_connection_set_state_changed_handler(c, ^(nw_connection_state_t s, nw_error_t err) {
        RTunnel *t = weak;
        if (s == nw_connection_state_ready) { if (t && RLocalInterface(t->_client)) [t read]; else [t close]; }
        else if (s == nw_connection_state_failed || s == nw_connection_state_waiting) [t close];
    });
    nw_connection_start(c);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, HEAD_TIME * NSEC_PER_SEC), _q, ^{ RTunnel *t = weak; if (t && !t->_dialed) [t close]; });
    return self;
}

- (void)close {
    dispatch_async(_q, ^{
        if (self->_closed) return;
        self->_closed = YES;
        nw_connection_cancel(self->_client);
        if (self->_remote) nw_connection_cancel(self->_remote);
        dispatch_async(gState, ^{ [gOpen removeObject:self]; });
    });
}

- (void)send:(NSData *)d then:(void (^)(void))then {
    dispatch_data_t b = dispatch_data_create(d.bytes, d.length, nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT);
    nw_connection_send(_client, b, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t e) { if (e) [self close]; else if (then) then(); });
}
- (void)sendText:(NSString *)s then:(void (^)(void))then { [self send:[s dataUsingEncoding:NSUTF8StringEncoding] then:then]; }

- (void)read {
    if (_closed) return;
    nw_connection_receive(_client, 1, MAX_HEAD, ^(dispatch_data_t d, nw_content_context_t x, bool fin, nw_error_t e) {
        if (d) [self->_in appendData:(NSData *)d];
        if (e || !d || self->_in.length > MAX_HEAD) [self close]; else [self parse];   // done sending isn't gone: it still waits for the answer
    });
}

// Goes on for as long as whole messages are there; what is left when the destination is known is for it.
- (void)parse {
    while (!_closed && _step != RBusy) {
        const uint8_t *b = _in.bytes; NSUInteger n = _in.length;
        if (!n) break;
        if (_step == RHello && b[0] != 5) { if (![self parseHTTP]) break; continue; }
        if (_step == RHello) {
            if (n < 2 || n < 2u + b[1]) break;
            BOOL password = memchr(b + 2, 2, b[1]) != NULL;
            [self eat:2 + b[1]];
            [self send:[NSData dataWithBytes:(uint8_t[]){ 5, password ? 2 : 0xFF } length:2] then:password ? nil : ^{ [self close]; }];
            _step = password ? RLogin : RBusy;
        } else if (_step == RLogin) {
            if (n < 2 || n < 3u + b[1] || n < 3u + b[1] + b[2 + b[1]]) break;
            if (b[0] != 1) { [self close]; return; }
            NSString *pw = [[NSString alloc] initWithBytes:b + 3 + b[1] length:b[2 + b[1]] encoding:NSUTF8StringEncoding];   // any user name will do
            [self eat:3u + b[1] + b[2 + b[1]]];
            [self check:pw then:^(BOOL ok) {
                [self send:[NSData dataWithBytes:(uint8_t[]){ 1, !ok } length:2] then:ok ? nil : ^{ [self close]; }];
                if (ok) { self->_step = RRequest; [self parse]; }
            }];
        } else {
            NSUInteger size = n < 5 ? 0 : b[3] == 1 ? 10 : b[3] == 4 ? 22 : b[3] == 3 ? 7u + b[4] : 5;
            if (!size || n < size) break;
            if (b[0] != 5) { [self close]; return; }
            char a[INET6_ADDRSTRLEN] = "";
            NSString *host = nil;
            if (b[3] == 3) host = [[NSString alloc] initWithBytes:b + 5 length:b[4] encoding:NSASCIIStringEncoding];
            else if (b[3] == 1 || b[3] == 4) host = @(inet_ntop(b[3] == 1 ? AF_INET : AF_INET6, b + 4, a, sizeof a) ?: "");
            int command = b[1], port = b[size - 2] << 8 | b[size - 1];
            [self eat:size];
            _step = RBusy;
            if (command != 1) [self answer:RNoCommand];   // UDP and listening: no
            else if (!host) [self answer:RNoAddress];
            else [self dial:host port:port];
        }
    }
    if (!_closed && _step != RBusy) [self read];
}

- (void)eat:(NSUInteger)n { [_in replaceBytesInRange:NSMakeRange(0, n) withBytes:NULL length:0]; }

- (void)check:(NSString *)password then:(void (^)(BOOL))then {
    _step = RBusy;
    dispatch_async(gAuth, ^{ @autoreleasepool {
        BOOL ok = password && RCheckPassword(password, self->_peer);
        dispatch_async(self->_q, ^{ if (!self->_closed) then(ok); });
    } });
}

- (BOOL)parseHTTP {   // NO: not all of it is here yet
    const uint8_t c = *(const uint8_t *)_in.bytes;
    if (c < 'A' || c > 'Z') { [self close]; return NO; }
    NSRange end = [_in rangeOfData:[NSData dataWithBytes:"\r\n\r\n" length:4] options:0 range:NSMakeRange(0, _in.length)];
    if (end.location == NSNotFound) return NO;
    NSString *head = [[NSString alloc] initWithData:[_in subdataWithRange:NSMakeRange(0, end.location)] encoding:NSISOLatin1StringEncoding];
    [self eat:NSMaxRange(end)];
    _http = YES;
    _step = RBusy;
    NSArray<NSString *> *lines = [head componentsSeparatedByString:@"\r\n"], *first = [lines[0] componentsSeparatedByString:@" "];
    NSString *password = nil, *to = first.count == 3 ? first[1] : @"", *bad = nil;
    NSMutableData *request = nil;
    if ([lines[0] rangeOfCharacterFromSet:NSCharacterSet.controlCharacterSet].location != NSNotFound) bad = @"400 Bad Request";
    else if (first.count == 3 && [to.lowercaseString hasPrefix:@"http://"] && ![first[0] isEqual:@"CONNECT"]) {
        // A page without encryption: asked for here, not through a tunnel. One request per connection, as the next
        // one may be for another website, and has the password in it.
        NSString *rest = [to substringFromIndex:7];
        NSUInteger end = [rest rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"/?#"]].location;
        NSString *path = end == NSNotFound ? @"/" : [rest substringFromIndex:end];
        if (![path hasPrefix:@"/"]) path = [@"/" stringByAppendingString:path];
        to = end == NSNotFound ? rest : [rest substringToIndex:end];
        NSUInteger at = [to rangeOfString:@"@" options:NSBackwardsSearch].location;
        if (at != NSNotFound) to = [to substringFromIndex:at + 1];
        NSUInteger port = [to rangeOfString:@":" options:NSBackwardsSearch].location;
        if (port == NSNotFound || [to hasSuffix:@"]"]) to = [to stringByAppendingString:@":80"];
        NSMutableString *h = [NSMutableString stringWithFormat:@"%@ %@ HTTP/1.1\r\n", first[0], path];
        BOOL sized = NO;
        for (NSString *l in [lines subarrayWithRange:NSMakeRange(1, lines.count - 1)]) {
            NSUInteger c = [l rangeOfString:@":"].location;
            if (c == NSNotFound || !c || [l hasPrefix:@" "] || [l hasPrefix:@"\t"] || [l rangeOfString:@"\n"].location != NSNotFound) { bad = @"400 Bad Request"; break; }
            NSString *name = [l substringToIndex:c].lowercaseString, *value = [[l substringFromIndex:c + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
            if ([name hasPrefix:@"proxy-"] || [name isEqual:@"connection"] || [name isEqual:@"keep-alive"] || [name isEqual:@"upgrade"]) continue;
            if ([name isEqual:@"transfer-encoding"]) bad = @"411 Length Required";
            if ([name isEqual:@"content-length"]) {
                if (sized || !value.length || value.length > 15 || [value rangeOfCharacterFromSet:[NSCharacterSet characterSetWithCharactersInString:@"0123456789"].invertedSet].location != NSNotFound) bad = @"400 Bad Request";
                sized = YES;
                _body = strtoull(value.UTF8String, NULL, 10);
            }
            [h appendFormat:@"%@\r\n", l];
        }
        [h appendString:@"Connection: close\r\n\r\n"];
        request = [[h dataUsingEncoding:NSISOLatin1StringEncoding] mutableCopy];
        _plain = YES;
    } else if (first.count != 3 || ![first[0] isEqual:@"CONNECT"]) bad = @"400 Bad Request";
    if (bad) { [self sendText:[NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", bad] then:^{ [self close]; }]; return YES; }
    for (NSString *l in lines) {
        if ([l rangeOfString:@"proxy-authorization:" options:NSCaseInsensitiveSearch | NSAnchoredSearch].location == NSNotFound) continue;
        NSString *v = [[l substringFromIndex:20] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([v rangeOfString:@"basic " options:NSCaseInsensitiveSearch | NSAnchoredSearch].location == NSNotFound) continue;
        NSData *d = [[NSData alloc] initWithBase64EncodedString:[[v substringFromIndex:6] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet] options:0];
        NSString *s = d ? [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] : nil;
        NSUInteger colon = s ? [s rangeOfString:@":"].location : NSNotFound;
        if (colon != NSNotFound) password = [s substringFromIndex:colon + 1];
    }
    NSRange colon = [to rangeOfString:@":" options:NSBackwardsSearch];
    NSString *host = colon.location == NSNotFound ? to : [to substringToIndex:colon.location];
    int port = colon.location == NSNotFound ? 443 : [to substringFromIndex:NSMaxRange(colon)].intValue;
    if ([host hasPrefix:@"["] && [host hasSuffix:@"]"]) host = [host substringWithRange:NSMakeRange(1, host.length - 2)];
    [self check:password then:^(BOOL ok) {
        if (ok) {
            if (request) {   // the head as the website should see it, then what has come of the body
                NSData *body = [self->_in subdataWithRange:NSMakeRange(0, (NSUInteger)MIN((unsigned long long)self->_in.length, self->_body))];
                self->_body -= body.length;
                [request appendData:body];
                self->_in = request;
            }
            [self dial:host port:port];
            return;
        }
        [self sendText:@"HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm=\"OkasiKit\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n" then:^{ [self close]; }];
    }];
    return YES;
}

- (void)answer:(RAnswer)a {
    void (^then)(void) = a == ROK ? nil : ^{ [self close]; };
    if (!_http) { [self send:[NSData dataWithBytes:(uint8_t[]){ 5, (uint8_t)a, 0, 1, 0, 0, 0, 0, 0, 0 } length:10] then:then]; return; }
    [self sendText:a == ROK ? @"HTTP/1.1 200 Connection established\r\n\r\n"
        : [NSString stringWithFormat:@"HTTP/1.1 %@\r\nContent-Length: 0\r\nConnection: close\r\n\r\n", a == RNotAllowed ? @"403 Not through Private Relay" : @"502 No connection"] then:then];
}

- (void)dial:(NSString *)host port:(int)port {
    _dialed = YES;
    if (port < 1 || port > 65535 || !host.length || host.length > 253 || RPrivate(host)) { [self answer:RNotAllowed]; return; }
    nw_endpoint_t e = nw_endpoint_create_host(host.UTF8String, [NSString stringWithFormat:@"%d", port].UTF8String);
    nw_parameters_t p = RParameters();
    if (!e || !RRelayed(e, p)) { [self answer:RNotAllowed]; dispatch_async(gState, ^{ RCheckRelay(); }); return; }
    _remote = nw_connection_create(e, p);
    nw_connection_set_queue(_remote, _q);
    __weak RTunnel *weak = self;
    void (^failed)(RAnswer) = ^(RAnswer a) {
        RTunnel *t = weak;
        if (!t || t->_closed) return;
        if (t->_open) { [t close]; return; }
        t->_open = YES;   // answered
        [t answer:a];
    };
    nw_connection_set_state_changed_handler(_remote, ^(nw_connection_state_t s, nw_error_t err) {
        RTunnel *t = weak;
        if (!t || t->_closed) return;
        if (s == nw_connection_state_ready) {
            nw_connection_access_establishment_report(t->_remote, t->_q, ^(nw_establishment_report_t r) {
                RTunnel *u = weak;
                if (!u || u->_closed || u->_open) return;
                if (!r || !nw_establishment_report_get_used_proxy(r)) { failed(RNotAllowed); return; }
                u->_open = YES;
                if (!u->_plain) [u answer:ROK];
                NSData *rest = u->_in; u->_in = nil;
                if (rest.length) nw_connection_send(u->_remote, dispatch_data_create(rest.bytes, rest.length, nil, DISPATCH_DATA_DESTRUCTOR_DEFAULT), NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t x) {});
                if (u->_plain) [u carryBody]; else [u carry:u->_client to:u->_remote];
                [u carry:u->_remote to:u->_client];
            });
        } else if (s == nw_connection_state_failed || s == nw_connection_state_waiting) {   // waiting: iOS would try again some time
            failed(err && nw_error_get_error_code(err) == ECONNREFUSED ? RRefused : RUnreachable);
        }
    });
    nw_connection_start(_remote);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, DIAL_TIME * NSEC_PER_SEC), _q, ^{ RTunnel *t = weak; if (t && !t->_open) failed(RUnreachable); });
}

// Nothing past the request's body: that would be another request.
- (void)carryBody {
    if (_closed) return;
    if (!_body) { _ended++; return; }
    nw_connection_receive(_client, 1, (uint32_t)MIN(_body, (unsigned long long)PIECE), ^(dispatch_data_t d, nw_content_context_t x, bool fin, nw_error_t e) {
        self->_last = RNow();
        if (!d) { [self close]; return; }
        self->_body -= MIN(self->_body, (unsigned long long)dispatch_data_get_size(d));
        nw_connection_send(self->_remote, d, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t y) { if (y || (e && self->_body)) [self close]; else [self carryBody]; });
    });
}

// The next piece is read when this one has been handed on, so a slow side slows the other one down.
- (void)carry:(nw_connection_t)from to:(nw_connection_t)to {
    if (_closed) return;
    nw_connection_receive(from, 1, PIECE, ^(dispatch_data_t d, nw_content_context_t x, bool fin, nw_error_t e) {
        self->_last = RNow();
        void (^next)(void) = ^{
            if (e) { [self close]; return; }
            if (!fin) { [self carry:from to:to]; return; }
            nw_connection_send(to, NULL, NW_CONNECTION_FINAL_MESSAGE_CONTEXT, true, ^(nw_error_t y) { if (++self->_ended == 2 || y) [self close]; });
        };
        if (!d) { next(); return; }
        nw_connection_send(to, d, NW_CONNECTION_DEFAULT_MESSAGE_CONTEXT, false, ^(nw_error_t y) { if (y) [self close]; else next(); });
    });
}
@end

#pragma mark -

static void RLoadPassword(void) {   // on gAuth
    NSString *is = OKReadPrefs()[@"relayPassword"];
    if (![is isKindOfClass:NSString.class]) is = @"";
    if ([is isEqual:gIs]) return;
    BOOL changed = gIs != nil;
    gIs = is; gKnown = nil;
    gStored = is.length ? OKPasswordRead(OK_RELAY_PASSWORD_PATH) : @"";
    if (changed) dispatch_async(gState, ^{ for (RTunnel *t in gOpen) [t close]; });   // a new password ends what the old one opened
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        BOOL lan = argc > 1 && !strcmp(argv[1], "lan");
        int port = argc > 2 ? atoi(argv[2]) : OK_RELAY_PORT;
        // Started by okctl as root; nothing below needs that.
        if (getuid() == 0 && (setgid(501) != 0 || setuid(501) != 0 || setuid(0) == 0)) { fprintf(stderr, "couldn't give up root\n"); return 1; }
        signal(SIGPIPE, SIG_IGN);
        if (!nw_parameters_set_source_application_by_bundle_id || !nw_parameters_set_privacy_proxy_fail_closed || !nw_path_create_evaluator_for_endpoint
            || !nw_path_evaluator_copy_path || !nw_path_copy_proxy_configs || !nw_array_get_count || !nw_array_get_object_at_index || !nw_proxy_config_is_privacy_proxy) {
            RLog(@"this iOS doesn't have what sharing Private Relay needs");
            [@{ @"available": @NO } writeToFile:OK_RELAY_PATH atomically:YES];
            for (;;) pause();
        }
        gState = dispatch_queue_create("com.okasi.okasikit.relay", DISPATCH_QUEUE_SERIAL);
        gAuth = dispatch_queue_create("com.okasi.okasikit.relay.password", DISPATCH_QUEUE_SERIAL);
        gOpen = [NSMutableSet set];
        gTries = [NSMutableDictionary dictionary];
        arc4random_buf(gKey, sizeof gKey);
        dispatch_sync(gAuth, ^{ RLoadPassword(); });
        int token;
        notify_register_dispatch(OK_NOTIFY_APPLY, &token, gAuth, ^(int t) { @autoreleasepool { RLoadPassword(); } });

        nw_path_monitor_t monitor = nw_path_monitor_create();
        nw_path_monitor_set_queue(monitor, gState);
        nw_path_monitor_set_update_handler(monitor, ^(nw_path_t path) { RCheckRelay(); });
        nw_path_monitor_start(monitor);

        nw_parameters_t p = nw_parameters_create_secure_tcp(NW_PARAMETERS_DISABLE_PROTOCOL, ^(nw_protocol_options_t o) { nw_tcp_options_set_no_delay(o, true); nw_tcp_options_set_enable_keepalive(o, true); });
        nw_parameters_set_reuse_local_address(p, true);
        nw_parameters_set_local_endpoint(p, nw_endpoint_create_host(lan ? "0.0.0.0" : "127.0.0.1", [NSString stringWithFormat:@"%d", port].UTF8String));
        nw_listener_t l = nw_listener_create(p);
        nw_listener_set_queue(l, gState);
        nw_listener_set_state_changed_handler(l, ^(nw_listener_state_t s, nw_error_t e) {
            if (s == nw_listener_state_ready) RLog(@"listening on port %d, %@", port, lan ? @"local network, Tailscale and USB" : @"Tailscale and USB only");
            if (s == nw_listener_state_failed) { RLog(@"port %d: %d", port, e ? nw_error_get_error_code(e) : 0); sleep(5); exit(1); }
        });
        nw_listener_set_new_connection_handler(l, ^(nw_connection_t c) {
            if (gOpen.count >= MAX_OPEN) { nw_connection_cancel(c); return; }
            [gOpen addObject:[[RTunnel alloc] initWithClient:c]];
            if (gOpen.count == 1 || !gAwake) RTidy();
        });
        nw_listener_start(l);
        dispatch_main();
    }
}
