---
title: Lead owns plan worktrees
summary: The lead creates each single-repo plan's worktree with git worktree add and starts workers inside it with --cwd, so it removes a worker with claude rm once it accepts the worker's report, and a closing step after the merge stops the workers, cleans up the worktree and branches, then removes the workers.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-02
---

# 0020. Lead owns plan worktrees

Date: 2026-12-02

Status: Accepted

Amended by [0021](0021-lead-removes-workers-through-a-script.md), which replaces the bullet that opens "The lead removes a worker with `claude stop` and then `claude rm`" and the closing step sentence of the Decision section, so the lead removes a worker through `worker-remove.sh`, and the closing step's stop item removes the workers that own no worktree and removes the older workers only after the cleanup.

Amended by [0022](0022-lead-makes-the-worktree-for-every-file-writing-worker.md), which adds the `chain` worker to the workers that start in a lead-made worktree, makes `worker-spawn.sh` refuse a file-writing worker in a main checkout, and adds the `--seat` flag to the seat worker start in the bullet that opens "The seat run runs in a seat worker".

Amended by [0024](0024-seat-run-before-push.md), which makes the seat worker start after the commit and before the push, writes no repo file in the main checkout, and makes `--seat` refuse a lead that sits in the main checkout.

Amended by [0035](0035-worker-records-follow-the-lead-chain.md), which moves the lead's worker records into the state file and has the lead find its workers by its lead chain.

## Context

Claude Code deletes a worktree it created together with the session that created it. A worker started with `--worktree` or one that called EnterWorktree with `name` owned its worktree, so [0015](0015-lead-and-worker-sessions.md) kept every finished worker stopped and never removed, and the worktree outlived its use only because the session did. Removal and cleanup were tied together, while the right trigger for cleanup is the merge.

## Decision

- The lead creates each single-repo plan's worktree with `git worktree add` under `.claude/worktrees/<planName>`, only while it sits in the main checkout, and starts execute and ship workers inside it with `--cwd` and no `--worktree`. No worker starts with `--worktree` or calls EnterWorktree with `name`, and `worker-spawn.sh` refuses `--worktree`.
- The lead removes a worker with `claude stop` and then `claude rm` once it accepts the worker's report. A plan worker's report is accepted once the user approves the plan or drops it. A later phase runs in a fresh worker started with `--cwd` in the plan's worktree. The lead never passes `--discard-unpushed` or `--force-remove-worktree`.
- The seat run runs in a seat worker, `worker-execute-<key>-seat`, that the lead starts with `--cwd` in the main checkout. The lead first ends the workers in the plan's worktree and moves into its own detached worktree under `.claude/worktrees/lead-<session id>`. It removes the seat worker once it accepts its report, then leaves and removes its own worktree.
- The closing step runs when the user says the plan is merged or abandoned. It stops every listed worker, runs the cleanup, then removes the workers. A merged plan at ceiling `merge` runs the ship flow from the main checkout with the ask `<planName>: run the closing cleanup`, then finalizes the plan. An abandoned plan names its leftovers, waits for the user's yes, hands the destructive commands to the user and ends at `status: abandoned`, which is terminal. A several-repos plan runs the step from the projects root once per repo, hands each repo's cleanup commands in place of the closing cleanup ask, and finalizes only once every repo is settled.

Rationale: a worker that owns no worktree can be removed the moment its job is done, and the worktree lives exactly until the merge.

Alternatives weighed and rejected:

- Workers keep `--worktree` and stay stopped until the merge, with only plan and investigate workers removed on acceptance. It leaves most finished sessions listed for the whole plan.
- The lead creates the worktree with EnterWorktree and leaves it with keep. It ties the branch name to `worktree-<planName>` and may leave the worktree owned by the lead session.
- Removing every worker on acceptance while workers still own their worktrees. It deletes a worktree the ship flow still needs.

## Consequences

- A worker removal takes only the session row. A plan worker stays until the user approves or drops the plan, and each later phase gets a fresh worker.
- `worker-spawn.sh` writes a sixth field, `owns-worktree:no`, on each `workers` line. A line without it is an older worker that owns its worktree. The lead keeps it stopped and removes it only once the cleanup left no worktree.
- A worker's in-run merge runs no cleanup while it sits in the plan's worktree, so the closing step is required after a merge at ceiling `merge`. A completed note is accepted by the ship flow for the closing cleanup ask, which starts at `release` and reads rule 5 alone.
- The ship runner runs its cleanup on a release start, reading the PR or MR head from the host. On a release start with `tag: true` it reads origin's tags first and pushes no tag when `tagName` already sits on the merge commit, returning it as `existingTag`, and blocks when `tagName` sits on another commit. A tag with another name counts for nothing. The closing cleanup names a version tag that the merge commit already carries as `tagName`.
- The `direct-drive` route still builds in the main checkout, and several-repos workers still make their own `git worktree add` worktrees.
- A worker started with `--cwd` in a lead-made worktree may run without Claude Code's worktree isolation check. Git safety and the flows still bind every git command it runs.

Evidence: `plugins/toolkit/scripts/tests/claude-rm/probe.sh` observes `claude rm` on stopped stand-in sessions in `git worktree add` worktrees and found that it took only the session row.
