---
title: Run rulings reader
summary: How scripts/run-rulings.py reads run-ruling facts and the worker records behind them, and the constraints a change to the reader or its callers must keep.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-19
source_refs:
  - plugins/toolkit/scripts/run-rulings.py
  - plugins/toolkit/scripts/worker-records.py
  - plugins/toolkit/scripts/state.py
  - plugins/toolkit/skills/execute-flow/SKILL.md
  - plugins/toolkit/skills/ship-flow/SKILL.md
---
<!-- managed-by: toolkit -->

# Run rulings reader

`scripts/run-rulings.py read` decides which run-ruling facts settle the open `Finding held:` lines of one execute run. Its usage, modes, refusal reasons and codes are in [scripts.md](../scripts.md#run-rulingspy), the `run-ruling` kind is in [context-state-file.md](context-state-file.md), and the decision is [0037-held-findings-settle-by-ruling.md](../decisions/0037-held-findings-settle-by-ruling.md). This page lists how the reader is built and what a change to it must keep.

## Loading its neighbours

- The reader loads `state.py`, `worker-records.py` and `validate-plan.py` beside it through `importlib`. `worker-records.py` leaves its module global `ST` as `None` until its own `main()` runs, so the reader sets `WR.ST = ST` before it calls `WR.Store` or `WR.chain_of`. A new caller of `worker-records.py` functions through `importlib` must do the same.
- `verify.sh` lets only `state.py` and `worker-records.py` name a worker kind among the shipped files outside `tests/`, so the reader never spells `worker-entry` or `lead-succession`. It reaches those facts only through `WR.Store`.

## Reading the rows

- The rows come from `state.py`'s `get(filters, False)`, which reads the `latest` view. That view already leaves out a key whose newest row is withdrawn, so a withdrawn ruling reads as no ruling with no code of the reader's own.
- The run id is the first element of the run-ruling key JSON, so the reader filters on `key[0]` and never reads the value for it.
- `WR.chain_of(session, succ)` walks from a session back to the sessions before it. The reader tests whether the worker's lead is in the chain of the row's session, which is true for the lead itself and for every later session on its chain. It then refuses the row with `worker-on-lead-chain` when the row's session, or a session between it and the lead, has a worker entry, so it passes the `entries()` it already read into `refusal()`.

## Callers

- Execute-flow section 8 picks the `--run` value as [context-execute-flow-adjudication.md](context-execute-flow-adjudication.md) states.
- A spawn placeholder sessions entry has a blank `id`, so a ship worker reads pending mode until it claims its entry by filling in its own id. A caller records its own sessions entry before the read.
- Each new call site, such as `run-rulings.py read` in the `ship-flow` skill, holds each code of the read except `USAGE` and `ENV` backticked on exactly one line of that file, by the call-site rule in [context-script-status-lines.md](context-script-status-lines.md).

## Related docs

- [scripts.md](../scripts.md#run-rulingspy) for the reader's usage, modes, open reasons and exit codes.
- [context-state-file.md](context-state-file.md) for the `run-ruling` kind and its `session: env` option.
- [context-worker-records.md](context-worker-records.md) for the worker entries and the lead chain the reader follows.
- [context-execute-flow-adjudication.md](context-execute-flow-adjudication.md) for how section 8 records each settled ruling.
