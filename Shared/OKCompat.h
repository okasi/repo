// Newer-iOS apps: running App Store apps whose MinimumOSVersion is newer than
// this iOS. dyld stops such an app at launch when a system symbol it needs is
// missing, before any tweak can load. So SpringBoard starts the app suspended
// with OKCompat16.dylib (our implementations of iOS 17 API) inserted, and okctl
// points the app's missing imports at it, in that process's memory only, then
// resumes it. The app on disk and its signature are never touched.
//
// launchd starts extensions (widgets) and can't start them suspended. dyld needs
// some 10 ms to load libraries before it looks at the imports, so okctl watches
// for the new process and suspends it in that time. OKExtensions announces the
// start and waits for okctl to be watching.
#pragma once
#import <Foundation/Foundation.h>
#include <fcntl.h>
#include <mach-o/loader.h>
#include <sys/sysctl.h>
#include <time.h>
#include <unistd.h>

#define OK_COMPAT_LIB      @"/var/jb/usr/lib/okasikit/OKCompat16.dylib"
#define OK_COMPAT_SYMS     @"/var/jb/usr/lib/okasikit/OKCompat16.syms"   // one exported symbol per line
#define OK_COMPAT_NEWLIBS  @"/var/jb/usr/lib/okasikit/new"                // links to it, named like the libraries iOS 16 lacks
#define OK_NOTIFY_COMPAT   "com.okasi.okasikit/compat-launch"             // SpringBoard: an app is waiting
#define OK_NOTIFY_COMPAT_READY "com.okasi.okasikit/compat-ready"          // state: okctl's pid
#define OK_NOTIFY_COMPAT_EXT   "com.okasi.okasikit/compat-extension"      // OKExtensions: an extension is about to start
#define OK_NOTIFY_COMPAT_WATCH "com.okasi.okasikit/compat-watching"       // state: okctl watches for it until then (OKUptime)

static inline uint64_t OKUptime(void) { return clock_gettime_nsec_np(CLOCK_UPTIME_RAW); }

static inline NSString *OKRealIOS(void) {   // not affected by our own version reporting
    char v[32] = {0}; size_t n = sizeof v - 1;
    return sysctlbyname("kern.osproductversion", v, &n, NULL, 0) == 0 ? @(v) : nil;
}

// The library implements what iOS 17 added to iOS 16, so only iOS 16 can use it.
static inline BOOL OKCompatSupported(void) { return OKRealIOS().integerValue == 16; }

// MinimumOSVersion of the App Store app or extension whose main executable this is, if it is newer than this iOS.
static inline NSString *OKNewerAppMinimum(NSString *exe) {
    NSString *p = [exe hasPrefix:@"/private/"] ? [exe substringFromIndex:8] : exe;
    if (![p hasPrefix:@"/var/containers/Bundle/Application/"]) return nil;
    NSString *dir = p.stringByDeletingLastPathComponent;
    if (![dir hasSuffix:@".app"] && ![dir hasSuffix:@".appex"]) return nil;
    NSString *min = [NSDictionary dictionaryWithContentsOfFile:[dir stringByAppendingPathComponent:@"Info.plist"]][@"MinimumOSVersion"];
    NSString *ios = OKRealIOS();
    if (!ios || ![min isKindOfClass:NSString.class]) return nil;
    return [min compare:ios options:NSNumericSearch] == NSOrderedDescending ? min : nil;
}

// Frameworks whose Swift part is a library of its own on iOS 16. Newer iOS has it inside the framework, so an app
// built for that doesn't ask for the library. (UIKit's and Network's are already there: OKCompat16 uses them.)
#define OK_MOVED_LIBS @[ @"CoreNFC", @"ExtensionFoundation", @"ExtensionKit", @"FileProvider", @"HealthKit", @"HomeKit", @"NearbyInteraction", \
                         @"Photos", @"QuickLook", @"ShazamKit", @"SoundAnalysis", @"Vision" ]

// The libraries to start this app with: ours, and those of the frameworks above that the app or its own frameworks use.
static inline NSString *OKCompatLibraries(NSString *app) {
    NSMutableArray *files = [NSMutableArray array], *libs = [NSMutableArray arrayWithObject:OK_COMPAT_LIB];
    NSString *exe = [NSDictionary dictionaryWithContentsOfFile:[app stringByAppendingPathComponent:@"Info.plist"]][@"CFBundleExecutable"];
    if ([exe isKindOfClass:NSString.class]) [files addObject:[app stringByAppendingPathComponent:exe]];
    // An extension also uses the frameworks of the app it is in: App.app/PlugIns/Some.appex.
    NSMutableArray *dirs = [NSMutableArray arrayWithObject:app];
    if ([app hasSuffix:@".appex"]) [dirs addObject:app.stringByDeletingLastPathComponent.stringByDeletingLastPathComponent];
    for (NSString *d in dirs) {
        NSString *dir = [d stringByAppendingPathComponent:@"Frameworks"];
        for (NSString *f in [NSFileManager.defaultManager contentsOfDirectoryAtPath:dir error:nil])
            if ([f hasSuffix:@".framework"]) [files addObject:[NSString stringWithFormat:@"%@/%@/%@", dir, f, f.stringByDeletingPathExtension]];
            else if ([f hasSuffix:@".dylib"]) [files addObject:[dir stringByAppendingPathComponent:f]];
    }
    NSMutableSet *left = [NSMutableSet setWithArray:OK_MOVED_LIBS];
    NSData *main = nil;
    for (NSString *path in files) @autoreleasepool {
        // The list of libraries is at the start: a header that says how long it is, then the list. Some apps have over a hundred files.
        struct mach_header_64 h = {0}; int fd = open(path.fileSystemRepresentation, O_RDONLY | O_CLOEXEC);
        NSMutableData *head = nil;
        if (fd >= 0 && pread(fd, &h, sizeof h, 0) == sizeof h) {
            head = [NSMutableData dataWithLength:h.magic == MH_MAGIC_64 ? MIN(h.sizeofcmds, 1u << 20) : 65536];
            ssize_t got = pread(fd, head.mutableBytes, head.length, sizeof h); head.length = MAX(got, 0);
        }
        if (fd >= 0) close(fd);
        if (path != files.firstObject && [app hasSuffix:@".appex"]) {   // only the ones it links: widgets get little memory
            NSData *link = [[@"/" stringByAppendingString:path.lastPathComponent] dataUsingEncoding:NSUTF8StringEncoding];
            if (!main || ![main rangeOfData:link options:0 range:NSMakeRange(0, main.length)].length) continue;
        } else if (path == files.firstObject) main = head;
        for (NSString *l in left.allObjects) {
            NSData *name = [[NSString stringWithFormat:@"/%@.framework/%@", l, l] dataUsingEncoding:NSUTF8StringEncoding];
            if (!head || ![head rangeOfData:name options:0 range:NSMakeRange(0, head.length)].length) continue;
            [libs addObject:[NSString stringWithFormat:@"/usr/lib/swift/libswift%@.dylib", l]];
            [left removeObject:l];
        }
    }
    return [libs componentsJoinedByString:@":"];
}

// What dyld has to know to start it. The app's own frameworks can require whole libraries that iOS 16 doesn't
// have; dyld looks for those before okctl gets to change anything, so it finds ours under their names.
static inline void OKCompatEnvironment(NSMutableDictionary *env, NSString *libs) {
    NSString *had = env[@"DYLD_INSERT_LIBRARIES"];
    env[@"DYLD_INSERT_LIBRARIES"] = had.length ? [NSString stringWithFormat:@"%@:%@", libs, had] : libs;
    env[@"DYLD_FALLBACK_LIBRARY_PATH"] = env[@"DYLD_FALLBACK_FRAMEWORK_PATH"] = OK_COMPAT_NEWLIBS;
}
