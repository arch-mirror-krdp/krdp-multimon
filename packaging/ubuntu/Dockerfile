# Ubuntu 26.04 build env. Source packages come from resolute and Debian sid (deb-src only,
# sid binaries are indexed for metadata only and pinned to -1, so nothing from sid is installed); built debs land in a local repo mounted at /repo.
FROM ubuntu:26.04
ENV DEBIAN_FRONTEND=noninteractive
RUN sed -i 's/^Types: deb$/Types: deb deb-src/; s/^Components: .*/Components: main restricted universe multiverse/' /etc/apt/sources.list.d/ubuntu.sources \
 && rm -f /etc/apt/apt.conf.d/docker-gzip-indexes \
 && apt-get update && apt-get install -y --no-install-recommends debian-archive-keyring ca-certificates \
 && printf 'Package: *\nPin: release n=sid\nPin-Priority: -1\n' > /etc/apt/preferences.d/no-sid \
 && printf 'Types: deb deb-src\nURIs: http://deb.debian.org/debian\nSuites: sid\nComponents: main\nSigned-By: /usr/share/keyrings/debian-archive-keyring.gpg\n' > /etc/apt/sources.list.d/sid.sources \
 && apt-get update && apt-get install -y --no-install-recommends \
      build-essential devscripts dpkg-dev equivs fakeroot apt-utils python3 python3-debian python3-apt \
      pkg-kde-tools dh-python quilt xz-utils curl git gnupg gpgv \
 && rm -rf /var/cache/apt/archives/*.deb \
 && git clone -q --depth 1 https://invent.kde.org/sysadmin/release-keyring.git /tmp/krk \
 && cat /tmp/krk/keys/*.asc | gpg -q --dearmor > /usr/share/keyrings/kde-release.gpg && rm -rf /tmp/krk
