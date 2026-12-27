---
title: The plan note shows a status block printed from the state file
summary: A script prints the state file's facts for a plan into a read-only Run status block in the plan note, under its own heading before Plan Changes During Execution, with a stored hash that names a hand edit, and nothing reads the block back as a record.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-27
---

# 0044. The plan note shows a status block printed from the state file

Date: 2026-12-27

Status: Accepted

## Context

Run facts live in the state file, one per machine ([0031](0031-run-state-in-one-local-state-file.md)), and the plan note keeps the prose. A person who opens the note cannot see those facts without running a command, while the note is where a person reads where a plan stands. Every line under Plan Changes During Execution has a reader that parses it, so a printed fact placed there would be counted as a note line.

## Decision

- `scripts/note-record.py` prints a generated, read-only block into the plan note from the state file. Its `record` call prints it with every flow outcome it records, and its `print` call prints it alone. The rest of the note stays editable by hand.
- The block sits under its own `## Run status` heading, directly before `## Plan Changes During Execution`, so no reader of that section counts a printed line.
- The block's first line says where the plan stands in plain words, from the latest flow-outcome fact and its date. Each other line shows the latest value of one plan-scoped fact kind as its label and fields, printed generically from the kinds list, and never as raw JSON. It prints no session id.
- A hash marker stores the sha256 of the printed lines. `validate-plan.py` names a block that differs from its hash in a `FINDING:` line and does not refuse the note. The next record or print writes the block again.
- The block shows only the facts of the machine that printed it. A machine with no fact for the plan leaves an existing block untouched and says so, and a fresh machine prints the block on its first fact.
- No script, hook or prompt reads the block's text back as a record, and `verify.sh` keeps the block markers in `validate-plan.py` and the tests.

## Rationale

Each run fact keeps one source, the state file, while the note stays readable to a person. A stored hash lets a hand edit be named and replaced without guessing which text the person meant.

## Alternatives weighed

- No block, with the facts readable only by command. The note would no longer show where a plan stands.
- A block inside Plan Changes During Execution. Every line reader of that section would have to skip it.
- Refusing every write after a hand edit. One stray edit would stop every flow on the note until a person repaired it.

## Consequences

- A note written by an older toolkit version has no block and validates as before, and the first script write adds the block.
- A model that rewrites the whole note can change or drop the block. `validate-plan.py` names the change, and the next record or print restores it, placing a dropped heading again before Plan Changes During Execution.
- A second machine shows a block from its own facts only, and the opening marker says the block comes from this machine's state file.
- [context-plan-note-section-checks.md](../context/context-plan-note-section-checks.md) holds the section rules, and [scripts.md](../scripts.md#note-recordpy) the block format.
