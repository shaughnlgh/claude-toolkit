---
title: The merge gate reads plan paths from record commits
summary: The ship runner's merge gate tests fix commits against the files of every record commit on the branch plus the current shipping record's paths, not against the latest shipping record alone.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-28
---

# 0047. The merge gate reads plan paths from record commits

Date: 2026-12-28

Status: Accepted

## Context

The ship runner's merge gate refused any fix commit that changed a file outside `paths`, the staging list of the latest shipping record. A review fix made by a new execute run replaces the shipping record with one that lists only that fix's files, so on a later ask the gate refused earlier fix commits that changed the plan's own files. One record served two readers, the capture hash check and the gate's path list, and only the first wants the latest record alone.

## Decision

- The merge gate tests fix commits against the plan paths: the files of every record commit plus the current shipping record's paths.
- A record commit is a commit the runner's commit stage made from a shipping record. ship-flow section 8 writes the `ship-commit` fact only for that commit, so its history lists the record commits and never a commit a fix stage made.
- `ship-opening.py` reads the `ship-commit` history, drops each withdrawal row with every row of the sha it cancelled, and returns the shas as `recordCommits`. The runner takes them as an arg and reads them in Prep with two commands: `git log --no-walk=unsorted --ignore-missing --format=%H --name-only` prints each record commit's files, and `git rev-list --ignore-missing <shas> --not HEAD` prints each one HEAD does not hold.
- A sha that is not an ancestor of HEAD, or that matches an earlier fix or carried sha, adds no path and is listed in `recordCommitsOff`. A sha whose files the read did not return blocks the run.
- The plan paths also bound the carried findings, the thread fixes and the sweep files.

## Rationale

The record commits are the commits a review panel read before the commit stage made them, so their files are the plan's files. A fix stage's own commit is what the gate tests, so it never widens the list.

## Alternatives weighed

- A new shipped-paths fact written at every capture. It adds a dual write in the execute flow text until that flow moves to scripts.
- Shipping records appended on the note with a union read. It reads note lines and needs the execute flow's writers changed first.

## Consequences

- A review fix made through a new shipping record joins the plan paths, so no hand-written replacement record is needed.
- The `ship-commit` history becomes a merge-gate input. It widens the paths only toward record commits on the branch and never passes a hands-off path, as [context-state-file.md](../context/context-state-file.md) records under Permission sources.
- The history walk follows the withdraw rule of `state.py`, and a change to that rule must change the opening and its withdrawn-fact case with it.
- [workflows.md](../workflows.md#ship-runnerjs) holds the args and the result fields, and [context-ship-flow-constraints.md](../context/context-ship-flow-constraints.md) the invariants.
