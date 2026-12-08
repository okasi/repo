# OkasiKit

One rootless jailbreak package, one Settings pane:

| Area | What it does | Based on |
| --- | --- | --- |
| Security | WebKit / iMessage exploit mitigation | [AntiDarkSword](https://github.com/EolnMsuk/AntiDarkSword) 5.0.1 (vendored) |
| Personal Hotspot | Keeps the hotspot and phone awake, keeps locked iPhone/iPad clients connected, shares the phone's VPN with hotspot clients | [ios-hotspot-vpn-keepalive](https://github.com/maliv2/ios-hotspot-vpn-keepalive) (vendored) |
| Software Update | Hides the update badge on Settings, stops the OTA update daemons | — |
| Performance | Optionally stops background diagnostics and indexing services | service list from [iOS-Performance-Tweaks](https://github.com/flylarb/iOS-Performance-Tweaks) |
| Newer-iOS apps | Download any App Store version, report a newer iOS on those purchases, let apps that need a newer iOS install | [MuffinStore](https://github.com/mineek/MuffinStore) (vendored), idea from [appstoretroller](https://github.com/mineek/appstoretroller) |
| Containers | Several separate copies of an app's data, switched from its icon menu | inspired by Crane (independent implementation) |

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

Everything is in one pane, **Settings → OkasiKit**: a header showing what's on, then a page per area (Security is AntiDarkSword's own pane, shown inside OkasiKit). Pages can be opened directly with `prefs:root=OkasiKit&path=security|hotspot|update|appstore|containers|performance`.

![OkasiKit settings](docs/screenshots/root.jpg)

## Features in detail

### Personal Hotspot

Same behaviour as ios-hotspot-vpn-keepalive (see its README for how it works and its limitations). The switches start and stop the daemons immediately:

- **Keep Hotspot Awake** runs `keepawake` + `hshold` (locked clients must be Wi‑Fi‑sync paired with a computer).
- **Share VPN with Hotspot** runs `pftun`, which routes hotspot clients through the phone's VPN app (any NEPacketTunnel VPN). Turning it off removes the pf rules at once.
- **SOCKS/HTTP Proxy** additionally runs `socksd` on port 1080 (only useful without VPN sharing).

Logs: `/var/jb/var/log/keepawake.log`, `hshold.log`, `pftun.log`.

### Software Update

- **Hide Update Badge** removes the badge on the Settings icon and the update badge/banner inside Settings. This hides *every* badge on the Settings icon.
- **Block OTA Updates** stops `softwareupdateservicesd`, `softwareupdated` and `OTATaskingAgent` with a non-persistent `launchctl unload`. A reboot (or turning it off) restores them, and OkasiKit stops them again when you re-jailbreak.

### Performance

**Trim Background Services** stops the services listed in the pane (hang reporting, analytics, sysdiagnose helper, usage tracking, TV watch list, Spotlight indexing, photo analysis, Siri suggestions). Each one can be left running individually. Nothing is deleted and nothing is disabled persistently. The original script uses `launchctl unload -w`, which keeps services disabled even without the jailbreak; OkasiKit doesn't.

### Newer-iOS apps

1. Open **MuffinStore** (also linked from the pane), paste an App Store link and pick a version.
2. With **Spoof iOS Version For: MuffinStore Downloads** (default), the purchase tells Apple this phone runs the iOS version you set (default 18.7), so Apple offers builds that need that iOS. *All App Store Purchases* applies it to every App Store purchase and update, which can update your existing apps to builds that don't run here.
3. **Allow Newer-iOS Apps** makes installd accept apps whose `MinimumOSVersion` is newer than this iOS.
4. **Report Newer iOS Inside Those Apps** (off by default) makes `UIDevice.systemVersion` / `NSProcessInfo` report the app's minimum version, for apps that refuse to start on an older iOS. Swift `#available` is not spoofed, so the app doesn't call APIs that don't exist.

An app built for iOS 18 often uses APIs that iOS 16 doesn't have and then crashes on launch. That can't be fixed generally: installing works, running depends on the app.

### Containers

Long-press an App Store app → **Containers**:

- **Default** is the app's original data. It is never moved or changed.
- **New Container…** creates an empty container and switches to it.
- Switching closes the app; it opens with the other container's data.
- **Rename…** / **Delete…** (deleting erases that container's data).

How it works: each extra container is a real MobileContainerManager data container (`com.okasi.okasikit.container.<id>`). A hook in `containermanagerd` answers every lookup of the app's data container with the active one, and updates the kernel sandbox's container mapping, so the app (its `HOME` is resolved through that lookup at startup), the sandbox and cfprefsd all agree on the path. (`launchctl procinfo` still shows the original path in the job's environment; the running app uses the active one.) installd still sees the original container, so updates and uninstalls behave normally. Keychain items and app group containers are shared between containers.

When an app is uninstalled, okctl deletes its extra containers the next time it processes containers (at the next switch or jailbreak). Uninstalling OkasiKit leaves extra containers on disk and every app goes back to its Default container.

### `okctl`

A root helper daemon (`com.okasi.okasikit.okctl`) applies settings. It also works over SSH:

```
okctl status
okctl set <key> <value>        # same as flipping a switch in the pane, e.g. okctl set perfEnabled true
okctl containers list
okctl containers new com.example.app "Work"
okctl containers switch com.example.app <id>|default
okctl containers delete com.example.app <id>
```

(`/var/jb/usr/libexec/okctl`, run as root. Close the app before switching from the command line.)

Keys: `hotspotKeepAwake`, `hotspotVPN`, `hotspotProxy`, `hideOTABadge`, `blockOTA`, `perfEnabled`, `perf.<launchd label>`, `storeSpoofMode` (0 off, 1 MuffinStore, 2 all), `storeSpoofVersion`, `allowNewerApps`, `spoofVersionInApps`, `containersEnabled`.

Settings are stored in `/var/jb/var/mobile/Library/OkasiKit/settings.plist`, written synchronously by the pane and `okctl set`, which every component reads. cfprefsd's own copy is only used to migrate older installs: it is flushed late, and Dopamine keeps it in a different place for different processes.

## Building

macOS with Xcode, [Theos](https://theos.dev) (with `sdks/iPhoneOS16.5.sdk`), and `brew install ldid dpkg make xz`.

```
THEOS=~/theos scripts/build.sh
```

This builds the vendored AntiDarkSword with its own build system, builds OkasiKit, merges both into `packages/com.okasi.okasikit_<version>_iphoneos-arm64.deb`, copies it to `docs/debs/` and regenerates the repo index (`docs/Packages*`, `docs/Release`). `docs/` is served by GitHub Pages as the Sileo repo.

`scripts/fetch-deps.sh` downloads the XNU headers pftun needs (APSL, not committed).

### Layout

```
Shared/                 settings + container state helpers used by every component; OKLogo.h draws the logo
Tweaks/OKSystem/        SpringBoard (Containers menu, badge), Settings (badge), appstored (version spoof), installd (min-OS bypass)
Tweaks/OKContainers/    containermanagerd hook (container redirect)
Tweaks/OKApp/           in-app: container HOME, version reporting (opt-in)
Tools/okctl/            root daemon: hotspot daemons, system services, containers
Tools/hotspot/          builds pftun and misctl from the vendored sources
Prefs/                  Settings pane: OKRootListController (list + status), OKHeroView (header), one plist per page
vendor/AntiDarkSword/   upstream 6fe6a2c (GPL-3.0), unmodified
vendor/hotspot-vpn-keepalive/  upstream f8283b9 (MIT); pftun-vpnid patched for iOS 16's networkextension.plist layout
vendor/MuffinStore/     upstream 0f980c3 (GPL-3.0); bundle id and Makefile changed
scripts/render-icons.c  renders the pane and repo icons from Shared/OKLogo.h
docs/                   Sileo/Cydia repo (GitHub Pages)
```

## License

GPL-3.0 (see `LICENSE`), because it includes AntiDarkSword and MuffinStore. Vendored code keeps its own license file: ios-hotspot-vpn-keepalive is MIT. appstoretroller and iOS-Performance-Tweaks have no license, so no code from them is included; OkasiKit reimplements the same ideas.

Use on your own devices. The hotspot, installd and containermanagerd parts use private APIs and can break with any iOS update.
