// Personal Hotspot: record what the user chooses, for the hotspot guard (Tools/hotspot/hsguard.c).
//
// The guard restarts sharing whenever it stops without the user turning it off, so it
// needs to know when the user did turn it off. These hooks write that into notify states:
//   com.okasi.okasikit/hotspot-intent   1 = the user turned sharing on, 2 = off
//                                       (Settings › Personal Hotspot › Allow Others to Join,
//                                        or Control Center when it changes the service)
//   com.okasi.okasikit/hotspot-cc-off   1 = turned off in Control Center, which only stops the
//                                       hotspot from being discoverable; the guard then stops
//                                       re-arming discovery. 0 again when turned back on.
// The classes live in bundles (ConnectivityModule in SpringBoard, WirelessModemSettings in
// Settings) that load on demand, so the hooks are installed when their image is loaded.

#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#include <mach-o/dyld.h>
#include <notify.h>
#include <os/log.h>

#define HS_INTENT "com.okasi.okasikit/hotspot-intent"
#define HS_CC_OFF "com.okasi.okasikit/hotspot-cc-off"
// misd service states: misd logs "state ON(1023)->OFF(1022)" (iOS 16.7).
#define HS_MIS_ON 1023
#define HS_MIS_OFF 1022

// Tokens stay registered: notifyd drops a name's state when nobody holds it. SpringBoard
// registers both at launch, so the states outlive a restart of the guard daemon.
static int tIntent = -1, tCC = -1;
static int HSToken(const char *name) {
    int *t = strcmp(name, HS_INTENT) ? &tCC : &tIntent;
    if (*t < 0 && notify_register_check(name, t) != NOTIFY_STATUS_OK) *t = -1;
    return *t;
}

static void HSSet(const char *name, uint64_t v) {
    int t = HSToken(name);
    if (t < 0) return;
    notify_set_state(t, v);
    notify_post(name);   // the guard looks at once
    os_log(OS_LOG_DEFAULT, "OkasiKit hotspot: %{public}s = %llu", name, v);
}

static void HSUserChose(BOOL on) {
    HSSet(HS_INTENT, on ? 1 : 2);
    if (on) HSSet(HS_CC_OFF, 0);
}

@interface CCUIConnectivityHotspotViewController : NSObject
- (BOOL)_toggleState;
@end

@interface WirelessModemController : NSObject
@end

%group HotspotCC
%hook CCUIConnectivityHotspotViewController
- (void)buttonTapped:(id)sender {
    if ([self respondsToSelector:@selector(_toggleState)]) {   // unknown state: record nothing
        if ([self _toggleState]) HSSet(HS_CC_OFF, 1);
        else HSUserChose(YES);
    }
    %orig;
}
- (void)_setGlobalServiceState:(int)state {
    if (state == HS_MIS_ON || state == HS_MIS_OFF) HSUserChose(state == HS_MIS_ON);
    %orig;
}
%end
%end

%group HotspotSettings
%hook WirelessModemController
- (void)setInternetTethering:(id)value specifier:(id)spec {
    if ([value respondsToSelector:@selector(boolValue)]) HSUserChose([value boolValue]);
    %orig;
}
%end
%hook MISManager
- (void)setState:(int)state {
    if (state == HS_MIS_ON || state == HS_MIS_OFF) HSUserChose(state == HS_MIS_ON);
    %orig;
}
%end
%end

static BOOL gCCDone, gSettingsDone, gIsSpringBoard, gPending;

static void HSInstall(void) {
    gPending = NO;
    if (gIsSpringBoard && !gCCDone && objc_getClass("CCUIConnectivityHotspotViewController")) {
        gCCDone = YES;
        %init(HotspotCC);
    }
    if (!gIsSpringBoard && !gSettingsDone && objc_getClass("WirelessModemController") && objc_getClass("MISManager")) {
        gSettingsDone = YES;
        %init(HotspotSettings);
    }
}

static void HSImageAdded(const struct mach_header *mh, intptr_t slide) {
    // Not under dyld's lock: check on the main queue once the image is set up.
    if (gPending || (gIsSpringBoard ? gCCDone : gSettingsDone)) return;
    gPending = YES;   // one check queued at a time
    dispatch_async(dispatch_get_main_queue(), ^{ HSInstall(); });
}

%ctor {
    NSString *proc = [NSProcessInfo processInfo].processName;
    gIsSpringBoard = [proc isEqualToString:@"SpringBoard"];
    if (!gIsSpringBoard && ![proc isEqualToString:@"Preferences"]) return;
    if (gIsSpringBoard) { HSToken(HS_INTENT); HSToken(HS_CC_OFF); }
    _dyld_register_func_for_add_image(HSImageAdded);   // also called for images already loaded
}
