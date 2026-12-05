---
title: Seat run covers several repos
summary: The seat run covers every repo of a several-repos note after the execute flow's panel and cold read, switching each top-level main checkout to its plan branch and each module's installed copy to the module's plan commit, with its own fix round, panel and cold read before the merge.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-01
---

# 0018. Seat run covers several repos

Date: 2026-12-01

Status: Accepted

Amended by [0024](0024-seat-run-before-push.md), which moves the seat run before the push and replaces its own fix round under a lead with a fix by a worker in the plan's worktree.

Amends [0010](0010-plans-span-several-repos.md): the bullet that keeps the seat run single-repo now has the seat run cover every repo of a several-repos note.

## Context

A several-repos note's steps that need the running local stack stayed deferred, and the user ran each by hand after the flow. A failing check on that hand step had no fix route, because no runner run was open to take a fix round. A module's code reaches the stack only through the project's installed copy of the module, which sits under an ignored `vendor/` and is a git checkout only when Composer installed it from source.

## Decision

- The seat run covers every repo of a several-repos note. It runs after the execute flow's panel and cold read, on the slice the ship flow's first pass committed, with its own fix round, panel and cold read, and before the merge.
- It switches each top-level repo's main checkout to its plan branch.
- For each module whose installed copy in the project's main checkout is a git checkout, it records the commit the copy sits on, checks the module's plan commit out detached in the copy, and checks the recorded commit out again after the run.
- A module whose installed copy has no `.git` falls back to the sync command the project names in its `CLAUDE.md`.

Rationale: the runtime checks become part of the flow, and a failing check gets the same fix round as any other validation failure.

Alternatives weighed and rejected:

- A sync-only version that copies every module through project-named sync and restore commands. Every project must name both, the copy carries files no commit holds, and the restore must reinstall the locked module.
- A sync step that switches nothing. It never brings project-side changes into the stack.
- Keeping the steps by hand and adding only a failure route.

## Consequences

The first panel still reviews code whose runtime checks have not run. A module fix from the validation fix round reaches a switched installed copy only after its commit, so the next seat run validates it. A `composer.lock` difference whose only changed packages are the note's modules does not stop the run. A session that waits on one main checkout's seat queue holds no seat in another, which keeps two such runs from waiting on each other.
