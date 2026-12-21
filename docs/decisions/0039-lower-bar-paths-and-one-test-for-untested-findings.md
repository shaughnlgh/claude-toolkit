---
title: Lower-bar paths and one test for untested findings
summary: Paths a repo lists under Lower-bar paths in REVIEW.md get a reproduction and fix bar of 0.3, and one verify:untested stage tests each cold read, no-verdict and corroborated finding once, at most 16 a run.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-18
---

# 0039. Lower-bar paths and one test for untested findings

Date: 2026-12-18

Status: Accepted

## Context

The review panel used one fix bar, 0.6, for all code, so a finding on code that grants, refuses or destroys was scored as a robustness nit and closed with no reproduction. The cold read's findings never reached a verifier: the cold reader marked them verified itself, and section 8 settled the rest as `unreproduced`, which there meant that nobody tried. A finding two reviewers raised close together counted once, and the score did not use the agreement.

## Decision

- A repo may list paths under `## Lower-bar paths` in `REVIEW.md`, in the High-risk paths bullet form and per-repo scoping, with no built-in entries. The runner reads the list from the base branch and passes it to `review-mr` as `lowerBarPaths`. A code finding on such a path has a bar of 0.3, every other code finding 0.6, and a doc finding 0. On that path a finding at or above 0.3 needs a traced reproduction, gets the class-wide fix in the one existing round when reproduced and important, goes to unverified when not reproduced, and counts toward the hold. It spends no more fix cap.
- One `verify:untested` stage runs after the cold read on an unblocked run. It sends every cold read finding, every panel finding with no verdict or a dead verifier, and every corroborated panel finding no verifier reproduced at its bar to one verify-only `review-mr` child, at most 16 a run, important first and then by score. The child verifies each finding once at its own bar and never fixes.
- Two different reviewers, panel or cold read, that cite the same file within three lines corroborate each other. Corroboration never raises a bar. It buys a corroborated finding below its bar one traced reproduction, and the report names both reviewers.
- A reproduced finding joins the adjudication list as confirmed and takes the one section 8 fix round, a ruling or the cap split, with no new runner round. A refuted finding records its reproduction line. An unreproduced finding is one a verifier tried. An untested finding is one no verifier returned a verdict on: an important one is held for a ruling, and any other stays under To settle.

## Rationale

On the build that motivated this, an outside review proved real within hours two findings the run had closed with no test or below the bar: one on spawn and permission code scored 0.33, and one the cold read raised at 0.56 that a second reviewer also raised. A bar keyed to the paths a repo names, and one test for each finding nobody tested, catch that class without a second fix round or a lower bar for all code.

## Alternatives weighed

- Reusing High-risk paths for the bar. That list picks the panel and covers whole script trees, so it would lower the bar for far more code.
- A per-finding class tag such as spawn, permission or destroy. It needs a new review schema field and gives a reviewer a way to move a bar.
- A second panel pass. It costs a full review and still leaves the cold read's findings untested.

## Consequences

- A repo with no Lower-bar paths section behaves as before, and a slice cannot change its own bar, because the list comes from the base branch.
- A slice that touches lower-bar paths sends more findings to unverified and to the hold, and `verify:untested` adds a verifier pass of at most two chunks of eight.
- The bar rule exists in both `review-mr.js` and `execute-runner.js`, and the Lower-bar section has two parsers, the runner's and the awk line in `verify.sh`, with the same differences the High-risk parsers have.
- A run that began on a runner before this keeps its old cold read result key, and execute-flow section 8 settles it by the old rule.
- [context-review-scoring.md](../context/context-review-scoring.md) holds the bar table, corroboration and the `verify:untested` rules.
