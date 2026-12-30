---
name: execution-guide
description: >-
  MANDATORY companion for execution work. Invoke when starting to execute an approved
  plan, and when debugging runtime/integration issues or finishing implementation work.
  Contains the execution workflow steps, progress report format, the doc update pass
  (run before declaring any task done), and the runtime-evidence debugging method.
  Also invoke plan-guide at execution start for the plan note spec, status
  lifecycle, and session recording rules. A request naming the execute flow or the
  execute workflow goes to the execute-flow skill, whose runner reads this guide's Doc
  Update Pass. Also invoke when crawl hands off the straight to execute route, or a
  session opens a plan note whose route is `execute`, `direct-drive` or `direct-chain`: the
  Straight to execute section holds its steps, its step facts and its closing record.
---

# Execution Guide

This skill holds the execution-time mechanics. The always-loaded invariants (orchestration rules, execution guardrails, git safety, validation honesty) live in the toolkit's CLAUDE.md doctrine and your global config. The plan note spec, status lifecycle, session recording, and session closure live in the `plan-guide` skill — invoke that too at execution start.

## Execution Workflow

After plan approval and explicit user instruction to execute:

1. Read the approved plan from the vault plan directory.
2. Recall vault topics and repo docs: run `python3 <plugin-root>/scripts/topic-recall.py --repo <repo basename> --repo-root <repo root> <plan name and Objective key terms>`. `<plugin-root>` is `../..` from this skill's base directory when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in this session's context, else the installed root that `jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json` prints. Recall reads the vault topics and the repo's own `docs/` together. Read the top hits of both sources, and validate each before relying on it (topic command, § Freshness and validation). Carry the recalled facts into every worker brief as Known evidence. Keep every worker's Topic note material return for the remember pass.
3. Re-read the relevant docs and project rules.
4. Main chat acts as supervisor only. Delegate all implementation and verification to worker agents. Do not edit implementation files or run implementation commands directly.
5. Prefer the `implementer` subagent for execution work and the `verifier` for completion checks.
6. Break work into bounded delegated tasks that map back to the plan.
7. Inspect worker results against the plan.
8. Check for knock-on impact in the project's high-risk areas.
9. Have workers run relevant verification.
10. If the actual worker model differs from the requested model and that is visible, report it.
11. Report progress and residual risk.
12. When execution surfaces an idea, requirement, or risk that belongs to a different phase of a multi-part effort, write it into the child plan stub that owns it (Open Questions or Current Context) at the moment it surfaces, and say so. Deferred ideas that live only in conversation get lost. Stub edits go through plan-guide's mechanics: atomic vault write, then validate-plan.py on the edited stub.

### Build minimal

The plan says what to build; build the least that satisfies it. The subagent-rules hook injects the write-time rules at spawn, but doctrine itself still does not travel on its own, so pass task-relevant doctrine sections down in every implementation delegation, following the handoff template in `<plugin-root>/doctrine/orchestration.md`: shortest working diff, no unrequested abstractions, reuse before adding, and trace and grep the callers before changing a shared function. Prefer deleting code to adding it. Mark any deliberate shortcut with a greppable `TODO(author):` comment naming the ceiling and the upgrade path. See `<plugin-root>/doctrine/minimalism.md`.

### Progress format

```
### Current step
`<step number and purpose>`

### Files inspected
- `<path>`

### Files changed
- `<path>` — `<what changed>`

### Checks performed
- `<what was verified>`

### Notes
- `<risk, follow-up, or constraint>`
```

## Slice Finalization

When the user signals a completed implementation slice, the `red-team` skill (`<plugin-root>/skills/red-team/SKILL.md`) owns finalization: it recommends the adversarial review, runs it on confirmation, and ends with a commit suggestion. It invokes this skill's Doc Update Pass once, after its fixes, and runs the remember pass once after the doc pass. On a straight to execute note the Straight to execute section below owns that order, and red-team ends after its cold read.

## Doc Update Pass

Treat docs as part of the change, not an afterthought. When implementation changes architecture, conventions, contracts, workflow, OR the set of files / modules / commands / options that a doc enumerates, update the affected docs in the same changeset.

Concrete triggers — if you do any of these, find and update the doc that describes it (this list is illustrative, not exhaustive):

- Add, remove, or rename a file, module, class, or function that appears in a documented file tree, module inventory, or API list.
- Change a command, flag, config key, env var, or default that a doc records.
- Change a public contract, schema, route, event, or naming convention a doc describes.

Catch drift reliably — before declaring a task done:

- Grep the `docs/` tree (and `README`, plus repo-local `CLAUDE.md` / `AGENTS.md` / `.claude/rules/` where present) for the names of the files, symbols, commands, or options you added, removed, or renamed. If a doc references the area you touched, update it in the same changeset.
- If the invalidated doc lives in a distributed rules slice (a config plugin) rather than in this repo, it cannot ride this changeset: raise the change against the config repo in the same working session, and say so in your report — never let a distributed doc drift silently.
- Identify affected docs explicitly; do not assume "code-only" until you have checked.
- If a doc update is genuinely deferred, state the debt explicitly rather than leaving it silent.
- Do not let docs drift behind implementation.

Each project defines its commonly impacted docs and any project-specific doc-update triggers in its `01-project-core.md` / `01-project-details.md` or equivalent. Honor those in addition to the triggers above.

## Straight to execute

Straight to execute builds work that the user chose at `crawl`'s route question to build without a plan first. The plan note is its one record. Its `route` frontmatter value is `execute` (`plan-guide` § Required plan frontmatter). A note whose `route` reads `direct-drive` or `direct-chain` was started on an older toolkit version, and this section does not run it: it finishes on that version or starts again through `crawl` as a new plan note. When the ship flow's `CLOSING_OWED` sends such a note here, or a `route: execute` note that `direct-steps.py` refuses as an older one, the session stops the ship ask and reports the note to the lead, and does not ask the opening again. The route answer is the user's go-ahead for the build, and the note needs no filled Implementation Steps and no approval. This section builds one repo, and a several-repos note goes to the lead to route through plan first. A `build` worker session runs the steps, in the plan's worktree that the lead made. `crawl` section 4 hands off to that worker session, and a lead that opens an `execute` note follows Resume below and runs no step. A session that is not a lead runs the steps itself, as Resume below states. Load `plan-guide` for every note write, write by its atomic write rule, and run `validate-plan.py` after each write, requiring exit 0. The session that runs the steps runs every step through agents and the review workflow. It edits no file itself and starts no worker session for the steps.

### Steps

The steps run in this order. Each runs the pass that already exists, never a shortened version of it.

1. `build`: first, one `toolkit:verifier` runs `git -c core.quotePath=false status --porcelain -uall -- ':(exclude,top).claude/worktrees/'` and returns the output verbatim. When it lists any path, name each path and stop until the user commits it or sets it aside, because the closing record stages every changed path in the tree. Then run the git-safety branch check, which creates the work branch before the first edit when HEAD is the base or a detached tag. When HEAD is on any other branch, ask no question if the note already records `branch`, HEAD is on that branch and `pwd -P` sits under `<main>/.claude/worktrees/`, as it does in the worktree the lead readied for a `build` worker session. Otherwise name that branch and ask the lead in one question whether to build on it or on a fresh branch from the base, which the build stops for too, because the ship flow ships the whole branch. Record the branch the build runs on as the note's `branch`. When `pwd -P` sits under `<main>/.claude/worktrees/`, run the repo's install step there, because a fresh worktree holds only tracked files. Take its command from the `install:` record of the `ready` call that execute-flow section 1's install after a re-entry runs, with `<path>` the `<main>/.claude/worktrees/<dir>` prefix of `pwd -P` and no `--vault-root`, so `ready` reads the vault config. Any code but REUSE stops the build with the outcome line, and `install: none` means the repo has no install step. Run the command through one agent before the implementer, record its `Worktree install:` line under Plan Changes During Execution, and stop on a failed install. Skip it when the note already holds a `Worktree install:` line. Never use a symlink or a copy from the main checkout. The session that runs the steps opens no worktree itself, because the lead opens the worktree of a `build` worker session before its start. Then delegate the change to one `toolkit:implementer` with the brief, the crawl's evidence from the note, and the Build minimal rules above. Under `tests: required` the brief tells it to follow the `test-first` skill (`<plugin-root>/skills/test-first/SKILL.md`). Under `tests: manual` it adds no test. When `pwd -P` sits under `<main>/.claude/worktrees/`, the brief also tells it to run no command that the repo's rules run only from the main checkout, and to skip the `test-first` red run of such a command, because the deferred steps run it on the seat.
2. `tests`: one `toolkit:verifier` runs the test command that the repo's rules or README name, with stdin from `/dev/null`, and returns the command, its exit code and each failing name. When the repo names no test command, record the `tests` step done with the evidence `the repo names no test command`. When the build runs in a worktree (`pwd -P` under `<main>/.claude/worktrees/`) and the repo's rules run its test command only from the main checkout, record `Validation deferred: tests (needs the seat)` in place of running it.
3. `red team`: load the `red-team` skill (`<plugin-root>/skills/red-team/SKILL.md`) and run its steps 2 to 6: the review, its one fix round and the cold read. The route answer is the confirmation that its step 1 requires. Its steps 7, 7b and 8 do not run inside this step. Print in plain text what its step 8 report would carry: each `dead` dimension, the `preExisting` entries, the `dropped` count and reasons, the nits that `nits: skip` leaves, and the residual-risk line. A non-empty `dead` fails the step, because a dimension whose reviewer died did not review the slice.
4. `check`: under `e2e: required`, one `toolkit:browser-driver` checks the change against the running local stack and returns what it saw. Under `e2e: required` in a worktree, record `Validation deferred: check (needs the seat)` in place of the browser check. Under `e2e: skip`, the build worker asks nobody for a result of the `check` step. It records `Step skipped: check (e2e: skip)` and goes on, and the lead shows the skip in the item's state line of the brief note, because the user does no manual validation.
5. `docs`: the Doc Update Pass above, once, through one `toolkit:implementer`, as `red-team` step 7 runs it.
6. `remember`: the remember pass as `red-team` step 7b runs it, once, with the cumulative diff recaptured by that skill's step 2 method and its `Remember:` line recorded under Plan Changes During Execution.

### Step lines

The state of each step is one `direct-step` fact, written as soon as the state is known, with one `python3 -I <plugin-root>/scripts/direct-steps.py put --note '<plan note path>' --plan '<planName>' --scratchpad '<scratchpad>' --step '<step>' --state <state>` call, the evidence or the user's words first written to `<scratchpad>/direct-step-text-<planName>.md` with the Write tool:

    --state done       the text file holds <evidence>
    --state skipped    the text file holds the user's words
    --state skipped    --step check --e2e-skip, no text file
    --state later      the text file holds the user's words
    --state deferred   --step tests or check, no text file

Recording `Validation deferred:` or `Step skipped:` anywhere in Straight to execute means this call, which writes those lines and the `Remember: skipped by the user:` line itself, and the Run status block shows every step. Never write a step line by hand.

After each step whose agents change the tree, write each path they returned to `<scratchpad>/direct-step-paths-<planName>.md`, one per line, and run `put` with `--paths`.

`<step>` is `build`, `tests`, `red team`, `check`, `docs` or `remember`. `<evidence>` is one line: the changed file count for `build`, the command and its exit code for `tests`, the panel, the diff hash and the count of fixed findings for `red team`, the browser result for `check`, the docs changed or `no doc needed` for `docs`, and the `Remember:` line for `remember`. A step with no fact is owed, and its latest fact is its state. Only the user's typed words skip a step or move it to later, and the text file holds them, except that the run option `e2e: skip` skips `check` with the call shown above. The lead never skips, drops or reorders a step on its own judgment. A step that fails gets no fact and stays owed. A step that `direct-steps.py read` prints on its `Deferred to the seat:` line is not owed for the closing record and the ship question. It is owed to the seat, and the ship flow's seat cap holds the slice at the commit until execute-flow section 11c records it done. A skipped step is never offered or raised again. The one exception is `build` after a seat run whose deferred step came back fail, which is owed again because the failure needs a fix. A later step is raised once more before the ship question, as Closing record below states. When the user skips `remember`, the `put` call also records `Remember: skipped by the user: "<the user's words>"`, because the ship flow and `validate-plan.py` complete a merged note only with a `Remember:` line. A `remember` step left for later records no `Remember:` line, so the note stays open, as it does under a `Remember pass owed:` line.

Each `direct-steps.py` call prints one status line, an outcome code then its detail. `put` prints `WROTE` once the fact is recorded. `read` prints `OWED`, `LATER` or `SETTLED` with the next owed step, then its `Done:`, `Owed:` and `Deferred to the seat:` lines, and with `--capture` it prints `UNRECORDED` and one `unrecorded:` line per capture path that no changed-path fact names. `ship-question` prints `QUESTION` and the ship question, `STEPS_OWED` while a step is owed or later, which asks no ship question, and `NO_CEILING` when the note's `ceiling` key names no ceiling, which stops the build and goes to the lead. `REFUSED_NOTE` stops the build and goes to the lead with its detail, because the route builds one repo on an in-progress `route: execute` note started on this version. `STATE_REFUSED` and `NOTE_CHANGED` mean the same call runs again once, and a second refusal stops the build and goes to the lead with its detail. The codes every call shares are under Resume.

### Run and stops

The build worker runs the steps in order with no offer between them. Stop only when a step fails or needs a decision that is the user's: a failing test or check, changes in the tree that are not this session's work, a red team unverified entry or open question, or the consent gate of the remember pass. In the `red team` step every confirmed finding takes the fix round with no question, as the red-team skill's Adjudicate and fix section states for an `execute` note. On a stop, print `Stopped at <step>: <reason>`, the `Done:` and `Owed:` lines that `direct-steps.py read` prints, as it prints them in this form, and the one question the user must answer, then go on from that step once the answer comes:

    Done: <each done step, and each skipped step as "<step> (skipped)", or as "<step> (skipped before the seat fix)" when it is a skipped `tests`, `red team` or `docs` recorded before the newest `reopened` fact, or none>
    Owed: <each owed step in order, and each later step as "<step> (later)", or none>

With no stop, end with the `Done:` and `Owed:` lines and the ship question. The build worker sends every stop, and the closing `Done:` and `Owed:` lines with the ship question, to the lead by message, and goes on from the stopped step once the lead answers with the user's words. It puts the consent gate of the remember pass to the user through AskUserQuestion only when the lead's message tells it to.

### Out of order

The user may ask for any step or skill by name at any time, such as the red team, a commit or the ship flow, and nothing in this section stops that, except that a `build` worker session never runs the ship flow, which a fresh ship worker session runs as Closing record below defines. When the user asks for a later step, a commit or the ship flow while a step is owed or later, ask one plain-text question first that names each of those steps: run them first, or go on without them. A later step counts as owed for this question. Record the reply with one `put` per named step, `--state skipped` or `--state later`, with the user's words in the text file, then do what the user asked. An ask for the ship flow is the exception: the ship flow runs only when every step is done, is deferred to the seat, or is skipped in the user's words, so a reply that leaves a step for later starts no ship flow. In a `build` worker session, once the reply leaves no step owed or later, the worker writes the closing record and reports the ship question to the lead in place of running the ship flow. A step the user ran by hand records its done state with `put`. On an ask for a commit, write the shipping record by the capture rules of Closing record below before the commit handoff, while the tree still holds the slice, so a later ship flow goes on from the push. The `direct-route finished:` summary still waits until every step is done, deferred to the seat, or skipped.

### Resume

A session that opens an `execute` note at status `in-progress`, and the same session after a compaction, runs `python3 -I <plugin-root>/scripts/direct-steps.py read --note '<plan note path>' --plan '<planName>'` before anything else, and the lead's opening uses its lines and code. A build worker goes on from the first owed step. A lead runs no step, and it opens with the `Done:` and `Owed:` lines and the next move: the next owed step, the question about the later steps when only later steps remain, and the ship question when every step is done or skipped and the latest flow outcome is not `ship-finished` or `ship-finished-cleanup`. It reads that outcome with `python3 -I <plugin-root>/scripts/note-record.py outcome --note '<plan note path>' --plan '<planName>'`, whose `OUTCOME` line carries the latest code. On `START_WORK`, `NONE`, `SUMMARY_DIFFERS`, `NOTE_UNREADABLE`, `REFUSED_VALUE`, `STATE_UNREADABLE` or `ENV_OLD` it asks no ship question and quotes the status line, and on `NONE` or `SUMMARY_DIFFERS` it follows plan-guide § No fact recovery. A `direct-steps.py` call that prints one of the last four of those codes, or `ENV`, runs no step and asks no ship question, and the session quotes its status line, a build worker to the lead.

A seat run whose deferred step came back fail re-owes `build`, and each of `tests`, `red team` and `docs` that was done, through execute-flow section 11c's `reopened` facts, and `direct-steps.py read` prints them owed until each has a state recorded after them, and the `build` step takes the failing output from the newest `seat run` block of the evidence note, and each finding the last seat run held, as its input. A step the user skipped stays skipped, and `read` marks it `(skipped before the seat fix)` on its `Done:` line, so no review or doc pass runs on the seat fix past the user's skip. A later step stays later. `build` is the one exception, owed again whatever its state, skipped or later included. Any other blocked reason goes to the user as written and owes no step again. The `red team` here is the review of the seat fix, and `tests` stays deferred when it is itself the step deferred to the seat. Once those steps are done again, the build worker writes no closing record and asks no ship question, and the shipping record stays unchanged. One `toolkit:verifier` reads `git -c core.quotePath=false status --porcelain -uall -- ':(exclude,top).claude/worktrees/'` in the worktree, the session writes each path it lists to `<scratchpad>/direct-step-capture-<planName>.md`, one per line, and runs `read --capture --since-reopen` with `--scratchpad '<scratchpad>'`, whose UNRECORDED stops the build as the closing record's capture check stops it. The user's yes to the ship question under the note's ceiling covers the seat fix commits and the resumed push of the same slice, and a seat fix path outside the slice's list is recorded with `put --paths` before its commit. Under `mr` or `merge`, one `toolkit:implementer` then commits those paths in the worktree with `git add --`, `git commit -F -` in the repo's observed convention and `git rev-parse HEAD`, each as its own call, as section 11d does, and the build worker records the summary `direct-route finished: seat fix for <first item>` by the plan-guide outcome record rule in `<plugin-root>/skills/plan-guide/SKILL.md`, with the `Seat fix commit: <sha>` line in its lines file, and reports to the lead with the next step `remove <own name> with worker-remove.sh, then start a seat worker in the main checkout for the seat run`. Under `none` it hands the commit block. A failed or denied commit stops the build with the command and its error.

A lead that opens an `execute` note applies the build-command check of `crawl` section 4 first, and when the repo's rules run the build commands only from the main checkout it starts nothing and proposes plan first as that section does. It reads the plan's `build` worker session by the orchestration doctrine's Worker status bullet. When one is live, the lead reports its state and the note's `Done:` and `Owed:` lines, and forwards the user's words to it with SendMessage, except a yes to the ship question, which the lead answers with a fresh ship worker session as Closing record below defines. When none is live, the lead offers in one question to start one with the `crawl` section 4 spawn command, and starts nothing before the user's yes. When every step is done, deferred to the seat or skipped and the latest flow outcome is not `ship-finished` or `ship-finished-cleanup`, the lead asks the ship question below, except when the latest flow outcome is `direct-finished-seat-fix`, `ship-stopped-at-commit`, `seat-finished` or `seat-blocked`. Then it asks none and takes the next step that the orchestration doctrine's Seat bullet orders, because the user's first yes to the ship question on this note covers the resumed push and every seat fix loop on it. After `direct-finished-seat-fix` and `ship-stopped-at-commit` that step is the seat worker, and after `seat-finished` it is a fresh ship worker. After `seat-blocked` it is a fresh `build` worker for the fix only when the note's last `Seat run blocked:` line ends `came back fail` or holds `for a fix in the plan's worktree`, the test execute-flow section 1 uses.

A session that is not a lead, which `crawl`'s trust check marks `NOBG`, runs the steps itself in its own session. It runs `python3 -I <plugin-root>/scripts/worktree-fact.py of --scratchpad '<scratchpad>' --plan '<planName>' --note '<plan note path>'`, which prints `WORKTREE` with the recorded path, `ROOT` on a several-repos note, `NO_FACT` when this session's lead chain recorded no worktree for the plan, `STALE` when the recorded worktree no longer matches the note or git, `WRONG_PLACE`, `NOTLEAD`, `BUSY`, `NEEDS_SETUP`, `CHAIN_BROKEN`, `READ_FAILED` when a git or state read failed or timed out, `OTHER_SESSION` or `MODULE`. Only an exact read prints `OTHER_SESSION`, and only the merge guard's `--exact --path` read prints `MODULE`. On WORKTREE it enters that path with EnterWorktree `path`, never `name`. On NO_FACT it readies the worktree by `plan-guide` § After approval, Readying the worktree, up to the record call, and enters the path with EnterWorktree `path` only on RECORDED. Every other code stops with the outcome line. It goes on from the first owed step, and leaves that worktree with ExitWorktree `keep` once the run stops or finishes, before it creates another plan worktree.

### Closing record and the ship question

The ship flow runs only when every step is done, is deferred to the seat, or is skipped in the user's words. A later step counts as owed here: when no other step is owed, name each later step and ask in one plain-text question whether to run it now or skip it, and write no closing record and ask no ship question while a step is later. A reply that leaves a step for later again ends the turn with no ship question.

When every step is done, deferred to the seat or skipped, write the closing record, then ask the ship question. The closing record is what execute-flow section 7 writes for an unblocked run (`<plugin-root>/skills/execute-flow/SKILL.md`): the commit message in the repo's observed convention, shaped per the git-safety doctrine's Commit message shape, and the shipping record under Plan Changes During Execution, which holds the staging list, that commit message and a hash. Take the staging list and the hash from one `toolkit:verifier` briefed with the `CAPTURE_PROMPT` text of `<plugin-root>/workflows/execute-runner.js`, substituted as ship-flow section 4 substitutes it, so the ship flow's own capture compares equal. The staging list is the capture's `paths` and the hash is its `hash12`. Brief that verifier to also return the capture command's exit code. When it is not 0, say so with its output, write nothing, and stop, because a failed capture reads as an empty one. Write the capture's paths to `<scratchpad>/direct-step-capture-<planName>.md` and run `read --capture` with `--scratchpad '<scratchpad>'`. On UNRECORDED write nothing, name each such path, and stop: the user takes it out of the tree, or answers that it is this work, which records it with `put --paths`, and the capture runs again. When the capture is empty and the note holds no shipping record, say that the tree holds no slice, write no closing record, and ask no ship question. When the capture is empty and the note already holds a shipping record, keep that record unchanged, because the user committed the slice after it was written. Write the commit message and the shipping record to `<scratchpad>/record-lines-<planName>.md` and write the summary, which begins `direct-route finished:` followed by the steps done, deferred to the seat and skipped, by the plan-guide outcome record rule in `<plugin-root>/skills/plan-guide/SKILL.md` with that lines file, so one call appends the record and writes the summary. Each capture that is not empty appends one more shipping record and every record stays, and readers take the latest. An empty capture with a record already present writes the summary with no record. A refused record writes neither. The Out of order commit ask appends its record by the changed-lines path.

The ship question is plain text, ends the turn, and is the block that `python3 -I <plugin-root>/scripts/direct-steps.py ship-question --note '<plan note path>' --plan '<planName>'` prints after its status line:

    Done: <as in Run and stops>
    Owed: none
    Go into the ship flow now, up to the ceiling <ceiling>?
    - `run the ship flow` or `yes`: ships the slice up to that ceiling (recommended).
    - `no`: nothing ships. Ask for the ship flow by name when you are ready.

A typed `run the ship flow` or bare `yes` is the user asking for the ship flow by name: in a session that is neither a lead nor a worker session, load `ship-flow` (`<plugin-root>/skills/ship-flow/SKILL.md`) and follow it from its section 1 on this note. On an `execute` note the lead asks the ship question that the `build` worker session reports, in plain text and never through AskUserQuestion, and on that typed reply it removes the `build` worker session with `worker-remove.sh` and starts a fresh ship worker session in the plan's worktree in place of loading `ship-flow` itself, because a worker session has one job. A `build` worker session that gets `run the ship flow` or `yes` typed in its own session runs nothing of the ship flow and reports to the lead that the user answered the ship question there, and the lead asks the ship question in its own session before it starts the ship worker session. When `direct-steps.py read` prints any step on its `Deferred to the seat:` line, the ship flow's seat cap holds that ship worker at the commit, and the lead goes on as the orchestration doctrine's Seat bullet orders. The lead never commits, pushes, or opens an MR or PR itself on this route.

## Runtime-Evidence Debugging

When debugging runtime, integration, adapter, or boundary issues, use runtime evidence before fixing.

1. Write 3-5 concrete hypotheses first.
2. Instrument minimally (2-6 logs at decision points).
3. Gather one clean reproduction where possible.
4. Classify hypotheses as confirmed, rejected, or inconclusive.
5. Fix only what the evidence supports, at the root cause rather than per-caller symptom (see the toolkit's minimalism doctrine).
6. Verify the fix with runtime evidence.
7. Remove temporary instrumentation after confirmation.

Do not log secrets or private data. Prefer narrow evidence over speculative defensive code.
