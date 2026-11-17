#!/bin/bash
# Pack dist/ into one tarball per box, laid out where each box.sh expects it:
#   Arch:   sudo tar -xf krdp-arch.tar   -C /srv   -> /srv/offline,     then sudo /srv/offline/box.sh upgrade
#   Ubuntu: sudo tar -xf krdp-ubuntu.tar -C /srv   -> /srv/krdp-ubuntu, then sudo /srv/krdp-ubuntu/box.sh upgrade
#   Fedora: tar -xf krdp-fedora.tar && sudo dnf install ./krdp-fedora/krdp-{,libs-}6*.rpm
# usage: packaging/pack-dist.sh [--dbgsym]   (Ubuntu debug symbols, ~2.7G, are left out unless asked)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)/dist"
OUT=packed
rm -rf "$OUT" && mkdir -p "$OUT/stage"

[ -x arch/offline/box.sh ] || { echo "dist/arch/offline incomplete; rerun packaging/arch/offline-repo.sh" >&2; exit 1; }
tar -cf "$OUT/krdp-arch.tar" -C arch offline

# build leftovers (logs, plan, scripts) stay behind; dbgsym debs too unless asked
X=(--exclude=.lock --exclude=Packages --exclude=Packages.gz)
[ "${1:-}" = --dbgsym ] || X+=(--exclude='*-dbgsym_*')
tar -cf "$OUT/krdp-ubuntu.tar" "${X[@]}" --transform 's,^ubuntu,krdp-ubuntu,' ubuntu/repo ubuntu/box.sh
mkdir -p "$OUT/stage/krdp-ubuntu/repo"
if [ "${1:-}" = --dbgsym ]; then cp ubuntu/repo/Packages "$OUT/stage/krdp-ubuntu/repo/"
else awk -v RS= -v ORS='\n\n' '!/^Package: [^\n]*-dbgsym\n/' ubuntu/repo/Packages > "$OUT/stage/krdp-ubuntu/repo/Packages"; fi
tar -rf "$OUT/krdp-ubuntu.tar" -C "$OUT/stage" krdp-ubuntu/repo/Packages

tar -cf "$OUT/krdp-fedora.tar" --transform 's,^fedora45,krdp-fedora,' fedora45

rm -rf "$OUT/stage"
(cd "$OUT" && sha256sum *.tar > SHA256SUMS && ls -sh *.tar)
echo "in dist/$OUT; check on the box with: sha256sum -c SHA256SUMS"
