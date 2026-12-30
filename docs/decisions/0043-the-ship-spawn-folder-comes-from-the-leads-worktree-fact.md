---
title: The ship spawn folder comes from the lead's worktree fact
summary: A ship worker that takes no --main starts only in the worktree of a seat-worktree fact that the lead's own readying check recorded, or in the projects root on a several-repos note, and the spawn refuses when no such fact exists.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-22
---

# 0043. The ship spawn folder comes from the lead's worktree fact

Date: 2026-12-22

Status: Accepted

Amended by [0050](0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md), which has every re-entry read the same fact, and the session that readied the worktree records it, the lead on the worker path or a session that is not a worker on the run-here path.

Amended by [0050](0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md), which has the lead ready and record one worktree fact per repo on a several-repos note, so the ship worker still starts in the projects root while the ship opening and the merge guard read those facts.

## Context

A ship worker's start folder is the `CWD` line of its spawn, and [0028](0028-merge-grant-comes-from-the-leads-spawn-call.md) has the merge guard bound the worker's merge to that folder. The lead took the folder from the plan note's last `Seat: worktree` line, and no script recorded the worktree the lead readied.

## Decision

- A ship spawn takes its folder only from a worktree fact recorded by the lead's own readying check or an earlier id on its chain, and refuses when none exists.
- The lead runs `worktree-fact.py record` when it readies a plan's worktree. It checks with read-only git that the folder is a linked worktree under its repo's `.claude/worktrees` folder and the one worktree that holds the plan's branch, and records nothing when a check fails. It writes one `seat-worktree` fact with the main checkout as the repo and the worktree path as the value, stamped with the lead's session from the environment. No setup rule covers the call, so it asks the user each time.
- `worker-spawn.sh` runs `worktree-fact.py of` before it starts a ship worker that takes no `--main`. `of` drops every chain session that has a worker entry or a worker transcript, takes the newest fact of what remains, and accepts only a folder whose main checkout is the note's repo by the merge guard's comparison of the main checkout's folder name with the note's `repo` key, that is still a linked worktree of that checkout, and that is the only worktree holding the note's branch. The spawn prints `NOWORKTREE`, `STALEWORKTREE` or `CWDDIFFERS` with exit 19 otherwise, and never falls back to a note line.
- On a several-repos note the lead readies no worktree, and the spawn folder stays the projects root.

## Rationale

The folder bounds where a merge may run, so it must rest on the lead's own act. Evidence: the merge guard reads the bound only from the spawn's `CWD` line, so whatever sets the spawn folder sets the merge bound.

## Alternatives weighed

- The plan note's seat line. A note line rests on no act of the lead that a script checked.
- A fallback to the seat line when no fact exists. It keeps the note line as a source whenever the fact is missing.

## Consequences

- A ship spawn with no fact refuses with `NOWORKTREE`, and the lead readies the worktree again, which records the fact.
- A machine with no python3 can no longer start a ship worker through the lead, because the fact lives in the state file.
- The `Seat: worktree` line stays the ship opening's root source until `ship-opening.py` reads the fact, which belongs to a later task, as the amendment of [0034](0034-ship-opening-reads-facts-and-checks-worktrees.md) records.
- [context-state-file.md](../context/context-state-file.md) holds the `seat-worktree` kind and the rule its reader keeps.
