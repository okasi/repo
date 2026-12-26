# Auto re-signing Dopamine with a free Apple account

How to keep the Dopamine app launchable on a device TrollStore doesn't support.
Set up and tested on 2026-12-23 with an iPhone 11 Pro (A13), iOS 18.7.1 and
Dopamine 3.0.13.

## Why

- Dopamine is semi-untethered: after every full restart you open the app and tap
  Jailbreak again, so the app needs a valid signature at that moment.
- A free Apple account signs for 7 days, a paid one for a year. TrollStore's
  permanent signing doesn't work on 16.7.x (except 16.7 RC) or 17.0.1 and later.
- The job uses Xcode's own Apple login. On the setup date Impactor 2.7.3 failed
  with a 503 from `gsa.apple.com`, a known problem with third-party sideloaders,
  and iloader 2.4.5 wasn't notarized, so macOS blocked it.

## How it works

1. A placeholder Xcode project uses the bundle ID `com.opa334.Dopamine.<TEAM>`.
   Building it with `-allowProvisioningUpdates` makes Xcode register the phone
   and fetch a profile.
2. The script puts that profile and bundle ID into the official Dopamine app,
   signs the nested dylibs and frameworks, then the app, and installs it with
   `devicectl`.
3. launchd runs the script at login and every 2 hours. It exits unless less than
   4 days are left. Xcode reuses a cached profile until it expires, so the script
   moves the cached one aside to get a fresh 7 days.

Everything lives in `~/Library/Application Support/DopamineResign/`, not in this
repo: `config` holds the device UDID and team ID, which must never be committed.

## Requirements

- Xcode, signed in under Settings > Accounts, with an Apple Development certificate
- `brew install libimobiledevice ideviceinstaller`; `pymobiledevice3` for Developer Mode
- Phone paired with the Mac and in Developer Mode. Without a passcode,
  `pymobiledevice3 amfi enable-developer-mode` turns it on and restarts the phone;
  otherwise use Settings > Privacy & Security.

## Setup

1. Create the folder and add the IPA. Compare its hash with the one on the
   [release page](https://github.com/opa334/Dopamine/releases):

   ```sh
   D="$HOME/Library/Application Support/DopamineResign"
   mkdir -p "$D/project/Dop.xcodeproj" && chmod 700 "$D"
   curl -L -o "$D/Dopamine.ipa" https://github.com/opa334/Dopamine/releases/download/3.0.13/Dopamine.ipa
   shasum -a 256 "$D/Dopamine.ipa"
   ```

2. Save the three files under [Files](#files), replacing `<TEAM>` in the project.
   Find the team ID with
   `defaults read com.apple.dt.Xcode IDEProvisioningTeamByIdentifier | grep teamID`.
   Then `chmod 700 "$D/resign.sh"`.
3. Create `App.swift` and `config` (get the UDID from `idevice_id -l`):

   ```sh
   cat > "$D/project/App.swift" <<'EOF'
   import SwiftUI
   @main struct A: App { var body: some Scene { WindowGroup { Text("x") } } }
   EOF
   printf 'UDID=%s\nBID=%s\n' '<UDID>' 'com.opa334.Dopamine.<TEAM>' > "$D/config"
   chmod 600 "$D/config"
   ```

4. Do the first install. The script skips phones that don't have Dopamine, so
   comment out its "Removed on purpose" check for this run, then restore it:

   ```sh
   touch "$D/force"; "$D/resign.sh"; cat "$D/resign.log"
   ```

5. On the phone, trust the account in Settings > General > VPN & Device Management.
   Until then the app is refused with "invalid code signature ... or its profile
   has not been explicitly trusted".
6. Load the job:

   ```sh
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/com.okasi.dopamine-resign.plist
   ```

## Day to day

Connect the phone over USB and unlock it at least twice a week, with the Mac awake
and logged in.

```sh
D="$HOME/Library/Application Support/DopamineResign"
cat "$D/resign.log" "$D/expires"        # history and current expiry (UTC)

# Renew now
touch "$D/force"; launchctl kickstart gui/$(id -u)/com.okasi.dopamine-resign

# Turn off
launchctl bootout gui/$(id -u)/com.okasi.dopamine-resign
rm ~/Library/LaunchAgents/com.okasi.dopamine-resign.plist
```

To update Dopamine, replace `Dopamine.ipa` (keep the name, check the hash) and
renew now. The job never updates it by itself.

## Troubleshooting

| Log message | What to do |
| --- | --- |
| `Xcode could not get a profile` | Sign in again in Xcode > Settings > Accounts; details in `xcodebuild.log` |
| `no matching signing certificate` | Check `security find-identity -v -p codesigning` |
| `signing failed` | See `work/sign.log` |
| `could not list apps`, `install failed` | Unlock and reconnect the phone; details in `install.log` |
| `Dopamine is not on the phone` | Deliberate: the job doesn't reinstall a deleted app |

Logs contain the UDID and team ID. Remove them before sharing.

## Tested and not tested

- Tested: a forced renewal through launchd over USB (about 16 seconds, expiry moved
  forward), and that a run with enough time left does nothing.
- Not tested: renewing while jailbroken, renewing over Wi-Fi, the "expires soon"
  notification, an unforced renewal, and the first-install shortcut in setup step 4
  (the original first install was done by hand with the same commands).

## Files

### `resign.sh`

```bash
#!/bin/bash
# Re-signs Dopamine with a fresh Xcode profile and reinstalls it before the
# free-account 7-day signature runs out. Create a file named "force" here to
# renew on the next run regardless of time left.
set -uo pipefail
export PATH=/opt/homebrew/bin:/usr/bin:/bin:/usr/sbin:/sbin
D="$(cd "$(dirname "$0")" && pwd)"; cd "$D" || exit 1
. ./config
LOG="$D/resign.log"; W="$D/work"; MOVED=""
[ -f "$LOG" ] && [ "$(stat -f %z "$LOG")" -gt 500000 ] && tail -n 500 "$LOG" > "$LOG.t" && mv "$LOG.t" "$LOG"
log() { echo "$(date '+%F %T') $*" >> "$LOG"; }

left=0
[ -f expires ] && left=$(( $(date -j -u -f '%Y-%m-%dT%H:%M:%SZ' "$(cat expires)" +%s 2>/dev/null || echo 0) - $(date +%s) ))
[ -f force ] || [ "$left" -lt 345600 ] || exit 0          # more than 4 days left

warn() { [ "$left" -lt 172800 ] && osascript -e "display notification \"$1\" with title \"Dopamine signature expires soon\"" >/dev/null 2>&1; }
fail() {
  log "FAILED: $1"
  # Put the old cached profile back if Xcode did not issue a new one.
  [ -n "$MOVED" ] && [ -f "$W/old.mobileprovision" ] && [ ! -f "$MOVED" ] && cp "$W/old.mobileprovision" "$MOVED"
  warn "Re-signing failed: $1"; exit 1
}

if ! { idevice_id -l; idevice_id -n; } 2>/dev/null | grep -q "$UDID"; then
  warn "Connect the iPhone 11 Pro to this Mac and unlock it."; exit 0
fi
apps=$(ideviceinstaller -u "$UDID" list 2>/dev/null || ideviceinstaller -n -u "$UDID" list 2>/dev/null) || fail "could not list apps (unlock the phone)"
# Removed on purpose: do not put it back.
echo "$apps" | grep -qF "$BID" || { log "Dopamine is not on the phone; skipping"; exit 0; }

log "renewing ($((left/3600))h left)"
rm -rf "$W"; mkdir "$W"
# Xcode reuses its cached profile until it expires, so set ours aside.
for p in "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles/"*.mobileprovision; do
  [ -f "$p" ] || continue
  id=$(security cms -D -i "$p" 2>/dev/null | plutil -extract Entitlements.application-identifier raw - 2>/dev/null)
  case "$id" in *."$BID") mv "$p" "$W/old.mobileprovision"; MOVED="$p";; esac
done
xcodebuild -project project/Dop.xcodeproj -scheme Dop -configuration Debug -destination "id=$UDID" \
  -derivedDataPath "$W/dd" -allowProvisioningUpdates -allowProvisioningDeviceRegistration build > "$D/xcodebuild.log" 2>&1 \
  || fail "Xcode could not get a profile (check Xcode > Settings > Accounts)"
B="$W/dd/Build/Products/Debug-iphoneos/Dop.app"
security cms -D -i "$B/embedded.mobileprovision" > "$W/prof.plist" 2>/dev/null || fail "no profile"
plutil -extract Entitlements xml1 -o "$W/ent.plist" "$W/prof.plist" || fail "no entitlements"
new=$(plutil -extract ExpirationDate raw "$W/prof.plist")

# Use the identity whose certificate is in the profile.
ids=$(security find-identity -v -p codesigning); ID=""; i=0
while c=$(plutil -extract "DeveloperCertificates.$i" raw "$W/prof.plist" 2>/dev/null); do
  h=$(printf %s "$c" | base64 -d | shasum -a 1 | cut -d' ' -f1 | tr a-f A-F)
  case "$ids" in *"$h"*) ID=$h; break;; esac; i=$((i+1))
done
[ -n "$ID" ] || fail "no matching signing certificate"

unzip -q Dopamine.ipa -d "$W/ipa" || fail "could not unpack the IPA"
A="$W/ipa/Payload/Dopamine.app"
plutil -replace CFBundleIdentifier -string "$BID" "$A/Info.plist" && cp "$B/embedded.mobileprovision" "$A/" || fail "could not prepare the app"
find "$A" -depth \( -name '*.dylib' -o -name '*.framework' \) -print0 | xargs -0 -n1 codesign -f -s "$ID" --timestamp=none --generate-entitlement-der >> "$W/sign.log" 2>&1 || fail "signing failed"
codesign -f -s "$ID" --timestamp=none --generate-entitlement-der --entitlements "$W/ent.plist" "$A" >> "$W/sign.log" 2>&1 || fail "signing failed"
codesign --verify --deep --strict "$A" 2>> "$W/sign.log" || fail "signature check failed"
xcrun devicectl device install app --device "$UDID" "$A" > "$D/install.log" 2>&1 || fail "install failed (unlock the phone)"
echo "$new" > expires; rm -f force; rm -rf "$W"
log "installed; valid until $new"
```

### `project/Dop.xcodeproj/project.pbxproj`

```text
// !$*UTF8*$!
{ archiveVersion = 1; classes = {}; objectVersion = 56; objects = {
A1 = {isa = PBXBuildFile; fileRef = F1; };
F1 = {isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = App.swift; sourceTree = "<group>"; };
F2 = {isa = PBXFileReference; explicitFileType = wrapper.application; path = Dop.app; sourceTree = BUILT_PRODUCTS_DIR; };
G1 = {isa = PBXGroup; children = (F1, F2); sourceTree = "<group>"; };
S1 = {isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = (A1); runOnlyForDeploymentPostprocessing = 0; };
T1 = {isa = PBXNativeTarget; buildConfigurationList = L2; buildPhases = (S1); buildRules = (); dependencies = (); name = Dop; productName = Dop; productReference = F2; productType = "com.apple.product-type.application"; };
P1 = {isa = PBXProject; buildConfigurationList = L1; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; knownRegions = (en); mainGroup = G1; targets = (T1); };
C1 = {isa = XCBuildConfiguration; buildSettings = { SDKROOT = iphoneos; }; name = Debug; };
C2 = {isa = XCBuildConfiguration; buildSettings = { CODE_SIGN_STYLE = Automatic; DEVELOPMENT_TEAM = <TEAM>; GENERATE_INFOPLIST_FILE = YES; IPHONEOS_DEPLOYMENT_TARGET = 16.0; PRODUCT_BUNDLE_IDENTIFIER = "com.opa334.Dopamine.<TEAM>"; PRODUCT_NAME = Dop; SWIFT_VERSION = 5.0; TARGETED_DEVICE_FAMILY = "1,2"; }; name = Debug; };
L1 = {isa = XCConfigurationList; buildConfigurations = (C1); defaultConfigurationName = Debug; };
L2 = {isa = XCConfigurationList; buildConfigurations = (C2); defaultConfigurationName = Debug; };
}; rootObject = P1; }
```

### `~/Library/LaunchAgents/com.okasi.dopamine-resign.plist`

launchd does not expand `~` or `$HOME`; replace `<HOME>` with the full path.

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>com.okasi.dopamine-resign</string>
<key>ProgramArguments</key><array><string>/bin/bash</string><string><HOME>/Library/Application Support/DopamineResign/resign.sh</string></array>
<key>RunAtLoad</key><true/>
<key>StartInterval</key><integer>7200</integer>
<key>StandardErrorPath</key><string><HOME>/Library/Application Support/DopamineResign/stderr.log</string>
</dict></plist>
```
