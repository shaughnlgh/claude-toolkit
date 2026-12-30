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

- The entry carries today's date, the summary `<name>: in progress`, the worker's name, and a blank `id`. The worker fills only `id` and `name` on it, and the summary stays until a flow records its own. When `claude --bg` exits non-zero or prints no 8-hex id, the script removes the entry it wrote, and only while the entry is still as it wrote it. A failed removal prints one warning and changes no exit code. Both edits run through `note-record.py placeholder` under the note's lock, so an edit never replaces another locked writer's write to the note.
- A spawn placeholder is an entry whose `name` begins `worker-` and whose summary is exactly `<name>: in progress`. A worker that died after it started leaves its placeholder behind.
- Routing reads the flow-outcome fact, not the last `sessions` entry. Two reads still take the last entry, and both skip spawn placeholders through `last_flow_entry` in `validate-plan.py`: `note-record.py outcome`, which execute-flow section 1 runs for the outside launcher's `start-work:` entry and for the `SUMMARY_DIFFERS` stop, and the ship opening, `ship-opening.py`, for the same stop. A new read of the last entry must use `last_flow_entry` too, or a freshly spawned worker hides the real last summary. When the note holds neither an entry nor a spawn placeholder for the ship session, ship-flow section 7 records one with the fixed summary `ship rulings read` only so `run-rulings.py` finds the calling session, and that entry writes no fact.
- `PLACEHOLDER_SUFFIX` in `validate-plan.py` is the one definition of the `: in progress` suffix. `note-record.py placeholder` builds the summary it writes, and the four lines its `remove` matches, from it, and `last_flow_entry` reads it to skip a placeholder, so the writer and the readers cannot drift apart. `verify.sh` fails when `validate-plan.py` no longer defines it as `": in progress"`, when `note-record.py` or `ship-opening.py` defines a copy of its own, when the placeholder writer stops building the summary from it, or when `worker-spawn.sh` no longer calls `note-record.py placeholder`.

## Dedupe

- The script adds no entry when an entry with a blank id carries the same name. It reads quoted ids and names as `validate-plan.py` does, so `id: ""` counts as blank.
- Name alone never identifies a session. A worker name is reused after `claude rm`, so a note can hold several entries for one name, each with its own id. The dedupe by name applies only against blank-id entries, which a worker has not yet claimed.

## Related docs

- [Worktree seat](context-worktree-seat.md)
- [Execute flow adjudication](context-execute-flow-adjudication.md)
