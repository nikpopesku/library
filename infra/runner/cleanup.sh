#!/usr/bin/env bash
set -euo pipefail

# This VM and Docker daemon must be dedicated to one runner, with no application services.
[[ $(hostname) == library-runner ]] || { echo 'Refusing cleanup outside the runner VM.' >&2; exit 1; }
mapfile -t containers < <(docker ps -aq)
if ((${#containers[@]})); then
    docker rm -f "${containers[@]}"
fi
docker network prune --force
docker image prune --all --force --filter until=168h
docker volume prune --all --force
docker builder prune --force --filter until=24h
rm -rf -- /home/actions/.docker /home/actions/.ssh /home/actions/.config/gh
rm -f -- /home/actions/ssh_key
rm -rf -- /opt/actions-runner/_work/library
mkdir -p /opt/actions-runner/_work/library/library
# The runner manages _temp itself; deleting it here would remove active hook command files.

# Successful cleanup retains downloaded tools/actions but removes repository and secret files.
echo 'Library runner cleanup completed.'
