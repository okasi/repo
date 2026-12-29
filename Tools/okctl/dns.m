// Private DNS: iOS's own encrypted DNS setting (Settings → General → VPN & Device
// Management → DNS), which covers every app on every network. It is saved the way
// Settings does it, through NetworkExtension's private configuration manager.
#import "dns.h"
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKDNS.h"
#include <arpa/inet.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <netdb.h>
#include <notify.h>

// Other apps' DNS settings that were on and that we turned off, to turn back on.
#define OTHERS_PATH @"/var/jb/var/lib/okasikit/dns-others.plist"
// There from before the first change until everything is undone.
#define USED_PATH   @"/var/jb/var/lib/okasikit/dns-used"
#define CONFIG_NAME @"OkasiKit"

BOOL OKDNSUsed(void) { return access(USED_PATH.fileSystemRepresentation, F_OK) == 0; }

@interface NEDNSSettings : NSObject
- (instancetype)initWithServers:(NSArray<NSString *> *)servers;
@property (readonly) NSArray<NSString *> *servers;
@property (copy) NSArray<NSString *> *matchDomains;
@end
@interface NEDNSOverHTTPSSettings : NEDNSSettings
@property (copy) NSURL *serverURL;
@end
@interface NEDNSOverTLSSettings : NEDNSSettings
@property (copy) NSString *serverName;
@end
@interface NEDNSSettingsBundle : NSObject
@property (getter=isEnabled) BOOL enabled;
@property (strong) NEDNSSettings *settings;
@end
@interface NEConfiguration : NSObject
- (instancetype)initWithName:(NSString *)name grade:(long long)grade;
@property (copy) NSString *name;
@property (readonly) NSUUID *identifier;
@property (strong) NEDNSSettingsBundle *dnsSettings;
@end
@interface NEConfigurationManager : NSObject
+ (instancetype)sharedManager;
- (void)loadConfigurationsWithCompletionQueue:(dispatch_queue_t)q handler:(void (^)(NSArray<NEConfiguration *> *, NSError *))handler;
- (void)saveConfiguration:(NEConfiguration *)c withCompletionQueue:(dispatch_queue_t)q handler:(void (^)(NSError *))handler;
- (void)removeConfiguration:(NEConfiguration *)c withCompletionQueue:(dispatch_queue_t)q handler:(void (^)(NSError *))handler;
@end

// Run one of the calls above and wait for its answer (at most 15 s).
static NSError *OKWait(void (^call)(dispatch_queue_t q, void (^done)(NSError *))) {
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    __block NSError *err = nil;
    call(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(NSError *e) { err = e; dispatch_semaphore_signal(sem); });
    if (dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, 15 * NSEC_PER_SEC)) != 0)
        return [NSError errorWithDomain:@"OkasiKit" code:1 userInfo:@{ NSLocalizedDescriptionKey: @"iOS didn't answer" }];
    return err;
}

static NEDNSSettings *OKDNSSettingsFor(NSString *provider, NSString *custom) {
    NSDictionary *p = OKDNSProvider(provider);
    NSURL *u = [provider isEqual:@"custom"] ? OKDNSCustomURL(custom) : p[@"url"] ? [NSURL URLWithString:p[@"url"]] : nil;
    if (!u) return nil;
    NSArray *ips = p[@"ips"] ?: @[];
    if ([u.scheme.lowercaseString isEqual:@"https"]) {
        NEDNSOverHTTPSSettings *s = [[NSClassFromString(@"NEDNSOverHTTPSSettings") alloc] initWithServers:ips];
        s.serverURL = u;
        return s;
    }
    NEDNSOverTLSSettings *s = [[NSClassFromString(@"NEDNSOverTLSSettings") alloc] initWithServers:ips];
    s.serverName = u.host;
    return s;
}

static BOOL OKSameSettings(NEDNSSettings *a, NEDNSSettings *b) {
    if (![a isMemberOfClass:b.class] || ![a.servers isEqual:b.servers]) return NO;
    if ([a respondsToSelector:@selector(serverURL)]) return [((NEDNSOverHTTPSSettings *)a).serverURL isEqual:((NEDNSOverHTTPSSettings *)b).serverURL];
    return [((NEDNSOverTLSSettings *)a).serverName isEqual:((NEDNSOverTLSSettings *)b).serverName];
}

BOOL OKDNSSet(NSString *provider, NSString *custom, NSString **error) {
    dlopen("/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension", RTLD_NOW);
    Class M = NSClassFromString(@"NEConfigurationManager"), C = NSClassFromString(@"NEConfiguration"), B = NSClassFromString(@"NEDNSSettingsBundle");
    if (![M respondsToSelector:@selector(sharedManager)]
        || ![M instancesRespondToSelector:@selector(loadConfigurationsWithCompletionQueue:handler:)]
        || ![M instancesRespondToSelector:@selector(saveConfiguration:withCompletionQueue:handler:)]
        || ![M instancesRespondToSelector:@selector(removeConfiguration:withCompletionQueue:handler:)]
        || ![C instancesRespondToSelector:@selector(initWithName:grade:)] || ![C instancesRespondToSelector:@selector(setDnsSettings:)]
        || ![B instancesRespondToSelector:@selector(setSettings:)] || ![B instancesRespondToSelector:@selector(setEnabled:)]) {
        *error = @"Not available on this iOS version";
        return NO;
    }
    BOOL off = [provider isEqual:@"system"];
    NEDNSSettings *want = off ? nil : OKDNSSettingsFor(provider, custom);
    if (!off && !want) { *error = @"That address isn't a DNS over HTTPS or TLS resolver"; off = YES; }

    NEConfigurationManager *m = [M sharedManager];
    if (!off) {
        [NSFileManager.defaultManager createDirectoryAtPath:USED_PATH.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
        close(open(USED_PATH.fileSystemRepresentation, O_WRONLY | O_CREAT, 0644));
    }
    __block NSArray<NEConfiguration *> *configs = nil;
    NSError *e = OKWait(^(dispatch_queue_t q, void (^done)(NSError *)) {
        [m loadConfigurationsWithCompletionQueue:q handler:^(NSArray *a, NSError *err) { configs = a; done(err); }];
    });
    if (e) { *error = e.localizedDescription; return NO; }

    NEConfiguration *ours = nil;
    NSMutableSet *others = [NSMutableSet setWithArray:[NSArray arrayWithContentsOfFile:OTHERS_PATH] ?: @[]], *left = [NSMutableSet set];
    for (NEConfiguration *c in configs) if (c.dnsSettings && [c.name isEqual:CONFIG_NAME]) ours = c;
    if (off && ours && !ours.dnsSettings.enabled) [others removeAllObjects];   // which one is on now was chosen in Settings
    for (NEConfiguration *c in configs) {
        if (!c.dnsSettings || [c.name isEqual:CONFIG_NAME]) continue;
        // Only one can be on.
        NSString *cid = c.identifier.UUIDString;
        BOOL turn = off ? [others containsObject:cid] && !c.dnsSettings.enabled : c.dnsSettings.enabled;
        if (!turn) continue;
        c.dnsSettings.enabled = off;
        if (OKWait(^(dispatch_queue_t q, void (^done)(NSError *)) { [m saveConfiguration:c withCompletionQueue:q handler:done]; })) { if (off) [left addObject:cid]; continue; }
        if (!off) [others addObject:cid];
    }
    if (off && !left.count) unlink(OTHERS_PATH.fileSystemRepresentation);
    else if (off) [left.allObjects writeToFile:OTHERS_PATH atomically:YES];
    else if (others.count) [others.allObjects writeToFile:OTHERS_PATH atomically:YES];

    if (off) {
        if (ours) e = OKWait(^(dispatch_queue_t q, void (^done)(NSError *)) { [m removeConfiguration:ours withCompletionQueue:q handler:done]; });
    } else if (!ours.dnsSettings.enabled || !OKSameSettings(ours.dnsSettings.settings, want)) {
        if (!ours) ours = [[C alloc] initWithName:CONFIG_NAME grade:1];
        NEDNSSettingsBundle *b = [B new];
        want.matchDomains = @[ @"" ];   // every domain
        b.settings = want;
        b.enabled = YES;
        ours.dnsSettings = b;
        e = OKWait(^(dispatch_queue_t q, void (^done)(NSError *)) { [m saveConfiguration:ours withCompletionQueue:q handler:done]; });
    }
    if (e) { *error = e.localizedDescription; return NO; }
    if (left.count) { *error = @"Another app's DNS setting couldn't be turned back on"; return NO; }
    if (off) unlink(USED_PATH.fileSystemRepresentation);
    return *error == nil;
}

// Our setting is there but not in use: someone chose another one, or Automatic, in Settings → General →
// VPN & Device Management → DNS, or another app turned its own on. That choice stands.
static BOOL OKDNSTurnedOff(void) {
    dlopen("/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension", RTLD_NOW);
    Class M = NSClassFromString(@"NEConfigurationManager");
    if (![M respondsToSelector:@selector(sharedManager)] || ![M instancesRespondToSelector:@selector(loadConfigurationsWithCompletionQueue:handler:)]) return NO;
    __block NSArray<NEConfiguration *> *configs = nil;
    NSError *e = OKWait(^(dispatch_queue_t q, void (^done)(NSError *)) {
        [[M sharedManager] loadConfigurationsWithCompletionQueue:q handler:^(NSArray *a, NSError *err) { configs = a; done(err); }];
    });
    if (e) return NO;
    for (NEConfiguration *c in configs) if ([c.name isEqual:CONFIG_NAME] && c.dnsSettings) return !c.dnsSettings.enabled;
    return NO;
}

// Look a name up the way every app does. 1 found, 0 answered but blocked, -1 no answer.
static int OKLookup(const char *name) {
    struct addrinfo hints = { .ai_socktype = SOCK_STREAM }, *res = NULL;
    int r = getaddrinfo(name, "443", &hints, &res);
    if (r != 0) return r == EAI_NONAME ? 0 : -1;
    int found = 0;
    for (struct addrinfo *a = res; a; a = a->ai_next) {
        if (a->ai_family == AF_INET && ((struct sockaddr_in *)a->ai_addr)->sin_addr.s_addr != INADDR_ANY) found = 1;
        if (a->ai_family == AF_INET6 && !IN6_IS_ADDR_UNSPECIFIED(&((struct sockaddr_in6 *)a->ai_addr)->sin6_addr)) found = 1;
    }
    freeaddrinfo(res);
    return found;
}

int OKDNSCLI(NSString *sub) {
    NSDictionary *prefs = OKReadPrefs();
    NSString *provider = OKDNSProvider(prefs[@"dnsProvider"]) ? prefs[@"dnsProvider"] : @"system";
    NSString *error = nil;
    BOOL start = [sub isEqual:@"start"], apply = start || [sub isEqual:@"apply"];   // start: as okctl found it
    if ((start || !apply) && ![provider isEqual:@"system"] && OKDNSTurnedOff()) {
        // Another one was chosen in OkasiKit meanwhile: that's the newer choice, and okctl is about to apply it.
        if (![OKReadPrefs()[@"dnsProvider"] isEqual:provider]) return 0;
        fprintf(stderr, "private DNS: turned off in Settings\n");
        unlink(OTHERS_PATH.fileSystemRepresentation);   // which one is on now was chosen there
        CFPreferencesSetValue(CFSTR("dnsProvider"), CFSTR("system"), (__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
        CFPreferencesSynchronize((__bridge CFStringRef)OK_DOMAIN, CFSTR("mobile"), kCFPreferencesAnyHost);
        OKWriteSetting(@"dnsProvider", @"system");
        notify_post(OK_NOTIFY_APPLY);   // okctl then removes ours
        provider = @"system";
        apply = NO;
        unlink(OK_DNS_PATH.fileSystemRepresentation);
    }
    if (apply) {
        OKDNSSet(provider, prefs[@"dnsCustom"], &error);
        fprintf(stderr, "private DNS: %s%s%s\n", provider.UTF8String, error ? ", " : "", error.UTF8String ?: "");
        sleep(1);   // until the system resolver has switched
    } else {
        error = [NSDictionary dictionaryWithContentsOfFile:OK_DNS_PATH][@"error"];
    }
    if ([provider isEqual:@"system"] && !error) {   // off: nothing left to look after
        unlink(OK_DNS_PATH.fileSystemRepresentation);
        notify_post(OK_NOTIFY_DNS_CHANGED);
        return 0;
    }
    // iOS answers "no such name" when there's no network at all too, so ask for a name that exists.
    BOOL online = OKLookup("www.apple.com") == 1;
    NSMutableDictionary *state = [@{ @"provider": provider, @"online": @(online), @"adsBlocked": @(online && OKLookup("doubleclick.net") == 0), @"checked": [NSDate date] } mutableCopy];
    if (error) state[@"error"] = error;
    [state writeToFile:OK_DNS_PATH atomically:YES];
    lchown(OK_DNS_PATH.fileSystemRepresentation, 501, 501);
    chmod(OK_DNS_PATH.fileSystemRepresentation, 0644);
    notify_post(OK_NOTIFY_DNS_CHANGED);
    if ([sub isEqual:@"check"]) printf("%s\n", state.description.UTF8String);
    return error ? 1 : 0;
}
