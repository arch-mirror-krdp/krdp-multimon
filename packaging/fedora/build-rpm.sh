#!/bin/bash
# Build krdp RPMs from the committed HEAD in a Fedora container, using Fedora's own spec.
# Release is bumped (100.multimon.<sha>) so `dnf install` replaces the distro package.
# usage: packaging/fedora/build-rpm.sh [fedora-release]   -> dist/fedora<rel>/*.rpm
set -euo pipefail
REL=${1:-45}
cd "$(git rev-parse --show-toplevel)"
SHA=$(git rev-parse --short HEAD)
VER=$(sed -n 's/^set(PROJECT_VERSION "\(.*\)")/\1/p' CMakeLists.txt)
OUT=dist/fedora$REL
mkdir -p "$OUT"
git diff --quiet HEAD || echo "warning: uncommitted changes are NOT included (building HEAD $SHA)" >&2

docker build -t krdp-fedora:$REL --build-arg FEDORA=$REL packaging/fedora
git archive --format=tar --prefix=krdp-$VER/ HEAD | xz -T0 > "$OUT/krdp-$VER.tar.xz"

docker run --rm -v "$PWD/$OUT":/out:Z krdp-fedora:$REL bash -euc "
  rpm -i /srpm/krdp-*.src.rpm
  cd ~/rpmbuild
  cp /out/krdp-$VER.tar.xz SOURCES/
  sed -i -e 's/^Version:.*/Version:        $VER/' \
         -e 's/^Release:.*/Release:        100.multimon.$SHA%{?dist}/' \
         -e '/^Source1:/d' SPECS/krdp.spec
  rpmbuild -bb --nocheck SPECS/krdp.spec
  cp RPMS/*/krdp-*.rpm /out/
  rm /out/krdp-$VER.tar.xz"
ls -1 "$OUT"
