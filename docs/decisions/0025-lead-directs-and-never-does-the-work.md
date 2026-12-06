---
title: Lead directs and never does the work
summary: The lead does only its named chores, the route where it drives a build itself is gone, the route answers are plan first, straight to execute, wayfinder and investigate, and a refused git step, the merge included, runs in a ship worker on the user's typed word that the lead passes on, never in the lead.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-06
---

# 0025. Lead directs and never does the work

Date: 2026-12-06

Status: Accepted

Amends [0015](0015-lead-and-worker-sessions.md): replaces its Refusal bullet, so the lead no longer runs the ship flow itself. Amends [0023](0023-lead-never-runs-the-plan-or-execute-flow.md): the direct routes it keeps are gone. Amends [0024](0024-seat-run-before-push.md): the run's own lead holds no seat, so `LEAD` and `LEADSEAT` are retired.

## Context

The user's model of a lead is a manager. It talks to the user, decides, starts and steers workers, and keeps the brief note. A worker does each piece of work. Several lead-run paths broke that model: the route where the lead drives each build step itself, the ship flow the lead ran after a refused step, the closing cleanup, and the fallbacks that ran a flow in the lead when a worker could not start.

## Decision

The lead does only its chores: it talks to the user, crawls, decides, starts, steers and removes workers, keeps the brief note, passes the user's typed word to the worker that performs a refused git step, and decides when the closing step runs. It runs no flow. Its only git commands are the `git worktree add` that [0022](0022-lead-makes-the-worktree-for-every-file-writing-worker.md) gives it and the read-only `git ls-remote` and `git rev-parse` reads the closing step needs. Everything else is work, and a worker does it.

The route answers are plan first, straight to execute, wayfinder and investigate. The route where the lead drove each step is removed. Straight to execute runs in a `build` worker, and an older note that records a direct route reads as straight to execute. Investigate runs in the existing `investigate` worker with ceiling `none` and no repo writes.

When auto mode refuses a worker's commit, push, MR or merge inside the grant, a ship worker performs that step on the user's typed word, which the lead passes on. The closing cleanup runs in a ship worker too. The merge passes a per-repo allow rule that `/toolkit:setup` offers on the user's yes, a `merge-guard.sh` hook narrows it to the pinned line, and nothing is written silently or to `~/.claude.json`.

The run's own lead holds no seat, so it never blocks its own seat run.

Alternatives weighed:

- Keep the drive route as a lead route. The lead keeps building.
- Make drive a mode of the build worker. It adds a second way to run the same build for little gain.
- Let the lead run the whole ship flow after a refusal. That is the lead doing the work.
- Let the lead run only the refused step on the user's typed word. The user overruled it.

## Consequences

- A session that cannot start a worker session is a plain session and keeps running flows itself.
- Worker names for straight to execute read `worker-build-<key>`, and `worker-spawn.sh` still reads `chain` in an older record as `build`.
- A repo with no merge rule stops the run at mr, and the lead names the worker for the user to attach to and type the merge word in.
