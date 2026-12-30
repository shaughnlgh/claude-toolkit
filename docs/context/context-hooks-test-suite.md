---
title: Hooks test suite
summary: How hooks/tests/run-all.sh counts the cases of the check files it sources, the result line each case prints, and the isolation and shell behavior the merge guard and plugin root line cases rely on.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-30
source_refs:
  - plugins/toolkit/hooks/tests/run-all.sh
  - plugins/toolkit/hooks/tests/merge-guard-check.sh
  - plugins/toolkit/hooks/tests/plugin-root-line-check.sh
  - plugins/toolkit/hooks/tests/session-start-workers-check.sh
  - plugins/toolkit/hooks/tests/session-stamp-size-check.sh
  - plugins/toolkit/hooks/tests/message-sent-check.sh
  - verify-pool.py
---
<!-- managed-by: toolkit -->

# Hooks test suite

`plugins/toolkit/hooks/tests/run-all.sh` runs the JSON fixture cases under `hooks/tests/fixtures/<hook>/` and sources the check files whose cases JSON cannot express, such as `merge-guard-check.sh` and `plugin-root-line-check.sh`. It exits 2 when it cannot source a check file. [hooks.md](../hooks.md) describes what each hook and each check covers.

## Result lines

- Every case prints one line in the form `  PASS  <suite-name> :: <label>` or `  FAIL  <suite-name> :: <label>`, and `run-all.sh` ends with `RESULT: <n> passed, <n> failed`.
- `run-all.sh` supplies `ROOT` and the `PASS`, `FAIL` and `FAILED_NAMES` counters to every check file it sources. A sourced check file defines its own pass and fail helpers that print the same prefix with its own suite name and update those counters, as `_mg_report` in `merge-guard-check.sh` and `_prl_pass` in `plugin-root-line-check.sh` do. A helper that prints another form still counts, but a grep for `PASS .*:: <label>` misses its lines.
- `run-all.sh` calls each sourced check file through `run_check <file name> <function> <heading>`, which skips the file when `--only` names another case. A check file called without `run_check` runs under every `--only` pattern.
- The root line cases in `plugin-root-line-check.sh` label themselves `plugin root line: ...`, and a grep counts them by that label. A case there that checks something else, such as the missing-lib case, takes another label so the count holds.
- When `--only` matches no case, `run-all.sh` counts one failure and appends to `FAILED_NAMES`, because bash 3.2 under `set -u` fails on the expansion of an empty array in the closing `Failed:` line.

## Merge guard cases

- `_mg_real` in `merge-guard-check.sh` runs the real `worker-spawn.sh` against stubs and writes the rendered prompt as the new worker's first transcript record. A case that leaves out `_mg_call "$RL"` gets a worker whose prompt reads up to the ceiling `merge` while the lead's transcript holds no spawn call, and the guard denies it because no `worker-spawn.sh --merge` call of the lead started the session.
- `_mg_spawn` records the starter's worktree fact before a ship spawn and lists the started worker in its stub session list, because `worker-spawn.sh` starts a ship worker only in a worktree fact's folder and prints the full id on the `STARTED` line only when its record reads the worker's row. A `STARTED` line that a case writes by hand carries the worker's full session id after its name, because the grant needs it.
- `_mg_worker` writes a worker transcript by hand whose first prompt carries a `Lead transcript offset:` line, 0 unless a case passes another offset or `-` for no line, because the guard reads the grant only in a window at that offset. `_mg_rec` records a worktree or module checkout fact as the session it names and fails unless the record prints `RECORDED`, because the guard's `cd` form reads only the granting lead's own facts.
- An environment assignment written before a call of the `_mg_hook` shell function reaches the guard process, because bash exports an assignment that precedes a function call to the commands the function runs.

## Isolation

- `plugin-root-line-check.sh` runs both hooks with a temporary HOME, a projects root that holds one git repo, and a `cp -R` copy of `plugins/toolkit` outside any plugin cache. It sets `GIT_CEILING_DIRECTORIES` to the temporary base, so git never treats the projects root as a repo. Its missing-lib case deletes the lib from that copy, so it runs last.
- It reads the line prefix and the pointer clause from `hooks/lib/plugin-root-line.sh` and the installed-root `jq` expression from `commands/setup.md`, the same way `verify.sh` does, so none of them is hard-coded.
- `verify.sh` runs each hook suite pass in its own TMPDIR, so the markers that hooks write under TMPDIR with a fixture's fixed session id never meet the other pass's markers.
- Suites run side by side in `verify.sh`, so a hook case judges cost by CPU time read through the bash `times` builtin, or by an event margin far above its bound, and never by a wall margin a busy core can reach. CPU time does not hold under load either on a machine with performance and efficiency cores, because load decides which core class runs the work and the same work takes more CPU time on an efficiency core. The merge guard read case lets its stub `gh` sleep 30 s against a 1 s alarm and needs the denial within 20 s.
- A case whose result depends on a timer puts that timer under the test's control. `session-stamp-size-check.sh` puts a `sleep` stub first on the PATH that holds the session id check's watchdog for up to 120 s in every case but the time-budget case, so only the check's own result decides and the 5 s CPU bound stays. The merge guard grant case runs on a fixed clock. The busy case in `message-sent-check.sh` waits for the lock holder's start with no wall cap and fails when the holder exits before it is ready.
- The compact case in `session-start-workers-check.sh` runs the real `worker-records.py` through a wrapper whose clock reads CPU time plus the sleeps the helper asks for, which leaves out blocking reads and waits inside sqlite. In the wrapper the total's alarm counts CPU time and the agents read has no timer, and a pass-through `timeout` stub first on the PATH replaces the `timeout 2` wrap. The hook's 1200 ms link deadline, the `--deadline-ms` that `session-start.sh` passes to `worker-records.py session-start`, therefore runs on the test clock, and the case asks for the worker line from both 4 MiB compacts.
- The compact case runs two pairs, each a baseline compact with no candidates and a compact with 4 candidates of 4 MiB. The first pair runs unpinned and feeds the stall case, which still reads wall time and holds the extra work plus the load-adjusted stall under 3.3 s. The second pair runs under `taskpolicy -b` where that command exists, which puts it on the efficiency cores on Apple silicon, and its 4 MiB compact reads a sqlite backup copy of the test's own state file, so it does the same linking work as the first. That pair holds the CPU time the 4 candidates add over its baseline to 1200 ms and the 4 MiB compact under its baseline plus 3.3 s.

## Proving a timing case under load

- A CPU busy loop does not reproduce the load failures of the timing cases. A set of loops that each fork short processes, such as `true` or `python3 -I -c pass`, reproduces them within one suite run.
- A machine-wide load also slows the time-bounded hooks of other sessions on the same machine, which then stop as their bounds define. A process policy such as `taskpolicy -b` on the suite's own process affects only its own process tree.
- On Apple silicon, `taskpolicy -b` puts the work on the efficiency cores, where the same hook work can take more than twice the CPU time it takes on the performance cores. That alone can fail an absolute 1200 ms CPU bound with no other load, so the compact case bounds only the CPU time its 4 candidates add over a baseline from the same run.
- Under load, a pair of calls under `taskpolicy -b` can take about 20 times its CPU time by the wall clock, which flips the result of a wall-based stall estimate. The stall case therefore reads wall time only from the unpinned pair.
- In `session-stamp-size-check.sh` a check that hangs still ends its case within 120 s, and no process the test holds outlives the hook's watchdog.
- To put another Python helper that a hook runs on the test clock, reuse the `SSW_CLOCK` wrapper in `session-start-workers-check.sh`. It runs the real script by `runpy`, sets `time.monotonic` to CPU time plus the seconds the helper asked `time.sleep` for, moves `ITIMER_REAL` timers and their `SIGALRM` handler to `ITIMER_PROF` and `SIGPROF`, and drops the timeout of `subprocess.Popen.communicate`. The test clock does not count a blocking read or a wait inside sqlite.

## Registering a new hook

- `verify.sh` requires `site/index.html` to name every `hooks/*.sh` file and its hooks tally to equal the number of those files, so a new hook adds both in the same change.

## Related docs

- [hooks.md](../hooks.md) for each hook and the Testing section.
- [context-plugin-packaging.md](context-plugin-packaging.md) for the plugin root line these cases check.
