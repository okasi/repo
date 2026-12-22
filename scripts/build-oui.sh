#!/usr/bin/env bash
# Builds .build/oui.txt (MAC prefix -> maker) for okasikit-identify from
# Wireshark's manuf list, which is compiled from the IEEE registries.
# Wireshark asks that it's fetched at most once a week, so it's cached in .deps.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/.deps/oui/manuf" OUT="$ROOT/.build/oui.txt"
mkdir -p "$(dirname "$SRC")" "$(dirname "$OUT")"
if [ ! -s "$SRC" ] || [ -n "$(find "$SRC" -mtime +7)" ]; then
  curl -sfL https://www.wireshark.org/download/automated/data/manuf -o "$SRC.tmp" && mv "$SRC.tmp" "$SRC" \
    || { rm -f "$SRC.tmp"; [ -s "$SRC" ] || exit 1; }
fi
[ "$OUT" -nt "$SRC" ] && exit 0
# Only whole 24-bit prefixes; okasikit-identify binary-searches the sorted lines.
python3 -I - "$SRC" "$OUT" <<'PY'
import sys
out = {}
for line in open(sys.argv[1], encoding="utf-8", errors="replace"):
    if line.startswith("#") or not line.strip(): continue
    f = [x.strip() for x in line.split("\t")]
    if len(f) < 2 or "/" in f[0]: continue
    key = f[0].replace(":", "").replace("-", "").upper()
    if len(key) != 6: continue
    out[key] = (f[2] if len(f) > 2 and f[2].strip() else f[1]).strip()
with open(sys.argv[2], "w", encoding="utf-8") as o:
    for k in sorted(out): o.write(f"{k}\t{out[k]}\n")
PY
echo "wrote $(wc -l < "$OUT" | tr -d ' ') OUI entries to $OUT"
