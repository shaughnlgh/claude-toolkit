---
title: Held findings settle by ruling
summary: A confirmed finding that outlives its one fix round is held instead of halting the execute run, and a run-ruling fact recorded by the worker's lead or on the user's words settles it in execute-flow section 8.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-18
---

# 0037. Held findings settle by ruling

Date: 2026-12-18

Status: Accepted

## Context

A confirmed finding at or above the fix bar that was still open after its one fix round halted the execute run with the step-back sentence. The halt skipped the doc pass, the final validation and the remember pass, and section 8 does not run on a blocked run, so the only exits were a journal resume of several runner hours or a fresh run that could halt at the same place. A lead's ruling on the finding had no path into the flow.

## Decision

- The runner holds such a finding instead of halting. It returns it in `held`, records a `Finding held:` line with the score, final score, bar and step-back sentence, and still runs the cold read, the doc pass, the final validation and the remember pass. A dead or blocked fix stage still halts.
- One state kind, `run-ruling`, records a ruling on one held finding of one run: `did-not-matter`, `intentional`, or `for-the-pr` with the ruler's direction text. The lead writes its own ruling as a script row, and the user's words go in as a person row. Both rows carry the session from the environment.
- `run-rulings.py read` is the one reader, run by execute-flow section 8 and, with `--key`, by ship-flow section 7. It settles only open `Finding held:` keys, takes the lead from the worker's own worker entry and its lead chain, refuses a row stamped with the reading worker's own session, and in a session that is not a worker accepts only a person row that the reading session wrote.
- Section 8 records each settled finding with who ruled. A runner held entry waits only for a ruling and never stops the section 8 fix round of other findings. `validate-plan.py` refuses an `execute-flow finished:` summary while a held finding is open, and the ship opening refuses the note with `HELD_OPEN`.
- A for-the-pr direction reaches the ship run's carried fix, which may then change any of the plan's paths and blocks on any other path.
- A ruling grants no merge, raises no cap, settles no blocked reason or Validation Step, and spends no fix round or journal resume.

## Rationale

A halt leaves only a resume of hours or a fresh run, while a hold finishes the run and a ruling settles it in minutes, with no bar lowered and no fix round added. The evidence is the build that halted half a day on one finding at final score 0.60 and needed a design change in code to move on, recorded on that plan's brief.

## Alternatives weighed

- Keep the halt and add a ruling with a journal resume cut after the fix stage. It costs a resume of hours on every halt and cannot reach a run begun on the old runner.
- Note lines only, with no state kind. Any session that writes the note could then settle a finding, and nothing ties a ruling to its ruler.
- A by-user row alone. It leaves the lead, which judges the worker's run, no way to settle what it can decide.

## Consequences

- No cap applies to held entries. A high held count, or many on one file, tells the lead that the approach is off.
- The doc pass and remember pass run before a section 8 fix or the ship run's carried fix, so the fix brief tells the fixer to update each repo doc line its change makes stale.
- A run that began on the old runner returns no `held` key and keeps the halt, which a journal resume or a fresh run settles.
- A session that sets another session's id in its environment can still write a row stamped as that session, as with every person kind, so the stamp makes a forged ruling an explicit act.
- [context-execute-flow-adjudication.md](../context/context-execute-flow-adjudication.md) holds the section 8 rules and [context-state-file.md](../context/context-state-file.md) the kind.
