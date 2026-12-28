---
title: Workflow run ids are state facts
summary: The run id and script path of a plan's execute, seat and plan flow workflow runs live as a workflow-run fact that one script writes, and no scratchpad run id file holds them.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-28
---

# 0046. Workflow run ids are state facts

Date: 2026-12-28

Status: Accepted

## Context

The execute flow, the seat run and the plan flow each wrote their workflow run id, with the script path, to a run id file in the session's scratchpad, and a model read the file back to resume a run, to write the review marker and to attach the run id to an outcome. A scratchpad belongs to one session, and a lead often removes a worker session before its run is resumed, so the run id was lost with that session, and every read of it went through a model.

## Decision

The run id and script path of a plan's execute, seat and plan flow workflow runs live as a `workflow-run` fact that one script writes, and no scratchpad run id file holds them.

- The fact is plan-scoped, keyed by `family`, which is `execute`, `seat` or `plan-flow`, with `run_id`, `script`, an optional `note_sha` and an optional `script_sha`, and carries the writing session from the environment.
- `run-files.py record` is its one writer, and `state.py put` refuses the kind from the command line. `run-files.py clear` withdraws it before a fresh launch. Flows read it through `run-files.py show`, and `note-record.py record` reads it in process to attach a run id, so a change to how `show` picks a fact must also change `note-record.py`.
- `script` holds the family's runner as the workflow name, such as `toolkit:execute-runner`, the word `replay` for an execute continuation, or an absolute path to the runner file in the plugin root's or the repo's workflows folder or, as a byte copy of the plugin-root runner, in the caller's scratchpad, with its sha256 in `script_sha`. `run-files.py record` refuses any other script, and `show` prints `STALE_SCRIPT` with no script when the stored one no longer passes that rule or its file changed.
- `run-files.py` also names and checks the plan flow's args file and the seat run's return file, which stay scratchpad files that the model writes.

## Rationale

A fact survives a removed worker and a new session in the same worktree, and a script reads it, while a run id kept in a scratchpad file is lost with the session that wrote it and is read back by a model.

## Alternatives weighed

- Keep the run id files with names a script makes. The id is still lost with the session that wrote it.
- Write both the file and the fact. Two copies can disagree, and every reader needs a rule for which one wins.
- Put the run id only on the flow-outcome fact. The plan flow records no flow outcome, and an outcome holds no script path, which a resume needs to launch the same runner.

## Consequences

- A fresh session in the same worktree reads the run through `show` from any session and any folder, and continues a blocked or adjudicating run by the routes that need only the run id.
- `note-record.py record` attaches a run id to an outcome only from a fact whose state row comes after the family's latest finished outcome, compared by row id, because `at` holds whole seconds.
- `resumeFromRunId` stays same-session: a flow passes it only for a run that `show` prints under its own session id.
- A name launch records the workflow name, and the resume launches by that name.
- The red-team slice marker and gitlab-mr-review's run file keep their files, because neither run has a plan.
- A journal resume of a run from a removed session still falls to a fresh run.
- [scripts.md](../scripts.md#run-filespy) holds the script's codes, and [context-state-file.md](../context/context-state-file.md) the kind.
