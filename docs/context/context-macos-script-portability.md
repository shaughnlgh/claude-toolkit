---
title: macOS script portability
summary: Constraints that the macOS system Python and a piped stdin put on the toolkit's Python scripts and test suites.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-22
source_refs:
  - plugins/toolkit/scripts/topic-recall.py
  - plugins/toolkit/hooks/session-start.sh
  - plugins/toolkit/scripts/tests/git-ro/run-tests.sh
  - plugins/toolkit/scripts/seat-check.sh
  - plugins/toolkit/scripts/lib/agents-list.sh
  - plugins/toolkit/hooks/lead-flow-guard.sh
  - verify.sh
---
<!-- managed-by: toolkit -->

# macOS script portability

The toolkit's Python scripts run under whatever `python3` the PATH resolves first. On a stock Mac that is `/usr/bin/python3`, the system Python, which is older than 3.10. The facts below are the constraints that follow. The hook-side guards (the `xcode-select -p` check and the optional `timeout` wrapper) are described in [hooks.md](../hooks.md).

## Python scripts

- A script that uses `X | None` style annotations must start with `from __future__ import annotations`. Without it the system Python raises at import time. `topic-recall.py` carries this import for that reason.
- `session-start.sh` discards the stderr of `topic-recall.py`. An import crash on the system Python therefore drops the vault topic rows with no visible error. After a change to a script the hook calls, run it once with `/usr/bin/python3` before relying on the hook output.

## Test suites

- On macOS, `sys.executable` under `/usr/bin/python3` reports the Xcode developer path (`/Applications/Xcode.app/Contents/Developer/usr/bin/python3`), not `/usr/bin/python3`. A test that compares interpreter paths must allow for that.
- A test child started with only `HOME` and `PATH` in its environment runs in the C locale, and Python turns on UTF-8 mode in the C locale. Such a test does not reproduce a stdout encoding failure, so the encoding fallback in `topic-recall.py` needs a different way to exercise it.
- The git-ro suite (`plugins/toolkit/scripts/tests/git-ro/run-tests.sh`) hangs when stdin is a pipe that never closes, for example when the suite runs in the background. Its fixture `core.fsmonitor` driver ends in `exec cat`, and the setup's `git add -A` runs that driver, which then waits on stdin. When `verify.sh` runs in the background, redirect its stdin from `/dev/null`.
- `verify.sh` runs a both-shells suite under each bash that differs: a `/bin/bash` 3.2 pass with every nested `bash` resolving to `/bin/bash` through its `BB_SHIM` folder, and a PATH bash pass. It drops the 3.2 pass when `/bin/bash` is not bash 3, and drops the PATH bash pass when verify.sh itself runs under `/bin/bash` 3.2, because `BASH_SHIM` sends the PATH bash to `$BASH` and that pass would repeat the first. So `/bin/bash verify.sh` and CI's `bash verify.sh` on macOS run each such suite once, under 3.2, and a run under a newer PATH bash runs both passes side by side in the suite pool.

## Bash 3.2 string cost

- Under `/bin/bash` 3.2, a pattern substitution over a whole string, such as `${v//[chars]/}` or `${v//?/x}`, takes time that grows with the square of the string's length. A 5 KB string took about 9 s in a UTF-8 locale and about 1.2 s under `LC_ALL=C`, and a 120 KB string took several minutes. Bash 5 does the same work in milliseconds. A hook that runs on every Bash call never runs such a substitution on the whole command text.
- Each `${v:offset:length}` slice also costs time in proportion to the length of `v`, about 0.12 ms at 120 KB, so a loop that slices a long string once per character is quadratic too. Cut from a short moving window instead.
- An IFS split gives the same strip in linear time: set `IFS` to the bytes to drop, turn globbing off with `set -f`, split into an array, then join with an empty `IFS`.
- Bash uses byte `\001` internally (CTLESC), so `\001` as an IFS split byte breaks word splits under bash 3.2. Use another control byte, such as `\037`.
- To measure a case by CPU time, `times` must run in the same subshell as the work it measures. Bash 5 prints its times with the locale's decimal separator, which can be a comma, so a parser accepts both.

## Timeouts

- macOS has no `timeout` binary on the PATH. The `session-start.sh` hook wraps its `seat-check.sh` and `topic-recall.py` calls in `timeout 3` only when `command -v timeout` finds one, so on macOS those calls run unbounded. Its `worker-records.py session-start` call gets `timeout 2` the same way, so on macOS the script's own timer, which stops the call about 1800 ms after it starts, and the cut on its agents read hold it.
- `scripts/lib/agents-list.sh`, which `seat-check.sh`, `worker-spawn.sh`, `worker-watch.sh` and `worker-remove.sh` source and `worker-records.py` runs through `bash`, therefore bounds every `claude agents --json` call. A perl fork runs the command, an `alarm 3` handler sends `kill 9` to the child and exits 124, and the calling script treats that exit like a failing binary. Where perl is missing, the call runs unbounded.
- The kill reaches only the process perl forked. A child that process started and that still holds stdout keeps the command substitution waiting. A native `claude` binary runs as that one process, so the kill ends the read.
- `worker-records.py` runs `agents-list.sh` through `bash` in its own process group (`start_new_session`) and kills the whole group when its time runs out, so a child that still holds stdout ends with it.
- `agents-list.sh` kills `claude agents` after 3 s, before the 4 s timeout in `worker-records.py`, so a test stub that sleeps near 3 s races the two limits.

## awk comparisons

- awk compares a field and a variable as numbers when both look numeric, so `$1 == id` is true for `00000001` and `1e000000`, which both read as 1. An 8-character hex id can look numeric, including in exponent shapes such as `1e000000`. A script that matches ids must force a string comparison with `$1 "" == id ""`, and a not-equal test needs the same form.

## awk parsing

- An awk parser that counts only a space and a tab as whitespace misses a block with CRLF line endings, because the carriage return stays in each record. `lead-flow-guard.sh` reads a workflow script's `meta` block with an awk parser whose whitespace test is `[ \t\r\n]`. A parser that uses a regex for whitespace uses the POSIX `[[:space:]]` class.

## Related docs

- [scripts.md](../scripts.md) for the `topic-recall.py` reference.
- [hooks.md](../hooks.md) for `session-start.sh` and its failure modes.
- [VERIFY.md](../../VERIFY.md) for running `verify.sh`.
