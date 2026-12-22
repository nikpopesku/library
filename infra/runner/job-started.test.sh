#!/usr/bin/env bash
set -euo pipefail

script_dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
test_dir=$(mktemp -d)
trap 'rm -rf "$test_dir"' EXIT
cat > "$test_dir/timeout" <<'MOCK'
#!/usr/bin/env bash
echo cleanup-invoked
MOCK
chmod +x "$test_dir/timeout"

check() {
    local expected=$1 repository=$2 event=$3 ref=$4 result status=0
    result=$(env -i PATH="$test_dir:$PATH" GITHUB_REPOSITORY="$repository" \
        GITHUB_EVENT_NAME="$event" GITHUB_REF="$ref" bash "$script_dir/job-started.sh" 2>&1) || status=$?
    if [[ $expected == allow ]]; then
        [[ $status == 0 && $result == *cleanup-invoked* ]] || { echo "$result"; exit 1; }
    else
        [[ $status != 0 && $result != *cleanup-invoked* ]] || { echo "Unexpected acceptance: $event $ref"; exit 1; }
    fi
}

check allow nikpopesku/library push refs/heads/master
check allow nikpopesku/library push refs/tags/v2026.12.22.1
check allow nikpopesku/library workflow_dispatch refs/heads/master
check allow nikpopesku/library schedule refs/heads/master
check deny nikpopesku/library pull_request refs/pull/123/merge
check deny nikpopesku/library pull_request_target refs/heads/master
check deny nikpopesku/library workflow_run refs/heads/master
check deny nikpopesku/library push refs/heads/untrusted
check deny nikpopesku/library workflow_dispatch refs/heads/untrusted
check deny nikpopesku/library schedule refs/heads/untrusted
check deny attacker/library push refs/heads/master
check deny '' '' ''
printf '#!/usr/bin/env bash\nexit 1\n' > "$test_dir/timeout"
check deny nikpopesku/library push refs/heads/master
echo 'Runner trust policy: 13 cases passed.'
