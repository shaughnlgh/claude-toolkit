---
title: Planning scripts
summary: How plan-naming.py and plan-note.py split the planning side between script and judgement, the branch rule and an unreachable origin, the untrusted result boundary, heading demotion, when a run summary stops the flow and when it falls back to a session-written result file, the status and path boundary of the writing subcommands, and why the plan note is rendered from the runtime's run summary.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-28
source_refs:
  - plugins/toolkit/scripts/plan-naming.py
  - plugins/toolkit/scripts/plan-note.py
---
<!-- managed-by: toolkit -->

# Planning scripts

`scripts/plan-naming.py` holds the ticket and naming rules, and `scripts/plan-note.py` holds the plan flow's args file, the creating path for plan notes and wayfinder child stubs, the result-to-note mapping and the gate. The subcommands, their outcome codes and their output lines are in [scripts.md](../scripts.md#plan-namingpy) and [scripts.md](../scripts.md#plan-notepy).

## Script and judgement

The scripts hold every rule that gives one answer from its inputs: the tracker and its option order, ticket value normalisation, plan name derivation with the vault-wide uniqueness check, the branch rule, the args file, the launch path, the note frontmatter and headings, the mapping of result keys to headings, and the gate verdict. The skills keep the rest.

- The ticket value precedence stays a reading. The session passes the ticket the brief names, else the expedition work note's `ticket` inside an expedition, else the answer to the ticket question, because which ticket a brief names is a reading of its text. `fill` refuses a value that differs from a ticket the note already holds, which catches a misreading on a note that holds one.
- The ticket draft, judging a search hit and the create confirmation stay with the model and the user. Only the user's yes creates a ticket.
- Approval stays with people and the session. On `GATE_APPROVE` the session writes `status: approved`, the approved date, the session summary and the `Approved by the approveIf judge` line in one changed-lines write, because the user's own `approveIf` sentence is the documented gate. Every other approval is the user's typed word or a lead's under a grant, and only the lead writes `approved_by`.
- The session entry stays the plan-guide vault edit wrapper, because `note-record.py record` takes only a summary with a flow outcome prefix. The scripts write no session entry, so a wayfinder child stub starts with a blank `sessions:` list.

## Branch rule

`plan-naming.py branch` holds one branch rule that applies the git-safety branch shape and the ref-name rule in a fixed order:

1. A given branch that fails the ref rule becomes `feat/<planName>`.
2. With `--keep-existing`, a branch that exists locally stays as it is, then a branch that exists on origin stays as it is, then an origin that does not answer gives `ORIGIN_UNREACHABLE`.
3. Without `--keep-existing`, a given branch that fails the branch shape becomes `feat/<planName>`.
4. Any other given branch takes the ticket after the type prefix. With no given branch, the derived branch is `<type>/<ticket>-<slug>`.
5. A branch that still fails the ref rule becomes `feat/<planName>`.

Each `feat/<planName>` replacement takes the ticket after the type prefix as step 4 does, so a replaced branch never loses its ticket.

`ORIGIN_UNREACHABLE` never reads as a missing branch. The branch stays as given and no ticket is inserted, because inserting one into a branch that exists on origin would fork the work onto a second branch. `fill` keeps the note's branch on that code and prints the origin notice, so the user can rerun `fill` or edit the branch once the remote answers. The origin read has a time bound and git never prompts for credentials, so a host that asks for them ends in the same code, with git's reason on the `note:` line. A repo with no origin remote reads the branch as absent. The read takes the URL `git remote get-url origin` prints and runs `git ls-remote` on it from outside the repo, so the repo's own git config, such as `core.sshCommand`, an upload-pack command or a credential helper, runs no command on a call that a setup allow rule lets through with no prompt. The ref rule is `worktree-fact.py`'s own `ref_ok`, so a branch the script prints passes the check that the worktree readying applies.

## Untrusted result

The plan-builder result is model output wherever it is read from, the run summary or the fallback file. `fill` checks its shape, builds no command line from it, and writes no result text to the frontmatter without the frontmatter value check, which takes one line of plain text with no control character that does not start with a YAML indicator and holds no `: ` or ` #` and does not end with `:`, so a YAML reader reads it as one string. A related topic that fails the check is dropped with a notice, and a branch that fails it refuses the call. `new` applies the same check to every value it writes, `--repo` included. `fill` then checks the rendered note against `validate-plan.py`'s text checks and writes nothing on `RENDER_INVALID`.

## Heading demotion

`validate-plan.py` `section()` ends a section at the next `## ` line, and real plan-builder results hold `## ` sub-headings in Current Context and `# ` comment lines inside code blocks. Rendering keeps every fenced line and every `# ` line verbatim, demotes an unfenced `## ` line to `### ` with the `heading demoted` notice, and closes a fence left open with the `fence closed` notice. It never refuses on a heading.

## Summary and fallback

`fill` and `gate` read the result from the run summary first, and sort every summary they do not use into one of two groups.

- A summary that names another run stops the flow with `SUMMARY_REFUSED`: a script file other than `plan-builder.js`, two summaries that carry the run id, a path outside the summary layout, or a status other than `completed` on a summary of this launch. Filling from it would write another plan's text.
- A summary that is missing or has no recorded launch to check it against (`SUMMARY_MISSING`), lacks a field the subcommand reads (`SUMMARY_SHAPE`), or belongs to an earlier launch of the same run id (`SUMMARY_STALE`) takes the fallback. A launch that resumes a run keeps its run id, so until the resumed run ends the summary at that id still holds the earlier launch's result. The flow reads once more after a short wait, then the session Writes the plan name and the result to the path `run-files.py`'s plan-flow `result` kind names, runs the call with `--result`, and states the code in the flow's report.

On both paths the result must belong to the note's plan before any write. The args file must name the note's plan and the fallback file's `planName` must equal the note's plan, else the call prints `PLAN_MISMATCH` and writes nothing. A summary whose recorded args differ from the args file that `plan-note.py args` wrote prints `SUMMARY_STALE` naming `other args`, which takes the fallback above, so the session's own result fills the note, never that summary.

## Status and path boundary

`args`, `new`, `fill` and `gate` write files. Each checks its file paths before any write to the vault or a scratchpad: a note path must sit under the notes root's `Projects` folder, and any other file path inside the caller's own scratchpad. `args` writes only the args file in that scratchpad, and runs only the plugin's own `resolve-models.sh`, never a copy inside `--repo-root`, because a setup allow rule runs it with no prompt. `new` creates a note only where no file sits and refuses a plan name any plan note in the vault holds. It locks the plan name before that check and holds the lock until it exits, so two `new` calls for one name on one machine cannot both create a note. `fill` and `gate` take only a note at status `planning` or `review`, lock the note before they read it, and write only through `note-record.py`'s note write, which writes nothing when the note changed since the read. `gate` changes only the `status:` and `updated:` lines, and only to `review`. No subcommand writes `status: approved`, an approved date or `approved_by`, so a setup allow rule on any of them grants no approval.

## Why the note is rendered from the run summary

The workflow runtime already writes the full result and the launch's args to its run summary when a run ends, so `fill` reads the result from there and no agent or session retypes it. The `planName` check reads the recorded args, which the runtime wrote, not the model. Weighed against it: the session retyping the whole note as before, which costs a full rewrite per plan and lets a paraphrase through, the session writing the result file on every run, which is kept as the fallback when the summary is missing, lacks a field or belongs to an earlier launch, and an extra runner agent that retypes the result, because a workflow script has no file call of its own and the planner agent is read-only, which saves nothing over the session's own write. Known limit: the run summary is an undocumented runtime format whose shape already varies, so a format change sends every run to the fallback until `plan-note.py` reads the new shape.
