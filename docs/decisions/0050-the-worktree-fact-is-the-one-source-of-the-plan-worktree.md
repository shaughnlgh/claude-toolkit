---
title: The worktree fact is the one source of the plan worktree
summary: A plan's worktree is named only by the seat-worktree fact that the session which readied it records, on a several-repos note one per top-level repo and external module plus a module-checkout fact per nested module, the ship opening, the merge guard and every re-entry read those facts and no note line, a worker never records, and a fact names a place and grants nothing.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-30
---

# 0050. The worktree fact is the one source of the plan worktree

Date: 2026-12-28

Status: Accepted

Amends [0009](0009-seat-queue-in-the-git-common-dir.md), [0010](0010-plans-span-several-repos.md), [0022](0022-lead-makes-the-worktree-for-every-file-writing-worker.md), [0034](0034-ship-opening-reads-facts-and-checks-worktrees.md) and [0043](0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md).

## Context

A single-repo plan's worktree had two names: a `Seat: worktree <path>` line under Plan Changes During Execution, which the ship opening and every re-entry read, and the `seat-worktree` fact the ship spawn reads. A note line is text any worker can write, and two copies drift.

## Decision

- A single-repo plan's worktree is named only by the `seat-worktree` fact, written by the session that readied it. The ship opening and every re-entry read that fact and no note line, and no flow writes a `Seat: worktree` line for a single-repo note.
- A worker does not record. `worktree-fact.py record` refuses a session with a worker entry or a worker transcript with `WORKER_SESSION`, which stops a misrouted call. The refusal is a routing check and no security boundary. The boundary is the permission prompt on the record call, which no setup rule covers.
- A session that finds no fact of its own lead chain readies again and records the reused folder.
- `worktree-fact.py ready` holds the readying's read-only checks. It refuses note values that fail the seat path rule or the ref rules before it prints a command, and it stops with `READ_FAILED` on a failed remote read, so a missing branch is never assumed. A helper runs the commands it prints, or the user under ceiling `none`, and then the session records.
- On a several-repos note the readying lead records one `seat-worktree` fact per top-level repo and per external module checkout, and after the execute report one `module-checkout` fact per nested module. Execute-flow section 2b adopts those worktrees and writes no worktree or module checkout line. The ship opening and the merge guard read the facts. The guard reads only the fact of the exact lead whose spawn call granted the merge, for the plan that call names. A fact is a place name whose session is attributed and not proven, so the guard's folder bound, the grant, the base rule and the review proof decide the merge. This replaces the several-repos root rule of [0034](0034-ship-opening-reads-facts-and-checks-worktrees.md) and the several-repos sentence of [0043](0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md).

## Rationale

The fact rests on read-only git checks a script made and on the readying session's own act, while a note line rests on neither. One store cannot drift from a second.

## Alternatives weighed

- Keep the note line beside the fact for the ship opening. That is a dual write.
- Let the execute worker record its own worktree. That lets a worker name its own merge bound.
- Move the merge guard's cd-form read and the several-repos ship opening to facts in the same change. Both would read facts that no session records for a several-repos note.

## Consequences

- The user sees one permission prompt per readying, a later run-here session that records a reused folder included.
- A single-repo merge needs no recorded worktree, because it runs from the ship spawn's folder.
- The ship opening stops a single-repo note that carries only a `Seat: worktree` line at `NO_WORKTREE`.
- The seat queue stays in the git common dir for the reasons that the boundary section of [context-state-file.md](../context/context-state-file.md#boundary) gives.
