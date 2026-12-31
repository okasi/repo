# AGENTS.md

Guidance for coding agents working on OkasiKit. README.md is the user-facing
reference (features, `okctl`, keys, layout); this file covers how to work on the
code safely and how to ship a release.

## What this is

One rootless jailbreak package (`com.okasi.okasikit`) with one Settings pane.
It bundles exploit protection (`vendor/AntiDarkSword`, the Security page) and the hotspot keep-alive / VPN-sharing daemons,
plus our own SpringBoard, app, containermanagerd and battery features.
This repo is also the Sileo repo: `docs/` is served by GitHub Pages at
https://okasi.github.io/repo/, so **pushing to `main` publishes a release to users**.

- Targets: Dopamine/palera1n rootless (`/var/jb`), iOS 15–18, `arm64 arm64e`.
- Built against the iOS 16.5 SDK, deployment target 15.0.
- Reference device: iPhone 8 (D20AP), iOS 16.7.15, Dopamine 2.
  It is the only device things are actually run on. iOS 18 is checked statically only.

## Layout (where things go)

| Path | Runs in | Notes |
| --- | --- | --- |
| `Shared/OKPrefs.h` | everything | Setting keys and **defaults** (`OKDefaults`), file paths, notify names, `OKWriteSetting` |
| `Shared/OKDNS.h`, `Shared/OKHistory.h`, `Shared/OKDash.h` | okctl, Settings, dashboard | Private DNS choices; the battery history's record format; the dashboard's port and password hash |
| `Shared/OKChargeLimit.h` | okctl | Limit Charging's decision, plain C: after a change, run it on a Mac against simulated charges (new and worn batteries) |
| `Shared/OKHotspot.h` | hsdevices, okctl, Settings, dashboard | Device Controls: the rules and usage files, by MAC address, and their notify names |
| `Shared/OKStarts.h` | SpringBoard, okctl | Faster App Starts: `Tweaks/OKSystem/Starts.x` announces a start, `Tools/okctl/starts.m` learns and fetches |
| `Shared/OKHook.h` | tweaks | `OKHasMethod` guard used before every `%init` |
| `Tweaks/OKSystem/` | SpringBoard, Settings, App Store, appstored, itunesstored, installd | `Tweak.x` core, `Extras.x` most SpringBoard features, `Themes.x`, `Hotspot.x`, `ClassicLock.x` (iOS 6 Lock Screen; its view, `ClassicLockView.m`, is plain UIKit and runs in the Simulator), `ClassicHUD.x` (iOS 6 volume, ringer and Low Battery popups and charging battery; `ClassicHUDView.m` is plain UIKit, `ClassicHUDArt.m` plain Core Graphics so it can be compared with the originals on a Mac), `ClassicMotion.x` (iOS 6 unlock and app animations: Core Animation added on top, never a view's own values), `ClassicHome.x` (iOS 6 dock, folders, badges, names, page dots: our views beside iOS's, which are hidden, and all live), `ClassicBar.x` (iOS 6 status bar; SpringBoard draws every app's bar, so nothing runs in apps; `ClassicBarView.m` is plain UIKit), `HomeTorch.x` (hold Home for the flashlight), `Containers.x` (an icon per container, switching before the app opens), `Store.x` (App Store: Versions list, "Requires iOS" notice), `Switcher.x` (Close All in the app switcher) |
| `Tweaks/OKContainers/` | containermanagerd | per-app data containers |
| `Tweaks/OKIdentity/` | App Store apps that have containers, and their extensions | not a tweak ElleKit loads: `OKPatches` loads it (`loadIdentity`) from `/var/jb/usr/lib/okasikit`; a container's own identifiers and model, keychain and app group files, and the lock's cover (`Shared/OKIdentity.h`, `Shared/OKContainersState.h`) |
| `Tweaks/OKApp/` | every app | animation speed, container HOME, version reporting; `ClassicKeys.x` (iOS 6 keyboard; `ClassicKeysArt.c` is plain Core Graphics). UIKit keeps drawn keys on disk: raise `OK_KEYS_VERSION` whenever the drawing changes. `KeyHaptics.x` (keyboard haptics: adds players for space and Return to iOS's own typing engine; with haptics on, the app and not mediaserverd loads the key clicks, so iOS 6's click is exchanged there too) |
| `Tweaks/OKSounds/` | mediaserverd | iOS 6 sounds: hooks `AudioFileOpenURL` only. Never hook `open` there, it crashes. Loaded sounds are cached, so it restarts itself when the setting changes |
| `Tweaks/OKExtensions/` | extensionkitservice, pkd, dasd | newer-iOS apps' widgets, extensions and background launches: adds `OKCompat16.dylib` to their launch and has okctl catch them |
| `Tweaks/OKPatches/` | every Foundation process (backup fix only in backupd/BackupAgent2) | security fixes Apple hasn't shipped for this iOS, one switch each: Brotli (libcompression + JetEngine, decoder wrapped in `Brotli.c`, checked on a Mac with `check.c` + `scripts/check-brotli.sh`), TLS certificate chain (libboringssl), backups (MobileBackup), glyph shapes (CoreGraphics), XSLT in WebKit (libxslt), and the notification text AppPrediction logs (the old entries are blanked inside `duetexpertd`: the okctl daemon can't open that folder; `Tweak.x` has the stream's format). `notes/cve-audit/` lists the CVEs Apple fixed after iOS 16.7.16 and what each needs |
| `Tweaks/OKPatches/Emoji.x` | every process with CoreText | iOS 27 emoji, built into OKPatches so that processes load one library less: gives GSFont, CoreEmoji and EmojiFoundation our files and lists (`EmojiLists.h` holds iOS 27's keyboard categories, and the new single characters CoreText must be told the font has). Hook no function under four instructions here or in any app: the hook then takes a breakpoint, and apps that handle their own crashes (Edge) end there |
| `Tools/okctl/main.m` | root daemon + CLI | applies settings: launchd services, hotspot daemons, containers, battery/charging, clean up. `dns.m` (Private DNS) and `history.m`'s power log import run as short-lived `okctl` children, because launchd gives the daemon little memory |
| `Tools/okctl/entitlements.plist` | | add entitlements here when okctl calls a new private API |
| `Tools/hotspot/` | | builds pftun/misctl/hsguard from vendored sources, and our `hsdevices` (Device Controls, `hsdevices.m`): pf and dummynet rules per hotspot device. The kernel skips dummynet rules until a first pipe is made, and counts a packet that no filter rule matches twice; the comments there say how both are handled |
| `Tools/launcher/` | Home Screen | `OkasiKit.app`: opens `prefs:root=OkasiKit`; registered by `uicache` in postinst, unregistered in prerm |
| `Tools/compat/` | newer-iOS apps | builds `OKCompat16.dylib`, iOS 17/18 API for iOS 16 (`syms.txt` lists what it exports; `newapi.m` adds missing Objective-C methods, `kits.m` those of the media, Health, web and accessory frameworks; `metal.mm` converts newer shaders; `packs.mm` reads type names iOS 16's Swift can't); loaded by `Tweaks/OKSystem/Compat.x` and `Tools/okctl/compat.m`, see `Shared/OKCompat.h` |
| `Tools/identify/` | okctl (python3) | `okasikit-identify`: probes one hotspot device and prints JSON (name, kind, SF Symbol, details) |
| `Tools/dashboard/` | its own daemon, as mobile | web dashboard: `main.m` is the HTTP server and API, `video.m` is the live screen (H.264 at 60 frames a second), `screen.m` its JPEG pictures for browsers without video, `control.m` is Remote Control (touches and keys through IOKit, the screen's elements through AXRuntime), `web/` the page (no build step, no outside resources; the Content-Security-Policy forbids inline scripts). Settings come from the pane's plists; `dash*` and `relay*` keys must stay unsettable through `/api/set`; Private Relay has `/api/relay`, which asks for the dashboard's password again before it takes a new one. Everything that uses the phone must check `gControlAllowed` and, for the WebSocket, the origin. iOS gives an element's frame as the screen is held upright but its touch point as the app is turned, and elements that are gone still answer (`CFind` looks for them in the app's current list). Typing goes out as Unicode events, one character each: password fields ignore longer ones. Application accessibility is iOS's own setting: leave it as it was (`OK_DASH_AX_PATH`). `video.m` captures 8 ms after each refresh: earlier, some frames come out twice and others are missed. It marks the stream as in order (`VInOrder`), or browsers hold 8 frames back. A daemon's `usleep` and `mach_wait_until` take up to 66 ms instead of 2, so wait with `OKPause` (`pause.h`) or a strict timer. The page plays it with WebCodecs, which browsers offer only on 127.0.0.1 and https, elsewhere with a hidden video player; check both, and Safari's engine, with an app that draws its frame's number. Its red dot is `Tweaks/OKSystem/Dash.x` |
| `Tools/relay/` | its own daemon, as mobile | Share Private Relay (`Shared/OKRelay.h`): SOCKS5 and HTTP, all Network.framework. The instructions in the pane and on the dashboard are one text, `OKRelayGuide`. Connections are made in Safari's name (`nw_parameters_set_source_application_by_bundle_id`, needs `com.apple.private.network.socket-delegate`). `RRelayed` must say yes before anything is sent: `fail_closed` alone lets a connection out directly when iOS has no relay for it. To test that, build it with another bundle identifier. Its port on the hotspot is counted and blocked by `hsdevices` |
| `Tools/ios6/` | root, started by okctl when the iOS 6 theme is chosen or (with `sounds`) iOS 6 Sounds, or (with `look`) iOS 6 Home Screen or Status Bar is turned on | downloads the icons and sounds from Apple's iOS 6.1.3 update by byte range (offsets and SHA-256 in `main.m`) and writes the theme. Never commit Apple's artwork or sounds. Raise `OK_IOS6_VERSION` (`Shared/OKThemes.h`) or `OK_SOUNDS_VERSION` (`Shared/OKSounds.h`) or `OK_LOOK_VERSION` (`Shared/OKLook.h`) when its output changes. `Themes.x` draws other apps' icons, Calendar and Clock for a theme with `OKClassic` |
| `Tools/emoji/` | root, started by okctl when iOS 27 Emoji is turned on or a language comes into use | downloads the emoji font and lists from Apple's iOS 27.3.1 update by byte range (positions, cluster keys and SHA-256 in `main.m` and `languages.h`), and converts them. Never commit them. Raise `OK_EMOJI_VERSION` (`Shared/OKEmoji.h`) when its output changes. The font can only be made on iOS: a Mac's CoreText draws nothing for it |
| `Tools/tunnel/` | root, started by `okctl net` | Go: a container's tunnel interface with SOCKS5, HTTP or WireGuard behind it. Run `go test` there after a change (add `-race` for concurrency). `Tools/okctl/net.m` makes the kernel rules that hold the app to it |
| `Tools/tailscale/` | | entitlements for `tailscaled`, which `scripts/build-tailscale.sh` builds from Tailscale's source (Remote Access) |
| `Prefs/` | Settings | `OKRootListController.m` (root list, status rows, feature greying), one `Resources/<Page>.plist` per page; `OKHistoryController.m` (Battery History; its charts, `OKHistoryView.m`, are plain UIKit and run in the Simulator); `OKDeviceController.m` (one hotspot device) |
| `layout/` | | LaunchDaemon plist, PreferenceLoader entry, DEBIAN scripts |
| `vendor/` | | upstream code (`brotli` is the decoder only, unmodified from its release tag); keep changes minimal and note them in README "Layout" |
| `docs/` | | repo index, debs, depictions (`.json` for Sileo, `.html` for others), `index.html`, `wordmark.png` (Sileo depiction header; the Settings header draws the same `>okasi_kit` in code) |
| `notes/` | | how-tos that aren't part of the package (e.g. `dopamine-auto-resign.md`) |

## Build

```sh
export THEOS=$HOME/theos PATH=/opt/homebrew/opt/make/libexec/gnubin:$PATH
./scripts/build.sh          # full package + docs/debs + repo index
```

- `build.sh` is the only supported way to make a release deb. It builds `vendor/AntiDarkSword` with its own build system and merges it in. Its levels are stored as 2 (shown as Level 1) and 3 (Level 2); 1 is a level we removed and counts as 2. `config/target.mk` must keep defining `THEOS_PACKAGE_SCHEME_ROOTLESS`: without it the code looks outside `/var/jb` and does nothing in sandboxed apps, with no error. Its pane runs as mobile and can't load or unload a daemon: okctl does that for the Honeypot (`OKApplyDecoy`). A plain `make package` fails at staging without `.build/ads-stage`.
- To iterate on one component, use the same flags:

  ```sh
  make -C Tools/okctl -s ARCHS="arm64 arm64e" TARGET=iphone:clang:16.5:15.0 THEOS_PACKAGE_SCHEME=rootless
  ```

- Requires GNU make (Homebrew `make`, put first in `PATH`), ldid, dpkg, xz and Go (for `tailscaled`).
- `scripts/fetch-deps.sh` downloads XNU headers into `.deps/` (not committed). `scripts/build-tailscale.sh` builds `tailscaled` into `.build/tailscale/`, cached per Tailscale version; bump `VER` there to update it. `scripts/build-oui.sh` builds `.build/oui.txt` (MAC maker list) from Wireshark's `manuf`, fetched at most weekly.
- There are no unit tests. Verification happens on a device (see below).

## Code rules

- **Never hook without a guard.**
  - Every `%group` is `%init`ed only after `XHas(...)`/`OKHasMethod(...)` confirms each class/selector *and* its type encoding.
  - After `%init`, record it with `XFeature(@"name")`, which goes to `features.plist`. The pane greys out features that didn't hook.
  - A changed iOS version must disable a feature, never crash SpringBoard.
  - Hook every method you call on a private class through a declared `@interface`, and check it.
- **Settings flow:**
  - The pane and `okctl set` call `OKWriteSetting`, which writes cfprefsd *and* synchronously writes `/var/jb/var/mobile/Library/OkasiKit/settings.plist`, then posts `com.okasi.okasikit/apply`.
  - Components read through `OKPrefs.h` helpers and reload on that notification.
  - The pane shows what is in effect (`readPreferenceValue:` reads through `OKPrefs.h`), not cfprefsd's copy: the two can differ.
  - Don't read the cfprefsd plist directly: Dopamine stores it in different places for different processes.
- **Adding a setting** touches all of these:
  1. a default in `OKDefaults()`;
  2. the page plist in `Prefs/Resources/`;
  3. if hook-backed, the key→feature map in `OKRootListController.m` (search `magsafeAnimation`);
  4. the consumer (tweak or okctl);
  5. README: the feature section and the `okctl` "Keys:" list.
- **okctl:**
  - It's one file. Runtime state for the daemon lives under `/var/jb/var/mobile/Library/OkasiKit/*.plist` (e.g. `battery.plist`, `nopause.plist`, `rate.plist`) so it survives restarts.
  - **Teardown** (`okctl teardown`, run on uninstall) must restore anything we changed in iOS.
  - Keep logs low-volume: the daemon runs forever, and `okctl.log` is what users send for bug reports. Log state changes, not every timer tick.
- **Logging:** tweaks use `os_log_create("com.okasi.okasikit", "<component>")`. okctl's `OKLog` also goes to `/var/jb/var/log/okctl.log`.
- **Containers' network rules** (`Tools/okctl/net.m`): the kernel drops them with the process that made them, and a rule that scopes an app to an interface stops counting once that interface is gone. So a forked holder keeps the old rules until the next `okctl net` has its own (`NHold`), and `routeRules` leaves the app no other interface. After a change, watch from inside an app that new connections never leave directly while `okctl net` is restarted and killed, and while `okasikit-tunnel` is killed.
- **An app's container changes** only with the app closed, and okctl closes it before it posts `OK_NOTIFY_CONT_CHANGED`; SpringBoard waits for containermanagerd's answer to that before it opens the app.
- **Idle cost:** nothing of ours may poll while its feature has nothing to do. Wait for an event (notify, dynamic store, kernel event) and keep a slow timer (30 s or more, with leeway) as a fallback. Check with `proc_pid_rusage` wakeups at rest: each daemon under 0.2 a second.
- **Cost of every process start:** a tweak's filter counts too. ElleKit looks a `Bundles` entry up in each process, and one that isn't loaded there has CoreFoundation go through every framework (93 ms in a UIKit process). For a single app or daemon use `Executables`. `okctl` exchanges PreferenceLoader's filter for that reason (`OKFastPreferenceLoader`). The frameworks a tweak links count as well: one that linked WebKit loaded it and 81 more libraries into every app, widget and 40 daemons, so load such a framework with `dlopen` where a feature needs it. `MSFindSymbol` (use `dlsym` for exported names), `dladdr` in an add-image callback and `localizedCaseInsensitiveContainsString:` cost 1 to 3 ms each. Every library costs about 1 ms per process even when it does nothing, so add to an existing tweak, or have one load it where it's needed. Settings come from `OKReadPrefs()`, which all our tweaks in a process share. `_dyld_get_image_name(0)` is the jailbreak's library, not the program. Measure inside an `.app` too: much of `OKApp` runs only there. Measure by spawning an empty program 40 times and comparing its CPU time, old and new in turns: the CPU's speed changes by half between runs.
- **App starts wait for storage, not the processor.** On the 2 GB phone a cold start reads thousands of 16 KB pages one by one (Settings: 7,900 reads, 2.5 s; 0.8 s and 12 reads when they are in memory). Compare starts with other apps opened in between, on and off in turns; two starts in a row measure something else. App Store apps are encrypted: `mincore` on their files says nothing, only `mach_vm_page_range_query` on the running app does. Hinting whole files makes a large app slower, because it pushes itself out of memory.
- **ElleKit takes 48 KB per `MSHookFunction`** in each process (`MSHookMessageEx` takes none). Nearly all zeros, so it compresses well, but it counts against an extension's memory limit.
- **All our tweaks in a process share one copy of the settings with the defaults of whichever loaded first** (`OKReadPrefs`). A new key reads as off until every tweak on the phone is from the same build: install the whole package.
- **No endless Core Animation** for something that only switches now and then: while one runs, iOS draws the screen 60 times a second. Use a timer that stops when the view leaves its window.
- **Battery safety:** never raise thermal or battery protection thresholds, and never charge faster than thermalmonitord asks for. Charge-rate features may only make charging slower or stop it from pausing.
- Style:
  - ObjC with ARC.
  - Short comments explaining *why* (iOS quirks, measured values), not what.
  - Match the surrounding code; no new dependencies without a reason.
- Don't commit build output (`.theos/`, `packages/`, `.build/`, `.deps/`). `docs/debs/` holds **only the current deb**.

## Newer-iOS apps (`Tools/compat`)

- `build.py` fails when a symbol in `syms.txt` has no implementation. `OK_PROBE=1` leaves gaps instead, for development only.
- The library exports under Apple's names. Calling the function you replace from inside its replacement calls yourself forever; reach iOS's version another way (`style.format(self)`, not `formatted(style)`).
- Never name an app in code: everything goes by `OKNewerAppMinimum`. List a symbol in `syms.txt` as soon as it's implemented, not when an app first asks for it.
- `okctl compat` finds missing imports only. Objective-C methods iOS 16 lacks show up as crashes (`unrecognized selector`); UIKit, AVFoundation and the like answer zero instead (`addFallback` in `newapi.m`), other frameworks need the method added.
- `conforms.m` answers Swift's "does this type conform" questions from a table; it must give exactly what iOS would. After changing it, link a check that also asks the original (`OK_EXTRA`) and compare a few hundred thousand answers.
- `okctl` sends an import through every loaded library only when this iOS lacks it where the app looks (`OKExports`); dyld needs up to 0.1 ms for each, and doing it for all of them took up to half of the start. Keep the code each import goes through (`OKFixImage`) free of objects: large apps have 60,000, and the app waits meanwhile.
- Measure speed with Low Power Mode off (it nearly halves the CPU). `autoLowPower` turns it on after 5 minutes without a touch, also in the middle of a scripted test.
- `UIUpdateLink` without continuous updates rests after half a second without a layer commit (`newapi.m`). A timer that ticks for as long as an app is open keeps the CPU from sleeping: 60 wakeups a second while nothing moves is the sign.
- `ok_hook` only from a constructor: it stops all threads, and one of them may hold a lock it needs.
- iOS 17 and 18 moved some Swift libraries into their frameworks. The ones to load for an app are in `OK_MOVED_LIBS` (`Shared/OKCompat.h`).
- Scripts for web views are in `newapi.m` (`addWebScripts`). A blank web page is usually missing JavaScript: catch `error` events in every frame to see which.
- Apps often take system functions through their own frameworks' re-exports; `compat.m` follows those (`OKPassedOn`).
- iOS starts apps ahead of time and can freeze one while it loads, for minutes. Never give a launch a time limit. Launches frozen when okctl restarts are ended by `OKEndFrozen`.
- An empty reference to a type (`names.m`, `leftOut`) is normal: the app does without it on the iOS it targets. In the log, `the type for X+offset isn't on this iOS` gives the import slot; look it up with `dyld_info -fixups`. `Swift found no type for …` right before a crash names the type to add.
- Swift's answers to "does it conform" (`conforms.m`) and, for AttributeGraph only, "which type is this name" (`names.m`) are remembered in `memo.h`: ChatGPT asks 400,000 times while it starts. Never remember a no for a class, or past another library's loading.
- What okctl changes in each app is worked out once, by `okctl compat prepare` a while after a start that had nothing prepared, and kept in `OK_PREPARED_DIR`. It counts for one build of the library's symbols and one iOS. Raise `kPreparedVersion` when `OKDecide` or the format changes. An import no library has must stay with its own library, only optional: looked up everywhere, dyld goes through a thousand libraries for each.
- Tell an app about a trait change (`objc.m`) only when a trait it asked about really has another value at that object, and note the new value before calling it. Outlook's handlers set traits themselves: told about everything, they went round once a frame and used a whole CPU core.
- A widget has one background. Apps mark parts inside it with `containerBackground` too; those must draw nothing, or they cover the rest. What a widget drew is in `SystemData/com.apple.chrono/timelines/` of its extension's container, as property lists with every text, colour and frame.
- After a change to the library, look at each newer app's CPU use at rest as well: a loop shows no other sign. Give them 15 seconds; some work at full speed until then.
- Views added only as markers (gesture, scroll probes) need `.allowsHitTesting(false)`: an app may move its content away from under them, and they then swallow every touch.
- Dead taps while the view tree looks right: iOS 16's list rows remember where they were before the page moved (`listHit` in `newapi.m`). Tap at the old offset to check.
- Newer option numbers can throw on iOS 16 instead of returning an error (`LAPolicy` 3 and 4, `addPolicies`).
- App Store binaries that need iOS 26 lack the copy protection data iOS 16 reads. They can't start; leave it at that.
- The queue for app launches in `compat.m` is busy for half a second after each start. Anything an app may need right then, like the announcement of its extension, gets a queue of its own. In the system log, `not watched` for an extension means okctl answered too late; iOS logs only the first few crashes that follow.
- An app that keeps using CPU while nothing moves: swizzle `-[CALayer _copyRenderLayer:layerFlags:commitFlags:]` in an `OK_EXTRA` file and count per layer; the one committed 60 times a second, with its superlayers, names the view. Hidden list rows were one case (`addRowRest` in `newapi.m`).
- iOS ends extensions over a memory limit (30 MB for widgets, 24 MB for notification services) without a crash log: look for `per-process-limit` in the newest `JetsamEvent`. What we add counts, so `OKMoreMemory` (`compat.m`) lets the ones we add to use 80 MB. iOS puts its limit back at each change of state (started, asleep, awake), so it is set again on runningboardd's own events; check the limit over the widget's whole life, not just after the start.
- After changing `compat.m` or launch code, start one app 20 times or more: races there fail only one start in ten or so.

## Testing on a device

- Connect over USB:

  ```sh
  iproxy -u <udid> 2223:22 &
  ssh -p 2223 root@127.0.0.1
  ```

- Never put device passwords in files, commands or commits. Ask the user for them at runtime.
- To install a build: copy the deb, then `dpkg -i <deb>`. The postinst reloads okctl. Respring is only needed for SpringBoard tweaks: `killall SpringBoard`, or `sbreload`.
- Useful checks:
  - `okctl status`, `okctl battery`
  - `tail /var/jb/var/log/okctl.log`
  - `cat /var/jb/var/mobile/Library/OkasiKit/features.plist`
  - new crash logs in `/var/mobile/Library/Logs/CrashReporter/`, especially SpringBoard and okctl
- Open a pane page directly: `uiopen 'prefs:root=OkasiKit&path=battery'`.
- If the daemon would interfere with a CLI test, unload it, then load it again afterwards:

  ```sh
  launchctl unload /var/jb/Library/LaunchDaemons/com.okasi.okasikit.okctl.plist
  ```

- **Clean up after testing:** remove any debug dylibs, test binaries or scratch files you put on the phone. Put changed settings back to what they were, and stop `iproxy`.
- When reporting, say plainly what was verified on the device and what wasn't. Some features need hardware you may not have, such as a Qi pad.

## Release flow

Bump the version every time something user-visible ships (`1.6.10` → `1.6.11`).

Check whether the Security page's user agents are still current ("Latest iOS" above all). They are fixed text in two places, `vendor/AntiDarkSword/ADSUserAgents.h` (the default) and `antidarkswordprefs/Resources/Root.plist` (the list). When one changes, add the old string to `ads_current_ua`, so a saved choice moves along. `OK_IOS18` in `Shared/OKPrefs.h` (what newer-iOS apps are told) follows the last iOS 18 too. Safari on iOS 26 and later still says `iPhone OS 18_7`; only `Version/` follows iOS.

1. Update the version in `control`, `docs/index.html` and `docs/depictions/com.okasi.okasikit.html`.
2. In `docs/depictions/com.okasi.okasikit.json`:
   - insert a `DepictionSubheaderView` (version) and a `DepictionMarkdownView` (user-facing changelog) at the start of `tabs[1].views`;
   - update the `Version` row in `tabs[0]`;
   - write it with Python: `json.dump(d, f, indent=1, ensure_ascii=False)`.
3. Update README.md for any changed behaviour, settings or keys.
4. Remove the previous deb with `git rm -q docs/debs/<old>.deb`, then run `./scripts/build.sh`. It copies the new deb and regenerates `Packages*` and `Release`.
5. Install on the test device and verify.
6. Commit everything, including `docs/`:
   - message: `OkasiKit X.Y.Z: <summary>`;
   - body: the technical *why*;
   - end the message with the co-author trailer.
7. Push, but **only when the user has asked for a release**, because pushing publishes it. Then confirm `https://okasi.github.io/repo/Packages` shows the new version (Pages takes a minute or two).

Changelog text is for users: what changed and what they'll notice, with no internal names.

## Privacy

Don't put the user's email, device UDIDs, passwords, or personal names in code, commits, depictions or logs.
