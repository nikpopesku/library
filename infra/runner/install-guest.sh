#!/usr/bin/env bash
set -euo pipefail

[[ $EUID == 0 && $(hostname) == library-runner ]] || { echo 'Run as root inside library-runner.' >&2; exit 1; }
# shellcheck source=/dev/null
source /etc/os-release
[[ $ID == ubuntu && $VERSION_ID == 24.04 && $(uname -m) == x86_64 ]] || exit 1
script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
runner_version=2.339.1
runner_sha=54f810059f43463d2caf9d57fec2fc04fab8f57fd207c6d77be57ff7f07ba11f

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y ca-certificates curl git jq unzip docker.io docker-buildx docker-compose-v2 \
    libicu74 gh unattended-upgrades
id actions >/dev/null 2>&1 || useradd --create-home --shell /bin/bash actions
usermod -aG docker actions
install -d -o actions -g actions /opt/actions-runner /opt/hostedtoolcache
install -d -m 755 /usr/local/lib/library-runner /etc/library-runner
install -m 755 "$script_dir/job-started.sh" "$script_dir/cleanup.sh" /usr/local/lib/library-runner/
systemctl enable --now docker
cat > /etc/apt/apt.conf.d/20auto-upgrades <<'APT'
APT::Periodic::Update-Package-Lists "1";
APT::Periodic::Unattended-Upgrade "1";
APT

if [[ ! -x /opt/actions-runner/config.sh ]]; then
    archive=$(mktemp)
    trap 'rm -f "$archive"' EXIT
    curl --fail --location --retry 3 \
        "https://github.com/actions/runner/releases/download/v${runner_version}/actions-runner-linux-x64-${runner_version}.tar.gz" \
        -o "$archive"
    printf '%s  %s\n' "$runner_sha" "$archive" | sha256sum --check
    tar xzf "$archive" -C /opt/actions-runner
    chown -R actions:actions /opt/actions-runner
fi

cat > /opt/actions-runner/.env <<'ENV'
ACTIONS_RUNNER_HOOK_JOB_STARTED=/usr/local/lib/library-runner/job-started.sh
ACTIONS_RUNNER_HOOK_JOB_COMPLETED=/usr/local/lib/library-runner/job-completed.sh
RUNNER_TOOL_CACHE=/opt/hostedtoolcache
ENV
cat > /usr/local/lib/library-runner/job-completed.sh <<'HOOK'
#!/usr/bin/env bash
set -euo pipefail
timeout 120 /usr/local/lib/library-runner/cleanup.sh
HOOK
chmod 755 /usr/local/lib/library-runner/job-completed.sh
chown actions:actions /opt/actions-runner/.env
chmod 644 /opt/actions-runner/.env
echo 'Guest ready. Register using register-guest.sh with a short-lived token on stdin.'
