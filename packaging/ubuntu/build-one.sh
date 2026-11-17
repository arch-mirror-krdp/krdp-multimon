#!/bin/bash
# Runs inside a fresh krdp-ubuntu container: build one source package against resolute + /repo.
# usage: build-one.sh NAME SRCVERSION NEWVERSION [UPSTREAM_VERSION TARBALL]
# /repo = local apt repo (rw), /fork = krdp fork tarball (optional)
set -euo pipefail
export DEBEMAIL="multimon@localhost" DEBFULLNAME="krdp multimon rebuild"
NAME=$1 SRCVER=$2 VERSION=$3 UPSTREAM=${4:-} TARBALL=${5:-}
echo "deb [trusted=yes] file:/repo ./" > /etc/apt/sources.list.d/local.list
apt-get update -qq
# tools already in the image (pkg-kde-tools 0.19) would satisfy unversioned build-deps: use the rebuilt ones
apt-get -y -q --allow-downgrades full-upgrade >/dev/null   # apt 3 reports same-version "downgrades" here
mkdir /w && cd /w
apt-get source -qq --download-only "$NAME=$SRCVER"
if [ -n "$UPSTREAM" ]; then
  mkdir debsrc && tar -C debsrc -xf "$NAME"_*.debian.tar.*
  if [ "$NAME" = krdp ] && [ -f /fork ]; then
    cp /fork "${NAME}_$UPSTREAM.orig.tar.xz"
  elif [[ $TARBALL == https://* ]]; then   # non-Plasma bump: hash pinned in plan.py
    for u in "$TARBALL" "${TARBALL/download.kde.org/mirror.netcologne.de\/kde}"; do
      curl -fsSL --connect-timeout 20 --retry 2 -o "${NAME}_$UPSTREAM.orig.tar.xz" "$u" && break
    done
    echo "$UPSTREAM_SHA256  ${NAME}_$UPSTREAM.orig.tar.xz" | sha256sum -c
  else
    # the redirector sometimes picks an unreachable mirror; gpgv below checks whatever we get
    f=stable/plasma/$UPSTREAM/$TARBALL-$UPSTREAM.tar.xz
    for m in https://download.kde.org https://mirror.netcologne.de/kde https://mirrors.mit.edu/kde; do
      curl -fsSL --connect-timeout 20 --retry 2 -o "${NAME}_$UPSTREAM.orig.tar.xz" "$m/$f" \
        && curl -fsSL --connect-timeout 20 --retry 2 -o tarball.sig "$m/$f.sig" && break
    done
    # KDE's release keyring (baked into the image) plus the key Debian ships for this package
    keyrings=(--keyring /usr/share/keyrings/kde-release.gpg)
    if [ -f debsrc/debian/upstream/signing-key.asc ]; then
      gpg -q --dearmor < debsrc/debian/upstream/signing-key.asc > keyring.gpg && keyrings+=(--keyring ./keyring.gpg)
    fi
    gpgv -q "${keyrings[@]}" tarball.sig "${NAME}_$UPSTREAM.orig.tar.xz"
  fi
  mkdir src && tar -C src --strip-components=1 -xf "${NAME}_$UPSTREAM.orig.tar.xz" && mv debsrc/debian src/
  for c in "${NAME}"_*.orig-*.tar.*; do   # extra upstream components of the old source (e.g. libei's munit)
    [ -e "$c" ] || continue
    comp=${c##*.orig-}; comp=${comp%%.tar.*}
    mkdir -p "src/$comp" && tar -C "src/$comp" --strip-components=1 -xf "$c"
  done
  cd src
  # symbols files describe the old release; strict checks (-c4 in some rules) fail on new symbols.
  # Without them dh_makeshlibs falls back to shlibs: coarser but correct dependencies.
  rm -f debian/*.symbols debian/*.symbols.*
  # drop Debian patches that no longer apply (mostly upstream backports already in the new release)
  export QUILT_PATCHES=debian/patches
  if [ -s debian/patches/series ]; then
    while quilt next >/dev/null 2>&1; do
      quilt push -q >/dev/null 2>&1 || { echo "dropping patch $(quilt next)"; quilt delete -r "$(quilt next)"; }
    done
  fi
else
  dpkg-source -x --skip-patches "$NAME"_*.dsc src >/dev/null && cd src
fi
python3 /fixup-missing.py --qml
if [ "$NAME" = plasma-workspace ] && [ -n "$UPSTREAM" ]; then
  # Plasma 6.8 has no X11 session: drop the stale x-session-manager alternative instead of adding it
  python3 - <<'PY'
import re
p = "debian/plasma-workspace.postinst"
s = open(p).read()
s2 = re.sub(r"update-alternatives --install /usr/bin/x-session-manager \\\n\s*x-session-manager /usr/bin/startplasma-x11 40[^\n]*",
            "update-alternatives --remove x-session-manager /usr/bin/startplasma-x11 2>/dev/null || true", s)
assert s2 != s, "plasma-workspace.postinst: x-session-manager block not found"
open(p, "w").write(s2)

# Ubuntu splits the Wayland session file into plasma-session-wayland (kubuntu-desktop depends on it,
# pinned to the old plasma-workspace). Debian ships it in plasma-workspace: take it over, keep a
# transitional package so kubuntu-desktop stays installed.
c = open("debian/control").read()
paras = c.rstrip("\n").split("\n\n")
for i, para in enumerate(paras):
    if para.startswith("Package: plasma-workspace\n"):
        for field in ("Breaks", "Replaces"):
            if f"\n{field}:" in para:
                para = para.replace(f"\n{field}:", f"\n{field}: plasma-session-wayland (<< 4:6.8~),", 1)
            else:
                para = para.replace("\nDescription:", f"\n{field}: plasma-session-wayland (<< 4:6.8~)\nDescription:", 1)
        paras[i] = para
paras.append("""Package: plasma-session-wayland
Architecture: all
Depends: plasma-workspace (>= ${source:Version}), ${misc:Depends}
Description: transitional package for the Plasma Wayland session
 The Wayland session file is shipped by plasma-workspace.""")
open("debian/control", "w").write("\n\n".join(paras) + "\n")
PY
fi
if [ "$NAME" = plasma-union ]; then   # see DROP_BUILD_DEPS in plan.py
  sed -i 's/option(BUILD_INPUT_CSS "\([^"]*\)" ON)/option(BUILD_INPUT_CSS "\1" OFF)/' CMakeLists.txt
  sed -i -e '/^ *libcxx-rust-cssparser-dev/d' -e 's/cxx-rust-cssparser-parse, *//' debian/control
  # 6.7 packaging strips the dev files; plasma-workspace 6.8 builds against Union, so keep them
  sed -i -e '/rm -f debian\/kde-style-union\/usr\/lib\/\*\/libUnion.so/d' \
         -e '/rm -rf debian\/kde-style-union\/usr\/include/d' \
         -e '/rm -rf debian\/kde-style-union\/usr\/lib\/\*\/cmake/d' debian/rules
  grep -q 'option(BUILD_INPUT_CSS "[^"]*" OFF)' CMakeLists.txt
fi
dch -b -v "$VERSION" -D resolute --force-distribution "Rebuild for Ubuntu 26.04 (krdp multimon stack)."
# build profiles come from plan.py (nodoc keeps doc toolchains out of the graph)
PROF=${PROFILES:-nocheck nodoc}
export DEB_BUILD_OPTIONS="$PROF parallel=${JOBS:-$(nproc)}" DEB_BUILD_PROFILES="$PROF" DPKG_GENSYMBOLS_CHECK_LEVEL=0
apt-get build-dep -y -q --no-install-recommends -P "${PROF// /,}" ./
# ECM >= 6.30 queries qtpaths at configure time; old Plasma packaging doesn't always pull Qt in
[ -z "$UPSTREAM" ] || [[ $TARBALL == https://* ]] || apt-get install -y -q --no-install-recommends qt6-base-dev >/dev/null
# plan.py keeps the version constraints for ordering; apt-get install takes bare names
[ -z "${EXTRA_BDEPS:-}" ] || apt-get install -y -q --no-install-recommends $(sed 's/([^)]*)//g; s/,/ /g' <<<"$EXTRA_BDEPS")
# arch:all packages that are only docs would still run the docs build (needs qdoc): skip them
indep=$(awk -v RS= '/\nArchitecture: all/ && !/Build-Profiles:[^\n]*!nodoc/ {match($0, /Package: [^\n]+/); n=substr($0, RSTART+9, RLENGTH-9); if (n !~ /-doc(-html|-dev)?$/) print n}' debian/control)
if [ -z "$indep" ]; then BUILD=-B; else BUILD=-b; fi
echo "arch:all packages: ${indep:-none} -> dpkg-buildpackage $BUILD"
# For bumped Plasma releases the old packaging can be out of date: new files nobody installs
# (dh_missing) or listed files that are gone (dh_install). Fix the lists and resume (-nc).
NC=
for round in 1 2 3 4; do
  dpkg-buildpackage $NC $BUILD -uc -us 2>&1 | tee /w/build.log && break
  [ $round -lt 4 ] || exit 1
  fixed=
  if [ -n "$UPSTREAM" ]; then
  for f in $(sed -n 's/^dh_missing: warning: \(.*\) exists in debian\/tmp but is not installed to anywhere.*/\1/p' /w/build.log); do
    python3 /fixup-missing.py "$f"; fixed=1
  done
  while read -r pkg pat; do
    python3 /fixup-missing.py --drop "$pkg" "$pat"; fixed=1
  done < <(sed -n 's/^dh_install: warning: \(\S*\) missing files: \(.*\)$/\1 \2/p' /w/build.log)
  fi
  # strict dh_qmldeps: install the module (Debian naming: QtQuick.Foo -> qml6-module-qtquick-foo)
  for m in $(sed -n 's/^E: pkgkde qmldeps:[0-9]*: Missing QML module \(\S*\)$/\1/p' /w/build.log | sort -u); do
    pkg=qml6-module-$(tr 'A-Z.' 'a-z-' <<<"$m")
    echo "fixup: QML module $m -> installing $pkg"
    apt-get install -y -q --no-install-recommends "$pkg" >/dev/null && fixed=1
  done
  [ -n "$fixed" ] || exit 1
  # resume, but redo dh_install and everything after it so the edited .install lists take effect
  sed -i '/^dh_install$/,$d' debian/*.debhelper.log 2>/dev/null || true
  NC=-nc
done
# atomic index update: a build killed mid-write must not leave an empty Packages behind
cd /w && flock /repo/.lock bash -c 'cp *.deb /repo/ && cd /repo && dpkg-scanpackages -m . > .Packages.tmp 2>/dev/null && mv .Packages.tmp Packages'
