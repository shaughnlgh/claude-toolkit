#!/usr/bin/env python3
# Holds the state lock for the state suite. Usage: hold-conn.py <conn|exclusive> <ready> <release>, or hold-conn.py aside <ready> <kept name>.
# Mode conn holds a state.py connection open, mode exclusive holds the exclusive lock, each creates <ready> and waits at most 10 s for <release>. Exit 2 on usage.
# Mode aside takes the exclusive lock, creates <ready>, waits at most 10 s until lsof lists another process on the lock file, renames state.db and its -wal and -shm to <kept name> in the state folder, then releases. Exit 1 when no other process shows.
from __future__ import annotations

import importlib.util
import os
import subprocess
import sys
import time

WAIT_S = 10
POLL_S = 0.05
STATE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "state.py")


def waiter_seen(lock):
    found = subprocess.run(["lsof", "-t", lock], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, universal_newlines=True)
    return any(pid != str(os.getpid()) for pid in found.stdout.split())


def move_aside(st, kept):
    path = st.state_path()
    deadline = time.monotonic() + WAIT_S
    while not waiter_seen(str(st.state_dir() / st.LOCK_FILE)):
        if time.monotonic() >= deadline:
            return 1
        time.sleep(POLL_S)
    for suffix in ("", "-wal", "-shm"):
        if os.path.exists(str(path) + suffix):
            os.rename(str(path) + suffix, str(path.parent / kept) + suffix)
    return 0


def main(argv):
    if len(argv) != 3 or argv[0] not in ("conn", "exclusive", "aside"):
        print("USAGE hold-conn.py <conn|exclusive> <ready> <release> | hold-conn.py aside <ready> <kept name>", file=sys.stderr)
        return 2
    mode, ready, release = argv
    spec = importlib.util.spec_from_file_location("state", STATE)
    st = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(st)
    if mode == "aside":
        fd = st.take_lock(10000, True)
        try:
            open(ready, "w").close()
            return move_aside(st, release)
        finally:
            os.close(fd)
    if mode == "conn":
        held = st.connect(st.state_path(), 10000)
        held.execute("SELECT count(*) FROM facts").fetchone()
        done = held.close
    else:
        fd = st.take_lock(10000, True)
        done = lambda: os.close(fd)
    try:
        open(ready, "w").close()
        deadline = time.monotonic() + WAIT_S
        while not os.path.exists(release) and time.monotonic() < deadline:
            time.sleep(POLL_S)
    finally:
        done()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
