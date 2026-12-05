#!/bin/sh
# Pack zk-chicken-defense.sdd into dist/zk-chicken-defense-<version>.sdz
set -eu
cd "$(dirname "$0")"
version=$(sed -n "s/^ *version *= *'\([^']*\)'.*/\1/p" zk-chicken-defense.sdd/modinfo.lua)
[ -n "$version" ] || { echo "no version in modinfo.lua" >&2; exit 1; }
mkdir -p dist
out="$PWD/dist/zk-chicken-defense-$version.sdz"
rm -f "$out"
(cd zk-chicken-defense.sdd && zip -qrX "$out" . -x '.*' -x '*/.*')
shasum -a 256 "$out"
