#!/usr/bin/env bash
# Builds the OkasiKit .deb and refreshes the Sileo repo in docs/.
#   THEOS=<theos> scripts/build.sh            (macOS, Theos, ldid, dpkg, GNU make)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
export THEOS="${THEOS:-$HOME/theos}"
[ -d /opt/homebrew/opt/make/libexec/gnubin ] && export PATH="/opt/homebrew/opt/make/libexec/gnubin:$PATH"

bash scripts/fetch-deps.sh

# 1. AntiDarkSword (vendored, GPL-3.0) with its own build system, rootless target
ADS=vendor/AntiDarkSword
rm -rf "$ADS/.build/rootless" "$ADS/output" "$ADS/.theos" "$ADS/packages"
(cd "$ADS" && bash scripts/build_target.sh rootless)
rm -rf .build/ads-stage && mkdir -p .build/ads-stage
dpkg-deb -x "$(ls "$ADS"/.build/rootless/packages/*.deb | head -1)" .build/ads-stage
rm -rf .build/ads-stage/DEBIAN

# 2. OkasiKit (merges .build/ads-stage while staging)
rm -rf packages
make clean >/dev/null
make package FINALPACKAGE=1
DEB="$(ls packages/*.deb | head -1)"
echo "built $DEB"

# 3. Sileo/Cydia repo
mkdir -p docs/debs
cp "$DEB" docs/debs/
bash scripts/update-repo.sh
