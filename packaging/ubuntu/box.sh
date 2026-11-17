#!/bin/bash
# Run on the Ubuntu 26.04 box with this directory copied to /srv/krdp-ubuntu:
#   sudo ./box.sh upgrade   # Qt 6.11 / KF6 / Plasma 6.8 + krdp-multimon
#   sudo ./box.sh stock     # keep the new stack, swap krdp-multimon for stock krdp 6.8.3
#   sudo ./box.sh revert    # back to the Ubuntu archive versions (needs network)
set -euo pipefail
LIST=/etc/apt/sources.list.d/krdp-multimon.list
krdp_pkgs() { dpkg-query -W -f '${Package} ${source:Package}\n' | awk '$2=="krdp"{print $1}'; }
case ${1:-} in
  upgrade) echo "deb [trusted=yes] file:/srv/krdp-ubuntu/repo ./" > $LIST
           # apt 3's default solver keeps the whole stack back when removals are needed; the
           # classic one does the upgrade (removes kde-config-tablet and replaced libraries)
           apt-get update && apt-get full-upgrade --solver internal ;;
  stock)   v=$(apt-cache madison krdp | awk '/0mm1 /{print $3; exit}')
           apt-get install --allow-downgrades $(krdp_pkgs | sed "s/\$/=$v/") ;;
  revert)  rm -f $LIST
           apt-get update
           # every package with a rebuild version goes back to its Ubuntu version (or away if Ubuntu
           # has none); a pin alone makes apt downgrade only part of the set
           targets=$(dpkg-query -W -f '${Package} ${Version}\n' | awk '$2 ~ /mm[0-9]/ {print $1}' | while read -r p; do
             v=$(apt-cache madison "$p" | awk -F' [|] ' '$3 !~ /krdp-ubuntu/ {gsub(/ /, "", $2); print $2; exit}')
             if [ -n "$v" ]; then echo "$p=$v"; else echo "$p-"; fi
           done)
           # Ubuntu's plasma-browser-integration postinst runs ln -s without -f
           rm -f /etc/opt/chrome/native-messaging-hosts/org.kde.plasma.browser_integration.json \
                 /etc/chromium/native-messaging-hosts/org.kde.plasma.browser_integration.json
           # files move back between packages the old packaging never expected: allow overwriting
           apt-get install --solver internal --allow-downgrades -o Dpkg::Options::=--force-overwrite $targets ;;
  *) echo "usage: $0 upgrade|stock|revert" >&2; exit 1 ;;
esac
