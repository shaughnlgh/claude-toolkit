---
title: Draft MR opens at first push
summary: With the draft_mr run option the ship flow opens the MR or PR as a draft on the first push, marks it ready once the pipeline is green or the host started none, watches the pipeline again after the ready event, and adds the recorded reviewer once the bot threads are settled.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-01
---

# 0019. Draft MR opens at first push

Date: 2026-12-01

Status: Accepted

Amends [0006](0006-ship-flow-merges-unattended.md): the MR stage opens a draft when the plan asks for one, and the stages after it mark it ready and add the reviewer.

## Context

A plan whose repo has human reviewers wants those reviewers notified only after the review bots are dealt with. Some review bots and some CI jobs skip a draft, so a draft that stays a draft gets neither.

## Decision

- A draft MR opens at the ship flow's MR stage on the first push, when the `draft_mr` run option is set.
- The ship runner marks it ready once the pipeline is green, or the host started no pipeline for the draft.
- After a ready event that changed the draft state, the runner starts a merge request pipeline on GitLab and watches it. On GitHub it watches the head commit's checks again and blocks when every one was skipped.
- The thread stage requires that watch to end green.
- The runner adds the recorded reviewer, named by the repo's `MR reviewer:` line or the plan's `mr_reviewer` key, once the bot threads are settled.

Rationale: it works on both hosts, pushes nothing before code exists, lets review bots that skip drafts review the MR, runs CI that skips drafts before the review, and notifies no human reviewer before the bots are dealt with.

Alternatives weighed and rejected:

- An empty draft opened right after crawl. GitHub refuses it, and it needs a new early push stage.
- Marking ready only after the bot threads settle. It waits forever on a bot that skips drafts.
- Marking ready only before a merge, or leaving it to the user. It strands a draft under `mr` or caps every draft run at `mr`.

## Consequences

A repo whose CI skips drafts and runs on no ready event blocks the run with the all-skipped sentence, and the owner fixes the workflow. A note without `draft_mr` opens a ready MR as before.
