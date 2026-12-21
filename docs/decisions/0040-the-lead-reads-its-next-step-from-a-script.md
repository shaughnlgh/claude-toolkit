---
title: The lead reads its next step from a script
summary: The lead's outcome tables for spawn, wake, watch, status, adopt and removal live in one advice-only script, lead-next.py, that reads worker facts through worker-records.py and never starts, stops, removes, merges or grants, and brief-items.py writes the brief note's Items lines with the worker field from the worker records.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-21
---

# 0040. The lead reads its next step from a script

Date: 2026-12-21

Status: Accepted

Amends [0015](0015-lead-and-worker-sessions.md) and [0027](0027-brief-note-is-the-leads-desk.md): the lead's outcome tables move from the orchestration doctrine into `scripts/lead-next.py`, and the lead writes Items lines of its brief note through `scripts/brief-items.py`.

## Context

The orchestration doctrine held one outcome table per worker script in its Spawn, Ownership and watch, Wake rule, Worker status and Stop and removal bullets. The lead read those tables on every worker event, matched each status line by hand and could match a line wrong or skip one. The lead also typed each Items line of its brief note by hand, worker field included, though the worker records already name the worker. Before this change the five bullets carried about 11 KB of outcome prose.

## Decision

- `lead-next.py advise` reads the status lines of one call of `worker-spawn.sh`, `worker-watch.sh`, `worker-records.py status` or `adopt`, or `worker-remove.sh`, and prints one block per line with the action the lead takes, the condition it holds under and its reason. It reads worker facts only through `worker-records.py status --format json` and never starts, stops, removes, merges or grants.
- For a watch exit it reads Claude Code's background task output file through `--task`. For any other call it reads `<scratchpad>/lead-next.in`, which the lead writes with the Write tool, and deletes that file on every exit.
- `brief-items.py write` writes or replaces one Items line of a brief note atomically, finds the vault root by the rule `vault-fs.sh` uses, and fills the worker field from `worker-records.py status --format json`.
- The five doctrine bullets keep their rules and point at `lead-next.py advise` for the outcomes, and crawl points at `brief-items.py write` for Items lines.

## Alternatives weighed

- One script that reads every fact and the session list and says the whole desk's next step with no input. It needs report summaries that no worker entry records yet.
- A next-step line printed by each worker script. It spreads the table over four scripts and changes their print contract.
- Keeping the prose tables. The lead keeps reading them on every event and keeps matching lines by hand.

## Consequences

- The doctrine keeps the rules and the script keeps the outcome tables. A new or renamed status word needs a table row and a test, and the suite's drift cases fail until it has one.
- The script cannot read a worker's report. Advice that depends on a report states its conditions, sends the lead to the orchestration Seat bullet first for every execute, build and ship worker, names no report summary itself and names the removal last.
- A watch exit costs one Bash call, because the script reads the harness task file. A foreground call costs one Write and one Bash call, and because the script deletes its input file on every exit the call needs no heredoc.
- The closing `lines <n> blocks <n>` line lets the lead see a line it left out of a file it wrote.
- The task file layout belongs to Claude Code and is not documented. If it changes, `--task` refuses with a line that names the Write path, so the lead falls back to one Write per watch exit and loses no event.
- The Seat bullet stays prose until the worker entries record report summaries and a seat flag.
