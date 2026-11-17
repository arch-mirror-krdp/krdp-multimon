#!/bin/bash
# Simulate the box: fresh Kubuntu 26.04 desktop + krdp, upgraded from dist/ubuntu/repo like box.sh does.
# usage: packaging/ubuntu/test-upgrade.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
# the simulated box (a full desktop install) is cached as an image; delete it to refresh
docker image inspect krdp-ubuntu-box:base >/dev/null 2>&1 || {
  docker rm -f krdp-ubox >/dev/null 2>&1 || true
  docker run -d --name krdp-ubox ubuntu:26.04 sleep infinity >/dev/null
  docker exec krdp-ubox bash -euc 'export DEBIAN_FRONTEND=noninteractive
    sed -i "s/^Components: .*/Components: main restricted universe multiverse/" /etc/apt/sources.list.d/ubuntu.sources
    apt-get update -qq && apt-get install -y -qq kubuntu-desktop krdp libkscreen-bin >/dev/null 2>&1'
  docker commit krdp-ubox krdp-ubuntu-box:base >/dev/null && docker rm -f krdp-ubox >/dev/null
}
docker run --rm -v "$PWD/dist/ubuntu":/srv/krdp-ubuntu:ro,z krdp-ubuntu-box:base bash -euc '
  export DEBIAN_FRONTEND=noninteractive
  echo "before: $(dpkg-query -W -f "\${Version}" kwin-wayland) kwin, $(dpkg-query -W -f "\${Version}" krdp) krdp"

  echo "deb [trusted=yes] file:/srv/krdp-ubuntu/repo ./" > /etc/apt/sources.list.d/krdp-multimon.list
  apt-get update -qq
  apt-get -s full-upgrade --solver internal > /tmp/sim
  echo "removals:"; grep "^Remv" /tmp/sim || echo "  none"
  apt-get -y -qq full-upgrade --solver internal >/dev/null 2>&1

  echo "after: $(dpkg-query -W -f "\${Version}" kwin-wayland) kwin, $(dpkg-query -W -f "\${Version}" krdp) krdp, $(dpkg-query -W -f "\${Version}" libqt6core6t64) qt"
  apt-get check && dpkg --audit && echo "package state: consistent"
  echo "still upgradable: $(apt list --upgradable 2>/dev/null | tail -n +2 | wc -l)"
  dpkg-query -W -f "\${Status}" kubuntu-desktop | grep -q "install ok installed" && echo "kubuntu-desktop: still installed"
  for b in /usr/bin/krdpserver /usr/bin/kwin_wayland /usr/bin/plasmashell; do
    printf "%s missing libs: %s\n" "$b" "$(ldd "$b" | grep -c "not found" || true)"
  done
  QT_QPA_PLATFORM=offscreen krdpserver --help | head -1
'
