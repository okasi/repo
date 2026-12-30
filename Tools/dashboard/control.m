#import "control.h"
#include "pause.h"
#import <objc/message.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <mach/mach_time.h>
#include <notify.h>
#include <unistd.h>
#include "../../Shared/OKDash.h"

#pragma mark - Touches and keys

typedef const void *HID;
extern HID IOHIDEventSystemClientCreate(CFAllocatorRef);
extern void IOHIDEventSystemClientDispatchEvent(HID, HID);
extern HID IOHIDEventCreateDigitizerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
extern HID IOHIDEventCreateDigitizerFingerEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, uint32_t, double, double, double, double, double, Boolean, Boolean, uint32_t);
extern HID IOHIDEventCreateKeyboardEvent(CFAllocatorRef, uint64_t, uint32_t, uint32_t, Boolean, uint32_t);
extern HID IOHIDEventCreateUnicodeEvent(CFAllocatorRef, uint64_t, const uint8_t *, uint32_t, uint32_t, uint32_t);
extern void IOHIDEventAppendEvent(HID, HID, uint32_t);
extern void IOHIDEventSetIntegerValue(HID, uint32_t, int);
extern void IOHIDEventSetSenderID(HID, uint64_t);

#define SENDER 0x8000000817319372ULL

static void CPost(HID e) {
    static HID client;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ client = IOHIDEventSystemClientCreate(NULL); });
    if (!e) return;
    IOHIDEventSetSenderID(e, SENDER);
    if (client) IOHIDEventSystemClientDispatchEvent(client, e);
    CFRelease(e);
}

static BOOL gEdge;   // it came in over the edge of the screen: Control Center's swipe has to

static void CFinger(CPhase phase, CGPoint p) {
    uint64_t t = mach_absolute_time();
    uint32_t mask = phase == CMove ? 4 : 3;   // position, or range and touch
    BOOL on = phase != CUp;
    if (phase == CDown) gEdge = p.y > 0.985 || p.y < 0.01 || p.x < 0.01 || p.x > 0.99;
    if (gEdge) mask |= 0x800;   // kIOHIDDigitizerEventFromEdgeTip
    HID hand = IOHIDEventCreateDigitizerEvent(NULL, t, 3, 99, 1, mask, 0, 0, 0, 0, 0, 0, 0, on, 0);
    IOHIDEventSetIntegerValue(hand, 0xB0019, 1);   // the built-in screen
    IOHIDEventSetIntegerValue(hand, 4, 1);
    HID finger = IOHIDEventCreateDigitizerFingerEvent(NULL, t, 1, 3, mask, p.x, p.y, 0, 0, 0, on, on, 0);
    IOHIDEventSetIntegerValue(finger, 0xB0019, 1);
    IOHIDEventAppendEvent(hand, finger, 0);
    CFRelease(finger);
    CPost(hand);
}

static NSObject *CLock(void) {
    static NSObject *l;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ l = [NSObject new]; });
    return l;
}
static const void *gFinger;   // whose it is while it's down
static CGPoint gAt;

BOOL CTouch(const void *owner, CPhase phase, CGPoint p) {
    p = CGPointMake(MIN(1, MAX(0, p.x)), MIN(1, MAX(0, p.y)));
    @synchronized (CLock()) {
        if (phase == CDown ? gFinger != NULL : gFinger != owner) return NO;
        gFinger = phase == CUp ? NULL : owner;
        gAt = p;
        CFinger(phase, p);
    }
    return YES;
}

void CLift(const void *owner) {
    @synchronized (CLock()) {
        if (!gFinger || (owner && gFinger != owner)) return;
        gFinger = NULL;
        CFinger(CUp, gAt);
    }
}

BOOL CTap(CGPoint p, double seconds) { return CSwipe(p, p, seconds); }

BOOL CSwipe(CGPoint a, CGPoint b, double seconds) {
    int me = 0;   // only its address counts
    if (!CTouch(&me, CDown, a)) return NO;
    int steps = CGPointEqualToPoint(a, b) ? 0 : MAX(2, (int)(seconds * 60));
    if (!steps) OKPause(seconds);
    for (int i = 1; i <= steps; i++) {
        OKPause(seconds / steps);
        CTouch(&me, CMove, CGPointMake(a.x + (b.x - a.x) * i / steps, a.y + (b.y - a.y) * i / steps));
    }
    return CTouch(&me, CUp, b);
}

static void CPress(uint32_t page, uint32_t usage) {
    CPost(IOHIDEventCreateKeyboardEvent(NULL, mach_absolute_time(), page, usage, true, 0));
    OKPause(page == 7 ? 0.012 : 0.08);
    CPost(IOHIDEventCreateKeyboardEvent(NULL, mach_absolute_time(), page, usage, false, 0));
}

BOOL CKey(NSString *name) {
    static NSDictionary *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ keys = @{ @"return": @0x28, @"escape": @0x29, @"delete": @0x2a, @"tab": @0x2b, @"right": @0x4f, @"left": @0x50, @"down": @0x51, @"up": @0x52 }; });
    NSNumber *k = keys[name];
    if (!k) return NO;
    @synchronized (keys) { CPress(7, k.unsignedIntValue); }
    return YES;
}

BOOL CButton(NSString *name) {
    BOOL twice = [name isEqual:@"switcher"];
    if (!twice && ![name isEqual:@"home"] && ![name isEqual:@"lock"]) return NO;
    CPress(0x0c, [name isEqual:@"lock"] ? 0x30 : 0x40);
    if (twice) { OKPause(0.1); CPress(0x0c, 0x40); }
    return YES;
}

// As text, not as keys: those would come out by whatever layout iOS takes the keyboard for.
void CType(NSString *text) {
    static NSObject *one;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ one = [NSObject new]; });
    @synchronized (one) {
        // Password fields take one character at a time, and ignore more.
        NSUInteger piece = text.length <= 128 ? 1 : 16;
        NSMutableString *part = [NSMutableString string];
        void (^send)(void) = ^{
            if (!part.length) return;
            NSData *d = [part dataUsingEncoding:NSUTF16LittleEndianStringEncoding];
            CPost(IOHIDEventCreateUnicodeEvent(NULL, mach_absolute_time(), d.bytes, (uint32_t)d.length, 1, 0));
            OKPause(piece == 1 ? 0.008 : 0.015);
            part.string = @"";
        };
        [text enumerateSubstringsInRange:NSMakeRange(0, text.length) options:NSStringEnumerationByComposedCharacterSequences usingBlock:^(NSString *c, NSRange r, NSRange e, BOOL *stop) {
            BOOL line = [c isEqual:@"\n"] || [c isEqual:@"\r\n"] || [c isEqual:@"\r"];
            if (line || [c isEqual:@"\t"]) { send(); CKey(line ? @"return" : @"tab"); return; }
            if (c.length == 1 && [NSCharacterSet.controlCharacterSet characterIsMember:[c characterAtIndex:0]]) return;
            [part appendString:c];
            if (part.length >= piece) send();
        }];
        send();
    }
}

#pragma mark - Apps

#define SEND(type, o, s) ((type (*)(id, SEL))objc_msgSend)(o, sel_registerName(s))
static id CGet(id o, const char *s) { return [o respondsToSelector:sel_registerName(s)] ? SEND(id, o, s) : nil; }

NSArray *CApps(void) {
    dlopen("/System/Library/Frameworks/CoreServices.framework/CoreServices", RTLD_NOW);
    NSMutableArray *all = [NSMutableArray array];
    NSArray *apps = CGet(CGet(NSClassFromString(@"LSApplicationWorkspace"), "defaultWorkspace"), "allInstalledApplications");
    for (id a in [apps isKindOfClass:NSArray.class] ? apps : @[]) {
        NSString *bid = CGet(a, "bundleIdentifier"), *name = CGet(a, "localizedName");
        NSArray *tags = CGet(a, "appTags");
        if (bid.length && name.length && !([tags isKindOfClass:NSArray.class] && [tags containsObject:@"hidden"])) [all addObject:@{ @"id": bid, @"name": name }];
    }
    [all sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES selector:@selector(localizedCaseInsensitiveCompare:)] ]];
    return all;
}

BOOL COpen(NSString *bundle) {
    int (*launch)(CFStringRef, Boolean) = dlsym(dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW), "SBSLaunchApplicationWithIdentifier");
    return launch && launch((__bridge CFStringRef)bundle, false) == 0;
}

#pragma mark - What's on the screen

// Apps answer accessibility's questions only while this is on. It's a setting of iOS, so the file says that it's ours:
// it's turned off again after a crash too, by the next start or by okctl.
static int CAccess(const char *name, int value, BOOL set) {
    static void *lib;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lib = dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW); });
    void *f = lib ? dlsym(lib, name) : NULL;
    if (!f) return -1;
    if (set) { ((void (*)(int))f)(value); return value; }
    return ((int (*)(void))f)();
}

static NSObject *CReading(void) {
    static NSObject *l;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ l = [NSObject new]; });
    return l;
}

static NSMutableArray<NSDictionary *> *gLists;   // the last few: number -> {element, name}
static int gNext = 1;

void CElementsDone(void) {
    @synchronized (CReading()) {
        gLists = nil;
        if (access(OK_DASH_AX_PATH, F_OK) != 0) return;
        // Not if VoiceOver or the like has come to need it meanwhile.
        if (CAccess("_AXSCanDisableApplicationAccessibility", 0, NO) != 0) CAccess("_AXSApplicationAccessibilitySetEnabled", 0, YES);
        unlink(OK_DASH_AX_PATH);
    }
}

static BOOL CElementsOn(BOOL *fresh) {
    *fresh = NO;
    int on = CAccess("_AXSApplicationAccessibilityEnabled", 0, NO);
    if (on == 1) return YES;
    int fd = on == 0 ? open(OK_DASH_AX_PATH, O_WRONLY | O_CREAT, 0644) : -1;
    if (fd < 0) return NO;   // without the file nothing would put it back
    close(fd);
    CAccess("_AXSApplicationAccessibilitySetEnabled", 1, YES);
    *fresh = YES;
    return YES;
}

static Class CElement(void) {
    static Class c;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        void *h = dlopen("/System/Library/PrivateFrameworks/AXRuntime.framework/AXRuntime", RTLD_NOW);
        c = NSClassFromString(@"AXElement");
        for (NSString *s in @[ @"explorerElements", @"label", @"value", @"traits", @"frame", @"centerPoint", @"isVisible", @"pid", @"bundleId", @"applicationOrientation" ])
            if (![c instancesRespondToSelector:NSSelectorFromString(s)]) c = nil;
        if (![c respondsToSelector:@selector(systemWideElement)] || ![c respondsToSelector:NSSelectorFromString(@"applicationAtCoordinate:")] || ![c respondsToSelector:NSSelectorFromString(@"elementWithAXUIElement:")]) c = nil;
        // An app that hangs mustn't take us with it.
        const void *(*wide)(void) = h ? dlsym(h, "AXUIElementCreateSystemWide") : NULL;
        int (*timeout)(const void *, float) = h ? dlsym(h, "AXUIElementSetMessagingTimeout") : NULL;
        if (wide && timeout) timeout(wide(), 1.5f);
    });
    return c;
}

// Text as JSON can carry it, and not without end.
static NSString *CText(id v) {
    if ([v isKindOfClass:NSAttributedString.class]) v = [v string];
    if (!v) return @"";
    NSString *s = [[[NSString stringWithFormat:@"%@", v] stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""]   // where a picture was
                   stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (s.length > 400) s = [[s substringToIndex:[s rangeOfComposedCharacterSequenceAtIndex:400].location] stringByAppendingString:@"…"];
    NSData *d = [s dataUsingEncoding:NSUTF8StringEncoding allowLossyConversion:YES];
    return [[NSString alloc] initWithData:d encoding:NSUTF8StringEncoding] ?: @"";
}

static NSString *CRole(uint64_t t) {
    if (t & 1ULL << 53) return @"switch";
    if (t & 1ULL << 18) return t & 1 << 10 ? @"search field" : @"text field";
    if (t & 1 << 22) return @"app";
    if (t & 1 << 1) return @"link";
    if (t & 1) return @"button";
    if (t & 1 << 12) return @"adjustable";
    if (t & 1 << 16) return @"heading";
    if (t & 1 << 2) return @"image";
    return @"text";
}

static int CNotifyState(const char *name) {
    int token;
    uint64_t v = 0;
    if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return 0;
    notify_get_state(token, &v);
    notify_cancel(token);
    return v != 0;
}

static id CAppAt(double x, double y, CGSize s) {
    return ((id (*)(id, SEL, CGPoint))objc_msgSend)(CElement(), NSSelectorFromString(@"applicationAtCoordinate:"), CGPointMake(x * s.width, y * s.height));
}

// The app in front, and iOS itself where it lies over it (alerts, banners, Control Center).
static NSArray *CFront(CGSize *size) {
    static const void *(*wide)(void);
    static int (*copy)(const void *, long, CFTypeRef *);
    if (!copy) { wide = dlsym(RTLD_DEFAULT, "AXUIElementCreateSystemWide"); copy = dlsym(RTLD_DEFAULT, "AXUIElementCopyAttributeValue"); }
    if (!wide || !copy) return @[];
    const void *all = wide();
    id (^app)(long) = ^id(long attribute) {
        CFTypeRef e = NULL;
        copy(all, attribute, &e);
        if (!e) return nil;
        id a = ((id (*)(id, SEL, CFTypeRef))objc_msgSend)(CElement(), NSSelectorFromString(@"elementWithAXUIElement:"), e);
        CFRelease(e);
        return a;
    };
    id system = app(1000), front = app(1007) ?: system;   // SpringBoard; the app in front
    CFRelease(all);
    if (!system) return @[];
    CGSize s = SEND(CGRect, system, "frame").size;
    *size = s.width > s.height ? CGSizeMake(s.height, s.width) : s;
    if (size->width < 1) return @[];
    int me = SEND(int, system, "pid"), other = SEND(int, front, "pid");
    if (me == other) return @[ system ];
    if (SEND(int, CAppAt(0.5, 0.5, *size), "pid") == me) return @[ system ];
    for (int i = 0; i < 2; i++) if (SEND(int, CAppAt(0.5, i ? 0.95 : 0.09, *size), "pid") == me) return @[ system, front ];
    return @[ front ];
}

// iOS gives frames as the screen is held upright, but the points to touch as the app is turned, without saying how
// (applicationOrientation is 0 in every app). The turn that puts the points into their frames is the one.
static CGPoint CTurn(CGPoint p, int turn, CGSize s) {
    return turn == 1 ? CGPointMake(s.width - p.y, p.x) : turn == 2 ? CGPointMake(p.y, s.height - p.x) : p;
}
static BOOL CInside(CGRect f, CGPoint p) { return CGRectContainsPoint(CGRectInset(f, -2, -2), p); }

static double CRound(double v) { return round(v * 1000) / 1000; }

NSDictionary *CElements(void) {
    @synchronized (CReading()) {
        BOOL fresh;
        if (!CElement() || !CElementsOn(&fresh)) return nil;
        CFAbsoluteTime start = CFAbsoluteTimeGetCurrent();
        CGSize size = { 0 };
        NSArray *apps;
        NSMutableDictionary *found = [NSMutableDictionary dictionary];
        // Just turned on, or just opened, apps need a moment: until then there's nothing, or only the status bar.
        for (;;) {
            apps = CFront(&size);
            BOOL any = NO;
            for (id a in apps) {
                NSArray *e = CGet(a, "explorerElements");
                found[@(SEND(int, a, "pid"))] = e ?: @[];
                for (id x in e) if (any || (any = SEND(CGPoint, x, "centerPoint").y > 30)) break;
            }
            if (any || CFAbsoluteTimeGetCurrent() - start > (fresh ? 4 : 2)) break;
            OKPause(0.2);
        }
        NSMutableDictionary *list = [NSMutableDictionary dictionary];
        NSMutableArray *out = [NSMutableArray array];
        BOOL keys = NO, cut = NO;
        CGRect screen = { CGPointZero, size };
        for (id a in apps) {
            NSMutableArray *items = [NSMutableArray array];
            NSArray *all = found[@(SEND(int, a, "pid"))];
            int fits[3] = { 0 };
            int asked = 0;
            for (id e in all) {
                if (SEND(uint64_t, e, "traits") & 1 << 5) continue;   // the keyboard has its own way
                if (++asked > 40) break;
                CGRect f = SEND(CGRect, e, "frame");
                CGPoint c = SEND(CGPoint, e, "centerPoint");
                for (int i = 0; i < 3; i++) fits[i] += CInside(f, CTurn(c, i, size));
            }
            int turn = fits[1] > fits[0] && fits[1] >= fits[2] ? 1 : fits[2] > fits[0] ? 2 : 0;
            for (id e in all) {
                if (CFAbsoluteTimeGetCurrent() - start > 8 || list.count >= 400) { cut = YES; break; }
                uint64_t t = SEND(uint64_t, e, "traits");
                if (t & 1 << 5) { keys = YES; continue; }   // the keyboard's; typing doesn't need them
                if (!SEND(BOOL, e, "isVisible")) continue;
                CGRect f = SEND(CGRect, e, "frame");
                CGPoint c = CTurn(SEND(CGPoint, e, "centerPoint"), turn, size);
                if (!CGRectContainsPoint(screen, c)) continue;
                NSString *role = CRole(t), *label = CText(CGet(e, "label")), *value = CText(CGet(e, "value"));
                if (!label.length && !value.length && [role isEqual:@"text"]) continue;
                // A widget's frames are its own; where it takes touches is right.
                if (!CInside(f, c)) f = CGRectMake(c.x - f.size.width / 2, c.y - f.size.height / 2, f.size.width, f.size.height);
                f = CGRectIntersection(f, screen);
                if ([role isEqual:@"switch"]) value = value.boolValue ? @"on" : @"off";
                NSMutableDictionary *o = [@{ @"n": @(gNext), @"role": role, @"label": label, @"x": @(CRound(f.origin.x / size.width)), @"y": @(CRound(f.origin.y / size.height)),
                                             @"w": @(CRound(f.size.width / size.width)), @"h": @(CRound(f.size.height / size.height)) } mutableCopy];
                if (value.length) o[@"value"] = value;
                if (t & 1 << 8) o[@"disabled"] = @YES;
                if (t & 1 << 3) o[@"selected"] = @YES;
                if (t & 1 << 21) o[@"editing"] = @YES;
                [items addObject:o];
                list[@(gNext++)] = @{ @"element": e, @"name": label.length ? label : value, @"label": label, @"turn": @(turn), @"size": [NSValue valueWithBytes:&size objCType:@encode(CGSize)] };
            }
            NSString *bid = CText(CGet(a, "bundleId")), *name = CText(CGet(a, "label"));
            [out addObject:@{ @"id": bid, @"name": name.length ? name : [bid isEqual:@"com.apple.springboard"] ? @"iOS" : bid, @"items": items }];
        }
        if (!gLists) gLists = [NSMutableArray array];
        [gLists addObject:list];
        if (gLists.count > 4) [gLists removeObjectAtIndex:0];
        return @{ @"apps": out, @"keyboard": @(keys), @"cut": @(cut), @"locked": @(CNotifyState("com.apple.springboard.lockstate")), @"dark": @(CNotifyState("com.apple.springboard.hasBlankedScreen")) };
    }
}

NSString *CFind(int number, CGPoint *where, NSString **name) {
    @synchronized (CReading()) {
        NSDictionary *x = nil;
        for (NSDictionary *l in gLists) if (l[@(number)]) x = l[@(number)];
        id e = x[@"element"];
        // What has left the screen, like a closed alert's button, still answers. It isn't in the app's list any more.
        BOOL there = NO;
        CGSize now;
        if (e) for (id a in CFront(&now)) there = there || [CGet(a, "explorerElements") containsObject:e];
        // Rows are used again for other content: the same one must still say the same.
        if (!there || !SEND(BOOL, e, "isVisible") || ![CText(CGet(e, "label")) isEqual:x[@"label"]]) return @"That isn't on the screen any more. Read the screen again.";
        CGSize s;
        [x[@"size"] getValue:&s];
        CGPoint c = CTurn(SEND(CGPoint, e, "centerPoint"), [x[@"turn"] intValue], s);
        if (!CGRectContainsPoint((CGRect){ CGPointZero, s }, c)) return @"That isn't on the screen any more. Read the screen again.";
        *where = CGPointMake(c.x / s.width, c.y / s.height);
        *name = x[@"name"];
        return nil;
    }
}
