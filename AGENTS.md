# AGENTS.md

Guidance for coding agents working on OkasiKit. README.md is the user-facing
reference (features, `okctl`, keys, layout); this file covers how to work on the
code safely and how to ship a release.

## What this is

One rootless jailbreak package (`com.okasi.okasikit`) with one Settings pane.
It bundles AntiDarkSword, the hotspot keep-alive / VPN-sharing daemons and
MuffinStore, plus our own SpringBoard, app, containermanagerd and battery features.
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
| `Shared/OKHook.h` | tweaks | `OKHasMethod` guard used before every `%init` |
| `Tweaks/OKSystem/` | SpringBoard, Settings, appstored, installd | `Tweak.x` core, `Extras.x` most SpringBoard features, `Themes.x`, `Hotspot.x` |
| `Tweaks/OKContainers/` | containermanagerd | per-app data containers |
| `Tweaks/OKApp/` | every app | animation speed, container HOME, version reporting |
| `Tools/okctl/main.m` | root daemon + CLI | applies settings: launchd services, hotspot daemons, containers, battery/charging, clean up |
| `Tools/okctl/entitlements.plist` | | add entitlements here when okctl calls a new private API |
| `Tools/hotspot/` | | builds pftun/misctl/hsguard from vendored sources |
| `Tools/launcher/` | Home Screen | `OkasiKit.app`: opens `prefs:root=OkasiKit`; registered by `uicache` in postinst, unregistered in prerm |
| `Tools/identify/` | okctl (python3) | `okasikit-identify`: probes one hotspot device and prints JSON (name, kind, SF Symbol, details) |
| `Tools/tailscale/` | | entitlements for `tailscaled`, which `scripts/build-tailscale.sh` builds from Tailscale's source (Remote Access) |
| `Prefs/` | Settings | `OKRootListController.m` (root list, status rows, feature greying), one `Resources/<Page>.plist` per page |
| `layout/` | | LaunchDaemon plist, PreferenceLoader entry, DEBIAN scripts |
| `vendor/` | | upstream code; keep changes minimal and note them in README "Layout" |
| `docs/` | | repo index, debs, depictions (`.json` for Sileo, `.html` for others), `index.html` |

## Build

```sh
export THEOS=$HOME/theos PATH=/opt/homebrew/opt/make/libexec/gnubin:$PATH
./scripts/build.sh          # full package + docs/debs + repo index
```

- `build.sh` is the only supported way to make a release deb. It builds AntiDarkSword with its own build system and merges it in. A plain `make package` fails at staging without `.build/ads-stage`.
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
- **Battery safety:** never raise thermal or battery protection thresholds, and never charge faster than thermalmonitord asks for. Charge-rate features may only make charging slower or stop it from pausing.
- Style:
  - ObjC with ARC.
  - Short comments explaining *why* (iOS quirks, measured values), not what.
  - Match the surrounding code; no new dependencies without a reason.
- Don't commit build output (`.theos/`, `packages/`, `.build/`, `.deps/`). `docs/debs/` holds **only the current deb**.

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
