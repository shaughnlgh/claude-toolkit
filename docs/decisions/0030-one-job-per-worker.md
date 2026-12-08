---
title: One job per worker
summary: Each worker session has one job, which its template states as its sole purpose, so a build or execute worker never runs the ship flow and never takes the merge grant, and the lead removes it and starts a fresh ship worker for the ship phase.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-08
---

# 0030. One job per worker

Date: 2026-12-08

Status: Accepted

Amends [0015](0015-lead-and-worker-sessions.md): replaces its Spawn bullet's "names every flow it will run" and the Grant bullet's "the worker's first prompt names those flows", so each worker's first prompt names one flow. Amends [0028](0028-merge-grant-comes-from-the-leads-spawn-call.md): `worker-spawn.sh` takes `--merge` for the type ship only.

## Context

The build and execute templates granted a second flow: on the lead's message `<planName>: run the ship flow`, the same worker ran the ship flow up to the ceiling. So one worker session built, tested, reviewed, committed, pushed, answered the review and merged, and its context carried the whole build into the ship phase. The spawn gave `--merge` to build and execute workers for that path. Every other phase change already went to a fresh worker session.

## Decision

- Each `templates/worker-<type>.md` carries one `Job:` line that states that worker's job as its sole purpose and names no other type's job: a plan worker plans, a `build` worker builds, tests and reviews through the Straight to execute steps, an execute worker runs the execute flow or its seat run, a ship worker ships the change and answers the reviews on its PR or MR, the closing cleanup included, and an investigate worker reports a finding. After a stop, an answered question or a usage limit, the worker picks up that job again and does nothing else.
- Each template's `Flows granted:` line names at most one flow. The worker-spawn suite reads every template by glob and fails on a template with more than one `Flows granted:` line or with more than one flow named in the phrasing `run the <plan|execute|ship> flow` or `run the Straight to execute`.
- `worker-spawn.sh` takes `--merge` only with `--type ship` and no `--main`, and exits 2 on any other type with `--merge`. A build or execute spawn on a note whose ceiling is merge starts with no `--merge`.
- After an unblocked execute report, or the user's yes to the ship question on a straight to execute note, the lead removes the worker with `worker-remove.sh` and starts a fresh ship worker in the plan's worktree, or in the projects root on a several-repos note.
- The execute flow and the ship flow each never fire in a worker session whose first prompt does not name that flow, whether the ask is typed, a bare `yes` or a message. The worker starts nothing and changes nothing, tells its user and its lead what arrived and that this flow runs in a worker session whose first prompt names it, and goes on with its own job. The lead decides the next phase from the worker's own flow report.

## Alternatives weighed

- Keep the ship continue on the build or execute worker. The ship phase then runs on a context full of build detail, and the merge grant sits on a worker whose job is building.
- Keep `--merge` on build and execute spawns and drop only the template sentence. The guard would still find a grant on a worker that never merges.

## Consequences

- The ship phase always starts on a fresh context, at the cost of one more worker start per plan.
- `merge-guard.sh` needs no change: a build or execute worker's first prompt reads no `up to the ceiling merge`, so the guard denies its merge.
- The user's yes to the post-approval worker form covers the ship worker that follows the execute worker, because that proposal names both.
- A new worker type adds its own template with its own `Job:` line and changes no existing template.
