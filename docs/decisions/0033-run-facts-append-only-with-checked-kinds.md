---
title: Run facts append-only with checked kinds
summary: Run facts go into one append-only table checked against one list of fact kinds in code, a fact is never updated or deleted except by the prune the user runs for closed plans, and a recorded permission or the user's recorded words are never a permission source.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-11
---

# 0033. Run facts append-only with checked kinds

Date: 2026-12-11

Status: Accepted

## Context

The state file ([0031](0031-run-state-in-one-local-state-file.md)) holds every kind of run fact that the later pieces of the move bring in, so its layout has to hold kinds that do not exist yet. Today a person types lines such as `Reviewed by user: <sha>` or `Execute cap raised: <reason>` into a note, and a model reads a typo in one as a fact. A session that compacts or ends loses what it held in context, so the history of a run has to survive in the file.

## Decision

- Run facts go into one `facts` table. Each row is checked against the `KINDS` list in `scripts/state.py`, the one checked list of fact kinds. Each kind names its writers (a script, a hook or a person), its plan scope, its repo scope, its key fields and its version. A value with an unknown or missing field, a wrong type or a scope outside the kind's is refused with a code that names the expected form.
- A fact is never updated or deleted. Two triggers refuse both. A withdrawn fact is a new row that says so, the latest-value view honours it, and a reader asks for the latest value or the whole history by a flag.
- Prune is the one exception. The user runs `state.py prune --plan <slug>`, and it deletes only a plan whose latest `plan-closed` fact stands. Nothing prunes on its own.
- Each kind carries its own version number, and each fact stores the version it was written with. A reader states the versions it accepts, and the status line counts the facts it left out. A new version of a kind is a change to the list with a suite case, never a layout migration.
- A record of a permission or of the user's words is never a permission source. No script reads `merge-permission-recorded` as a grant, and the merge guard takes the grant only from the lead's spawn call ([0028](0028-merge-grant-comes-from-the-leads-spawn-call.md)). The lead records a person kind only on the user's own typed words in the lead's session, and a worker never records one.
- The state file is a log with lookups and never a scheduler. No script reads it to decide on its own what runs next without a caller asking, and nothing polls it. It records only what Claude Code cannot tell a script, so session liveness comes from the agents list. The end state is a fixed runner that drives the steps and calls the model only for judgement, with the state file as that runner's journal.

## Alternatives weighed

- One typed table per fact kind. Every new kind would be a layout migration, and every later piece would change the layout.
- A key-value table that is updated in place. It keeps no history across compactions and session changes, and the last writer silently replaces the value before it.
- Unchecked free-text facts. A typo is stored and read as a fact, as it is in a note line today.

## Consequences

- One table keeps every later piece of work off the layout: it adds its kinds to the list with its own suite cases.
- The file grows until the user prunes closed plans.
- A reader that keeps the default accepted versions stops seeing a kind's older facts once the kind moves on, and the change that bumps a kind updates its readers.
- The `--writer` flag is a declaration, not proof of who called, so the kinds list stops a typo or a wrong kind, not a caller that lies, and no kind grants anything.
