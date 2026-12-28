---
title: The ship runner keeps the remote branch
summary: The ship runner's cleanup no longer deletes the remote branch, and the report hands the user a delete that names the merged head, so a branch that moved after the read is refused.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-28
---

# 0048. The ship runner keeps the remote branch

Date: 2026-12-28

Status: Accepted

Amends [0006](0006-ship-flow-merges-unattended.md): replaces the remote delete in the cleanup bullet.

## Context

The cleanup compared the remote branch sha it read with the merged head and then pushed a delete by branch name. A branch that advanced between the read and the push was deleted with its new commits. The checked form, a delete with `--force-with-lease` that names the expected sha, needs a push option that the shared git rule forbids every stage agent. The cleanup commands handed to the user checked no remote sha either.

## Decision

- The runner's cleanup deletes no remote branch. It records `remote` as `host` when origin no longer holds the branch, else `kept`.
- When origin holds the branch at the merged head and the local branch is gone, the result's `cleanup.remoteDelete` holds `git push --force-with-lease='refs/heads/<branch>:<head sha>' origin --delete '<branch>'`, and the report hands that line paste-ready.
- ship-flow section 9 and the plan-guide closing step hand the same leased delete in their cleanup commands.
- The ship opening reads a merged PR or MR whose remote branch sits at the PR or MR head as merged, as it reads one whose remote branch is gone.

## Rationale

A delete by branch name cannot refuse a branch that moved, and allowing the checked form in one cleanup stage would widen a guard that holds for every stage agent. A line the user runs needs no guard change, and the lease makes it refuse a moved branch.

## Alternatives weighed

- Allow one named checked delete in the cleanup stage. It widens the shared git rule.
- Keep the unchecked delete. It deletes commits pushed after the read.

## Consequences

- On a host that keeps head branches after a merge, every merged plan leaves its remote branch until the user runs the handed line.
- Every later opening reads a merged PR or MR whose remote branch sits at the PR or MR head as merged, so a closing cleanup and a several-repos ask do not stop on a kept branch. A remote branch that moved past that head still routes to `push`, because new commits on a merged branch need a person.
- git refuses the handed line with `stale info` when the branch moved after the read, and fails with `remote ref does not exist` when the host already deleted it.
- [context-ship-flow-constraints.md](../context/context-ship-flow-constraints.md) holds the cleanup invariants.
