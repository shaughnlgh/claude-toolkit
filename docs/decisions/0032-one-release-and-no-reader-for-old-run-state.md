---
title: One release and no reader for old run state
summary: The move of run state into the state file lands on one shared branch and ships as one new major version, and that version reads no run state from old notes.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-11
---

# 0032. One release and no reader for old run state

Date: 2026-12-11

Status: Accepted

## Context

Moving run state from notes and scratchpads into the state file ([0031](0031-run-state-in-one-local-state-file.md)) takes several pieces of work: the state file core, then the move of each kind of note line and scratchpad file. A release between two of those pieces would ship flows that keep some run facts in notes and some in the state file, and a flow that reads both forms for one event can disagree with itself.

## Decision

- Every piece of the move merges into one shared branch, and the toolkit ships it as one new major version.
- The new version reads no run state from old notes. It has no import command and no code that reads both a note line and a fact.
- Until the piece that moves a note line kind merges, the flows keep reading that note line, and no flow reads a note line and a fact for the same event.
- Fixes that touch the run state the move changes wait for the new version.

## Alternatives weighed

- Six released slices. Each release would carry a reader for both forms of the facts it moves, or break the runs in flight.
- A one-time import command. It parses prose lines into facts once, so a line a person typed with a typo becomes a fact, and the command is code that runs once and stays.
- A version that reads both forms. It doubles every reader and leaves no point at which the note lines stop counting.

## Consequences

- A run in flight when the user updates keeps its run facts in note lines the new version does not read, so it is finished before the update or started again after it.
- The fixes that wait ship later than they would on their own.
- Decision record numbers, `verify.sh`, `VERIFY.md` and the docs index are shared by every piece on the branch, so each piece takes its decision record number when it writes the file, and `verify.sh` fails on a shared number.
