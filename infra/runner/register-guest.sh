#!/usr/bin/env bash
set -euo pipefail

[[ $EUID == 0 && $(hostname) == library-runner ]] || exit 1
[[ ! -f /opt/actions-runner/.runner ]] || { echo 'Runner already registered.' >&2; exit 1; }
IFS= read -r registration_token
[[ -n $registration_token ]] || exit 1
cd /opt/actions-runner
# The GitHub account token stays on the host; only the expiring registration token enters the VM.
printf '%s\n' "$registration_token" | runuser -u actions -- bash -c \
    'IFS= read -r token; ./config.sh --unattended --url https://github.com/nikpopesku/library --token "$token" --name library-local --labels library-trusted --work _work'
unset registration_token
chown root:root .env
./svc.sh install actions
service_name=$(cat .service)
install -d "/etc/systemd/system/$service_name.d"
cat > "/etc/systemd/system/$service_name.d/resources.conf" <<'UNIT'
[Service]
Restart=on-failure
RestartSec=10
MemoryMax=6G
CPUQuota=350%
TasksMax=2048
UMask=0077
UNIT
systemctl daemon-reload
./svc.sh start
systemctl is-enabled "$service_name"
systemctl is-active "$service_name"
