---
title: Worker records follow the lead chain
summary: Worker entries in the state file keep the spawning lead's full session id, and a lead finds its workers by walking lead-succession facts that session start writes, with a by-user adopt for a worker whose lead is gone and a count of every live worker outside the chain.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-16
---

# 0035. Worker records follow the lead chain

Date: 2026-12-16

Status: Accepted

Amends [0015](0015-lead-and-worker-sessions.md), [0020](0020-lead-owns-plan-worktrees.md), [0021](0021-lead-removes-workers-through-a-script.md), [0022](0022-lead-makes-the-worktree-for-every-file-writing-worker.md) and [0023](0023-lead-never-runs-the-plan-or-execute-flow.md): the lead's workers live in the state file in place of the earlier scratchpad record, and the lead finds them by its lead chain.

## Context

The lead kept its workers in the earlier scratchpad record, keyed by its own session id. A session id changes on a fork, a resume, a compaction and possibly an account switch, and a carry step that copied the record to the new scratchpad could miss, so a running worker dropped off the lead's list. A worker woken after a usage limit also needed a line the lead wrote by hand. The [state file](../context/context-state-file.md) ([0031](0031-run-state-in-one-local-state-file.md), [0033](0033-run-facts-append-only-with-checked-kinds.md)) can hold these records as checked kinds.

## Decision

- `worker-spawn.sh` records each worker as a `worker-entry` fact keyed by the worker's full session id, read from one agents read, with the spawning lead's full session id. Removal, a wake and an adopt each write a new entry, never a withdraw.
- Session start writes a `lead-succession` fact that links a new session id to the earlier one whose transcript it continues, by shared message uuids, with no file copy. `worker-records.py` writes the same link on a lead's first worker command when the hook missed it. A lead owns the live entries on its chain of links.
- A worker whose record failed at spawn is recorded by the worker watch on a later round, from its first user record, when that record names this lead's chain.
- `worker-records.py status` lists the lead's workers and what each owes, and its last line counts every live worker entry outside the chain plus every live background worker row with no entry, machine-wide.
- A worker on another lead's chain moves only through `adopt --by-user`, on the user's typed yes, refused while the recorded lead or a head of its chain has a live agents row.
- No guard, grant or permission check reads a worker kind or the chain.

## Rationale

A record keyed by one session id loses workers whenever the id changes, which is the reported failure. Linking ids keeps every entry as written and moves the question to one walk that every reader shares. Liveness comes only from agents rows, which an interactive lead does not have, so no state makes a takeover automatic.

## Alternatives weighed

- Re-keying every worker entry on each id change. It writes one fact per worker per change, and a missed change still loses the workers.
- Scoping workers by working directory or repo. Two leads in one projects root would then see each other's workers, and a lead on a several-repos plan would miss its workers in the other repo.

## Consequences

- The earlier scratchpad record, its lock and its carry step go. The carry stays for the flow run options file only.
- Worker bookkeeping needs Python 3.9 and SQLite 3.35.0. On an older interpreter a spawn still starts the worker and prints a notice, and the watch and status say that worker records are unavailable.
- A worker that an older release started with `--worktree` has no entry at first, so `worker-remove.sh` prints `UNKNOWN`, by [0032](0032-one-release-and-no-reader-for-old-run-state.md). The watch heal still gives it an entry when it runs, its name is a worker name and its first prompt names a lead on the chain, and from then on `worker-remove.sh` runs `claude rm` on it, which also removes the worktree Claude Code made for it.
- A wrong `lead-succession` or hand-put `worker-entry` fact can make a lead list and remove a worker it did not start, and grants nothing. [context-worker-records.md](../context/context-worker-records.md) holds the rules.
