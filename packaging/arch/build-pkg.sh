#!/bin/bash
# Build krdp-multimon from the committed HEAD in an Arch container.
# usage: packaging/arch/build-pkg.sh   -> dist/arch/krdp-multimon-*.pkg.tar.zst
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
SHA=$(git rev-parse --short HEAD)
VER=$(sed -n 's/^set(PROJECT_VERSION "\(.*\)")/\1/p' CMakeLists.txt)
OUT=dist/arch
mkdir -p "$OUT"
git diff --quiet HEAD || echo "warning: uncommitted changes are NOT included (building HEAD $SHA)" >&2

docker build --pull -t krdp-arch packaging/arch
git archive --format=tar --prefix=krdp-$VER/ HEAD | xz -T0 > "$OUT/krdp-$VER.tar.xz"
docker run --rm -v "$PWD/$OUT":/out:Z -v "$PWD/packaging/arch/PKGBUILD":/PKGBUILD:ro,Z krdp-arch bash -euc "
  mkdir ~/b && cd ~/b && cp /PKGBUILD /out/krdp-$VER.tar.xz .
  sed -i 's/^pkgver=.*/pkgver=$VER/' PKGBUILD
  makepkg --nocheck
  cp krdp-multimon-*.pkg.tar.zst /out/"
rm "$OUT/krdp-$VER.tar.xz"
ls -1 "$OUT"/*.pkg.tar.zst
