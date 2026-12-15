---
title: Worker session entries
summary: How worker-spawn.sh records a worker in the plan note's sessions list, what a spawn placeholder entry is, and which flow gates skip it.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-06
source_refs:
  - plugins/toolkit/scripts/worker-spawn.sh
  - plugins/toolkit/scripts/tests/worker-spawn/run-tests.sh
  - plugins/toolkit/skills/execute-flow/SKILL.md
  - plugins/toolkit/skills/ship-flow/SKILL.md
  - plugins/toolkit/scripts/ship-opening.py
---
<!-- managed-by: toolkit -->

# Worker session entries

A lead starts each worker through `scripts/worker-spawn.sh`, and the worker is named `worker-<type>-<key>` for the types `investigate`, `plan`, `execute`, `ship` and `build`. An older record's `chain` type reads as `build`, so an entry named `worker-chain-<key>` stays a spawn placeholder under the rule below. When the call carries `--note`, the script adds one entry to the plan note's `sessions` list before it starts the worker with `claude --bg`, and writes nothing to the note after the start. The arguments and exit codes are in [scripts.md](../scripts.md), and the lead's side of the lifecycle is in [orchestration.md](../../plugins/toolkit/doctrine/orchestration.md). This page lists what a change to the entry, or to a gate that reads the list, must keep.

## The placeholder entry

- The entry carries today's date, the summary `<name>: in progress`, the worker's name, and a blank `id`. The worker fills only `id` and `name` on it, and the summary stays until a flow records its own. When `claude --bg` exits non-zero or prints no 8-hex id, the script removes the entry it wrote, and only while the entry is still as it wrote it. A failed removal prints one warning and changes no exit code.
- A spawn placeholder is an entry whose `name` begins `worker-` and whose summary is exactly `<name>: in progress`. A worker that died after it started leaves its placeholder behind.
- Every flow gate that reads the last `sessions` entry skips spawn placeholders. Execute-flow section 1 defines the skip, and the ship flow's opening, `ship-opening.py`, and the seat-run routing read the last entry the same way, so a new gate that reads the last entry must skip placeholders too, or a freshly spawned worker hides the real last summary and the gate refuses the run.

## Dedupe

- The script adds no entry when an entry with a blank id carries the same name. It reads quoted ids and names as `validate-plan.py` does, so `id: ""` counts as blank.
- Name alone never identifies a session. A worker name is reused after `claude rm`, so a note can hold several entries for one name, each with its own id. The dedupe by name applies only against blank-id entries, which a worker has not yet claimed.

## Related docs

- [Worktree seat](context-worktree-seat.md)
- [Execute flow adjudication](context-execute-flow-adjudication.md)
