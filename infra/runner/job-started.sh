#!/usr/bin/env bash
set -euo pipefail

# Keep this file outside the checkout, owned by root. Labels alone do not stop PR jobs.
reject() { echo "::error::Library runner rejected this job: $*" >&2; exit 1; }

[[ ${GITHUB_REPOSITORY:-} == nikpopesku/library ]] || reject 'unexpected repository'
case "${GITHUB_EVENT_NAME:-}:${GITHUB_REF:-}" in
    push:refs/heads/master | push:refs/tags/v* | workflow_dispatch:refs/heads/master | schedule:refs/heads/master) ;;
    workflow_dispatch:*)
        pilot_ref=$(cat /etc/library-runner/pilot-ref 2>/dev/null || true)
        [[ -n $pilot_ref && ${GITHUB_REF:-} == "$pilot_ref" ]] || reject 'unapproved manual ref'
        ;;
    *) reject 'only trusted pushes, master schedules and approved manual refs are allowed' ;;
esac

timeout 120 /usr/local/lib/library-runner/cleanup.sh
echo 'Library runner trust check passed.'
