---
title: Ship opening reads facts and checks worktrees
summary: The ship flow's opening is one read-only script that the conductor runs. It reads plan keys from the note frontmatter and the flow outcome only from the state file, refuses on a missing flow outcome fact, takes each top-level repo's root from the note's last Seat worktree line and checks it against git before a ship.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-30
---

# 0034. Ship opening reads facts and checks worktrees

Date: 2026-12-11

Status: Accepted

Amended by [0043](0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md), which has the lead's readying record the worktree as a seat-worktree fact, so the Seat: worktree line stays the ship opening's root source only until ship-opening.py reads that fact.

Amended by [0045](0045-flows-route-on-the-flow-outcome-fact.md): the opening routes on the flow-outcome fact and reads the last summary only to stop with SUMMARY_DIFFERS.

Amended by [0050](0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md), which has the ship opening read the seat-worktree fact on a single-repo note in place of the last Seat: worktree line, and the worktree and module checkout facts on a several-repos note in place of the several-repos root rule.

## Context

The ship flow opened with sections 1 to 3 of its skill: a model read the note's summary and lines, and a verifier agent ran the git and host reads and derived where the ship resumes. That opening was the longest stretch of the skill, cost an agent on every ask, and rested on a model reading note sentences correctly. The state file ([0031](0031-run-state-in-one-local-state-file.md), [0033](0033-run-facts-append-only-with-checked-kinds.md)) can now hold the run facts the opening decides on, while the note sentences that other readers use stay until those readers move.

## Decision

- The conductor runs one read-only script, `scripts/ship-opening.py open`, with the Bash tool, and no verifier agent runs the section 1 to 3 reads. The script changes no git state, no host state and no note, and runs git, `gh`, `glab` and `state.py get` only through one fixed list of read shapes in `scripts/lib/observe.py`. It prints one status line with a fixed outcome code and one record per repo in ship order.
- Plan keys and run options come from the note frontmatter. The flow outcome, the ship commit and the ship post-merge state come only from the state file, as the `flow-outcome`, `ship-commit` and `ship-post-merge-state` kinds.
- Facts only, for the flow outcome alone: a missing `flow-outcome` fact refuses with `FACT_MISSING`, whose detail names both causes, a write site that skipped its put or a run built before this change. A missing `ship-commit` fact reads as an empty `recordedSha`, meaning no earlier ship run, and a missing `ship-post-merge-state` fact reads as no re-read, both as a missing note line read before.
- Each write site writes the fact first and the note sentence second, and carries a `dual write: <kind>` marker until the sentence's other readers read the fact. The opening's summary check is the one place that reads both copies: it refuses when the last summary's code differs from the latest fact, and never chooses the sentence over the fact.
- Root rule: for a top-level repo the root is today's. It is the path of the note's last `Seat: worktree` line, cut at `, holder`. A path that fails the seat path check stops the run with `BAD_VALUE`, as today. When the directory exists the root is that path, else `<main>`. The reads that find the start point run at that root. On a ship ask whose start point is not release, and never on the closing cleanup, the script then checks the root against git: the root must be the worktree that `git worktree list --porcelain` shows on the plan branch. It refuses with `SEAT_DIFFERS`, naming both, when git shows that branch somewhere else, and with `NO_WORKTREE` when git shows it nowhere. Module roots follow the module derivation and are not part of this rule.
- A note with no `Seat: worktree` line gets `NO_WORKTREE` on every ask except the closing cleanup, so the script refuses wherever the earlier text refused.

## Rationale

The opening is built to its final design before the writers of the note lines it reads move, so a real ship can prove it first. A read that needs no agent is the point of scripting it: the codes leave nothing for a model to interpret, and a refusal names the value that failed.

## Alternatives weighed

- Moving every writer and reader of the note sentences in the same change. It is a much larger change, and it could not be proven on a real ship before the rest of the flow moved.
- Moving the note records to the state file before the opening is proven on a real ship. A defect in the opening would then surface only after every record had moved.
- Keeping the verifier agent that runs the reads. It keeps the cost of an agent on every ask and the dependence on a model's reading of the commands' output.

## Consequences

- A run built before this change has no flow outcome fact, so a ship ask on it prints `FACT_MISSING`, and it finishes on the old version.
- The `Seat: worktree` line stays the root source until a script records the worktree, and its read carries the `dual write: seat-worktree` marker in the opening.
- When the conductor follows a ship-flow skill read by path from inside the plan's worktree, it copies the seven `COPY_SET` files the opening, the state command, the validator, the vault file command and plan-guide need, because the ship runner's cleanup removes that worktree before the flow records its result.
- The merge guard and its grant library are unchanged.
