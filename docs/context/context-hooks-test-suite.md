---
title: Hooks test suite
summary: How hooks/tests/run-all.sh counts the cases of the check files it sources, the result line each case prints, and the isolation and shell behavior the merge guard and plugin root line cases rely on.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-21
source_refs:
  - plugins/toolkit/hooks/tests/run-all.sh
  - plugins/toolkit/hooks/tests/merge-guard-check.sh
  - plugins/toolkit/hooks/tests/plugin-root-line-check.sh
  - plugins/toolkit/hooks/tests/session-start-workers-check.sh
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
- An environment assignment written before a call of the `_mg_hook` shell function reaches the guard process, because bash exports an assignment that precedes a function call to the commands the function runs.

## Isolation

- `plugin-root-line-check.sh` runs both hooks with a temporary HOME, a projects root that holds one git repo, and a `cp -R` copy of `plugins/toolkit` outside any plugin cache. It sets `GIT_CEILING_DIRECTORIES` to the temporary base, so git never treats the projects root as a repo. Its missing-lib case deletes the lib from that copy, so it runs last.
- It reads the line prefix and the pointer clause from `hooks/lib/plugin-root-line.sh` and the installed-root `jq` expression from `commands/setup.md`, the same way `verify.sh` does, so none of them is hard-coded.
- `verify.sh` runs each hook suite pass in its own TMPDIR, so the markers that hooks write under TMPDIR with a fixture's fixed session id never meet the other pass's markers.
- Suites run side by side in `verify.sh`, so a hook case judges cost by CPU time read through the bash `times` builtin, or by an event margin far above its bound, and never by a wall margin a busy core can reach. The compact case in `session-start-workers-check.sh` compares the CPU time of the 4 MiB compact with its baseline and bounds its extra work plus its load-adjusted stall. The merge guard read case lets its stub `gh` sleep 30 s against a 1 s alarm and needs the denial within 20 s.
- The hook's own 1200 ms link deadline, the `--deadline-ms` that `session-start.sh` passes to `worker-records.py session-start`, runs on the wall clock. So the compact case holds the hook's CPU time to 1200 ms and asks for the worker line only when the call ended inside 1200 ms by the wall clock.

## Registering a new hook

- `verify.sh` requires `site/index.html` to name every `hooks/*.sh` file and its hooks tally to equal the number of those files, so a new hook adds both in the same change.

## Related docs

- [hooks.md](../hooks.md) for each hook and the Testing section.
- [context-plugin-packaging.md](context-plugin-packaging.md) for the plugin root line these cases check.
