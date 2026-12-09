#!/usr/bin/env python3
"""Runs a command under the shared benchmark lock: locked.py LOG CMD..."""
import fcntl, subprocess, sys
with open("/tmp/shotwell-bench.lock", "w") as lock:
    fcntl.flock(lock, fcntl.LOCK_EX)
    with open(sys.argv[1], "w") as log:
        sys.exit(subprocess.run(sys.argv[2:], stdout=log, stderr=subprocess.STDOUT).returncode)
