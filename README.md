<p align="center"><img src="docs/wordmark.png" width="420" alt="&gt;okasi_kit"></p>

**OkasiKit** is one rootless jailbreak package with one Settings pane: AntiDarkSword, Personal Hotspot keep-alive and VPN sharing, Tailscale, newer-iOS App Store apps, per-app containers, icon themes, battery control and more. iOS 15–18, Dopamine and palera1n, `arm64` and `arm64e`, GPL-3.0.

[Install](#install) · [Compatibility](#compatibility) · [Features in detail](#features-in-detail) · [`okctl`](#okctl) · [Building](#building)

An **OkasiKit** icon on the Home Screen opens the pane directly (long-press → Remove App → Remove from Home Screen to hide it; it stays in the App Library).

| Area | What it does | Based on |
| --- | --- | --- |
| Security | WebKit / iMessage exploit mitigation | [AntiDarkSword](https://github.com/EolnMsuk/AntiDarkSword) 5.0.1 (vendored) |
| Personal Hotspot | Keeps the hotspot and phone awake, keeps locked iPhone/iPad clients connected, shares the phone's VPN with hotspot clients | [ios-hotspot-vpn-keepalive](https://github.com/maliv2/ios-hotspot-vpn-keepalive) (vendored) |
| Remote Access | Runs Tailscale on the phone, logged in from the pane; devices on the hotspot become reachable from the tailnet | [Tailscale](https://github.com/tailscale/tailscale) 1.106.7 (BSD-3-Clause, built from source) |
| Software Update | Hides the update badge on Settings, stops the OTA update daemons | — |
| Performance | Optionally stops background diagnostics and indexing services | service list from [iOS-Performance-Tweaks](https://github.com/flylarb/iOS-Performance-Tweaks) |
| Newer-iOS apps | Download any version of an app from its App Store page, report a newer iOS on purchases, let apps that need a newer iOS install and start (iOS 16) | own implementation, ideas from [MuffinStore](https://github.com/mineek/MuffinStore) and [appstoretroller](https://github.com/mineek/appstoretroller) |
| Containers | Several separate copies of an app's data, switched from its icon menu | inspired by Crane (independent implementation) |
| Keep Running | Chosen apps never suspend, even with the phone locked | own implementation of the idea behind Immortalizer |
| Animations | Faster SpringBoard and in-app animations, skip the unlock icon fly-in, calm editing jiggle, old-TV lock animation, iOS 26-style button pop-outs | own implementations of the ideas behind Speedster, TVLock and PopOutButtons |
| Themes | Anemone / SnowBoard icon themes (IconBundles) on the Home Screen, dock, folders, App Library and app switcher, applied live; one theme at a time | own Anemone-compatible engine (Anemone itself is closed source and rootful-only) |
| Notifications | Banners and Lock Screen notifications tinted with their app's icon colour | own implementation of the idea behind Velvet |
| Lock Screen | The iOS 6 Lock Screen with slide to unlock, or skip the Lock Screen: waking goes straight to the Home Screen (passcode still required when set) | own implementation |
| Control Center | Wi-Fi / Bluetooth buttons turn the radio fully off instead of "until tomorrow" | own implementation of the idea behind RealCC |
| Battery | Pause charging at a chosen level; never let iOS pause charging (wired or Qi); MagSafe charging ring on any charger; turn off the charging chime | own implementations of the ideas behind ChargeLimiter and MagSafe Enabler |
| Clean Up | Clear app caches, crash logs, downloaded packages and old temporary files | own implementation of the idea behind iCleaner |
| Security Fixes | Fixes for iOS bugs Apple hasn't patched for this iOS: Brotli decoding in every app, TLS certificate check, backups opening iMessage attachments | [Brotli](https://github.com/google/brotli) 1.2.1 (MIT, vendored); the last two follow the ideas of iCrazeiOS's BoringSSLCertFix and MobileBackupFix |
| Recommended | Links to Solid Glass and PoomSmart's SFSymbols in Sileo (they can't be bundled) | — |

### Compatibility

| | Status |
| --- | --- |
| iOS 16 (Dopamine 2, rootless) | Tested end to end on an iPhone 8, iOS 16.7.15 |
| iOS 18 (palera1n rootless, A9–A11 iPads) | Every hooked class, selector and type encoding checked against iPadOS 18.7.12 (22H390); not run on a device |
| iOS 15 / 17 rootless | Expected to work, not tested |

Each hook is installed only when its method exists with the expected types, so on an iOS version that changed something, that one feature stays off (and logs `skip …`) instead of crashing the process. iOS 18 notes:

- Settings is SwiftUI on iOS 18. The update badge is removed through SoftwareUpdateServices / CoreFollowUp, which iOS 15–18 share, rather than the old Settings controllers.
- containermanagerd builds container identities differently on iOS 18; OkasiKit uses whichever API is present.

## Install

Add the repo in Sileo or Zebra:

```
https://okasi.github.io/repo/
```

and install **OkasiKit**. It replaces a standalone AntiDarkSword install automatically. If you set up ios-hotspot-vpn-keepalive by hand before, OkasiKit takes over its daemons (`com.mali.*` are removed, `com.okasi.okasikit.*` replace them).

Everything is in one pane, **Settings → OkasiKit**: a header showing what's on, then a page per area (Security is AntiDarkSword's own pane, shown inside OkasiKit). Pages can be opened directly with `prefs:root=OkasiKit&path=<page>`, where the page is `security`, `hotspot`, `remote`, `update`, `appstore`, `containers`, `keeprunning`, `animations`, `themes`, `lockscreen`, `notifications`, `controlcenter`, `battery`, `performance`, `cleanup` or `extras`.

![OkasiKit settings](docs/screenshots/root.jpg) ![OkasiKit sections](docs/screenshots/list.jpg)

## Features in detail

### Personal Hotspot

Same behaviour as ios-hotspot-vpn-keepalive (see its README for how it works and its limitations). The switches start and stop the daemons immediately:

- **Keep Hotspot Awake** runs `keepawake` + `hshold` (locked clients must be Wi‑Fi‑sync paired with a computer).
- **Keep Sharing On** (on by default) runs `hsguard`, a small native daemon that watches misd's hotspot state (dynamic store key `com.apple.MobileInternetSharing`) and wifid's discovery state:
  - if sharing stops without the user turning it off (misd/wifid restart, cellular data context change, carrier check), it asks misd to start it again (`_NETRBClientSetGlobalServiceState`), pausing 5 s doubling to 60 s between attempts;
  - while sharing runs it re-arms discovery every 20 s, and at once when discovery goes off or the last client leaves, so wifid's 90 s idle timer never hides the hotspot (also with the screen locked). If wifid takes the access point down anyway, it starts it again (`WiFiManagerClientSetMISState`);
  - misd's service states are 1023 = on, 1022 = off (misd logs `state ON(1023)->OFF(1022)`); versions before 1.6.11 had them swapped, so the guard never re-armed discovery and could switch the hotspot off;
  - with Keep Hotspot Awake on, it also holds sleep assertions while sharing runs.
  
  Turning the hotspot off in Settings (Allow Others to Join) or Control Center is recorded by hooks in Settings and SpringBoard (`Tweaks/OKSystem/Hotspot.x`) and respected; if something else keeps switching it off right after each restart (3 times in 10 minutes) the guard leaves it off. `hsguard status` prints the current state.
- **Share VPN with Hotspot** runs `pftun`, which routes hotspot clients through the phone's VPN app (any NEPacketTunnel VPN). While the rules are in place clients' IPv6 (other than link-local and multicast) is refused on the hotspot bridge, so it can't leave through cellular around the VPN. Turning it off removes the pf rules at once.
- **SOCKS/HTTP Proxy** additionally runs `socksd` on port 1080 (only useful without VPN sharing).

Logs: `/var/jb/var/log/hsguard.log`, `keepawake.log`, `hshold.log`, `pftun.log`.

### Remote Access

**Tailscale** runs `tailscaled` (`com.okasi.okasikit.tailscaled`), which okctl starts and supervises. Setup happens on the phone: turn it on, tap **Log In…**, and the pane opens Tailscale's login page in Safari. The page then shows the status, the phone's name and Tailscale address, and whether the hotspot network is shared.

- **Name:** the phone joins the tailnet under its own name (Settings → General → About → Name), made into a DNS label (`Okasi's iPhone 8` → `okasis-iphone-8`). okctl checks every 30 s and follows renames.
- **Share Hotspot Network** (on by default) advertises the hotspot's subnet (`bridge100`'s network, normally `172.20.10.0/28`) as a subnet route. Approve it once in the admin console (the pane links there); after that every device on the hotspot is reachable from the tailnet at its `172.20.10.x` address, on any TCP/UDP port. Linux peers need `tailscale up --accept-routes`.
- **Devices on Hotspot** lists what's connected to the hotspot: a name, an icon for what kind of device it is, and its address. Tap one for everything that was found out about it, with Open Web Page (if it has one) and Copy Address. okctl reads the kernel's ARP table for `bridge100` (a device that left stays listed until its entry expires, about 20 minutes). The name comes from bootpd's leases (`/var/db/dhcpd_leases`, the name the device sent with its DHCP request) if there is one.
- **Identifying devices.** Many gadgets send no name, so okctl runs `/var/jb/usr/libexec/okasikit-identify <ip> <mac>` (Python) for each new device, then again when its address changes or after 15 minutes. It asks the device itself, in parallel and within about 10 seconds: Bonjour (unicast mDNS queries for its services and TXT records), NetBIOS, SSDP/UPnP (the device description XML), a scan of common ports, and the title, `Server` header and TLS certificate of any web page. It also looks up the maker of the MAC address and notes private (randomised) addresses. From that it picks a name, a kind (printer, camera, TV, speaker, smart-home, router, computer, cash register, …) and an SF Symbol. Results are kept per MAC address in `hotspot-devices.plist` and forgotten after 30 days. The MAC maker list (`/var/jb/usr/share/okasikit/oui.txt`) is built from Wireshark's `manuf` file, which comes from the IEEE registries, by `scripts/build-oui.sh`.
- **Userspace networking.** `tailscaled` runs with `--tun=userspace-networking`: it connects to hotspot devices with ordinary sockets from the phone (source `172.20.10.1`), so there is no utun and no kernel forwarding, and Share VPN with Hotspot keeps working (its pf rule only catches traffic leaving the hotspot subnet). Connections to the phone's own Tailscale address go to the phone's local ports, e.g. `ssh mobile@<name>`.
- **Memory.** launchd gives `/var/jb` daemons a 6 MB memory limit, so the daemon is started through `okctl exec 200 …`, which raises its own limit and execs `tailscaled`; `GOMEMLIMIT=120MiB` keeps Go's heap well below that.
- **The build.** Tailscale has no iOS command-line build. `scripts/build-tailscale.sh` builds the macOS one from source (CGO off), marks the Mach-O as iOS (`vtool`), points CoreFoundation and Security at their iOS paths and signs it. Because of that, the admin console lists the phone as macOS.
- **Logs.** Uploading logs to Tailscale is off (`--no-logs-no-support`). `/var/jb/var/log/tailscaled.log` is moved to `.old` at 2 MB. okctl logs only login and state changes.
- **Turning it off** stops the daemon; the phone stays in the tailnet as offline. **Log Out** removes it. Removing OkasiKit stops the daemon but leaves the login in `/var/jb/var/lib/tailscale`, so a reinstall reconnects.
- `tailscale` (the CLI) is in `/var/jb/usr/local/bin`; `okctl tailscale` prints what the pane shows.

### Software Update

- **Hide Update Badge** removes the badge on the Settings icon and the update badge/banner inside Settings. This hides *every* badge on the Settings icon.
- **Block OTA Updates** stops `softwareupdateservicesd`, `softwareupdated` and `OTATaskingAgent` with a non-persistent `launchctl unload`. A reboot (or turning it off) restores them, and OkasiKit stops them again when you re-jailbreak.

### Performance

**Trim Background Services** stops the services listed in the pane (hang reporting, analytics, sysdiagnose helper, usage tracking, TV watch list, Spotlight indexing, photo analysis, Siri suggestions). Each one can be left running individually. Nothing is deleted and nothing is disabled persistently. The original script uses `launchctl unload -w`, which keeps services disabled even without the jailbreak; OkasiKit doesn't.

### Newer-iOS apps

1. **Versions.** Open an app's page in the App Store and tap the clock at the top right. It lists every known version with its date and size; tap one to download it, and the App Store shows the progress as usual. *Newest Version* asks Apple for what it offers the iOS version you set below. *Newest That Can Open Here* (iOS 16 and older) asks as iOS 18.7, for apps whose newest version needs iOS 26 (see below). *Enter ID* takes a version number that isn't listed. The list comes from `apis.bilin.eu.org`, which only learns the app's number; the download itself is an ordinary App Store one, so it works for free apps and ones you bought. An installed app keeps its data.
2. **Spoof For** sets which downloads tell Apple this phone runs the iOS version you set (default 27.2), so Apple offers builds that need that iOS. *Versions List Only* is the default. *All Purchases* covers the App Store's own Get and Update buttons too, which can bring builds that don't run here. The App Store then no longer says "Requires iOS …" about apps that iOS version can run, except those that need iOS 26 on iOS 16, since they can't open.
3. **Allow Newer-iOS Apps** makes installd accept apps whose `MinimumOSVersion` is newer than this iOS.
4. **Add Missing iOS Features** (iOS 16 only, on by default) lets such an app start when it needs iOS 17 and 18 features OkasiKit provides. iOS normally stops the app at launch because system functions it was built with are missing. OkasiKit starts it paused with `OKCompat16.dylib`, points the missing functions at that library in the running app's memory, and lets it continue. The app on disk isn't changed. Its background refresh, widgets and other extensions are handled the same way; iOS can't start those paused, so `okctl` pauses them in the first milliseconds. If it is ever too late, that start fails as it would without OkasiKit, and iOS tries again.
5. **Report Newer iOS Inside Those Apps** (on by default) makes `UIDevice.systemVersion` / `NSProcessInfo` report the app's minimum version, for apps that refuse to start on an older iOS. Swift `#available` also answers yes up to that version when **Add Missing iOS Features** runs the app, since OkasiKit then provides what those versions added.

Web pages inside those apps get the same help: JavaScript that iOS 16's WebKit lacks (such as `RegExp.escape` and `Promise.withResolvers`), and menus that open from a CSS container show where they should.

`okctl compat` lists the installed apps and extensions that need a newer iOS and whether OkasiKit covers what they're missing (`-v` names each missing function). This applies to every installed app, widget and extension whose minimum iOS is newer than the phone's, however iOS starts it; there is no list of apps. How well an app then runs depends on what it uses. The library covers what BankID, Gemini, YouTube, Claude, ChatGPT, Grok, Brave, Edge, LinkedIn, Duolingo, Avanza and the iOS 18 versions of Netflix and Copilot need to start, with their own frameworks and their Home Screen widgets. Control Center widgets and the like exist only from iOS 18 on and don't load. Calendar and Reminders access is refused in apps that only ask for it the iOS 17 way. SwiftData is new and little tested. StoreKit's ready-made shop views, vectorized charts and most of what's new in iOS 26 aren't there yet. App Store builds that need iOS 26 can't start at all: their copy protection is in a form iOS 16 can't read, so pick *Newest That Can Open Here* in the App Store's Versions list. Apps that need more still close, at launch or when they reach the part that needs it. Graphics code (Metal shaders) built for a newer iOS is rewritten in memory into the form iOS 16 reads. SwiftUI color shaders are drawn; layer and distortion shaders leave the view as it is. Some replacements are approximate: animation completion is timed from the animation's duration, zoom transitions are ordinary ones, and flashing scroll indicators do nothing.

### Containers

Long-press an App Store app → **Containers**:

- **Default** is the app's original data. It is never moved or changed.
- **New Container…** creates an empty container and switches to it.
- Switching closes the app; it opens with the other container's data.
- **Rename…** / **Delete…** (deleting erases that container's data).

How it works: each extra container is a real MobileContainerManager data container (`com.okasi.okasikit.container.<id>`). A hook in `containermanagerd` answers every lookup of the app's data container with the active one, and updates the kernel sandbox's container mapping, so the app (its `HOME` is resolved through that lookup at startup), the sandbox and cfprefsd all agree on the path. (`launchctl procinfo` still shows the original path in the job's environment; the running app uses the active one.) installd still sees the original container, so updates and uninstalls behave normally. Keychain items and app group containers are shared between containers.

When an app is uninstalled, okctl deletes its extra containers the next time it processes containers (at the next switch or jailbreak). Uninstalling OkasiKit leaves extra containers on disk and every app goes back to its Default container.

### Keep Running

Long-press an App Store app → **Keep Running**. When you leave a kept app or lock the phone, FrontBoard's "go to background" scene update is dropped, so the app's scene stays foreground and RunningBoard keeps it `running-active` instead of suspending it (checked on iOS 16.7: a kept Calculator stayed active, an unkept one was `running-suspended` 15 s after leaving it). Opening the app again, or closing it in the app switcher, works as usual. The Keep Running page lists kept apps with a switch each. Kept apps use more battery.

### Animations

- **Speed** (1×, 1.5×, 2×, 2.5×) scales the values stored in SpringBoard's animation settings (spring response and stiffness, curve durations), which drive opening and closing apps, the app switcher, folders and unlocking, and speeds up SpringBoard's fixed-length fades. It applies immediately, without a respring. Measured on an iPhone 8: going home takes 0.55 s at 2× instead of 1.05 s. Unlocking (the cover sheet's tension/friction spring and the icon fly-in spring in `CSCoverSheetTransitionsSettings` / `CSCoverSheetFlyInSettings`) is scaled the same way (0.65 s at 1×). 2.5× is the fastest option; a saved 3× from an older version becomes 2.5×.
- **Speed Up Apps Too** (on by default) applies the same speed inside apps: short one-off animations such as opening a page in Settings, sheets and fades (a Settings page push goes from 0.35 s to 0.14 s at 2.5×). Animations on a paused layer, which is how swipe-back follows your finger, and long or repeating ones keep their own timing.
- **Skip Icon Fly-In on Unlock** and **Calm Icons While Editing** (no jiggle in edit mode).
- **TV Lock Animation** squashes the screen into a glowing line, then a dot, then darkness, before the screen turns off from the side button or auto-lock. It is skipped with Reduce Motion, and keeps its own pace whatever the Animation Speed.
- **Button Pop-Outs** push a black, iOS 26-style bulge out of the screen edge (with smooth fillets, springing back on release) next to the volume buttons, the ringer switch and the side button while you press them, staying out for as long as a button is held. On 4.7" iPhones (iPhone 6–8, SE 2/3) the positions come from Apple's dimensional drawing and line up with the buttons; on other sizes they are estimated per screen size (home-button and X-style phones). iPads aren't supported.
- **Preview TV Lock** / **Preview Pop-Outs** play the effects without locking or pressing anything.

### Themes

Anemone itself is closed source and was never released for rootless jailbreaks, so OkasiKit includes its own engine that reads the same theme format. Themes live in `/var/jb/Library/Themes/<Name>.theme`; for each app, `IconBundles/<bundle id>-large.png` (or `<bundle id>.png`, with or without `@2x`/`@3x`) replaces its icon. Icons are cut to the theme's icon shape (or the system one) unless the theme's `Info.plist` sets `IB-MaskIcons` to false.

Besides app icons, OkasiKit reads these parts of a theme:

- `Bundles/com.apple.mobileicons.framework/AppIconMask@Nx~iphone.png`: the icon shape, used for every icon (also apps the theme has no icon for), the way Anemone's icon masks work;
- the Calendar icon: `IconBundles/com.apple.mobilecal-large.png` as the background, with the weekday and date drawn in `CalendarIconDaySettings` / `CalendarIconDateSettings` colours from `Info.plist`;
- the Clock icon: `ClockIconBackgroundSquare-large.png` as the face, with the system hands recoloured to match `Bundles/com.apple.mobiletimer/ClockIcon*Hand` (those images are sized for the Clock app's big face, not the icon). The still image SpringBoard uses outside the Home Screen (App Library, folders, app switcher, app launch and close) is drawn from the same face with the current time;
- `Bundles/<bundle id>/<image>`: any app's images loaded by name, which is how Settings' row icons are themed (`com.apple.preferences-ui-framework`, mapped from each row's identifier), plus app icons that apps draw themselves (Settings' app rows, share sheets).

OkasiKit installs **Solid Glass 27** from iVintageLover's repo on its own, once, a few seconds after OkasiKit itself is installed (`/var/jb/usr/libexec/okasikit-themes`, started by okctl; log in `/var/jb/var/mobile/Library/OkasiKit/themes-install.log`). It adds that repo to Sileo and keeps only the Light variant, through a dpkg `path-exclude` rule for the Dark and Clear themes. If you remove Solid Glass later, it stays removed.

Pick a theme from the **Icon Theme** list (a checkmark shows the one in use; only one theme can be used at a time), or **Original Icons** for Apple's own. Solid Glass's "Light" variant is listed as **Default (iOS 27)**. Its Clock icon face is drawn in code to the same design, so it stays sharp at every size and loses the stray highlight the artwork has over the 1–2 o'clock ticks. SpringBoard swaps the icons in place, without a respring: it drops its icon caches and reloads every icon (checked on iOS 16.7 with Solid Glass Dark, Clear Light, 194 and 59 icons). Installing or updating a theme package is picked up the next time a setting changes.

With a dark theme (its name contains "Dark", or `OKDarkIcons` is true in its Info.plist), the white icons the theme itself ships (Gmail and the other Google apps, Office, ChatGPT, …) get a dark version in the theme's style: the plain white background becomes the theme's graphite plate and the logo keeps its colours (black parts are lightened). Every other theme icon is drawn as the theme made it, and apps the theme doesn't cover keep their own icons. This applies on the Home Screen, in folders and in Settings' app list.

OkasiKit `Provides: com.anemonetheming.anemone`, so theme packages that depend on Anemone install from Sileo.

Not themed yet: Spotlight and notification banner icons, `UIImages/` (status bar glyphs), and folder backgrounds. Clock hand colours follow a theme change after a respring; everything else changes live.

### Notifications

**Tint With App Colour** lays a tint of the app icon's main colour (the heaviest saturated hue, or its average for monochrome icons) over banners and Lock Screen notifications, with an adjustable strength and an optional coloured outline. On iOS 18, where notifications no longer hold their icon image, the colour comes from the app's Home Screen icon.

### Lock Screen

**iOS 6 Lock Screen** (off by default) brings back the glossy clock bar at the top and "slide to unlock" at the bottom, over your own wallpaper; notifications and the music player show between them. Slide the knob all the way to unlock, with iOS 6's unlock sound (`Resources/unlock.caf`, from Spring; it follows Settings → Sounds → Lock Sound and the silent switch). With a passcode set, and Touch ID or Face ID not yet recognised, sliding asks for the passcode, so it's never a way around it; pressing Home works as before. Tap the camera to open Camera, or drag it up: the whole Lock Screen lifts with your finger, and falls back if you let go early. The screen doesn't dim or sleep while a finger holds the knob or the camera. While it's on, iOS's own clock, Lock Screen widgets, padlock, torch and camera buttons, page dots and "Press home to open" are hidden. It switches on and off without a respring. The bars are drawn in code (`ClassicLockView.m`), sized like iOS 6's and scaled to the screen width; the layout and slider behaviour follow [Spring](https://getspring.dev/)'s iOS 6 replica. `ClassicLock.x` adds them to the Lock Screen's main page, which iOS already hides for the passcode and charging screens. Hooks checked against iOS 16.7.16's own frameworks, and the slider in the Simulator. On an iPhone 8 (iOS 16.7.15) the bars, sliding, the camera button and staying awake are checked; the sound isn't.

With **Hold Home for Flashlight** on (off by default, phones with a Home button), holding Home on the Lock Screen lights the flashlight after a third of a second and it goes out when you let go. That press neither opens Siri nor unlocks. A shorter press works as usual, except that Touch ID's unlock, which iOS does while the button is still going down, waits until the button is up. If the flashlight is already on from Control Center, or Camera is open, holding Home does what it always did. The screen stays on meanwhile. The code is in `HomeTorch.x`. Checked on an iPhone 8 (iOS 16.7.15) with simulated button presses; not with a real finger on Touch ID.

With **Skip Lock Screen** on, pressing the side or Home button goes straight to the Home Screen (or the app that was open) instead of stopping at the Lock Screen. It only skips while iOS counts the phone as unlocked: with no passcode, or within the "Require Passcode" grace period. When a passcode is needed, the Lock Screen and Touch ID / passcode work as usual.

### Control Center

With **Wi-Fi Turns Fully Off** / **Bluetooth Turns Fully Off**, tapping a lit Wi-Fi or Bluetooth button in Control Center turns the radio off completely (as the Settings switch does) instead of disconnecting until tomorrow, and iOS's one-time "Disconnecting … Until Tomorrow" explanation is skipped. iOS 18 moved these buttons out of the Connectivity module, so this is iOS 15–17 only for now; the pane says so on iOS 18.

### Battery

**Limit Charging** pauses charging at the chosen level (50–100%, in steps of 5) and resumes 5% below it. `okctl` sets `PredictiveChargingInhibit` on the battery service, the same switch Optimised Battery Charging uses, so the phone keeps running from the charger. It reacts to every battery event and rechecks once a minute; some batteries take up to two minutes to react. Charging is always allowed below 5%, and turning the option off (or uninstalling) allows it again. The page shows level, status, temperature and cycle count.

**Never Pause Charging** (on by default) turns off iOS's Optimized Battery Charging and Clean Energy Charging through PowerUI's `PowerUISmartChargeClient` (`disableSmartCharging:` / `disableCEC:`, the calls the Settings app makes), so charging never waits at 80%, on a cable or a wireless (Qi) pad. `okctl` remembers which ones it turned off (`/var/jb/var/mobile/Library/OkasiKit/nopause.plist`) and turns those back on when the option is switched off or OkasiKit is removed; it re-checks on every plug-in in case they were switched back on in Settings. If the phone is on power, below 100%, not held by Limit Charging and still not charging, `okctl` re-sends "charging allowed" to the battery and calls `temporarilyEnableCharging:`, at most every two minutes (logged with the battery's `NotChargingReason`). The MagSafe Battery Pack limit and the battery's own heat protection are left alone: a phone that gets too hot on a wireless pad still pauses until it cools. Limit Charging wins when both are on. The Status row shows whether power comes from a cable or a wireless pad, and its wattage.

**Wireless Charging Speed** charges more slowly on a wireless pad so the phone stays cooler and doesn't reach the battery's heat cut-off: Full, High (720 mA, 2.8 W), Medium (460 mA, 1.8 W) or Low (230 mA, 0.9 W). The current is what goes into the battery; the watts are that current at the battery's nominal 3.85 V. iOS's only charge-rate control is `AppleChargeRateLimitIndex` on the battery service, which `thermalmonitord` raises as the phone warms (0 full speed to 7 slowest, from the `ChargeLimitTable` in `/System/Library/ThermalMonitor/<board>-Info.plist`). Each index step caps the battery's charge-current target at another 10% of its design capacity: on an iPhone 8 (1810 mAh) index 7 gave 181 mA, 6 gave 362 mA and 5 gave 543 mA. The per-step currents live in the SMC firmware, and the charger's input limit (`ChargerConfiguration`) is read-only. So `okctl` holds the chosen current on average. Every 20 s it adds up the difference between the battery's measured current (`InstantAmperage`) and the target, and sits on the step just below the target while ahead or the step just above it while behind, at least 20 s per step. That means 181/362 mA for Low, 362/543 for Medium and 543/724 for High on an iPhone 8. It never goes faster than `thermalmonitord` asks. A value on the battery that differs from the one `okctl` wrote is taken as `thermalmonitord`'s and is the fastest allowed, and it's handed back when the setting is Full, on a cable, when unplugged, or on removal. State is kept in `/var/jb/var/mobile/Library/OkasiKit/rate.plist` across restarts. The heat cut-off itself is left alone on purpose. The Battery page's Charging Power row shows the power going into the battery (voltage × current).

**Charging Animation** shows the MagSafe charging ring from iPhone 12 and later (splash, bolt, battery level filling the ring, "xx % Charged") when power connects: Off, Wireless (only on a Qi pad) or All Chargers (default). SpringBoard draws that view when `CSPowerChangeObserver` reports a wireless internal charger and `CSLockScreenChargingSettings.wirelessChargingAnimationType` is 1, so `-update` reports one for the chargers the setting covers. On iPhones without MagSafe the ring sizes come out as 0 (they're defined per screen), so the ring, splash and bolt get iPhone 12 mini-like sizes, scaled to the screen width. Checked on an iPhone 8 on iOS 16.7.

**Charging Sound** off skips SpringBoard's `-[SBUIController playChargingChimeIfAppropriate]`, so plugging in is silent; the screen still wakes. Accessory chimes (MagSafe cases and the like) are separate and unchanged.

**Low Power When Idle** (off by default) turns Low Power Mode on after 5 minutes without input while the screen is on, or 30 seconds after the phone locks, and off again on the next touch, button press or unlock. SpringBoard does it with no hooks: an `AWAttentionAwarenessClient` (the AttentionAwareness service behind auto-lock) with a 300 s attention-lost timeout for touches, buttons, keyboard, pointer, game controllers and Touch ID, `com.apple.springboard.lockstate` for locking, and `_PMLowPowerMode` (source `OkasiKit`) to switch. It only turns off what it turned on: if Low Power Mode is already on, by hand or from iOS's 20% prompt, it's left alone, and if it's turned off by hand (or by iOS at 80% on the charger) it stays off until the next idle period. Which state is OkasiKit's is kept in `/var/jb/var/mobile/Library/OkasiKit/lowpower.plist` across resprings; switching the option off or removing OkasiKit turns it back off.

### Clean Up

**Clean Now** removes, as selected: app and extension `Library/Caches` and `tmp` contents, crash logs, downloaded `.deb` files in apt's cache, and system temporary files older than an hour. Anything modified in the last 10 minutes is skipped. Run from the pane or with `okctl clean`.

### Security Fixes

Apple fixed these in iOS 27.2.1 / 27.3.1 and in the newest iOS 18 and iPadOS 17 updates, but not in iOS 16.7.16, the last iOS 16 update. Each has its own switch on the **Recommended** page (all on by default). They take effect in apps opened after you change a switch. The tweak checks what it hooks before hooking it, so another iOS version turns a fix off instead of breaking an app.

- **Fix Brotli Decoding** (CVE-2026-111497, reported as exploited): a crafted Brotli response, which web servers use to compress pages, corrupts an app's memory. Every app that uses Foundation decodes Brotli with Google's fixed decoder (1.2.1, built into `OKPatches.dylib`) instead of iOS's: `compression_decode_buffer` and the `compression_stream_*` calls that Safari, apps, system services and CFNetwork use, and the App Store's own copy in JetEngine. Apps that bundle their own Brotli are not covered.
- **Fix TLS Certificate Check** (CVE-2026-114015): when a server's certificates are handed to Security, one it can't read was skipped, so a network attacker could sign the handshake with their own key while a legitimate certificate was judged. A chain with any unreadable certificate is now refused, as Apple's fix does.
- **Fix Backup Processing** (CVE-2026-145459, reported as exploited): `backupd` and `BackupAgent2` no longer open files in iMessage attachment folders as SQLite databases. Apple's own advisory for iOS 18.7.13 doesn't list this bug, so iOS 16 may not be affected; the change doesn't hurt either way.

Not covered: the other 780 or so CVEs Apple fixed since then, which sit in WebKit, the kernel, drivers and closed system code with no public fix to port. `notes/cve-audit/` lists them all and says what each needs; the CoreGraphics bug CVE-2026-86950 (reported as exploited) has no public analysis or backport. `scripts/check-brotli.sh` compares the Brotli decoder with Apple's own on a Mac.

### iOS version differences

Every SpringBoard feature checks that the classes and methods it uses exist (with the expected types) before hooking, and records what it could hook in `/var/jb/var/mobile/Library/OkasiKit/features.plist`. Anything missing is greyed out in the pane with a note, instead of crashing SpringBoard.

### `okctl`

A root helper daemon (`com.okasi.okasikit.okctl`) applies settings. It also works over SSH:

```
okctl status
okctl set <key> <value>        # same as flipping a switch in the pane, e.g. okctl set perfEnabled true
okctl containers list
okctl containers new com.example.app "Work"
okctl containers switch com.example.app <id>|default
okctl containers delete com.example.app <id>
okctl clean                    # Clean Up now
okctl compat [-v]              # installed apps that need a newer iOS, and what OkasiKit covers
okctl battery                  # battery readings and the charge-limit state
okctl tailscale                # Remote Access state (what the pane shows)
```

(`/var/jb/usr/libexec/okctl`, run as root. Close the app before switching from the command line.)

Keys: `hotspotKeepAwake`, `hotspotVPN`, `hotspotProxy`, `tailscaleEnabled`, `tailscaleShareHotspot`, `hideOTABadge`, `blockOTA`, `perfEnabled`, `perf.<launchd label>`, `storeSpoofMode` (0 off, 1 Versions list, 2 all), `storeSpoofVersion`, `allowNewerApps`, `compatMissingAPIs`, `spoofVersionInApps`, `containersEnabled`, `patchBrotli`, `patchCertChain`, `patchBackup`, `keepAliveEnabled`, `animSpeed` (1, 1.5, 2, 2.5), `animInApps`, `animNoFlyIn`, `animNoJiggle`, `tvLock`, `popOutButtons`, `themingEnabled`, `bannerTint`, `bannerTintStrength` (0.1–0.8), `bannerBorder`, `ccWifiOff`, `ccBluetoothOff`, `classicLock`, `homeTorch`, `skipLockScreen`, `chargeLimitEnabled`, `chargeLimit` (50–100), `chargeNoPause`, `wirelessCurrent` (0 full, or 230 / 460 / 720 mA), `magsafeAnimation` (0 off, 1 wireless, 2 all chargers), `chargeSound`, `autoLowPower`, `cleanAppCaches`, `cleanLogs`, `cleanAptCache`, `cleanTmp`. Kept apps are the `keepAliveApps` array, and the enabled icon theme is the `themes` array (names, highest priority first).

Settings are stored in `/var/jb/var/mobile/Library/OkasiKit/settings.plist`, written synchronously by the pane and `okctl set`, which every component reads. cfprefsd's own copy is only used to migrate older installs: it is flushed late, and Dopamine keeps it in a different place for different processes.

## Building

macOS with Xcode, [Theos](https://theos.dev) (with `sdks/iPhoneOS16.5.sdk`), and `brew install ldid dpkg make xz go`.

```
THEOS=~/theos scripts/build.sh
```

This builds the vendored AntiDarkSword with its own build system, builds OkasiKit, merges both into `packages/com.okasi.okasikit_<version>_iphoneos-arm64.deb`, copies it to `docs/debs/` and regenerates the repo index (`docs/Packages*`, `docs/Release`). `docs/` is served by GitHub Pages as the Sileo repo.

`scripts/fetch-deps.sh` downloads the XNU headers pftun needs (APSL, not committed). `scripts/build-tailscale.sh` clones Tailscale at a pinned tag into `.deps/` and builds `tailscaled` into `.build/tailscale/` (cached per version). `scripts/build-oui.sh` builds the MAC maker list into `.build/oui.txt`; it fetches Wireshark's `manuf` at most once a week, as Wireshark asks.

### Layout

```
Shared/                 settings + container state helpers used by every component; OKHook.h guards hooks; OKLogo.h draws the logo; OKCompat.h is shared by the newer-iOS app support
Tweaks/OKSystem/        SpringBoard (Containers menu, badge), Settings (badge), appstored and itunesstored (version spoof), installd (min-OS bypass);
                        Extras.x: animations, TV lock, pop-outs, Keep Running, notification tint, Control Center, Lock Screen
                        Themes.x: Anemone-compatible icon themes
                        ClassicLock.x: iOS 6 Lock Screen (ClassicLockView.m draws it)
                        HomeTorch.x: hold Home for the flashlight
                        Store.x: in the App Store, the Versions list and the "Requires iOS" notice
Tweaks/OKContainers/    containermanagerd hook (container redirect)
Tweaks/OKApp/           in-app: animation speed (all apps), container HOME, version reporting
Tweaks/OKExtensions/    extensionkitservice, pkd, dasd: widgets, extensions and background refresh of newer-iOS apps
Tweaks/OKPatches/       every app: fixed Brotli decoding, TLS certificate check, backup fix; check.c compares the decoder with Apple's (scripts/check-brotli.sh)
Tools/okctl/            root daemon: hotspot daemons, Tailscale, system services, containers, charge limit, clean up;
                        compat.m starts newer-iOS apps with OKCompat16.dylib
Tools/compat/           builds OKCompat16.dylib: iOS 17/18 API for iOS 16 (syms.txt lists what it exports; build.py checks every symbol is implemented)
Tools/tailscale/        entitlements for the tailscaled build (scripts/build-tailscale.sh)
Tools/launcher/         the OkasiKit Home Screen icon: opens prefs:root=OkasiKit (openSensitiveURL) whenever it comes to the front
Tools/identify/         okasikit-identify: works out what a hotspot device is (Remote Access)
Tools/hotspot/          builds pftun, misctl and hsguard from the vendored sources
Prefs/                  Settings pane: OKRootListController (list + status), OKHeroView (header with the terminal wordmark), one plist per page
vendor/AntiDarkSword/   upstream 6fe6a2c (GPL-3.0), unmodified
vendor/brotli/          upstream v1.2.1 (MIT): the decoder only (c/common, c/dec, c/include), unmodified
vendor/hotspot-vpn-keepalive/  upstream f8283b9 (MIT); pftun-vpnid patched for iOS 16's networkextension.plist layout
scripts/render-icons.c  renders the pane, repo and app icons from Shared/OKLogo.h (size s<px> = square app icon)
docs/                   Sileo/Cydia repo (GitHub Pages); wordmark.png is the Sileo depiction header
notes/                  how-tos that aren't part of the package (e.g. auto re-signing Dopamine)
```

## License

GPL-3.0 (see `LICENSE`), because it includes AntiDarkSword. Vendored code keeps its own license file: ios-hotspot-vpn-keepalive is MIT. The bundled `tailscaled` is built unmodified from Tailscale's source (BSD-3-Clause). appstoretroller and iOS-Performance-Tweaks have no license, so no code from them is included; OkasiKit reimplements the same ideas.

Use on your own devices. The hotspot, installd and containermanagerd parts use private APIs and can break with any iOS update.
