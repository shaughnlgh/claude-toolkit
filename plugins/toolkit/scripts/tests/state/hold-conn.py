#!/usr/bin/env python3
# Holds the state lock for the state suite. Usage: hold-conn.py <conn|exclusive> <ready> <release>.
# Mode conn holds a state.py connection open, mode exclusive holds the exclusive lock, each creates <ready> and waits at most 10 s for <release>. Exit 2 on usage.
from __future__ import annotations

import importlib.util
import os
import sys
import time

WAIT_S = 10
POLL_S = 0.05
STATE = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "state.py")


def main(argv):
    if len(argv) != 3 or argv[0] not in ("conn", "exclusive"):
        print("USAGE hold-conn.py <conn|exclusive> <ready> <release>", file=sys.stderr)
        return 2
    mode, ready, release = argv
    spec = importlib.util.spec_from_file_location("state", STATE)
    st = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(st)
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
