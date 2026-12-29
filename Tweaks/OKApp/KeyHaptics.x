// keyHaptics: a tap in the hand for every key, with one of its own for space
// and for Return.
//
// iOS 16 can do this itself (Settings > Sounds & Haptics > Keyboard Feedback)
// with an engine made for typing: it uses little power and starts before the
// first key. So that engine is switched on here rather than adding a second
// one, and nothing is ever felt twice. iOS numbers what happens on the
// keyboard and keeps a player for each number; Return shares its number with
// Shift and 123. Space and Return get numbers and players of their own.
//
// The players also play the key's click, so its file is named in ours too, and
// iOS 6 Sounds has to exchange it here (gClick) instead of in mediaserverd.
// iOS still decides about sound, silent mode, dictation and System Haptics.

#import <UIKit/UIKit.h>
#import <os/log.h>
#include <dlfcn.h>
#include <notify.h>
#import "../../Shared/OKHook.h"
#import "../../Shared/OKPrefs.h"
#import "../../Shared/OKSounds.h"

// iOS's own numbers, and the ones we add. Its letters are intensity 0.51, sharpness 0.31.
enum { HSpace = 2, HOther = 7, HOurSpace = 1002, HOurReturn = 1007 };
static const struct { long long ours, usual; float intensity, sharpness; } kKeys[] = {
    { HOurSpace,  HSpace, 0.68, 0.10 },   // softer and deeper
    { HOurReturn, HOther, 0.78, 0.62 },   // firmer and crisper
};
#define CLICKS @"/Library/Audio/Tunings/Generic/Haptics/AudioResources/Key"   // Click, Delete and Modifier

#define HTock (OK_SOUNDS_DIR @"/Tock.caf")

static os_log_t gHLog;
static BOOL gHaptics, gClick, gHooked;
static BOOL gStale;                       // iOS may have read its switch before our setting changed
static long long gKey;                    // the key being pressed, if it's one of ours (main thread)
static __weak id gGenerator;              // one per app
static Ivar gQueue, gEngine, gPlayers, gSounds;

@interface OKHTree : NSObject             // UIKBTree
- (int)interactionType;
@end
@interface OKHEngine : NSObject           // CHHapticEngine
- (id)createPlayerWithPattern:(id)pattern error:(NSError **)error;
@end
@interface OKHPattern : NSObject          // CHHapticPattern
- (id)initWithDictionary:(NSDictionary *)d error:(NSError **)error;
@end
@interface OKHGenerator : NSObject        // _UIKBFeedbackGenerator
- (void)_keyboardPreferencesDidUpdateNotification:(NSNotification *)n;
@end
@interface OKHCapability : NSObject
- (BOOL)supportsHaptics;
@end
@interface NSObject (OKHaptics)
+ (OKHCapability *)capabilitiesForHardware;
@end

static BOOL HSupported(void) {
    static BOOL yes;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        dlopen("/System/Library/Frameworks/CoreHaptics.framework/CoreHaptics", RTLD_LAZY);
        yes = OKHasMethod(gHLog, @"CHHapticEngine", @selector(capabilitiesForHardware), YES, "@")
            && OKHasMethod(gHLog, @"CHHapticEngine", @selector(createPlayerWithPattern:error:), NO, "@@@")
            && OKHasMethod(gHLog, @"CHHapticPattern", @selector(initWithDictionary:error:), NO, "@@@")
            && [[NSClassFromString(@"CHHapticEngine") capabilitiesForHardware] supportsHaptics];
    });
    return yes;
}

static id HPlayer(OKHEngine *engine, float intensity, float sharpness) {
    id (^param)(NSString *, float) = ^(NSString *name, float v) { return @{ @"ParameterID": name, @"ParameterValue": @(v) }; };
    NSDictionary *d = @{
        @"Version": @1.1,
        @"Configuration": @{ @"HapticPowerUsage": @"LowPower", @"Locality": @"FullGamut", @"Priority": @"LowPriority", @"UsageCategory": @"iOSKeyboard" },
        @"Pattern": @[
            @{ @"Event": @{ @"Time": @0, @"EventType": @"AudioCustom", @"EventWaveformPath": CLICKS @"Modifier.caf", @"EventWaveformUseVolumeEnvelope": @NO,
                            @"EventParameters": @[ param(@"AudioVolume", 0.45) ] } },
            @{ @"Event": @{ @"Time": @0, @"EventType": @"HapticTransient",
                            @"EventParameters": @[ param(@"HapticIntensity", intensity), param(@"HapticSharpness", sharpness) ] } },
        ],
    };
    NSError *e = nil;
    id pattern = [[NSClassFromString(@"CHHapticPattern") alloc] initWithDictionary:d error:&e];
    id player = pattern ? [engine createPlayerWithPattern:pattern error:&e] : nil;
    if (!player) os_log(gHLog, "no key haptic: %{public}@", e);
    return player;
}

// Adds our numbers to what iOS made; it makes them again after a pause. Runs
// on the generator's queue, where iOS uses them. A key whose player can't be
// made gets iOS's.
static void HAdd(id gen) {
    NSDictionary *players = object_getIvar(gen, gPlayers), *sounds = object_getIvar(gen, gSounds);
    id engine = object_getIvar(gen, gEngine);
    if ([players isKindOfClass:NSDictionary.class] && players.count && engine && !players[@(kKeys[0].ours)]) {
        NSMutableDictionary *all = [players mutableCopy];
        for (size_t i = 0; i < sizeof(kKeys) / sizeof(kKeys[0]); i++)
            all[@(kKeys[i].ours)] = HPlayer(engine, kKeys[i].intensity, kKeys[i].sharpness) ?: players[@(kKeys[i].usual)];
        object_setIvarWithStrongDefault(gen, gPlayers, [all copy]);
    }
    if ([sounds isKindOfClass:NSDictionary.class] && sounds.count && !sounds[@(kKeys[0].ours)]) {
        NSMutableDictionary *all = [sounds mutableCopy];
        for (size_t i = 0; i < sizeof(kKeys) / sizeof(kKeys[0]); i++) all[@(kKeys[i].ours)] = sounds[@(kKeys[i].usual)];
        object_setIvarWithStrongDefault(gen, gSounds, [all copy]);
    }
}

static BOOL HPrepare(id gen) {
    if (!gHaptics || !HSupported()) return NO;
    dispatch_queue_t queue = object_getIvar(gen, gQueue);
    if (!queue) return NO;
    dispatch_async(queue, ^{ HAdd(gen); });
    return YES;
}

// iOS 6's click in place of the one a pattern names.
%group KeyClick
%hook CHHapticPattern
- (id)initWithDictionary:(NSDictionary *)d error:(NSError **)error {
    if (!gClick || ![d isKindOfClass:NSDictionary.class] || ![d[@"Pattern"] isKindOfClass:NSArray.class]) return %orig;
    NSMutableArray *parts = [NSMutableArray array];
    BOOL found = NO;
    for (NSDictionary *part in d[@"Pattern"]) {
        NSDictionary *event = [part isKindOfClass:NSDictionary.class] ? part[@"Event"] : nil;
        NSString *path = [event isKindOfClass:NSDictionary.class] ? event[@"EventWaveformPath"] : nil;
        if ([path isKindOfClass:NSString.class] && [path hasPrefix:CLICKS] && !access(HTock.fileSystemRepresentation, R_OK)) {
            NSMutableDictionary *e = [event mutableCopy], *p = [part mutableCopy];
            e[@"EventWaveformPath"] = HTock;
            p[@"Event"] = e;
            [parts addObject:p];
            found = YES;
        } else [parts addObject:part];
    }
    if (!found) return %orig;
    NSMutableDictionary *all = [d mutableCopy];
    all[@"Pattern"] = parts;
    return %orig(all, error);
}
%end
%end

%group KeyHaptics
// iOS's own Haptic switch, 0 for off. Settings reads it another way, so its page still shows what's chosen there.
%hook UIKeyboardPreferencesController
- (long long)visceral { return gHaptics && HSupported() ? 2 : %orig; }
%end

%hook UIKeyboardLayoutStar
- (void)playKeyClickSoundForKey:(OKHTree *)key {
    int action = [key interactionType];
    gKey = !gHaptics ? 0 : action == 15 ? HOurSpace : action == 13 ? HOurReturn : 0;
    %orig;
    gKey = 0;
}
%end

%hook _UIKBFeedbackGenerator
// Made ahead: it takes 50 ms, which can be felt on the first space.
- (void)activateWithCompletionBlock:(id)done {
    static BOOL click;
    if (gClick && !click && HSupported()) {   // UIKit loads Core Haptics about now, before that there's nothing to hook
        click = YES;
        %init(KeyClick);
    }
    gGenerator = self;
    if (gStale) {
        gStale = NO;
        [(OKHGenerator *)self _keyboardPreferencesDidUpdateNotification:nil];
    }
    %orig;
    HPrepare(self);
}

- (void)actionOccurred:(long long)action atLocation:(CGPoint)p {
    for (size_t i = 0; gKey && i < sizeof(kKeys) / sizeof(kKeys[0]); i++) {
        if (kKeys[i].ours != gKey || kKeys[i].usual != action || !HPrepare(self)) continue;
        action = gKey;
        break;
    }
    %orig(action, p);
    HPrepare(self);   // iOS makes its players again after a pause
}
%end
%end

static Ivar HIvar(const char *name, const char *type) {
    Class c = NSClassFromString(@"_UIKBFeedbackGenerator");
    Ivar v = c ? class_getInstanceVariable(c, name) : NULL;
    const char *t = v ? ivar_getTypeEncoding(v) : NULL;
    if (t && !strcmp(t, type)) return v;
    os_log(gHLog, "skip %{public}s: %{public}s", name, t ?: "missing");
    return NULL;
}

static void HLoad(void) {
    BOOL was = gHaptics;
    gHaptics = OKBool(OKReadPrefs(), @"keyHaptics");
    // An app that's open has read iOS's switch already. If its keyboard isn't known yet, the next time it opens will do.
    if (gHaptics != was) {
        gStale = !gGenerator;
        [(OKHGenerator *)gGenerator _keyboardPreferencesDidUpdateNotification:nil];
    }
    gClick = OKBool(OKReadPrefs(), @"classicSounds") && OKSoundsReady();
    if ((!gHaptics && !gClick) || gHooked) return;
    gHooked = YES;
    gQueue = HIvar("_queue", "@\"NSObject<OS_dispatch_queue>\"");
    gEngine = HIvar("_engine", "@\"CHHapticEngine\"");
    gPlayers = HIvar("_players", "@\"NSDictionary\"");
    gSounds = HIvar("_systemSounds", "@\"NSDictionary\"");
    if (gQueue && gEngine && gPlayers && gSounds
        && OKHasMethod(gHLog, @"UIKeyboardPreferencesController", @selector(visceral), NO, "q")
        && OKHasMethod(gHLog, @"_UIKBFeedbackGenerator", @selector(_keyboardPreferencesDidUpdateNotification:), NO, "v@")
        && OKHasMethod(gHLog, @"_UIKBFeedbackGenerator", @selector(actionOccurred:atLocation:), NO, "vq{")
        && OKHasMethod(gHLog, @"_UIKBFeedbackGenerator", @selector(activateWithCompletionBlock:), NO, "v@")
        && OKHasMethod(gHLog, @"UIKeyboardLayoutStar", @selector(playKeyClickSoundForKey:), NO, "v@")
        && OKHasMethod(gHLog, @"UIKBTree", @selector(interactionType), NO, "i"))
        %init(KeyHaptics);
}

%ctor {
    NSString *path = NSBundle.mainBundle.bundlePath;
    if (![path hasSuffix:@".app"] && ![path hasSuffix:@".appex"]) return;
    gHLog = os_log_create("com.okasi.okasikit", "haptics");
    HLoad();
    int token;
    notify_register_dispatch(OK_NOTIFY_APPLY, &token, dispatch_get_main_queue(), ^(int t) { HLoad(); });
    notify_register_dispatch(OK_NOTIFY_SOUNDS, &token, dispatch_get_main_queue(), ^(int t) { HLoad(); });
}
