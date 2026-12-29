/* hsguard: keeps Personal Hotspot sharing on for as long as the user wants it on.
 *
 *   hsguard status      print misd's and wifid's view of the hotspot and the recorded intent
 *   hsguard set <n>     ask misd for service state n (1023 on, 1022 off)
 *   hsguard run         the guard loop (launchd daemon com.okasi.okasikit.hsguard)
 *
 * misd publishes the hotspot in the dynamic store key com.apple.MobileInternetSharing
 * (State 1023 = sharing on, 1022 = off, Hosts.Current = clients; misd itself logs
 * "set state: state ON(1023)->OFF(1022)", measured on iOS 16.7). The guard:
 *
 *  - Learns that the user wants sharing whenever it starts running (whoever started it).
 *    The user turning it off in Settings or Control Center is recorded by OkasiKit's
 *    hooks there (notify state com.okasi.okasikit/hotspot-intent: 1 on, 2 off), and an
 *    off by the user in misd's own UState (1022) counts too.
 *  - Sharing is wanted but stopped (misd/wifid restarted, the cellular data context
 *    dropped, a carrier check failed, ...): ask misd to start it again
 *    (_NETRBClientSetGlobalServiceState 1023), pausing 5 s doubling to 60 s between
 *    attempts so a phone without cellular data is not hammered. If something keeps
 *    switching it off (state 1022, not a failure) right after each restart, 3 times
 *    within 10 minutes, the guard takes that as the user's choice and stops.
 *  - While sharing runs: wifid stops beaconing ("discoverable") 90 s after the last
 *    client leaves, after which nobody can rejoin, and takes the access point down
 *    90 s after that. Discovery is re-armed every 20 s, at once when it goes off, when
 *    the last client leaves and when the access point goes down (which is restarted). Turning the
 *    hotspot off in Control Center (it only stops discovery) is respected:
 *    notify state com.okasi.okasikit/hotspot-cc-off = 1.
 *  - With HSGUARD_AWAKE=1 ("Keep Hotspot Awake") the phone is kept from idle sleep while
 *    sharing runs (IOPM assertions).
 *
 * It reacts to dynamic store changes at once and also checks every 3 s, or every 30 s while
 * sharing is off and the user doesn't want it on.
 * HSGUARD_SIM=<file> reads "state ustate hosts disc" from that file and only logs its
 * actions (for testing without a SIM). Sign with hsguard.xml. */
#include <CoreFoundation/CoreFoundation.h>
#include <dispatch/dispatch.h>
#include <dlfcn.h>
#include <notify.h>
#include <stdarg.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <unistd.h>

/* SCDynamicStore is marked unavailable in the iOS SDK headers but exists at runtime. */
typedef const struct __SCDynamicStore *SCDynamicStoreRef;
typedef struct { CFIndex version; void *info; const void *(*retain)(const void *); void (*release)(const void *); CFStringRef (*copyDescription)(const void *); } SCDynamicStoreContext;
typedef void (*SCDynamicStoreCallBack)(SCDynamicStoreRef, CFArrayRef, void *);
extern SCDynamicStoreRef SCDynamicStoreCreate(CFAllocatorRef, CFStringRef, SCDynamicStoreCallBack, SCDynamicStoreContext *);
extern CFPropertyListRef SCDynamicStoreCopyValue(SCDynamicStoreRef, CFStringRef);
extern Boolean SCDynamicStoreSetNotificationKeys(SCDynamicStoreRef, CFArrayRef, CFArrayRef);
extern Boolean SCDynamicStoreSetDispatchQueue(SCDynamicStoreRef, dispatch_queue_t);

typedef uint32_t IOPMAssertionID;
extern int IOPMAssertionCreateWithName(CFStringRef type, uint32_t level, CFStringRef name, IOPMAssertionID *aid);
extern int IOPMAssertionRelease(IOPMAssertionID aid);

/* Not the other way round: with these swapped the guard never re-armed discovery while
 * sharing was on, and its "restart" request switched the hotspot off. */
#define ST_ON 1023
#define ST_OFF 1022
#define REARM_EVERY 20.0
#define TICK 3.0
#define TICK_OFF 30.0        /* sharing is off and nobody wants it on: the store says when that changes */
#define FIGHT_WINDOW 120.0   /* turned off again this soon after a restart = a "fight" */
#define FIGHTS_MAX 3         /* ... this many fights within FIGHTS_SPAN = the user means it */
#define FIGHTS_SPAN 600.0
#define INTENT_KEY "com.okasi.okasikit/hotspot-intent"
#define CC_OFF_KEY "com.okasi.okasikit/hotspot-cc-off"
#define MIS_KEY CFSTR("com.apple.MobileInternetSharing")

enum { INTENT_UNKNOWN = 0, INTENT_ON = 1, INTENT_OFF = 2 };

static void *(*netrbCreate)(dispatch_queue_t, void (^)(void *, uint32_t, void *));
static bool (*netrbGet)(void *, uint32_t *, uint32_t *);
static bool (*netrbSet)(void *, uint32_t);
static void *(*wifiCreate)(CFAllocatorRef, int);
static int (*wifiGetMIS)(void *), (*wifiGetDisc)(void *);
static void (*wifiSetMIS)(void *, int), (*wifiSetDisc)(void *, int);

static void *gNetrb, *gWifi;
static SCDynamicStoreRef gStore;
static dispatch_queue_t gQ;
static const char *gSim;

static void say(const char *fmt, ...) {
	char ts[32]; time_t t = time(NULL); strftime(ts, sizeof ts, "%F %T", localtime(&t));
	va_list ap; va_start(ap, fmt);
	printf("%s ", ts); vprintf(fmt, ap); printf("\n"); fflush(stdout);
	va_end(ap);
}

static double now(void) { struct timespec ts; clock_gettime(CLOCK_MONOTONIC, &ts); return ts.tv_sec + ts.tv_nsec / 1e9; }

static void load(void) {
	dlopen("/System/Library/PrivateFrameworks/WiFiKit.framework/WiFiKit", RTLD_NOW);
	void *w = dlopen("/System/Library/PrivateFrameworks/MobileWiFi.framework/MobileWiFi", RTLD_NOW);
	netrbCreate = dlsym(RTLD_DEFAULT, "_NETRBClientCreate");
	netrbGet = dlsym(RTLD_DEFAULT, "_NETRBClientGetGlobalServiceState");
	netrbSet = dlsym(RTLD_DEFAULT, "_NETRBClientSetGlobalServiceState");
	wifiCreate = dlsym(w, "WiFiManagerClientCreate");
	wifiGetMIS = dlsym(w, "WiFiManagerClientGetMISState");
	wifiSetMIS = dlsym(w, "WiFiManagerClientSetMISState");
	wifiGetDisc = dlsym(w, "WiFiManagerClientGetMISDiscoveryState");
	wifiSetDisc = dlsym(w, "WiFiManagerClientSetMISDiscoveryState");
	gQ = dispatch_queue_create("hsguard", DISPATCH_QUEUE_SERIAL);
	/* An empty event block rather than NULL, in case NETRB calls it without checking. */
	if (netrbCreate && netrbGet && netrbSet) gNetrb = netrbCreate(dispatch_queue_create("hsguard.netrb", NULL), ^(void *c, uint32_t e, void *i) {});
	if (wifiCreate && wifiGetMIS && wifiSetMIS && wifiGetDisc && wifiSetDisc) gWifi = wifiCreate(NULL, 0);
	gStore = SCDynamicStoreCreate(NULL, CFSTR("hsguard"), NULL, NULL);
}

typedef struct { int state, ustate, errnum, hosts, mis, disc; bool ok; } HS;

static int dictInt(CFDictionaryRef d, CFStringRef k) {
	int v = -1; CFTypeRef n = d ? CFDictionaryGetValue(d, k) : NULL;
	if (n && CFGetTypeID(n) == CFNumberGetTypeID()) CFNumberGetValue(n, kCFNumberIntType, &v);
	return v;
}

static HS readState(void) {
	HS h = { -1, -1, -1, -1, -1, -1, false };
	if (gSim) {
		FILE *f = fopen(gSim, "r");
		if (f) { h.ok = fscanf(f, "%d %d %d %d", &h.state, &h.ustate, &h.hosts, &h.disc) == 4; fclose(f); }
		h.mis = h.state == ST_ON;
		return h;
	}
	CFDictionaryRef d = gStore ? SCDynamicStoreCopyValue(gStore, MIS_KEY) : NULL;
	if (d && CFGetTypeID(d) == CFDictionaryGetTypeID()) {
		h.ok = true;
		h.state = dictInt(d, CFSTR("State"));
		h.ustate = dictInt(d, CFSTR("UState"));
		h.errnum = dictInt(d, CFSTR("Errnum"));
		CFDictionaryRef hosts = CFDictionaryGetValue(d, CFSTR("Hosts"));
		if (hosts && CFGetTypeID(hosts) == CFDictionaryGetTypeID()) h.hosts = dictInt(hosts, CFSTR("Current"));
	}
	if (d) CFRelease(d);
	if (gWifi) { h.mis = wifiGetMIS(gWifi); h.disc = wifiGetDisc(gWifi); }
	return h;
}

/* notifyd keeps a name's state only while someone holds a registration, so the tokens stay open. */
static int notifyToken(const char *name) {
	static int tokIntent = -1, tokCC = -1;
	int *t = !strcmp(name, INTENT_KEY) ? &tokIntent : &tokCC;
	if (*t < 0) notify_register_check(name, t);
	return *t;
}

static uint64_t notifyGet(const char *name) {
	uint64_t v = 0; int t = notifyToken(name);
	if (t >= 0) notify_get_state(t, &v);
	return v;
}

static void notifySet(const char *name, uint64_t v) {
	int t = notifyToken(name);
	if (t >= 0) notify_set_state(t, v);
}

static void startSharing(void) {
	if (gSim) { say("SIM: start sharing"); return; }
	if (gNetrb) netrbSet(gNetrb, ST_ON);
	else if (gWifi) wifiSetMIS(gWifi, 1);
}

static void rearmDiscovery(bool apDown) {
	if (gSim) { say("SIM: re-arm discovery"); return; }
	if (!gWifi) return;
	/* With nobody connected wifid also takes the access point down (mis=0) 90 s after
	 * discovery ends; discovery alone doesn't bring it back. */
	if (apDown) wifiSetMIS(gWifi, 1);
	wifiSetDisc(gWifi, 1);
}

/* --- guard --- */

static IOPMAssertionID gAsserts[2];
static bool gHeld;

static bool gAwake;   /* HSGUARD_AWAKE=1: "Keep Hotspot Awake" is on, so hold sleep assertions while sharing runs */

static void holdAwake(bool on) {
	on = on && gAwake;
	if (on == gHeld || gSim) return;
	if (on) {
		IOPMAssertionCreateWithName(CFSTR("NoIdleSleepAssertion"), 255, CFSTR("hsguard"), &gAsserts[0]);
		IOPMAssertionCreateWithName(CFSTR("PreventUserIdleSystemSleep"), 255, CFSTR("hsguard"), &gAsserts[1]);
	} else {
		for (int i = 0; i < 2; i++) if (gAsserts[i]) IOPMAssertionRelease(gAsserts[i]), gAsserts[i] = 0;
	}
	gHeld = on;
}

static HS gLast = { -2, -2, -2, -2, -2, -2, false };
static double gNextStart, gPause = 5, gNextRearm, gRestartedAt = -1e9;
static int gTries;
static double gFights[FIGHTS_MAX];
static int gFightCount;

static void setIntent(int v, const char *why) {
	if ((int)notifyGet(INTENT_KEY) == v) return;
	notifySet(INTENT_KEY, v);
	say("intent: %s (%s)", v == INTENT_ON ? "on" : v == INTENT_OFF ? "off" : "unknown", why);
}

static bool fight(double t) {
	/* Sharing stopped soon after the guard restarted it. Remember when; FIGHTS_MAX within FIGHTS_SPAN = give up. */
	int n = 0;
	for (int i = 0; i < gFightCount; i++) if (t - gFights[i] < FIGHTS_SPAN) gFights[n++] = gFights[i];
	gFightCount = n;
	if (gFightCount < FIGHTS_MAX) gFights[gFightCount++] = t;
	if (gFightCount < FIGHTS_MAX) return false;
	gFightCount = 0;   /* start counting afresh the next time the user turns it on */
	return true;
}

static dispatch_source_t gTimer;
static bool gWatched;   /* the dynamic store tells about changes */

static void pace(bool busy) {
	static int was = -1;
	busy = busy || !gWatched;
	if (!gTimer || busy == was) return;
	was = busy;
	double every = busy ? TICK : TICK_OFF;
	dispatch_source_set_timer(gTimer, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(every * NSEC_PER_SEC)), (uint64_t)(every * NSEC_PER_SEC), (uint64_t)(every / 12 * NSEC_PER_SEC));
}

static void check(const char *why) {
	HS h = readState();
	double t = now();
	bool running = h.state == ST_ON;
	bool wasRunning = gLast.state == ST_ON;

	if (h.state != gLast.state || h.ustate != gLast.ustate || h.errnum != gLast.errnum || h.hosts != gLast.hosts || h.mis != gLast.mis || h.disc != gLast.disc)
		say("state=%d ustate=%d errnum=%d clients=%d mis=%d disc=%d (%s)", h.state, h.ustate, h.errnum, h.hosts, h.mis, h.disc, why);

	if (running && !wasRunning) {
		setIntent(INTENT_ON, "sharing started");
		if (gTries) say("sharing is back after %d restart attempt(s)", gTries);
		gTries = 0; gPause = 5; gNextStart = 0;
	}
	if (h.ustate == ST_OFF && gLast.ustate == ST_ON) setIntent(INTENT_OFF, "turned off by the user (misd)");

	int intent = (int)notifyGet(INTENT_KEY);
	if (!running && wasRunning && intent == INTENT_ON) {
		// Only an explicit off (ST_OFF) right after a restart counts; failures (1020 etc.) are always retried.
		if (h.state == ST_OFF && t - gRestartedAt < FIGHT_WINDOW && fight(t)) {
			say("sharing keeps being turned off right after each restart: leaving it off");
			setIntent(INTENT_OFF, "repeatedly turned off");
			intent = INTENT_OFF;
		} else say("sharing stopped without the user turning it off: restarting it");
	}

	/* Also when misd's key is missing (misd not running): the request starts it on demand. */
	if (!running && intent == INTENT_ON && t >= gNextStart) {
		gTries++;
		if (gTries <= 10 || gTries % 60 == 0)   /* e.g. no cellular for hours: about one line an hour */
			say("restart attempt %d (state=%d errnum=%d)", gTries, h.state, h.errnum);
		startSharing();
		gRestartedAt = t;
		gNextStart = t + gPause;
		gPause = gPause * 2 > 60 ? 60 : gPause * 2;
	}

	/* Control Center's off only hides the hotspot. When it becomes discoverable again without the
	 * guard (Control Center on, opening Settings › Personal Hotspot), the user wants it visible again. */
	bool ccOff = notifyGet(CC_OFF_KEY) == 1;
	if (ccOff && running && wasRunning && h.disc == 1 && gLast.disc == 0) { notifySet(CC_OFF_KEY, 0); ccOff = false; say("discoverable again: re-arming resumes"); }
	if (running && !ccOff) {
		bool lastLeft = gLast.hosts > 0 && h.hosts == 0;
		bool wentOff = h.disc == 0 && gLast.disc != 0;
		bool apWentDown = h.mis == 0 && gLast.mis != 0;
		if (wentOff || lastLeft || apWentDown || t >= gNextRearm) {   /* still off: retried every REARM_EVERY */
			if (wentOff || lastLeft || apWentDown) say("re-arming discovery (%s)", apWentDown ? "the access point went down" : wentOff ? "it went off" : "the last client left");
			rearmDiscovery(h.mis == 0);
			gNextRearm = t + REARM_EVERY;
		}
	}
	holdAwake(running);
	pace(running || intent == INTENT_ON || gSim);
	gLast = h;
}

static void storeChanged(SCDynamicStoreRef s, CFArrayRef keys, void *info) { check("changed"); }

int main(int argc, char **argv) {
	setvbuf(stdout, NULL, _IOLBF, 0);
	gSim = getenv("HSGUARD_SIM");
	gAwake = getenv("HSGUARD_AWAKE") && !strcmp(getenv("HSGUARD_AWAKE"), "1");
	load();
	if (argc == 2 && !strcmp(argv[1], "status")) {
		HS h = readState();
		uint32_t s = 0, r = 0;
		bool got = gNetrb && netrbGet(gNetrb, &s, &r);
		printf("state=%d ustate=%d errnum=%d clients=%d mis=%d disc=%d intent=%llu cc-off=%llu misd-client=%s",
		       h.state, h.ustate, h.errnum, h.hosts, h.mis, h.disc, notifyGet(INTENT_KEY), notifyGet(CC_OFF_KEY), gNetrb ? "yes" : "no");
		if (got) printf(" netrb=%u/%u", s, r);
		printf("\n");
		return 0;
	}
	if (argc == 3 && !strcmp(argv[1], "set")) {
		if (!gNetrb) { fprintf(stderr, "no misd client\n"); return 2; }
		bool r = netrbSet(gNetrb, (uint32_t)atoi(argv[2]));
		printf("set %s -> %d\n", argv[2], r);
		return r ? 0 : 1;
	}
	if (argc != 2 || strcmp(argv[1], "run")) { fprintf(stderr, "usage: hsguard status | set <1023 on|1022 off> | run\n"); return 1; }

	say("start (misd client %s, wifi client %s%s)", gNetrb ? "ok" : "MISSING", gWifi ? "ok" : "MISSING", gSim ? ", SIMULATION" : "");
	SCDynamicStoreContext ctx = { 0 };
	SCDynamicStoreRef watch = gSim ? NULL : SCDynamicStoreCreate(NULL, CFSTR("hsguard.watch"), storeChanged, &ctx);
	const void *keys[] = { MIS_KEY };
	CFArrayRef ka = CFArrayCreate(NULL, keys, 1, &kCFTypeArrayCallBacks);
	if (!(watch && SCDynamicStoreSetNotificationKeys(watch, ka, NULL) && SCDynamicStoreSetDispatchQueue(watch, gQ)))
		say("dynamic store notifications unavailable, polling only");
	else gWatched = true;
	dispatch_source_t timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, gQ);
	dispatch_source_set_timer(timer, dispatch_time(DISPATCH_TIME_NOW, 0), (uint64_t)(TICK * NSEC_PER_SEC), NSEC_PER_SEC / 4);
	dispatch_source_set_event_handler(timer, ^{ check("tick"); });
	gTimer = timer;
	int asked;
	notify_register_dispatch(INTENT_KEY, &asked, gQ, ^(int t) { check("the user's choice"); });
	dispatch_resume(timer);
	dispatch_main();
}
