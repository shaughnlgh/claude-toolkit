---
title: Public text strict stops the carried commit for a read
summary: Under the plan note's public_text strict key the ship runner makes the carried fix commit locally and stops for a read of its message and diff by the lead or the user, and the push stage refuses to publish any commit that no read passed.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-28
---

# 0049. Public text strict stops the carried commit for a read

Date: 2026-12-28

Status: Accepted

## Context

The carried stage fixed the findings the execute flow carried to the PR, committed them with one body line per finding title, and pushed, all in one implementer call. Nobody could read the message or the diff before the push. A commit on a public branch cannot be amended without a force push, and a model cannot reliably judge whether a line says how a guard could be passed.

## Decision

- The plan-wide frontmatter key `public_text: strict` turns the rule on. `strict` is its only value, and no flow asks for it.
- Under the key the carried fix commit takes the message the runner builds, which names only the count and the files, and the implementer commits locally and pushes nothing. The runner checks the commit's files and message and stops with `carriedHold`.
- The lead reads the message and the diff, or the user in a session with no lead. A relaunch at `startAt` `push` that passes the read sha as `carriedReadSha` lets the push run. The stopping session's own judgment never passes the read.
- Under the key the push stage refuses to publish any commit that the push would publish and no rule passed: the local head and every commit `git rev-list --max-count=51 HEAD --not --remotes=origin` prints must be the commit stage's own commit, the read carried commit, or a sha the shipping record knows.
- Without the key the conductor passes the carried commit message as `carriedMessage`, and the run goes straight through.

## Rationale

A read before the push is the only point where a public commit can still change without a force push. The guard covers every commit the push publishes, because `git push -u origin <branch>` publishes them all, so a check of the tip alone would let a held commit out under a later commit.

## Alternatives weighed

- A private mark on each finding line. It needs the execute flow's writer changed.
- A verifier judging the diff inside the runner. A model cannot reliably make that judgment.

## Consequences

- A strict ask with carried findings costs one read relaunch, which counts against the ask's three watchers or read relaunches.
- A refused or unanswered read leaves the commit local. The flow never runs `git reset`, so the push guard refuses it on every later ask until a read passes it or the lead drops it by hand.
- A plan without the key keeps the push of every local commit, and the merge gate's unrecorded check refuses the merge after the push.
- [workflows.md](../workflows.md#ship-runnerjs) holds the args and the blocked sentences, and ship-flow section 7b the read relaunch.
