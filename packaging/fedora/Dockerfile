# Reproducible krdp build env: Fedora's own krdp build deps, nothing from the host.
ARG FEDORA=45
FROM registry.fedoraproject.org/fedora:${FEDORA}
RUN dnf -y install rpm-build rpmdevtools dnf-plugins-core git-core \
 && dnf -y builddep krdp \
 && dnf -y download --source --destdir /srpm krdp \
 && dnf clean all
