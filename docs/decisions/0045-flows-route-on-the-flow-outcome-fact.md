---
title: Flows route on the flow-outcome fact
summary: The flows decide where a run resumes from the latest flow-outcome fact, which one script writes together with the sessions entry summary and the updated stamp, and the summary text is for a reader only, except the declared start-work line of an outside launcher.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-27
---

# 0045. Flows route on the flow-outcome fact

Date: 2026-12-27

Status: Accepted

Amends [0034](0034-ship-opening-reads-facts-and-checks-worktrees.md).

## Context

Each flow wrote a session summary that began with a fixed prefix, and a flow outcome rule put the matching `flow-outcome` fact before the summary was written by hand. Execute-flow section 1, `run-rulings.py` and the execution guide routed on the summary prefix, read back by a model, while the ship opening compared the summary with the fact and refused on a mismatch. Each outcome was written twice, and two readers could disagree on where a run stands. One read, the seat cap's stop at the commit, used detail finer than a code.

## Decision

- `scripts/note-record.py record` is the one writer of a flow outcome. It puts the `flow-outcome` fact, then writes the sessions entry summary, the `updated` stamp, the Run status block and the step's lines in one note write. A summary that begins with a flow outcome prefix is never written by Edit.
- Every routing read takes the latest flow-outcome fact. Execute-flow section 1 reads it through `note-record.py outcome`, the ship opening and `run-rulings.py` read it from the state file, and no reader routes on a summary.
- The summary prefix `ship-flow stopped: at commit` maps to its own code, `ship-stopped-at-commit`, so the one read finer than a code becomes a code. The ship opening and the seat route accept it as they accept `ship-stopped`.
- The `start-work:` summary stays the one summary section 1 reads as text, declared as an interface: an outside launcher that moves an approved note to in-progress appends a sessions entry whose summary begins `start-work:`. The read fails closed: when a flow-outcome fact for the plan is dated on or after that entry, section 1 routes by the fact.
- `note-record.py outcome` and the ship opening read the last summary only to stop with `SUMMARY_DIFFERS` when its prefix maps to another code than the latest fact, and never to route.
- The ship opening drops `SUMMARY_UNKNOWN`, `FACT_MISMATCH` and the record command it handed over. Its route check runs first, so a straight to execute note with no fact still gets `CLOSING_OWED`.
- No fact is recovered only on typed words. A reader with no fact quotes the causes in `NO_FACT_CAUSES` in `state.py`, and when the lead or the user says in typed words that a session skipped the record, the session that owns the step runs `note-record.py record` with the summary the step meant to write. No model records a fact on its own reading of a summary.
- A run recorded by the released version continues on that version, by [0032](0032-one-release-and-no-reader-for-old-run-state.md). A run continues on the machine that recorded it, because run facts are one machine's facts under [0031](0031-run-state-in-one-local-state-file.md).

## Rationale

A summary matched by prefix is read back by a model and was written twice, so one source decides and one script call writes both copies together. A stop on a summary that differs from the fact keeps a reader from routing on a stale fact after a summary was written by hand.

## Alternatives weighed

- Keeping the dual write with a check. Two writes remain, and every reader still needs the check.
- Facts with no summary text. A person reading the note would lose the one-line outcome of each session.
- A script call required of outside launchers. It puts a toolkit command on every outside tool, which the declared `start-work:` line avoids for now.

## Consequences

- A second machine finds no fact: execute-flow section 1 gets `NONE`, the ship opening `FACT_MISSING` and `run-rulings.py` `NO_OUTCOME`, each quoting the causes.
- A summary that a session writes by Edit leaves no fact, and the next reader stops with the skipped-record cause named, or with `SUMMARY_DIFFERS` when an older fact exists.
- A summary that holds a double quote, a single quote or a backslash is refused, and the flow rewords it.
- The flow-outcome dual-write rows leave [context-state-file.md](../context/context-state-file.md), and [scripts.md](../scripts.md#note-recordpy) holds the script's codes.
