---
title: Worker templates
summary: The contract each templates/worker-<type>.md first prompt keeps, the three checks that pin it, and what a new worker type must add.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-30
source_refs:
  - plugins/toolkit/templates/
  - plugins/toolkit/scripts/worker-spawn.sh
  - plugins/toolkit/scripts/tests/worker-spawn/run-tests.sh
  - plugins/toolkit/hooks/tests/merge-guard-check.sh
  - verify.sh
---
<!-- managed-by: toolkit -->

# Worker templates

`worker-spawn.sh` builds a worker session's first prompt from `plugins/toolkit/templates/worker-<type>.md`, one file per type. Each template states one job, as [decision 0030](../decisions/0030-one-job-per-worker.md) sets out. [docs/scripts.md](../scripts.md) lists the placeholders the script fills.

## The template contract

- The `Task:`, `Plan note:` and `Flows granted:` lines appear in that order. `merge-guard.sh` takes the last `Plan note:` and the last `Flows granted:` line of the worker's first user record, so a line of that form inside the lead's task text never moves the read.
- One `Job: your sole purpose is` line states the worker's job and names no other type's job.
- One `Flows granted:` line names at most one flow.
- Only `worker-ship.md` writes `up to the ceiling {{ceiling}}` on its `Flows granted:` line. `merge-guard.sh` denies a merge when that line reads no `up to the ceiling merge`, so a build or execute worker on a ceiling `merge` note cannot merge.
- `worker-ship.md` writes one `Lead transcript offset:` line, which `worker-spawn.sh` fills with the lead transcript's byte size at spawn time. `merge-guard.sh` reads the merge grant only in a window at that offset and denies a first prompt with no whole-number offset, so a ship template without the line cannot merge.
- `worker-spawn.sh` exits 2 on any `{{...}}` placeholder left after the fill, so a template uses only the placeholders the script fills.
- One `State file:` line tells the worker never to record a person kind in the state file, because only the lead records one, on the user's own typed words. The line names no `state.py` subcommand, so a template is not a call site of the state command.

## Checks that pin it

- The worker-spawn suite (`plugins/toolkit/scripts/tests/worker-spawn/run-tests.sh`) reads every template by the glob `templates/worker-*.md`. It fails a template with more than one `Flows granted:` line or with more than one flow named anywhere in its text. It matches `run the plan flow`, `run the execute flow`, `run the ship flow` and `run the Straight to execute` in any case, and counts a hyphen in place of the space before `flow`.
- `verify.sh` reads every template by the glob `templates/worker-*.md` and checks each for its placeholders, the ceiling sentence, the git sentence, the question routing, the stop point, `worker-remove.sh` and `Job: your sole purpose is`. The check fails when the glob finds no template.
- `plugins/toolkit/hooks/tests/merge-guard-check.sh` checks that every `templates/worker-*.md` writes `Task:`, `Plan note:` and `Flows granted:` in that order, and that `worker-ship.md` grants the merge in the words the hook reads.

## Adding a worker type

- Add `templates/worker-<type>.md` with its own `Job:` line, and change no existing template.
- Add the type to the `--type` case in `worker-spawn.sh`. Add it to the case that refuses `--plan -` when the lead finds the type's worker by the plan field of its worker entry.
- Add the type to `WRITES_REPO_TYPES` in `worker-spawn.sh` when it writes repo files, because that line alone decides which types the script refuses in a main checkout, and `verify.sh` reads it.
- Leave `--merge` alone. `worker-spawn.sh` exits 2 on `--merge` with any type other than `ship`.

## Related docs

- [decision 0030](../decisions/0030-one-job-per-worker.md), one job per worker
- [decision 0028](../decisions/0028-merge-grant-comes-from-the-leads-spawn-call.md), the merge grant
- [docs/scripts.md](../scripts.md), `worker-spawn.sh` options and exit codes
