#!/usr/bin/env bash
# Checks the Brotli decoding in Tweaks/OKPatches against Apple's libcompression
# on this Mac (good, cut-short, damaged, oversized and large-window input).
# Needs the brotli command (brew install brotli) to make the test input.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
command -v brotli >/dev/null || { echo "brotli command missing (brew install brotli)" >&2; exit 1; }
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT

B=vendor/brotli/c
clang -O1 -g -fsanitize=address,undefined -I"$B/include" -ITweaks/OKPatches \
    Tweaks/OKPatches/check.c Tweaks/OKPatches/Brotli.c "$B"/common/*.c "$B"/dec/*.c \
    -lcompression -o "$T/check"

head -c 300000 README.md > "$T/text"
for _ in 1 2 3 4 5 6 7 8; do cat README.md; done > "$T/repeat"
head -c 400000 /bin/ls > "$T/binary"
dd if=/dev/urandom of="$T/random" bs=1000 count=100 2>/dev/null
dd if=/dev/zero of="$T/zeros" bs=1000 count=200 2>/dev/null
: > "$T/empty"
printf 'x' > "$T/one"
cp "$T/text" "$T/big"; for _ in 1 2 3 4 5 6; do cat "$T/binary" >> "$T/big"; done
cp "$T/text" "$T/text-for-large"
for src in text repeat binary random zeros empty one big; do
    for q in 0 1 5 9 11; do brotli -q "$q" -c "$T/$src" > "$T/$src.q$q.br"; done
    brotli -q 5 -w 10 -c "$T/$src" > "$T/$src.w10.br"
done
brotli -q 5 --large_window=28 -c "$T/text-for-large" > "$T/text.large.br"
# Each file on its own, four at a time: one after another they take minutes.
printf '%s\0' "$T"/*.br | xargs -0 -n 1 -P 4 "$T/check"
