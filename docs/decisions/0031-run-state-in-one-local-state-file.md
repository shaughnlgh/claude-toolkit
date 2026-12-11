---
title: Run state in one local state file
summary: Run facts live in one SQLite file per machine, outside any synced folder, that only scripts and hooks write through state.py, and notes keep the prose.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-11
---

# 0031. Run state in one local state file

Date: 2026-12-11

Status: Accepted

## Context

The flows keep the facts of a run as lines in plan notes and as files in session scratchpads: worker entries, run options, seat holders, session summaries and the lines a person types, such as `Reviewed by user:`. Skills read and write those lines in prose, so a model reads a typo as a fact, and every flow carries the text that says where each line lives and what form it takes. The notes sit in a vault that a sync service copies on its own schedule.

## Decision

- Run facts live in one SQLite file per machine, `<Claude config dir>/toolkit/state.db`, where the Claude config dir is `CLAUDE_CONFIG_DIR`, else `~/.claude`. One file serves every session and every repo on the machine.
- Only scripts and hooks write the file, through `scripts/state.py`. Notes keep the prose.
- The file sits outside any synced folder, because WAL mode needs every writer on one host and a local disk. `state.py` refuses a state folder inside the vault. `TOOLKIT_STATE_DIR` overrides the folder for tests only.
- There is no automatic backup apart from the pre-upgrade snapshot in the state folder. `state.py backup --to <folder>` writes a consistent copy through the SQLite online backup API, never a raw file copy, and refuses a target inside the state folder.
- The file uses the Python standard library `sqlite3` module and adds no dependency. The floors are Python 3.9 and SQLite 3.35.0, and `state.py check-env` and setup check 5 prove them.
- A full-text search index for topic recall is not part of the state file. It is its own file beside it, because a reindex would make run-fact writers queue behind it, it would bloat the state file's backups, and it can be rebuilt from the notes.

The layout and its rules are in [context-state-file.md](../context/context-state-file.md) and [0033](0033-run-facts-append-only-with-checked-kinds.md).

## Alternatives weighed

- Tighter prose in the notes. A model still reads a typo as a fact, and the forms stay spread across skill text.
- A server such as Redis, Postgres or Elastic. Every user would install and run it for a toolkit that runs in a terminal session.
- A shared store across machines. It needs a server or a synced file, and WAL mode does not hold on a synced disk.

## Consequences

- A typo in a fact is refused by a script with a code, not read by a model.
- The run facts of one machine stay on that machine. A user who works on two machines has two state files.
- The user runs `state.py backup` to keep a copy in a synced folder, and setup says no backup exists outside the state folder until the user runs it.
- A Claude config dir on a synced or network disk passes the vault check, so the config dir must be on a local disk.
