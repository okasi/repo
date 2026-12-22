#!/usr/bin/env bash
# Builds tailscaled (with the `tailscale` CLI built in) for jailbroken iOS into
# .build/tailscale/tailscaled. Tailscale has no iOS command-line build, so this
# is the macOS build (CGO off) relabelled for iOS: the platform in the Mach-O
# header set to iOS and the two frameworks pointed at their iOS paths, then
# signed. Cached per version; needs Go.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VER=v1.106.7
SRC="$ROOT/.deps/tailscale-$VER"
OUT="$ROOT/.build/tailscale"
BIN="$OUT/tailscaled"
[ -f "$OUT/.complete-$VER" ] && [ -x "$BIN" ] && exit 0
command -v go >/dev/null || { echo "Go is needed to build Tailscale (brew install go)" >&2; exit 1; }
[ -d "$SRC" ] || git -c advice.detachedHead=false clone -q --depth 1 --branch "$VER" https://github.com/tailscale/tailscale.git "$SRC"
mkdir -p "$OUT"
# Features a phone doesn't need, left out to keep the binary smaller.
TAGS=ts_include_cli,ts_omit_aws,ts_omit_bird,ts_omit_tap,ts_omit_kube,ts_omit_completion,ts_omit_desktop_sessions,ts_omit_capture,ts_omit_drive,ts_omit_taildrop,ts_omit_tpm,ts_omit_systray
(cd "$SRC" && CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags="-s -w" -tags "$TAGS" -o "$OUT/tailscaled.macos" ./cmd/tailscaled)
vtool -set-build-version ios 15.0 16.5 -replace -output "$BIN" "$OUT/tailscaled.macos"
install_name_tool \
  -change /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation /System/Library/Frameworks/CoreFoundation.framework/CoreFoundation \
  -change /System/Library/Frameworks/Security.framework/Versions/A/Security /System/Library/Frameworks/Security.framework/Security \
  "$BIN" 2>&1 | grep -v "invalidate the code signature" || true
ldid -S"$ROOT/Tools/tailscale/entitlements.plist" "$BIN"
rm -f "$OUT/tailscaled.macos" "$OUT"/.complete-*
touch "$OUT/.complete-$VER"
echo "built tailscaled $VER ($(du -h "$BIN" | cut -f1))"
