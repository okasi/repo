#!/usr/bin/env bash
# Regenerates docs/Packages* and docs/Release for the debs in docs/debs.
set -euo pipefail
cd "$(dirname "$0")/../docs"
dpkg-scanpackages -m debs /dev/null > Packages 2>/dev/null
rm -f Packages.bz2 Packages.gz Packages.xz
bzip2 -kf Packages; gzip -kf9 Packages; xz -kf Packages
python3 - <<'PY'
import hashlib, os
files = ["Packages", "Packages.bz2", "Packages.gz", "Packages.xz"]
lines = ["Origin: OkasiKit", "Label: OkasiKit", "Suite: stable", "Version: 1.0", "Codename: ios",
         "Architectures: iphoneos-arm64", "Components: main", "Description: okasi's jailbreak tweaks"]
for algo, name in (("md5", "MD5Sum"), ("sha256", "SHA256")):
    lines.append(name + ":")
    for f in files:
        data = open(f, "rb").read()
        lines.append(" %s %d %s" % (hashlib.new(algo, data).hexdigest(), len(data), f))
open("Release", "w").write("\n".join(lines) + "\n")
PY
echo "repo index updated: $(grep -c '^Package:' Packages) package(s)"
