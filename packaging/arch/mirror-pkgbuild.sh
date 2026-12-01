#!/bin/bash
# Write a krdp-multimon PKGBUILD directory for arch-mirror's local packages.
# usage: packaging/arch/mirror-pkgbuild.sh [OUTDIR]   (default dist/arch/pkgbuild/krdp-multimon)
# Then on the mirror: copy OUTDIR to /etc/arch-mirror/pkgbuilds/krdp-multimon and add
# `local:krdp-multimon` to /etc/arch-mirror/aur-packages. Every snapshot then builds it (and
# krdp-multimon-debug) against exactly that snapshot. Rerun and recopy after new commits; the
# directory's contents change, so the next arch-mirror run rebuilds even without upstream changes.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
NAME=$(sed -n "s/^pkgname=//p" packaging/arch/PKGBUILD)
OUT=${1:-dist/arch/pkgbuild/$NAME}
SHA=$(git rev-parse --short HEAD)
VER=$(sed -n 's/^set(PROJECT_VERSION "\(.*\)")/\1/p' CMakeLists.txt)
git diff --quiet HEAD || echo "warning: uncommitted changes are NOT included (using HEAD $SHA)" >&2

rm -rf "$OUT" && mkdir -p "$OUT"
# -T1: the same commit always gives the same tarball, so arch-mirror only rebuilds on real changes
git archive --format=tar --prefix="krdp-$VER/" HEAD | xz -T1 > "$OUT/krdp-$VER.tar.xz"
SUM=$(sha256sum "$OUT/krdp-$VER.tar.xz" | cut -d' ' -f1)
sed -e "s/^pkgver=.*/pkgver=$VER/" \
    -e "s/^sha256sums=.*/sha256sums=($SUM)/" \
    -e "s|^source=.*|source=(krdp-\$pkgver.tar.xz)   # git archive of the multimon branch at $SHA|" \
    packaging/arch/PKGBUILD > "$OUT/PKGBUILD"
echo "$OUT: $NAME $VER from $SHA"
