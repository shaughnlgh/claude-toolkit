---
title: Lead makes the worktree for every file-writing worker
summary: The lead readies the plan's worktree before it starts any worker that writes repo files, the direct-chain route's chain worker included, and worker-spawn.sh refuses to start such a worker with --cwd in a repo's main checkout, so no worker starts where Claude Code refuses its writes.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-04
---

# 0022. Lead makes the worktree for every file-writing worker

Date: 2026-12-04

Status: Accepted

Amends [0020](0020-lead-owns-plan-worktrees.md): its Decision bullet names execute and ship workers as the ones that start inside the lead-made worktree, and its Consequences leave the `direct-drive` route in the main checkout. This decision adds the `chain` worker to the workers that start in a lead-made worktree.

Amended by [0024](0024-seat-run-before-push.md), which replaces the bullet that opens "Before a `chain` worker starts" and the chain template's stop at `tests`: the chain worker defers its `tests` step to the seat run, and the lead no longer offers plan first on a repo whose tests run only from the main checkout or under `e2e: required`.

Amended by [0035](0035-worker-records-follow-the-lead-chain.md), which moves the lead's worker records into the state file and has the lead find its workers by its lead chain.

Amended by [0050](0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md), which has the lead record the worktree fact by Readying the worktree and write no `Seat: worktree` line on a single-repo note, and a plan with no worktree fact gets no ship worker.

## Context

Claude Code refuses a file write in a repo's shared checkout from a background session, and from that session's subagents, unless the session sits in a linked worktree. The `direct-chain` route started its `chain` worker with `--cwd` in the main checkout, so that worker met the refusal at its first write and stopped. The same start was possible for an execute or ship worker. A repo whose rules run its build or test commands only from the main checkout cannot run them in a worktree either, so a chain worker in a worktree there stops at the `tests` step, and one in the main checkout meets the write refusal. The stack check of `e2e: required` needs the main checkout in the same way.

## Decision

- The lead readies the plan's worktree as `plan-guide` § After approval, Readying the worktree, defines before it starts any `chain`, execute or ship worker, and passes it as `--cwd`. For a `direct-chain` note it records the note's `branch` and `Seat: worktree <path>` first, so the worker's Direct route `build` step asks no branch question.
- `worker-spawn.sh` refuses a `chain`, execute or ship worker when `--cwd` is the main checkout of a git repo. It starts nothing, writes no note entry and no `workers` line, prints `INMAIN <cwd>` and exits 15. A `plan` or `investigate` worker writes only vault notes and is not refused, and a `--cwd` outside a git repo is not refused. An execute worker started with `--seat` is not refused either, because the seat run needs the main checkout by design. `--seat` takes no value and exits 2 with any other type, and the worker's key does not matter to the refusal. A bare repo counts as a main checkout. The script does not read the repo's isolation setting.
- Before a `chain` worker starts, a lead whose repo rules run the build or test commands only from the main checkout, or whose run options record `e2e: required`, starts no worker and does not run the chain itself. It says in one line that the route without a plan cannot run on this repo yet and offers plan first in one question, because the plan route builds in a worktree and leaves the main checkout steps to the seat run. The route question says so when the evidence or the note already shows such a rule.
- When the chain spawn prints `NOBG` or `INMAIN`, or exits 2 or 3, after the worktree was readied, the lead enters that worktree with EnterWorktree `path` before it runs the chain in its own session, so the branch and the recorded `Seat: worktree` line match where it builds. The Direct route `build` step runs the repo's install step in a fresh worktree as the execute flow defines it.
- `verify.sh` fails when a written worker start of a refused type in the plugin's skills, doctrine, commands or templates passes no `--cwd` or passes the main checkout, judging each start on its own span, or on the rest of its sentence when it is written across backticks, and a `--cwd` of a path under the main checkout passes. It fails when it finds no start of a refused type to judge. It reads the refused types from `WRITES_REPO_TYPES` in the script.

Alternatives weighed and rejected:

- Turn the guard off for each repo through its settings. It changes the user's repo settings and leaves the next route that starts a worker in the main checkout to fail the same way.
- Start the `chain` worker with `--worktree`. The session would own the worktree, which [0020](0020-lead-owns-plan-worktrees.md) rules out.

## Consequences

- A user who turned the guard off for a repo and wants a file-writing worker in its main checkout is refused. No written route does that.
- A repo rule that the lead missed still gets a worker in a worktree. The chain template's stop at `tests` is the backstop: a `chain` worker whose rules forbid the tests there stops at `tests` and reports that cause as the stop's reason.
- A note with no recorded `Seat: worktree` path gets no ship worker, and the lead offers the ship flow in its own session.
