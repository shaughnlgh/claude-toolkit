---
title: Runner results carry codes
summary: A workflow runner's result keeps its human sentences in blocked and carries one result code per sentence in blockedCodes, filled through one helper from one frozen table, and every reader branches on the codes and fails closed on a mismatch.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-30
---

# 0051. Runner results carry codes

Date: 2026-12-30

Status: Accepted

## Context

The ship runner returned its stop reasons as human sentences in `blocked`, and the ship-flow skill, the orchestration doctrine and the plan-guide closing step decided waits, relaunches and the Review stop by matching those sentences. A reworded sentence broke the match with no error. The execute runner and the scripts that write the shipping record and the report build on the same result shape.

## Decision

- A workflow runner's result keeps `blocked` as the human sentences and carries `blockedCodes` beside it, same length and same order, one kebab result code per sentence.
- The codes come from one frozen `CODES` table at the top of the runner, and the dead stage labels from one frozen `STAGE_LABELS` table.
- One `block(code, text)` helper writes both lists, and every place that joins, holds or carries blocked entries moves both through one helper. A `verify.sh` check finds a direct write to either list.
- Several reasons joined into one sentence carry their own code list, as `mergeReasonCodes` does for a refused merge.
- The runner never throws on a code or label its tables lack. It writes `unknown-code` in place of an unknown code and keeps an unknown label as given.
- Every reader branches on codes only and fails closed: lists of different length, a missing `blockedCodes` beside `blocked` entries, a code the table lacks, `unknown-code` and an unknown stage label each stop the reader, never as not blocked and never as a reason to wait or relaunch.

## Alternatives weighed

- `blocked` as `{code, text}` objects. It rewrites about 300 harness lines and every writer of blocked sentences to the plan note.
- A single stop code per result. It cannot name several blocked reasons at once.

## Consequences

- `ship-wait.py` decides ship-flow section 7b from the codes and the `watch-mr.sh` exit codes, and holds copies of `CODES` and `STAGE_LABELS` that `verify.sh` holds equal to the runner's.
- A new stop reason needs a `CODES` entry, and the harness asserts a code beside every sentence and fails any result that holds `unknown-code` or an unknown stage label.
- Only the ship runner carries `blockedCodes`. The execute runner and the record and report scripts are open items that take the same shape when each moves onto codes.
