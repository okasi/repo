#!/usr/bin/env bash
# Downloads the XNU headers pftun/pfdump need into .deps/xnu (APSL-licensed,
# not committed). Same xnu tag ios-hotspot-vpn-keepalive's build.sh uses.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/.deps/xnu"
TAG=xnu-10063.141.1
B=https://raw.githubusercontent.com/apple-oss-distributions/xnu/$TAG
FILES=(
  bsd/net/pfvar.h bsd/net/radix.h bsd/net/pf_pbuf.h bsd/net/if_pflog.h
  libkern/libkern/tree.h bsd/sys/kern_control.h bsd/sys/sys_domain.h
  bsd/sys/proc_info.h bsd/sys/proc_info_private.h bsd/sys/event_private.h
  bsd/net/route.h bsd/net/route_private.h osfmk/mach/coalition.h
)
[ -f "$OUT/.complete-$TAG" ] && exit 0
for f in "${FILES[@]}"; do
  rel="${f#*/}"                       # drop bsd/ libkern/ osfmk/
  mkdir -p "$OUT/$(dirname "$rel")"
  curl -sfL "$B/$f" -o "$OUT/$rel"
done
touch "$OUT/.complete-$TAG"
echo "fetched ${#FILES[@]} xnu headers into $OUT"
