#!/usr/bin/env python3
# Holds the write lock on a state file for the state suite. Usage: hold-lock.py <db> <ready> <release>.
# Runs BEGIN IMMEDIATE, creates <ready>, waits at most 10 s for <release>, then rolls back. Exit 2 on usage, 3 if the lock cannot be taken.
from __future__ import annotations

import os
import sqlite3
import sys
import time

WAIT_S = 10
POLL_S = 0.05


def main(argv):
    if len(argv) != 3:
        print("USAGE hold-lock.py <db> <ready> <release>", file=sys.stderr)
        return 2
    db, ready, release = argv
    conn = sqlite3.connect(db, isolation_level=None, timeout=0)
    try:
        conn.execute("BEGIN IMMEDIATE")
    except sqlite3.OperationalError as e:
        print("ENV cannot take the lock on %s: %s" % (db, e), file=sys.stderr)
        conn.close()
        return 3
    try:
        open(ready, "w").close()
        deadline = time.monotonic() + WAIT_S
        while not os.path.exists(release) and time.monotonic() < deadline:
            time.sleep(POLL_S)
    finally:
        conn.execute("ROLLBACK")
        conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
