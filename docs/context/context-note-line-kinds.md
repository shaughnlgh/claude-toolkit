---
title: Note line kinds
summary: The checked list of line kinds that flows write under a plan note's Plan Changes During Execution, each with its writer, its readers, its state file kind and the flow task that moves it into a fact, plus the shipping record count rule, the outside writer's start-work line and the role of session summaries.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-28
source_refs:
  - plugins/toolkit/skills/execute-flow/SKILL.md
  - plugins/toolkit/skills/ship-flow/SKILL.md
  - plugins/toolkit/skills/execution-guide/SKILL.md
  - plugins/toolkit/skills/plan-guide/SKILL.md
  - plugins/toolkit/skills/plan-flow/SKILL.md
  - plugins/toolkit/skills/red-team/SKILL.md
  - plugins/toolkit/skills/crawl/SKILL.md
  - plugins/toolkit/skills/wayfinder/SKILL.md
  - plugins/toolkit/commands/topic.md
  - plugins/toolkit/doctrine/orchestration.md
  - plugins/toolkit/scripts/validate-plan.py
  - plugins/toolkit/scripts/ship-opening.py
  - plugins/toolkit/scripts/run-rulings.py
  - plugins/toolkit/scripts/note-record.py
  - plugins/toolkit/scripts/direct-steps.py
  - plugins/toolkit/scripts/state.py
  - plugins/toolkit/scripts/worker-spawn.sh
  - plugins/toolkit/hooks/remember-guard.sh
  - plugins/toolkit/hooks/merge-guard.sh
  - plugins/toolkit/workflows/execute-runner.js
  - plugins/toolkit/workflows/ship-runner.js
---
<!-- managed-by: toolkit -->

# Note line kinds

A note line kind is one kind of line that a flow writes under a plan note's Plan Changes During Execution, such as `Launch:` or `Remember:`. This page lists every kind with the file that writes it, the files that read it, the state file kind that records the same event, and the flow task whose scripting moves it into a fact. The state file and its kinds are in [context-state-file.md](context-state-file.md).

## Note line kinds

Line kind is the literal a line begins with, up to and including its colon. Writer and Readers name the files that hold the rule to write or to read the line. A row whose Readers cell names only its writer has no reader outside that file. Fact kind is the state file kind that records the same event, or `none`. Moves with is the flow task that moves the line into a fact: `execute run`, `seat run and worktree`, `ship flow` or `straight to execute`. A literal that two flows write has one row per writer flow.

| Line kind | Writer | Readers | Fact kind | Moves with |
|---|---|---|---|---|
| `Launch:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Run ended:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Changed path:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Fix rounds used:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Blocked at:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `No blocked tree:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Baseline:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | none | execute run |
| `Validation pass <label>:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Once step ran:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Once step rerun:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Validation deferred:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | none | execute run |
| `Continuation:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Section 8 validation:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Finding held:` | `plugins/toolkit/workflows/execute-runner.js`, `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/doctrine/orchestration.md`, `plugins/toolkit/scripts/validate-plan.py`, `plugins/toolkit/scripts/run-rulings.py`, `plugins/toolkit/workflows/execute-runner.js` | none | execute run |
| `Finding confirmed:` | `plugins/toolkit/workflows/execute-runner.js`, `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/scripts/validate-plan.py`, `plugins/toolkit/workflows/execute-runner.js` | none | execute run |
| `Finding fixed:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Finding intentional:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | run-ruling | execute run |
| `Finding did not matter:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | run-ruling | execute run |
| `Finding for the PR:` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/scripts/validate-plan.py` | run-ruling | execute run |
| `Finding refuted:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Finding unreproduced:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Finding untested:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Validation step held:` | `plugins/toolkit/workflows/execute-runner.js`, `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Unreproduced review findings:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Fix budget spent:` | `plugins/toolkit/workflows/execute-runner.js`, `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `Validation fix:` | `plugins/toolkit/workflows/execute-runner.js` | `plugins/toolkit/workflows/execute-runner.js` | none | execute run |
| `Validation fix deviation:` | `plugins/toolkit/workflows/execute-runner.js` | `plugins/toolkit/workflows/execute-runner.js` | none | execute run |
| `Doc debt:` | `plugins/toolkit/workflows/execute-runner.js` | `plugins/toolkit/workflows/execute-runner.js` | none | execute run |
| `Remember:` | `plugins/toolkit/commands/topic.md`, `plugins/toolkit/scripts/direct-steps.py`, `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/execution-guide/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md`, `plugins/toolkit/skills/red-team/SKILL.md`, `plugins/toolkit/workflows/execute-runner.js` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md`, `plugins/toolkit/scripts/validate-plan.py`, `plugins/toolkit/hooks/remember-guard.sh` | none | execute run |
| `Remember pass owed:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/plan-guide/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/execution-guide/SKILL.md`, `plugins/toolkit/skills/red-team/SKILL.md`, `plugins/toolkit/commands/topic.md`, `plugins/toolkit/scripts/validate-plan.py`, `plugins/toolkit/hooks/remember-guard.sh` | none | execute run |
| `Remember agent failed:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | execute run |
| `shipping record` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/workflows/ship-runner.js` | none | execute run |
| `Resume from journal:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | resume-from-journal | execute run |
| `Execute cap raised:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | execute-cap-raised | execute run |
| `Validation step accepted:` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/scripts/validate-plan.py` | validation-step-accepted | execute run |
| `Seat: worktree` | `plugins/toolkit/skills/execute-flow/SKILL.md` section 2b, on a several-repos note only | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md`, `plugins/toolkit/scripts/ship-opening.py` in several_seat_lines, `plugins/toolkit/hooks/merge-guard.sh`, each on a several-repos note | seat-worktree | seat run and worktree |
| `Seat holder at start:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Worktree install:` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/execution-guide/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/execution-guide/SKILL.md` | none | seat run and worktree |
| `Base branch warning:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run passed:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/doctrine/orchestration.md` | none | seat run and worktree |
| `Seat run blocked:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/execution-guide/SKILL.md` | none | seat run and worktree |
| `Seat run reviewed:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | none | seat run and worktree |
| `Seat run tip:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run base:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run worktree:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run commit:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run restore:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run restored:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run restore failed:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run module restore point:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat run module restored:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat fix:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Seat fix commit:` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/execution-guide/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | seat run and worktree |
| `Seat fix blocked:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md` | none | seat run and worktree |
| `Module checkout:` | `plugins/toolkit/skills/execute-flow/SKILL.md` | `plugins/toolkit/skills/execute-flow/SKILL.md`, `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md`, `plugins/toolkit/hooks/merge-guard.sh` | none | seat run and worktree |
| `Reviewed by user:` | `plugins/toolkit/doctrine/orchestration.md`, `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | reviewed-by-user | ship flow |
| `Thread verdict:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Thread human reply:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/doctrine/orchestration.md` | none | ship flow |
| `Pushed back:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Review refused:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Post-merge state:` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md` | `plugins/toolkit/skills/plan-guide/SKILL.md` | ship-post-merge-state | ship flow |
| `Post-merge run:` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/plan-guide/SKILL.md` | none | ship flow |
| `Post-merge skipped:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Post-merge none:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup ran:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup skipped:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup stayed:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup failed:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup not run:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup remote:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Cleanup holders:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Carried fix:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/scripts/validate-plan.py` | none | ship flow |
| `Carried test dirs:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Carried verify:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Carried validation:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/scripts/validate-plan.py` | none | ship flow |
| `Tag already on origin:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md` | none | ship flow |
| `Closing step owed:` | `plugins/toolkit/skills/ship-flow/SKILL.md` | `plugins/toolkit/skills/plan-guide/SKILL.md` | none | ship flow |
| `Closing step done:` | `plugins/toolkit/skills/plan-guide/SKILL.md` | `plugins/toolkit/skills/plan-guide/SKILL.md` | none | ship flow |
| `Ticket closed:` | `plugins/toolkit/skills/plan-guide/SKILL.md` | `plugins/toolkit/skills/plan-guide/SKILL.md` | none | ship flow |
| `Merged:` | `plugins/toolkit/skills/plan-guide/SKILL.md` | `plugins/toolkit/skills/plan-guide/SKILL.md` | none | ship flow |
| `Step skipped:` | `plugins/toolkit/scripts/direct-steps.py` | `plugins/toolkit/skills/ship-flow/SKILL.md` | direct-step | straight to execute |
| `Validation deferred:` | `plugins/toolkit/scripts/direct-steps.py` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/skills/execute-flow/SKILL.md` | direct-step | straight to execute |
| `shipping record` | `plugins/toolkit/skills/execution-guide/SKILL.md` | `plugins/toolkit/skills/ship-flow/SKILL.md`, `plugins/toolkit/workflows/ship-runner.js` | none | straight to execute |

Some lines carry no label, so they have no row. Execute-flow section 6 copies runner fields such as blocked reasons, panel entries and diff hashes as plain lines, and a blocked run's section 7 writes one line that names its remember material file. Both move with `execute run`. Ship-flow section 8 writes the commit sha, each fix sha, the merge sha, the tag and the threads lists as plain lines, which move with `ship flow`, and the commit sha line records the same event as the `ship-commit` fact. The `Carried test dirs:` row's writer, ship-flow section 8, writes one line per `testFixes` entry of the runner result.

The step states and changed files of a straight to execute note are facts that `direct-steps.py` writes and reads. The seat run re-owes `build`, and each of `tests`, `red team` and `docs` that was done, by writing `reopened` facts through `direct-steps.py`, and any other step the user skipped stays skipped. The script refuses a note started on an older toolkit version. For `Step skipped:` and `Validation deferred:` it writes the note line before the fact, so the line that holds the ship flow's seat cap is never missing while the fact says deferred.

## Shipping records

A shipping record is the staging list, the commit message and a hash, under Plan Changes During Execution. Execute-flow section 7 writes it and a section 8 fix capture replaces it. The straight to execute closing record of execution-guide appends one record per capture, and readers take the latest. Ship-flow section 4 reads the latest record, and the merge gate in `workflows/ship-runner.js` reads its paths beside the files of every record commit.

The defined count rule is to append one shipping record per capture, where the latest record is current and every record is kept. The ship flow's readers take the latest record, so the rule holds for them.

Open item: execute-flow sections 7 and 8 append one record per capture with the task in their row's Moves with cell, `execute run`. Until that task lands, an execute run's note holds one record.

## Outside writer's lines

An outside writer's line is a note line or summary that a tool outside the toolkit writes, which a flow reads as text because that writer records no fact. The one such line is the `start-work:` summary. When an outside launcher moves an approved note, one whose `approved` key is set, to `status: in-progress`, it appends a `sessions` entry whose summary begins `start-work:`. `note-record.py outcome` prints `START_WORK <date>` for that entry when no flow-outcome fact for the plan is dated on or after the entry. Execute-flow section 1 then starts a fresh run, as it does on `status: approved`. When a fact is dated on or after the entry, the note routes by the fact.

`scripts/note-record.py placeholder`, which `scripts/worker-spawn.sh` runs before it starts a worker session, writes a placeholder entry whose summary is `<name>: in progress` under the note's lock. A worker that died or never started can leave it behind, so every reader of the last entry skips it.

## Session summaries

A `sessions` entry summary is text for a person. `note-record.py record` writes it in the same call that puts the flow-outcome fact, and the flows route on that fact. Ship-flow section 7 writes a session entry only so `run-rulings.py` finds the calling session. That entry carries the fixed summary `ship rulings read`, with no table prefix, and writes no fact. The summary prefixes and their flow outcome codes are listed once, in the Summary prefix table of plan-guide § Record the session on the plan, which `verify.sh` holds equal to `FLOW_OUTCOMES` in `scripts/state.py`.

## Outside this list

This list holds only lines under Plan Changes During Execution. `Agreed in the grill:` and `Agreed in the grill check:` open blocks in Current Context, and the repo's reviewer lines (`MR reviewer:`, `MR review comment:`, `MR review bot:`) sit in the repo's own notes and rules, so the list leaves them out and no flow task moves them into a fact. Lines that a flow reads from a project's `CLAUDE.md`, such as `Module install:`, `Module checkout path:`, `Seat run guard:`, `Seat run module sync:` and `Seat run module restore:`, are not note lines. Report and message lines such as `Done:`, `Owed:`, `Evidence:` and `Continuation refused:`, and the evidence note's `Run:` and `Continues:` lines, are not note lines either.

These skills hold the heading Plan Changes During Execution but write no line kind under it:

- `plugins/toolkit/skills/plan-flow/SKILL.md`: creates the section empty, and on a gate approval writes one approval line that carries no label and that no flow reads.
- `plugins/toolkit/skills/wayfinder/SKILL.md`: creates the section empty on the parent note and on each child stub.

## Related docs

- [context-state-file.md](context-state-file.md) for the state file, its kinds and the dual-write sites.
- [context-plan-note-section-checks.md](context-plan-note-section-checks.md) for how the validator and hooks read a line inside a note section.
- [context-ship-flow-constraints.md](context-ship-flow-constraints.md) for the ship flow's reads of the shipping record.
