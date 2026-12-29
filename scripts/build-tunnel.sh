#!/usr/bin/env bash
# Builds okasikit-tunnel (Tools/tunnel: the VPN or proxy of a container) for jailbroken iOS into .build/tunnel,
# the way build-tailscale.sh does. Rebuilt when a source file changes; needs Go.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Tools/tunnel"
OUT="$ROOT/.build/tunnel"
BIN="$OUT/okasikit-tunnel"
SUM="$(cat "$SRC"/*.go "$SRC"/go.* "$ROOT/Tools/tailscale/entitlements.plist" "$0" | shasum -a 256 | cut -d' ' -f1)"
[ -x "$BIN" ] && [ "$(cat "$OUT/.complete" 2>/dev/null)" = "$SUM" ] && exit 0
command -v go >/dev/null || { echo "Go is needed to build okasikit-tunnel (brew install go)" >&2; exit 1; }
mkdir -p "$OUT"
rm -f "$OUT/.complete"
(cd "$SRC" && CGO_ENABLED=0 GOOS=darwin GOARCH=arm64 go build -trimpath -ldflags="-s -w" -o "$OUT/tunnel.macos" .)
vtool -set-build-version ios 15.0 16.5 -replace -output "$BIN" "$OUT/tunnel.macos"
install_name_tool \
  -change /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation /System/Library/Frameworks/CoreFoundation.framework/CoreFoundation \
  -change /System/Library/Frameworks/Security.framework/Versions/A/Security /System/Library/Frameworks/Security.framework/Security \
  "$BIN" 2>&1 | grep -v "invalidate the code signature" || true
ldid -S"$ROOT/Tools/tailscale/entitlements.plist" "$BIN"
rm -f "$OUT/tunnel.macos"
echo "$SUM" > "$OUT/.complete"
echo "built okasikit-tunnel ($(du -h "$BIN" | cut -f1))"
