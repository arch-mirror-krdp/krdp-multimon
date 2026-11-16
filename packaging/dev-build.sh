#!/bin/bash
# Compile-check the working tree (incl. uncommitted changes) inside the build container.
# usage: packaging/dev-build.sh [image] [builddir]
set -euo pipefail
IMAGE=${1:-krdp-fedora:45}
BUILD=${2:-$(pwd)/.containerbuild/${IMAGE//[:\/]/-}}
mkdir -p "$BUILD"
docker run --rm -e RUN_TESTS -v "$(pwd)":/src:ro,Z -v "$BUILD":/build:Z "$IMAGE" bash -c '
  set -e
  mkdir -p /build/src && tar -C /src --exclude=./.git --exclude=./.containerbuild -cf - . | tar -C /build/src -xf -
  [ -f /build/out/build.ninja ] || cmake -S /build/src -B /build/out -G Ninja -DCMAKE_BUILD_TYPE=RelWithDebInfo -DBUILD_TESTING=ON >/dev/null
  ninja -C /build/out && if [ -n "${RUN_TESTS:-}" ]; then QT_QPA_PLATFORM=offscreen ctest --test-dir /build/out -R monitorlayout --output-on-failure; fi'
