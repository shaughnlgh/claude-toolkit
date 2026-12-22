---
title: Lead removes workers through a script
summary: The lead stops and removes a worker session with worker-remove.sh, which acts only on ids its caller's workers file records, so the closing step removes the workers that own no worktree at its stop item and removes the older workers that own a worktree only after the cleanup.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-04
---

# 0021. Lead removes workers through a script

Date: 2026-12-04

Status: Accepted

Amends [0020](0020-lead-owns-plan-worktrees.md): it replaces the Decision bullet "The lead removes a worker with `claude stop` and then `claude rm`", so the lead removes a worker through `worker-remove.sh`, and the closing step no longer stops every listed worker and removes them all after the cleanup.

Amended by [0035](0035-worker-records-follow-the-lead-chain.md), which moves the lead's worker records into the state file and has the lead find its workers by its lead chain.

Amended when `worker-remove.sh` began to refuse a call that carries no `CLAUDE_CODE_SESSION_ID`, so the Rationale's last clause, on a call with the variable unset, no longer holds, and the script acts only on the calling session's own scratchpad.

## Context

A bare `claude stop` or `claude rm` goes to the auto mode classifier, which can deny it, and the lead can name any id in either command. A worker that owns no worktree has nothing the cleanup needs, so it can be removed at once. An older worker that owns its worktree must outlive the cleanup, because `claude rm` deletes that worktree.

## Decision

- The lead runs `worker-remove.sh` by its literal absolute path in place of `claude stop` and `claude rm`. The script acts only on an 8-hex id that field 1 of a line in the lead's own `workers` file records, takes no option that forces a removal, and reads the agents list twice before it counts a worker as gone.
- For a worker whose line carries `owns-worktree:no`, the script stops and removes the session and drops its line. For any other worker whose session still exists, it only stops the session and keeps the line. A session that is already gone counts as removed and loses its line. A refused stop or rm keeps the line.
- The closing step's stop item runs the script on every listed worker, so the workers that own no worktree are removed there. The step removes an older worker with `claude rm` only after the cleanup left no worktree.
- On a classifier denial the lead hands `! claude stop <id>` then `! claude rm <id>` for a worker whose line carries `owns-worktree:no`, and only `! claude stop <id>` for any other worker before the cleanup. After a cleanup that left no worktree, an older worker gets `! claude rm <id>` too.

Rationale: one script path that a permission rule can cover keeps the removal out of the classifier, and the record check guards against a mistyped or mistaken id and, when `CLAUDE_CODE_SESSION_ID` is set, against another session's scratchpad. It is no authorization boundary, because the lead writes `workers` lines by hand after a usage limit wake and the script takes any scratchpad when the variable is unset.

## Consequences

- A stop that fails on a session that still runs prints `REFUSED` and removes nothing.
- A lead session binds the script to its own scratchpad when Claude Code exports the session id.
- A worker with no `workers` line is stopped with a bare `claude stop` only when the plan note's sessions list names it as a worker.
