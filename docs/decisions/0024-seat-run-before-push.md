---
title: Seat run before push
summary: The seat run runs after the commit and before the push, so a slice with deferred Validation Steps opens its PR or MR only after every stack check passed on the committed slice, and a failing seat run is fixed by a worker in the plan's worktree, never in the main checkout.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-05
---

# 0024. Seat run before push

Date: 2026-12-05

Status: Accepted

Amends [0004](0004-execute-flow-asks-nothing-after-approval.md): its seat run no longer follows an open PR or MR, and the ship flow holds a slice with a deferred step at the commit instead of at mr. Amends [0020](0020-lead-owns-plan-worktrees.md): the seat worker starts after the ship flow's commit and before its push, and a seat run under a lead writes no repo file. Amends [0022](0022-lead-makes-the-worktree-for-every-file-writing-worker.md): a chain worker defers its `tests` step to the seat instead of stopping at it, and the lead no longer proposes plan first on a repo whose tests run only from the main checkout or under `e2e: required`.

## Context

The seat run checks the stack-dependent Validation Steps against the running local stack in the main checkout. It ran after the ship flow pushed, opened the PR or MR and waited for review, so a failure found there cost a fix commit, a second pipeline and a second review round. A seat worker also ran its fix round in the main checkout, where Claude Code refuses a background session's file writes unless the session sits in a linked worktree. The direct route had no seat run at all, so a repo whose rules run tests only from the main checkout got no direct route.

## Decision

- The ship flow commits a slice that carries a `Validation deferred:` line and stops at the commit. It does this under ceiling `mr` and `merge` through the runner arg `seatHold`, which sets the stop rank to the commit stage, never pushes, and throws with ceiling `none`, `seatSha`, `mergeCheck`, or a `startAt` after `push`. The tag stage never runs under it.
- The lead starts the seat worker on that commit. A `Seat run passed:` line that names HEAD lets a fresh ship worker resume at the push, which opens the PR or MR once with every check passed and keeps the review request comment and its wait on that resumed run.
- A commit that lands after the push, such as a review bot fix or a pipeline fix, needs one more seat run on the new HEAD before the merge, and the run stops at mr until then. Under `ceiling: none` nothing changes, because the user commits and pushes by hand. On a several-repos note every repo commits first, one seat run covers them all, and then every PR or MR opens.
- A seat worker under a lead writes no repo file in the main checkout. The lead passes `fixBudget: 0`, so the runner runs no fix round and a failing step or held finding ends the run with a recorded reason. A held finding records `section 8 held <n> findings for a fix in the plan's worktree`, and a failed step records `came back fail`. A worker in the plan's worktree makes the fix and commits it before anything is pushed: an execute worker through execute-flow section 11d for a plan note, and the chain worker through the Direct route Resume for a direct note.
- The direct route defers its `tests` step on a repo whose rules run tests only from the main checkout, and its `check` step under `e2e: required`, to a seat run on the committed slice. Execute-flow section 11c defines that seat run. A repo whose build commands run only from the main checkout keeps the guard: the lead starts no chain worker for it and crawl recommends the plan route.
- `worker-spawn.sh --seat` refuses with `LEADSEAT <main>` and exit 17 when the lead's shell or its seat holder row sits in the main checkout, because the seat run would stop with `LEAD`. Superseded by [0025](0025-lead-directs-and-never-does-the-work.md): the run's own lead holds no seat, so `LEAD` and `LEADSEAT` are retired.

Alternatives weighed and rejected:

- Keep the order and push first. The checks that matter most would run after review starts.
- A run option that keeps the old order. Each run option is one more question for every plan.
- Build and fix in the main checkout. Claude Code refuses a background session's writes there.

## Consequences

- A user who asks for the ship flow on a slice with deferred steps gets a commit and a stop. The push waits for a seat run that passes on that commit.
- A failing seat run costs one fix commit in the plan's worktree and one more seat run, with no PR or MR open yet.
- The chain template no longer stops at `tests` on a main-checkout-only repo, so the direct route runs there.
- A lead that sits in the main checkout must move into its own worktree before it starts a seat worker.
