// A VPN or proxy per container. Only one container of an app is open at a time, so what's needed is a rule per
// app: the kernel's network policies (NECP, what iOS uses for per-app VPNs) bind everything an app does to a
// tunnel interface: its sockets, and what mDNSResponder and WebKit do for it. okasikit-tunnel (Tools/tunnel)
// makes the interface and carries the traffic on. While there's no tunnel the rule drops the app's traffic, so
// nothing ever goes out past it.
//
// Rules last until the file descriptor they were made through is closed. That's why this is a process of its own
// ("okctl net", com.okasi.okasikit.net) with little to go wrong in it, and the tunnels run in another one. If it
// ends all the same (an update restarts it), a small process keeps that descriptor open until the next one has
// made its rules (NHold), so an app that's open can't slip out in between.
//
// Configurations hold keys and passwords: only root can read them (NET_DIR). Settings drops a new one in
// OK_NET_DROP_DIR and okctl takes it from there.
#import "net.h"
#import "../../Shared/OKContainersState.h"
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <notify.h>
#include <signal.h>
#include <spawn.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <unistd.h>

extern char **environ;
int proc_listallpids(void *buffer, int size);
int proc_pidpath(int pid, void *buffer, uint32_t size);

#define NET_DIR @"/var/jb/var/lib/okasikit/net"
#define TUNNEL  @"/var/jb/usr/libexec/okasikit-tunnel"
#define OKCTL   @"/var/jb/usr/libexec/okctl"

@interface NEProcessInfo : NSObject
+ (NSArray<NSUUID *> *)copyUUIDsForExecutable:(NSString *)path;
+ (void)clearUUIDCache;
@end
@interface NEPolicyCondition : NSObject
+ (instancetype)effectiveApplication:(NSUUID *)uuid;
+ (instancetype)allInterfaces;
+ (instancetype)isLoopback;
@end
@interface NEPolicyResult : NSObject
+ (instancetype)scopeSocketToInterfaceName:(NSString *)name;
+ (instancetype)drop;
+ (instancetype)pass;
+ (instancetype)routeRules:(NSArray *)rules;
@end
@interface NEPolicyRouteRule : NSObject
+ (instancetype)routeRuleWithAction:(long long)action forType:(long long)type;             // 1 allows, 2 denies; type 0 is every interface
+ (instancetype)routeRuleWithAction:(long long)action forInterfaceName:(NSString *)name;
@end
@interface NEPolicy : NSObject
- (instancetype)initWithOrder:(unsigned)order result:(id)result conditions:(NSArray *)conditions;
@end
@interface NEPolicySession : NSObject
@property long long priority;
- (unsigned long long)addPolicy:(NEPolicy *)policy;
- (BOOL)removeAllPolicies;
- (BOOL)apply;
@end
@interface LSApplicationProxy : NSObject
+ (instancetype)applicationProxyForIdentifier:(NSString *)identifier;
@property (readonly) NSURL *bundleURL;
@end

typedef const struct __SCDynamicStore *SCDynamicStoreRef;
extern SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef, CFStringRef, void *, void *);
extern Boolean SCDynamicStoreSetMultiple(SCDynamicStoreRef, CFDictionaryRef set, CFArrayRef remove, CFArrayRef notify);
extern CFArrayRef SCDynamicStoreCopyKeyList(SCDynamicStoreRef, CFStringRef pattern);

static NSString *NConf(NSString *netID) { return [NSString stringWithFormat:@"%@/%@.conf", NET_DIR, netID]; }
static BOOL NValid(NSString *netID) { return netID.length && [netID rangeOfString:@"/"].location == NSNotFound && ![netID hasPrefix:@"."]; }

#pragma mark - Configurations (in the okctl daemon)

static NSDictionary *NLines(NSString *out) {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    for (NSString *l in [out componentsSeparatedByString:@"\n"]) {
        NSRange r = [l rangeOfString:@" "];
        if (r.length) d[[l substringToIndex:r.location]] = [l substringFromIndex:NSMaxRange(r)];
    }
    return d;
}

void OKNetForget(NSString *netID) { if (NValid(netID)) unlink(NConf(netID).fileSystemRepresentation); }

// The files behind what the last OKNetIngest put in the state. They go only once that state is saved: until then
// they may have to be read again.
static NSMutableArray<NSString *> *nIngested;
void OKNetIngested(void) {
    for (NSString *p in nIngested) unlink(p.fileSystemRepresentation);
    nIngested = nil;
}

// What Settings (or okctl containers net) left: <net id>.new, empty to go back to a direct connection.
void OKNetIngest(NSMutableDictionary *state, void (^log)(NSString *)) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSArray *files = [fm contentsOfDirectoryAtPath:OK_NET_DROP_DIR error:nil];
    nIngested = [NSMutableArray array];
    for (NSString *bid in state[@"apps"]) {
        NSMutableDictionary *app = state[@"apps"][bid];
        NSMutableArray *all = [NSMutableArray arrayWithObject:@""];
        for (NSDictionary *c in app[@"containers"]) [all addObject:c[@"id"]];
        for (NSString *cid in all) {
            NSString *netID = OKNetID(bid, cid), *file = [netID stringByAppendingString:@".new"], *taken = [netID stringByAppendingString:@".now"];
            if (!NValid(netID) || !([files containsObject:file] || [files containsObject:taken])) continue;
            // Under another name, so that one left meanwhile isn't taken for this one.
            NSString *from = [OK_NET_DROP_DIR stringByAppendingPathComponent:taken];
            if ([files containsObject:file]) rename([OK_NET_DROP_DIR stringByAppendingPathComponent:file].fileSystemRepresentation, from.fileSystemRepresentation);
            [nIngested addObject:from];
            // The folder is mobile's: read it here, and don't follow a link to somewhere else.
            int fd = open(from.fileSystemRepresentation, O_RDONLY | O_NOFOLLOW);
            NSData *d = fd < 0 ? nil : [[[NSFileHandle alloc] initWithFileDescriptor:fd closeOnDealloc:YES] readDataUpToLength:64 * 1024 error:nil];
            if (!d) continue;   // not a file: an empty one means a direct connection
            NSMutableDictionary *c = nil;
            if (!cid.length) c = app[@"def"] ?: [NSMutableDictionary dictionary];
            else for (NSMutableDictionary *x in app[@"containers"]) if ([x[@"id"] isEqual:cid]) c = x;
            if (!d.length) {
                OKNetForget(netID);
                [c removeObjectForKey:@"net"];
                if (log) log([NSString stringWithFormat:@"container %@: direct connection", netID]);
            } else {
                [fm createDirectoryAtPath:NET_DIR withIntermediateDirectories:YES attributes:@{ NSFilePosixPermissions: @0700 } error:nil];
                chmod(NET_DIR.fileSystemRepresentation, 0700);
                NSString *tmp = [NConf(netID) stringByAppendingString:@".tmp"], *out = nil;
                int o = open(tmp.fileSystemRepresentation, O_WRONLY | O_CREAT | O_TRUNC, 0600);
                BOOL wrote = o >= 0 && write(o, d.bytes, d.length) == (ssize_t)d.length;
                if (o >= 0) close(o);
                BOOL ok = wrote && OKRunText(@[ OKCTL, @"exec", @"100", TUNNEL, @"parse", tmp ], &out) == 0;
                NSDictionary *r = NLines(out);
                if (ok && [r[@"kind"] length]) {
                    rename(tmp.fileSystemRepresentation, NConf(netID).fileSystemRepresentation);
                    // rev: a changed connection counts as another one.
                    c[@"net"] = @{ @"kind": r[@"kind"], @"server": r[@"server"] ?: @"", @"rev": NSUUID.UUID.UUIDString };
                } else {
                    // What it had stays in use.
                    unlink(tmp.fileSystemRepresentation);
                    NSMutableDictionary *n = [c[@"net"] mutableCopy] ?: [NSMutableDictionary dictionary];
                    n[@"error"] = r[@"error"] ?: @"it couldn't be read";
                    c[@"net"] = n;
                }
                if (log) log([NSString stringWithFormat:@"container %@: %@", netID, ok ? r[@"kind"] : [@"connection refused: " stringByAppendingString:r[@"error"] ?: @"?"]]);
            }
            if (!cid.length) { if (c.count) app[@"def"] = c; else [app removeObjectForKey:@"def"]; }
        }
    }
}

// Answers <net id>.check with <net id>.result: the address and country others see, or what's wrong.
void OKNetCheck(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    for (NSString *f in [fm contentsOfDirectoryAtPath:OK_NET_DROP_DIR error:nil]) {
        if (![f hasSuffix:@".check"]) continue;
        NSString *netID = f.stringByDeletingPathExtension, *out = nil;
        unlink([OK_NET_DROP_DIR stringByAppendingPathComponent:f].fileSystemRepresentation);
        if (!NValid(netID)) continue;
        OKRunText(@[ OKCTL, @"exec", @"100", TUNNEL, @"check", NConf(netID) ], &out);
        NSMutableDictionary *r = [NLines(out) mutableCopy];
        if (!r.count) r[@"error"] = @"the check didn't run";
        r[@"at"] = NSDate.date;
        NSString *to = [OK_NET_DROP_DIR stringByAppendingPathComponent:[netID stringByAppendingString:@".result"]];
        [r writeToFile:to atomically:YES];
        lchown(to.fileSystemRepresentation, 501, 501);
    }
    notify_post(OK_NOTIFY_NET_CHECKED);
}

// End an app and its extensions, whatever they're doing.
void OKCloseApp(NSString *bid) {
    NSString *app = [[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] bundleURL].path;
    if (![app hasSuffix:@".app"]) return;
    // /var/containers/… or /private/var/containers/…
    NSString *part = [NSString stringWithFormat:@"/%@/%@/", app.stringByDeletingLastPathComponent.lastPathComponent, app.lastPathComponent];
    int n = proc_listallpids(NULL, 0);
    if (n <= 0) return;
    n += 64;
    pid_t *pids = calloc((size_t)n, sizeof *pids);
    n = proc_listallpids(pids, n * (int)sizeof *pids);
    char path[4096];
    for (int i = 0; i < n; i++)
        if (pids[i] > 1 && proc_pidpath(pids[i], path, sizeof path) > 0 && strstr(path, part.UTF8String)) kill(pids[i], SIGKILL);
    free(pids);
}

BOOL OKNetWanted(NSDictionary *state) {
    for (NSString *bid in state[@"apps"]) if (OKNetUsed(state[@"apps"][bid])) return YES;
    return NO;
}

#pragma mark - The rules (okctl net)

static NEPolicySession *nSession;
static SCDynamicStoreRef nStore;
static NSMutableDictionary<NSString *, NSArray *> *nUp;       // connection -> interface, its address, the other end's
static NSMutableDictionary<NSString *, NSString *> *nAsked;   // connections the tunnel process has been given -> rev
static NSMutableDictionary<NSString *, NSNumber *> *nTokens;  // bundle id -> notify token
static int nTo = -1;                                          // the tunnel process's input
static pid_t nPid;

static void NLog(NSString *s) { fprintf(stderr, "%s\n", s.UTF8String); }

static void NPublish(NSString *bid, uint64_t value) {
    int token;
    if (nTokens[bid]) token = nTokens[bid].intValue;
    else {
        if (notify_register_check(OKNetReadyName(bid).UTF8String, &token) != NOTIFY_STATUS_OK) return;
        nTokens[bid] = @(token);   // kept: the state lives as long as someone is registered
    }
    notify_set_state(token, value);
}

// The app and its extensions, as the kernel knows them.
static NSArray<NSUUID *> *NUUIDs(NSString *bid) {
    NSURL *app = [[NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bid] bundleURL];
    if (!app) return @[];
    NSMutableArray *bundles = [NSMutableArray arrayWithObject:app.path];
    for (NSString *dir in @[ @"PlugIns", @"Extensions" ]) {
        NSString *d = [app.path stringByAppendingPathComponent:dir];
        for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:d error:nil])
            if ([f hasSuffix:@".appex"]) [bundles addObject:[d stringByAppendingPathComponent:f]];
    }
    NSMutableArray *all = [NSMutableArray array];
    for (NSString *b in bundles) {
        if (b != bundles[0] && !all.count) return @[];   // nothing without the app itself
        NSString *exe = [NSDictionary dictionaryWithContentsOfFile:[b stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleExecutable"];
        if (exe.length) [all addObjectsFromArray:[NSClassFromString(@"NEProcessInfo") copyUUIDsForExecutable:[b stringByAppendingPathComponent:exe]] ?: @[]];
    }
    return all;
}

// iOS only uses an interface for name lookups and URL loading when it belongs to a network service. "Scoped":
// never the phone's main one.
static void NPublishServices(void) {
    if (!nStore) nStore = SCDynamicStoreCreate(NULL, CFSTR("okasikit-net"), NULL, NULL);
    NSMutableDictionary *set = [NSMutableDictionary dictionary];
    for (NSString *netID in nUp) {
        NSArray *u = nUp[netID];
        NSString *key = [@"State:/Network/Service/okasikit-" stringByAppendingString:u[0]];
        set[key] = @{ @"PrimaryRank": @"Scoped" };
        set[[key stringByAppendingString:@"/IPv4"]] = @{ @"Addresses": @[ u[1] ], @"DestAddresses": @[ u[2] ], @"InterfaceName": u[0], @"Router": u[2] };
        set[[key stringByAppendingString:@"/DNS"]] = @{ @"ServerAddresses": @[ u[2] ], @"InterfaceName": u[0] };
    }
    NSMutableArray *gone = [(__bridge_transfer NSArray *)SCDynamicStoreCopyKeyList(nStore, CFSTR("State:/Network/Service/okasikit-.*")) mutableCopy] ?: [NSMutableArray array];
    [gone removeObjectsInArray:set.allKeys];
    SCDynamicStoreSetMultiple(nStore, (__bridge CFDictionaryRef)set, (__bridge CFArrayRef)gone, NULL);
}

static void NTell(NSString *line) {
    const char *s = [line stringByAppendingString:@"\n"].UTF8String;
    if (nTo >= 0) write(nTo, s, strlen(s));
}

static void NReload(void);

static void NHeard(NSString *line) {
    NSArray *f = [line componentsSeparatedByString:@" "];
    if (f.count < 3) return;
    NSString *netID = f[0];
    if ([f[1] isEqual:@"up"] && f.count == 5) {
        if (!nAsked[netID]) return;
        nUp[netID] = [f subarrayWithRange:NSMakeRange(2, 3)];
        NLog([NSString stringWithFormat:@"%@: up on %@", netID, f[2]]);
    } else if ([f[1] isEqual:@"error"]) {
        [nUp removeObjectForKey:netID];
        NLog(line);
    }
    NReload();
}

static void NStartTunnel(void) {
    int in[2], out[2];
    if (pipe(in) != 0 || pipe(out) != 0) return;
    for (int i = 0; i < 2; i++) { fcntl(in[i], F_SETFD, FD_CLOEXEC); fcntl(out[i], F_SETFD, FD_CLOEXEC); }
    posix_spawn_file_actions_t fa;
    posix_spawn_file_actions_init(&fa);
    posix_spawn_file_actions_adddup2(&fa, in[0], 0);
    posix_spawn_file_actions_adddup2(&fa, out[1], 1);
    char *args[] = { (char *)OKCTL.UTF8String, "exec", "150", (char *)TUNNEL.UTF8String, "run", NULL };
    setenv("GOMEMLIMIT", "80MiB", 1);
    int err = posix_spawn(&nPid, args[0], &fa, NULL, args, environ);
    posix_spawn_file_actions_destroy(&fa);
    close(in[0]); close(out[1]);
    if (err) { NLog([NSString stringWithFormat:@"tunnels: %s", strerror(err)]); nPid = 0; close(in[1]); close(out[0]); return; }
    nTo = in[1];
    fcntl(nTo, F_SETNOSIGPIPE, 1);
    int from = out[0], to = nTo;
    pid_t pid = nPid;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        FILE *fp = fdopen(from, "r");
        char line[1024];
        while (fgets(line, sizeof line, fp)) {
            line[strcspn(line, "\n")] = 0;
            NSString *s = @(line);
            if (s) dispatch_async(dispatch_get_main_queue(), ^{ @autoreleasepool { NHeard(s); } });
        }
        fclose(fp);
        int st = 0;
        waitpid(pid, &st, 0);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (nPid != pid) return;
            if (nTo == to) close(to);   // else it was closed to end the process
            nPid = 0;
            nTo = -1;
            BOOL wanted = nAsked.count > 0;
            [nUp removeAllObjects];
            [nAsked removeAllObjects];
            if (!wanted) return;
            // First the rules: they drop everything until the tunnels are back.
            NLog([NSString stringWithFormat:@"tunnels ended (%d)", st]);
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ @autoreleasepool { NReload(); } });
        });
    });
}

// Set by each "okctl net" once its rules are in force: the process id.
#define NET_READY "/var/jb/var/lib/okasikit/net.ready"
#define NET_JOB   "/Library/LaunchDaemons/com.okasi.okasikit.net.plist"

// A network policy session has no path, isn't a socket and can't be looked at with fstat.
static BOOL NIsPolicySession(int fd) {
    struct stat st;
    return fcntl(fd, F_GETFD) >= 0 && fstat(fd, &st) != 0;
}

// Only plain system calls after the fork: this process is a copy of one with threads.
// `session`: the policy session's descriptor. The kernel closes that one in a forked process; a copy of it stays.
static void NHold(int session) {
    int alive[2], copy = session < 0 ? -1 : dup(session);
    if (copy < 0) { NLog(@"the rules can't be kept over a restart"); return; }
    if (pipe(alive) != 0) { close(copy); return; }
    pid_t me = getpid();
    pid_t p = fork();
    if (p != 0) { close(copy); close(alive[0]); fcntl(alive[1], F_SETFD, FD_CLOEXEC); return; }
    setsid();   // launchd ends the rest of a job's process group with it
    signal(SIGTERM, SIG_IGN);
    close(alive[1]);
    char b[32];
    while (read(alive[0], b, 1) < 0 && errno == EINTR) {}   // until "okctl net" is gone
    for (;;) {
        usleep(100000);
        if (access("/var/jb" NET_JOB, F_OK) != 0) _exit(0);   // no connection is used any more
        int fd = open(NET_READY, O_RDONLY);
        if (fd < 0) continue;
        ssize_t n = read(fd, b, sizeof b - 1);
        close(fd);
        b[n > 0 ? n : 0] = 0;
        int next = atoi(b);
        if (next > 0 && next != me && kill(next, 0) == 0) _exit(0);
    }
}

static void NReload(void) {
    static NSString *applied;
    static NSDictionary *held;   // bundle id -> the connection its rules are for
    NSDictionary *state = OKContainersLoad();
    BOOL enabled = OKBool(OKReadPrefs(), @"containersEnabled");
    NSMutableDictionary *want = [NSMutableDictionary dictionary];   // connection -> rev
    NSMutableDictionary *apps = [NSMutableDictionary dictionary];   // bundle id -> connection
    NSMutableDictionary *ready = [NSMutableDictionary dictionary];
    for (NSString *bid in state[@"apps"]) {
        NSDictionary *app = state[@"apps"][bid];
        if (!OKNetUsed(app)) continue;
        NSString *cid = app[@"active"], *netID = OKNetID(bid, cid);
        NSDictionary *c = OKContainer(app, cid), *net = enabled && OKNetHas(c) ? c[@"net"] : nil;
        ready[bid] = @(OKNetReadyValue(netID, net));
        if (!net) continue;
        want[netID] = net[@"rev"] ?: @"";
        apps[bid] = netID;
    }
    // Another container was made active, or Containers turned off, with the app still open: what it has open
    // would go on without its connection.
    for (NSString *bid in held) {
        if ([apps[bid] isEqual:held[bid]] || (enabled && [OKNetID(bid, state[@"apps"][bid][@"active"]) isEqual:held[bid]])) continue;
        OKCloseApp(bid);
    }
    // Connections that are no longer in use, or changed. Their interfaces go only after the rules that name them.
    NSMutableArray *stop = [NSMutableArray array];
    for (NSString *netID in nAsked.allKeys)
        if (![want[netID] isEqual:nAsked[netID]]) { [stop addObject:netID]; [nAsked removeObjectForKey:netID]; [nUp removeObjectForKey:netID]; }

    [NSClassFromString(@"NEProcessInfo") clearUUIDCache];   // an updated app is another one to the kernel
    BOOL again = NO;
    NSMutableArray *rules = [NSMutableArray array];         // as text, to leave rules that didn't change alone
    for (NSString *bid in [apps.allKeys sortedArrayUsingSelector:@selector(compare:)])
    {
        NSArray *uuids = NUUIDs(bid);
        for (NSUUID *u in uuids) [rules addObject:@[ u, nUp[apps[bid]][0] ?: @"" ]];
        if (uuids.count) continue;
        // Being updated, or gone: without a rule it mustn't be opened.
        ready[bid] = @0;
        again = YES;
    }
    static int tries;
    if (!again) tries = 0;
    else if (tries++ < 30) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{ @autoreleasepool { NReload(); } });
    if (![rules.description isEqual:applied]) {
        NPublishServices();
        Class Cond = NSClassFromString(@"NEPolicyCondition"), Result = NSClassFromString(@"NEPolicyResult"), Policy = NSClassFromString(@"NEPolicy");
        [nSession removeAllPolicies];
        unsigned n = 1;
        BOOL ok = YES;
        for (NSArray *r in rules) {
            id app = [Cond effectiveApplication:r[0]], any = [Cond allInterfaces];
            // Its own servers on this phone: many apps play video through one.
            ok = [nSession addPolicy:[[Policy alloc] initWithOrder:n++ result:[Result pass] conditions:@[ app, any, [Cond isLoopback] ]]] && ok;
            if ([r[1] length]) {
                // The kernel ignores the second once that interface is gone, as when the tunnel process ends, and the
                // app would go out directly. The first then leaves it nothing.
                Class Route = NSClassFromString(@"NEPolicyRouteRule");
                NSArray *only = @[ [Route routeRuleWithAction:2 forType:0], [Route routeRuleWithAction:1 forInterfaceName:r[1]] ];
                ok = [nSession addPolicy:[[Policy alloc] initWithOrder:n++ result:[Result routeRules:only] conditions:@[ app, any ]]] && ok;
                ok = [nSession addPolicy:[[Policy alloc] initWithOrder:n++ result:[Result scopeSocketToInterfaceName:r[1]] conditions:@[ app, any ]]] && ok;
            } else ok = [nSession addPolicy:[[Policy alloc] initWithOrder:n++ result:[Result drop] conditions:@[ app, any ]]] && ok;
        }
        ok = [nSession apply] && ok;
        if (!ok) {
            NLog(@"the kernel refused the network rules");
            applied = nil;
            for (NSString *bid in apps) NPublish(bid, 0);   // not ready: they stay closed
            return;
        }
        applied = rules.description;
        NLog([NSString stringWithFormat:@"%lu rules for %lu apps", (unsigned long)rules.count, (unsigned long)apps.count]);
    }
    held = apps;
    static BOOL told;
    if (!told) {   // an earlier one's rules aren't needed any more, and would keep apps from this one's tunnels
        told = YES;
        [[NSString stringWithFormat:@"%d\n", getpid()] writeToFile:@NET_READY atomically:YES encoding:NSUTF8StringEncoding error:nil];
    }
    for (NSString *netID in stop) NTell([@"down " stringByAppendingString:netID]);
    for (NSString *bid in ready) NPublish(bid, [ready[bid] unsignedLongLongValue]);
    for (NSString *bid in nTokens) if (!ready[bid]) NPublish(bid, 1);

    if (want.count && !nPid) NStartTunnel();
    for (NSString *netID in want) {
        if (nAsked[netID] || !nPid) continue;
        nAsked[netID] = want[netID];
        NTell([NSString stringWithFormat:@"up %@ %@", netID, NConf(netID)]);
    }
    if (!want.count && nPid) { close(nTo); nTo = -1; }   // its input ending ends it
}

static void NInstalled(CFNotificationCenterRef c, void *o, CFNotificationName n, const void *obj, CFDictionaryRef i) { NReload(); }

int OKNetRun(void) {
    signal(SIGPIPE, SIG_IGN);
    dlopen("/System/Library/Frameworks/NetworkExtension.framework/NetworkExtension", RTLD_NOW);
    Class S = NSClassFromString(@"NEPolicySession");
    if (![S instancesRespondToSelector:@selector(addPolicy:)] || ![S instancesRespondToSelector:@selector(apply)]
        || ![NSClassFromString(@"NEPolicyResult") respondsToSelector:@selector(scopeSocketToInterfaceName:)]
        || ![NSClassFromString(@"NEPolicyResult") respondsToSelector:@selector(drop)]
        || ![NSClassFromString(@"NEPolicyResult") respondsToSelector:@selector(routeRules:)]
        || ![NSClassFromString(@"NEPolicyRouteRule") respondsToSelector:@selector(routeRuleWithAction:forType:)]
        || ![NSClassFromString(@"NEPolicyRouteRule") respondsToSelector:@selector(routeRuleWithAction:forInterfaceName:)]
        || ![NSClassFromString(@"NEPolicyCondition") respondsToSelector:@selector(effectiveApplication:)]
        || ![NSClassFromString(@"NEPolicyCondition") respondsToSelector:@selector(isLoopback)]
        || ![NSClassFromString(@"NEProcessInfo") respondsToSelector:@selector(copyUUIDsForExecutable:)]) {
        NLog(@"this iOS has no usable network policies");
        pause();
    }
    // NEPolicySession doesn't say which descriptor is its own: the one that's new.
    BOOL had[256];
    for (int i = 0; i < 256; i++) had[i] = fcntl(i, F_GETFD) >= 0;
    nSession = [[S alloc] init];
    int session = -1;
    for (int i = 0; i < 256 && session < 0; i++) if (!had[i] && NIsPolicySession(i)) session = i;
    if (!nSession) { NLog(@"no network policy session"); sleep(10); return 1; }
    nSession.priority = 300;
    unlink(NET_READY);   // an earlier one's: its process id may be someone else's by now
    NHold(session);
    nUp = [NSMutableDictionary dictionary];
    nAsked = [NSMutableDictionary dictionary];
    nTokens = [NSMutableDictionary dictionary];
    int token;
    dispatch_queue_t q = dispatch_get_main_queue();
    for (NSString *bid in OKContainersLoad()[@"apps"]) NPublish(bid, 0);   // what an earlier run said
    notify_register_dispatch(OK_NOTIFY_CONT_CHANGED, &token, q, ^(int t) { @autoreleasepool { NReload(); } });
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, q, ^(int t) { @autoreleasepool { NReload(); } });
    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL, NInstalled, CFSTR("com.apple.LaunchServices.applicationRegistered"), NULL, CFNotificationSuspensionBehaviorDeliverImmediately);
    @autoreleasepool { NReload(); }
    CFRunLoopRun();
    return 0;
}
