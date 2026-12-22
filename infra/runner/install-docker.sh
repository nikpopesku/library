#!/usr/bin/env bash
set -euo pipefail

[[ $EUID == 0 && $(hostname) == library-runner ]] || exit 1
# shellcheck source=/dev/null
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || exit 1
if systemctl is-active --quiet actions.runner.nikpopesku-library.library-local.service; then
    echo 'Stop the idle runner service before updating Docker.' >&2
    exit 1
fi
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl
install -d -m 755 /etc/apt/keyrings
curl --fail --location --retry 3 https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
chmod 644 /etc/apt/keyrings/docker.asc
cat > /etc/apt/sources.list.d/docker.sources <<'APT'
Types: deb
URIs: https://download.docker.com/linux/ubuntu
Suites: noble
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
APT

conflicting=()
for package in docker.io docker-buildx docker-compose-v2 containerd runc; do
    status=$(dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null || true)
    [[ $status != installed ]] || conflicting+=("$package")
done
if ((${#conflicting[@]})); then
    apt-get remove -y "${conflicting[@]}"
fi
apt-get update
# Use Docker's stable packages rather than Ubuntu's older embedded BuildKit.
apt-get install -y --no-install-recommends docker-ce docker-ce-cli containerd.io \
    docker-buildx-plugin docker-compose-plugin
systemctl daemon-reload
# Recreate socket activation after replacing Ubuntu's Docker packages.
systemctl stop docker.service docker.socket
systemctl reset-failed docker.service docker.socket
systemctl enable --now docker.socket docker.service
docker version --format '{{.Server.Version}}'
docker buildx inspect --bootstrap
