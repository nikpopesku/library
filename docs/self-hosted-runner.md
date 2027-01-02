# Library self-hosted runner

> **Since 2027-01-02 trusted jobs run on the sirius server** (`gha-sirius-library-1`, same labels).
> The VM below is offline. The sirius runner is a container: it has no `gh`, and Docker-based
> actions see an empty workspace.

TECH-29 uses a dedicated local Ubuntu 24.04 x64 VM. The initial allocation is 4 vCPUs,
8 GiB RAM and an 80 GiB sparse disk, with one repository runner named `library-local`.
It shares neither host directories nor the host Docker socket. Guest SSH is forwarded
only to `127.0.0.1:2229`. The computer must stay awake and online while jobs run.

## Routing and trust

The repository variable `LIBRARY_RUNNER` contains a JSON array of runner labels:

```json
["self-hosted", "linux", "x64", "library-trusted"]
```

With the variable unset, jobs use `ubuntu-latest`. Roll back routing by deleting the
variable; queued jobs retain their original routing and must be cancelled/rerun.
GitHub-hosted jobs can still be blocked by the account billing restriction.

| Workflow/job | Routing when enabled | Restrictions |
|---|---|---|
| CI lint, PostgreSQL checks, image build | Local for master pushes/manual runs | PR events stay GitHub-hosted |
| CI smoke publication | Local, manual opt-in | Unique `runner-smoke-<sha>` tag; no deployment |
| Staging build/publication/deploy | Local | Master only; existing concurrency retained |
| Production guard/build/deploy/release/notification | Local | `v*` tag push or manual dispatch from master; existing ancestry, ordering, rollback and `prod` environment retained |
| Image scan | Local | Existing schedules/manual/reusable invocation retained |

PR checks intentionally remain hosted because Library is public. This pilot does
not restore PR checks blocked by GitHub billing. It does not enable Library site or
Cloudflare Access monitoring: both workflows in `monitoring` were confirmed
`disabled_manually` before this migration.

Labels are scheduling hints, not authorization. The root-installed job-start hook
rejects PR, `pull_request_target`, `workflow_run`, unexpected repositories, and
unapproved refs before executing job steps. Rejection terminates the worker process
so that steps using `always()` cannot continue after a failed hook. It permits master pushes, `v*` tag pushes,
master schedules and manual master runs. A root-owned `/etc/library-runner/pilot-ref`
may temporarily name **one reviewed branch** for manual CI validation; delete it
after the pilot. Never accept arbitrary refs or execute unreviewed code on this VM.

This is a persistent, trusted-code runner. Cleanup is not a replacement for a fresh
VM and does not make untrusted code safe. Anyone who can change trusted code or
release tags belongs to the runner's trust domain. Docker membership gives jobs
root-equivalent access inside the guest. Rebuild the VM after suspected compromise.
Do not put unrelated services, personal credentials, or long-lived GitHub tokens
inside it. Production credentials remain GitHub secrets, delivered only to the
existing deployment jobs. The existing `prod` environment had no reviewer rules
at inventory time; this migration does not add or remove approval rules.

## Provisioning

On an x64 Linux host with KVM, QEMU, `xorriso`, OpenSSH, Python 3, curl and optionally
aria2, choose a private state directory **outside the checkout**. It holds the VM
disk, localhost SSH key and seed image; never commit it.

```bash
export LIBRARY_VM_DIR=/absolute/private/path/library-runner-vm
infra/runner/create-local-vm.sh
systemctl --user link "$LIBRARY_VM_DIR/library-runner-vm.service"
systemctl --user enable --now library-runner-vm.service
```

The user manager needs lingering for startup without login (`loginctl enable-linger
"$USER"`, an administrator action). Enabling lingering keeps user services running
after logout. Ensure the state directory's filesystem is available during boot.
Do not overwrite an existing disk: the creation script refuses to replace it.
The Ubuntu image's SHA256 is checked against the official HTTPS checksum list.

Use a dedicated SSH host-key file and accept the VM's key on first connection:

```bash
ssh -F /dev/null -i "$LIBRARY_VM_DIR/admin-key" -p 2229 \
  -o UserKnownHostsFile="$LIBRARY_VM_DIR/known_hosts" \
  -o StrictHostKeyChecking=accept-new runneradmin@127.0.0.1 \
  'sudo cloud-init status --wait'
```

Copy `infra/runner/` into `/home/runneradmin/runner-setup` with the same SSH options
(`scp` uses uppercase `-P 2229`). Run `sudo bash runner-setup/install-guest.sh` there.
It installs Docker, Buildx, GitHub CLI, runner dependencies and the pinned official
runner archive, verified against its release SHA256. GitHub runner auto-updates stay
enabled. Tool downloads use `/opt/hostedtoolcache`.
Docker uses its official stable APT repository: the older Ubuntu-packaged Docker
29.1.3 exposed an upstream containerd/BuildKit snapshot-export failure in the pilot.
Stop the idle runner before running `install-docker.sh` to update that toolchain.

Obtain the short-lived repository registration token on the host and pipe it over
SSH into `sudo bash runner-setup/register-guest.sh`. For example, pipe the output of
`gh api --method POST repos/nikpopesku/library/actions/runners/registration-token
--jq .token` into that SSH command. Do not print or save the token. Never copy the
host's account token or SSH agent into the VM. Repository administration permission
is required for registration.

The guest runner service starts on boot and restarts on failure. Its process tree
has a 6 GiB memory limit, 350% CPU quota and a task limit. Docker build/service
processes run under the Docker daemon; the VM's 8 GiB/4-vCPU allocation limits their
combined resource use. The host user service has an additional 10 GiB memory cap.
The service uses `UMask=0077`. Container lint/build jobs explicitly normalize public
checkout permissions so non-root actions and application users can read the source;
credential directories remain private. CI checks the built image as its `app` user.

## Validation and rollout

1. Run `infra/runner/job-started.test.sh` and actionlint before pushing.
2. Verify the runner is online and idle in repository Actions settings.
3. For pre-merge testing, pin only the reviewed pilot branch in the guest's root-owned
   `pilot-ref`, set `LIBRARY_RUNNER`, and manually dispatch `ci.yml` from that branch
   with `publish-smoke-image=true`. PR checks still run hosted.
4. Confirm workflow logs identify `library-local`: lint, PostgreSQL migrations/tests,
   Docker build and GHCR smoke publication must pass. Check cleanup on success,
   failure and cancellation, including no leftover containers, checkout, Docker
   credentials, SSH key files or temporary event files. Test reboot/reconnect.
5. Merge only after user approval. Confirm the resulting master staging deployment
   and running image SHA. Remove the guest's temporary `pilot-ref`.
6. Production validation waits for the user's normal release tag. Do not push tags
   or weaken existing release guards to finish the migration.

GitHub artifacts/cache storage and registry usage remain separate from runner
compute. Docker build actions retain their default build-record uploads, including
the new smoke-publication job; account for those records and artifact retention.
Existing uv caching and Codecov usage remain. Monitor storage charges and local disk consumption. A local runner has no
additional VPS charge but uses local electricity, bandwidth and disk.

## Operation and recovery

- Host: `systemctl --user status library-runner-vm`; console output is in the state
  directory's `console.log`. Stop/start the user service to stop/start the VM.
  Pause new jobs and wait for active deployments before shutdown or maintenance.
  Host sleep interrupts running jobs and can make GitHub abandon them. For a planned
  run, `systemd-inhibit --what=sleep:idle --why='Library CI' gh run watch RUN_ID
  --repo nikpopesku/library --exit-status` holds a temporary inhibitor until that
  run finishes. This does not change the computer's permanent power settings.
- Guest: inspect `systemctl status 'actions.runner.*'` and runner `_diag` logs.
  Rejections are also recorded with `journalctl -t library-runner-policy`; worker
  termination can prevent GitHub job logs from uploading.
  A queued job needs matching labels and an idle online runner. Sleeping/offline
  hosts leave jobs queued; GitHub eventually expires them.
- Cleanup runs before accepted jobs and after completion, each bounded to 120 seconds.
  It removes containers, unused networks/volumes, unused images older than seven days,
  build cache older than a day, checkout files and Docker/SSH/CLI credentials.
  It preserves downloaded tool/action caches. It must only run in this dedicated VM.
  The worker clears its temporary files at startup/completion, including stale
  files after an interrupted job. Hooks leave active worker command files intact.
- If cleanup fails or a job is killed, take the runner offline, inspect disk usage
  and run the cleanup script as `actions` inside the guest before restarting it.
  Root-owned leftovers may require administrator removal. Never run Docker pruning
  commands against an application host.
- For OS/Docker updates, stop the runner after it is idle, apply `apt-get update &&
  apt-get upgrade`, reboot if required, then verify reconnect and run manual CI.
  Security updates use Ubuntu's unattended-upgrades; schedule reboot maintenance.
  Review the runner pin/checksum in `install-guest.sh` when rebuilding. Keep runner
  auto-updates enabled and verify compatibility before changing workflow actions.
- For a rebuild, first take the runner offline and remove its registration through
  repository Actions settings/API. Stop the VM, retain logs needed for diagnosis,
  and create a new VM in a new private directory. Never reuse a suspected disk.
  Verify the new SSH host key rather than disabling host-key checks.
- If migrating to a VPS later, reuse the guest installer and hooks on a dedicated
  Ubuntu VM; retain labels and gates, remove the old registration, and repeat CI,
  publication and staging validation before enabling production.

References: [runner requirements](https://docs.github.com/en/actions/reference/runners/self-hosted-runners),
[job hooks](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/run-scripts),
[security guidance](https://docs.github.com/en/actions/reference/security/secure-use).
