# Reproducible krdp build env on current Arch: krdp's own deps + makedeps, nothing from the host.
FROM archlinux:latest
RUN pacman -Sy && pacman -Su --noconfirm --needed base-devel git extra-cmake-modules plasma-wayland-protocols \
      $(pacman -Si krdp | sed -n 's/^Depends On *: //p') \
 && useradd -m builder && pacman -Scc --noconfirm
USER builder
