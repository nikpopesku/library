#!/usr/bin/env bash
set -euo pipefail

# Keep this file outside the checkout, owned by root. Labels alone do not stop PR jobs.
reject() {
    echo "::error::Library runner rejected this job: $*" >&2
    # A failing hook alone can leave always() steps eligible. Stop the worker instead.
    local parent_name=''
    if [[ -r /proc/$PPID/comm ]]; then
        IFS= read -r parent_name < "/proc/$PPID/comm" || true
    fi
    if [[ $parent_name == Runner.Worker ]]; then
        /usr/bin/logger -t library-runner-policy -- \
            "Rejected ${GITHUB_REPOSITORY:-unknown} run ${GITHUB_RUN_ID:-unknown} (${GITHUB_EVENT_NAME:-unknown}, ${GITHUB_REF:-unknown}): $*" || true
        kill -KILL "$PPID"
    fi
    exit 1
}

[[ ${GITHUB_REPOSITORY:-} == nikpopesku/library ]] || reject 'unexpected repository'
case "${GITHUB_EVENT_NAME:-}:${GITHUB_REF:-}" in
    push:refs/heads/master | push:refs/tags/v* | workflow_dispatch:refs/heads/master | schedule:refs/heads/master) ;;
    workflow_dispatch:*)
        pilot_ref=$(cat /etc/library-runner/pilot-ref 2>/dev/null || true)
        [[ -n $pilot_ref && ${GITHUB_REF:-} == "$pilot_ref" ]] || reject 'unapproved manual ref'
        ;;
    *) reject 'only trusted pushes, master schedules and approved manual refs are allowed' ;;
esac

if ! timeout 120 /usr/local/lib/library-runner/cleanup.sh; then
    reject 'cleanup did not complete'
fi
echo 'Library runner trust check passed.'
