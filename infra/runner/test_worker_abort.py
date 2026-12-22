import ctypes
import os
import signal
import subprocess
import sys
from pathlib import Path


def run_worker():
    libc = ctypes.CDLL(None)
    if libc.prctl(15, ctypes.c_char_p(b"Runner.Worker"), 0, 0, 0) != 0:
        raise SystemExit("Could not name the test worker")
    environment = os.environ | {
        "GITHUB_REPOSITORY": "nikpopesku/library",
        "GITHUB_EVENT_NAME": sys.argv[2],
        "GITHUB_REF": sys.argv[3],
    }
    subprocess.run(
        ["bash", str(Path(__file__).with_name("job-started.sh"))], env=environment, check=False
    )
    raise SystemExit("Rejected worker survived and could execute an always() step")


def main():
    if len(sys.argv) > 1 and sys.argv[1] == "--worker":
        run_worker()
    for event, ref in [
        ("pull_request", "refs/pull/123/merge"),
        ("workflow_dispatch", "refs/heads/unapproved-worker-test"),
    ]:
        result = subprocess.run([sys.executable, __file__, "--worker", event, ref], check=False)
        if result.returncode != -signal.SIGKILL:
            raise SystemExit(f"Rejected {event} worker was not terminated: {result.returncode}")
    print("Worker abort: both rejected workers terminated before subsequent steps.")


if __name__ == "__main__":
    main()
