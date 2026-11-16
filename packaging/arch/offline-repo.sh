#!/bin/bash
# Collect everything an offline Arch box needs for a full upgrade to today's Arch + krdp-multimon.
# usage: packaging/arch/offline-repo.sh pkglist.txt
#   pkglist.txt = `pacman -Qqn` from the airgapped box (native packages only).
# out:  dist/arch/offline/{offline,krdp-multimon}/ repos + pacman-offline.conf
set -euo pipefail
LIST=$(realpath "$1")
cd "$(git rev-parse --show-toplevel)"
OUT=$PWD/dist/arch/offline
ls dist/arch/krdp-multimon-*.pkg.tar.zst >/dev/null || { echo "run packaging/arch/build-pkg.sh first" >&2; exit 1; }
rm -rf "$OUT" && mkdir -p "$OUT/offline" "$OUT/krdp-multimon"
cp dist/arch/krdp-multimon-[0-9]*.pkg.tar.zst "$OUT/krdp-multimon/"

docker run --rm -u root -v "$LIST":/pkglist:ro,Z -v "$OUT":/out:Z krdp-arch bash -euc '
  db=$(mktemp -d)   # empty local db, so the whole dependency closure is downloaded, not just what the container lacks
  pacman -Sy --disable-sandbox --dbpath "$db" >/dev/null
  pacman -Slq --dbpath "$db" | sort -u > /tmp/avail
  # krdp: for revert; libkscreen: kscreen-doctor; keyring: newer packager keys
  { cat /pkglist; echo krdp; echo libkscreen; echo archlinux-keyring; pacman -Si krdp | sed -n "s/^Depends On *: //p" | tr " " "\n"; } \
    | sed "/^$/d" | sort -u > /tmp/want
  comm -23 /tmp/want /tmp/avail | sed "s/^/not in current Arch repos (kept as-is on the box): /" >&2
  comm -12 /tmp/want /tmp/avail > /tmp/get
  pacman -Sw --noconfirm --disable-sandbox --dbpath "$db" --cachedir /out/offline $(cat /tmp/get) >/dev/null
  repo-add -q /out/offline/offline.db.tar.zst /out/offline/*.pkg.tar.zst
  repo-add -q /out/krdp-multimon/krdp-multimon.db.tar.zst /out/krdp-multimon/*.pkg.tar.zst
  chown -R '"$(id -u):$(id -g)"' /out'

cat > "$OUT/pacman-offline.conf" <<'CONF'
# Only the offline snapshot; copy this directory to /srv/offline on the box.
[options]
Architecture = auto
SigLevel = Required DatabaseOptional
LocalFileSigLevel = Optional
HoldPkg = pacman glibc

[krdp-multimon]
# built locally, unsigned
SigLevel = Optional TrustAll
Server = file:///srv/offline/krdp-multimon

[offline]
Server = file:///srv/offline/offline
CONF
cat > "$OUT/box.sh" <<'BOX'
#!/bin/bash
# Run on the offline box from /srv/offline:  sudo ./box.sh upgrade | multimon | revert
set -euo pipefail
P="pacman --config /srv/offline/pacman-offline.conf"
case ${1:-} in
  upgrade)  $P -U /srv/offline/offline/archlinux-keyring-*.pkg.tar.zst && $P -Syu ;;
  multimon) $P -S krdp-multimon ;;   # answer y to "Remove krdp?"
  revert)   $P -S krdp ;;            # answer y to "Remove krdp-multimon?"
  *) echo "usage: $0 upgrade|multimon|revert" >&2; exit 1 ;;
esac
BOX
chmod +x "$OUT/box.sh"
echo "$(ls "$OUT"/offline/*.pkg.tar.zst | wc -l) packages, $(du -sh "$OUT" | cut -f1) in $OUT"
