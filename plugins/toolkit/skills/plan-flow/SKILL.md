---
name: plan-flow
description: >-
  Plan flow: one run that turns a brief into a validated plan note. Use only when the
  user asks for the plan flow by name ("run the plan flow", "plan flow this brief",
  "run the plan workflow"), including on a pre-scaffolded plan note: status planning,
  ticket frontmatter, a Brief section or brief file, and empty or template Implementation Steps
  and Validation Steps. Never fires from crawl on its own: in a session that is not a lead, `run the plan flow here`, `run the plan flow` or a typed yes to the two-option form is the ask by name, and in a lead the same reply starts the worker, so the flow fires only in a worker, in a session that is not a lead, or in one a launcher started with `TOOLKIT_LEAD_FLOWS=1`. Reads the run options from the plan note or the session cache and asks only for the keys neither has,
  runs topic recall, runs a route check that
  recommends wayfinder on a multi-part brief, launches the plan-builder workflow for
  discovery, runs the planning grill on that evidence, one question at a time, resumes the
  workflow for the planner draft, plan-critic pre-mortem with a revise loop, cold red team
  and optional goal judge, writes and validates the plan note in the vault, and
  gates its status on the result. Once the plan is approved, it asks in plain text whether
  to start a worker session for the execute flow or stop. Never writes repo files or runs a git command that changes state. Do NOT
  fire on a plan note whose Implementation Steps are filled (plan-guide owns that) or on
  trivial work that needs no plan.
---

# Plan Flow

Plan-flow is the conductor side of the `plan-builder` workflow, shipped with this plugin at `<plugin-root>/workflows/plan-builder.js`. The script runs discovery, the planner draft, the plan-critic pre-mortem with its revise loop, the cold red team, and the optional goal judge, then returns the plan sections. The conductor reads the run options, runs recall, launches the script twice, writes and validates the plan note, and gates its status. The first launch runs discovery only. The planning grill then runs in this conversation on the discovery evidence. The second launch resumes the first and runs the draft and the critique with the grill's answers. The script writes no files and runs no git. The conductor writes only the vault note.

## 1. Trigger

Fire only when the user asks for the plan flow by name. Asking for "the plan workflow" counts as asking by name. A `crawl` route never fires this skill on its own. In a session that is not a lead (`NOBG`), a typed reply to the plan flow offer that ends `crawl` section 4, when it picks the plan flow here, such as `run the plan flow here`, `run the plan flow`, or a bare `yes` in the two-option form, counts as asking by name. In a lead an ask by name starts the worker per crawl or plan-guide, and the flow fires only in a worker, in a session that is not a lead, or in a session a launcher started with `TOOLKIT_LEAD_FLOWS=1`. A `yes` in the worker form of that offer starts a worker session and does not fire this skill in this session. A pre-scaffolded plan note is accepted, and section 5 writes into that note in place instead of creating a new plan directory. A note is pre-scaffolded when its status is `planning`, it has `ticket` frontmatter, a Brief section, or a `brief - <plan>.md` file beside it, where `<plan>` is the note's `plan` value, and its Implementation Steps and Validation Steps are empty or still hold template text. Its Current Context and Objective may hold scaffold text. The brief of a pre-scaffolded note is its Brief section when it has one, else that brief file, otherwise its Objective, its Current Context, and its `ticket` frontmatter. When no `brief - <plan>.md` sits beside the note, the note's `brief:` key names the brief note, which the flow resolves by the lookup rule `validate-plan.py` applies, `brief - <brief>.md` beside the note or in a sibling directory `*-<brief>`, and treats as pre-scaffolded. The flow reads a brief note through `python3 <plugin-root>/scripts/validate-brief.py --text '<brief note>'`, which prints only the text above `## Lead's notes` or `## The lead's section`, so the lead's notes never reach the planner. Any other plan note, including one whose Implementation Steps are filled, belongs to `plan-guide`, so load `plan-guide` instead. Trivial work needs no plan, so it never fires this skill. Without a pre-scaffolded note, the brief is the user's text for the work, quoted verbatim.

## 2. Run options

Before anything else, read the run options per `plan-guide` § Run options (`<plugin-root>/skills/plan-guide/SKILL.md`). On a pre-scaffolded note, run `python3 -I <plugin-root>/scripts/run-options.py owed --note '<plan note path>' --plan '<planName>' --scratchpad '<scratchpad>'`, which reads the note, then `<scratchpad>/flow-run-options` for the keys the note lacks when that file's `plan:` line names this plan, ask the questions an `OWED` line prints with plan-guide's wording, and at once run `python3 -I <plugin-root>/scripts/run-options.py write --cache-only` with the same three flags and one `--answer '<question id>=<option id>'` per asked question, because the note names the plan. `NOTHING_OWED` asks nothing, and `WRITTEN` goes on. On `STILL_OWED` the same call runs again with one `--answer` for each question id the line names. `NOT_OWED`, `REFUSED_SCRATCHPAD`, `NOTE_CHANGED`, `NOTE_UNREADABLE`, `REFUSED_VALUE` and `ENV_OLD` stop the flow with the status line quoted. On a fresh brief, no plan name exists yet, so run `python3 -I <plugin-root>/scripts/run-options.py owed` with no flags, ask what it prints, and keep the answers in conversation: section 5 writes the note keys and the cache once section 4 has derived `planName`, and when section 3a moves the work to wayfinder, the answers travel with the wayfinder hand-off. The plan flow runs no git command that changes state, under any ceiling. The `## Flows` section of the git-safety doctrine (`<plugin-root>/doctrine/git-safety.md`) defines what each ceiling permits.

## 3. Recall

Run `python3 <plugin-root>/scripts/topic-recall.py --repo <repoName> --repo-root <repoRoot> "<term one>" "<term two>"`, with each key term from the brief passed as its own quoted argument, because the terms are user text. `<plugin-root>` is `../..` from this skill's base directory when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in this session's context, else the installed root that `jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json` prints. `<repoName>` is the basename of `<repoRoot>`. The two sources are the vault topic notes and the repo's `docs/`.

Read the exit code before the output:

- `0` means the search ran. Read the top hits of both sources and pass the text output as `recallHits`. If the output is empty, pass `none`, because the script rejects a blank `recallHits`.
- `2` means the vault config is missing or unreadable, or the vault root is not a directory.
- `3` means the run passed its internal deadline.

On `2` or `3`, stop and report the exit code and stderr to the user. Never pass `none` for a failed recall.

## 3a. Route

When this run started from the plan flow offer that ends `crawl` section 4, keep the plan-guide route the user confirmed in crawl, state it in one sentence, and continue to section 4 with no question, because crawl chose that route on explorer evidence that the recall hits do not match.

Apply the route rubric from section 3 of the `crawl` skill (`<plugin-root>/skills/crawl/SKILL.md`) to the evidence available at this point, which is the recall hits. Run no explorer fan-out, because the plan-builder's discovery launch does the deep reading later. A brief that reads as several independent workstreams yields a wayfinder recommendation that the user confirms, never a settled route, because wayfinder investigates before it decomposes. Several workstreams means several subsystems or repos, an issue list rather than one issue, or work that cannot be one branch and one plan. Otherwise the route is this flow.

When the recommendation is wayfinder, ask once through AskUserQuestion: "This brief reads as <N> independent workstreams: <one clause each>. Map it with wayfinder, or plan it as one flow?" with the options in this order:

1. "Wayfinder (Recommended)", with the description "Maps the effort and writes a parent plan plus one child stub per workstream; each child gets its own plan flow later."
2. "One plan flow", with the description "Continues this flow and plans the whole brief as one note."

On "Wayfinder", load the `wayfinder` skill from `<plugin-root>/skills/wayfinder/SKILL.md`, hand it the brief, the recall hits, and the run option answers from section 2, and stop this flow. Hand wayfinder the path of a pre-scaffolded note, which becomes the wayfinder parent note when its name matches its directory's suffix and otherwise the first child stub, as wayfinder section 4 says. The confirmed answer counts as the explicit request that wayfinder's trigger requires. On "One plan flow", continue to section 4.

When there is no wayfinder recommendation, state the route to the user in one sentence and continue to section 4 without a question.

## 4. Launch

### Args

Settle the ticket first, per the Ticket subsection of `plan-guide` § Run options. When the brief names no ticket key, issue number, or ticket URL, no expedition work note of the same work records a `ticket`, and either no note exists yet or the note's `ticket` is blank, ask the ticket question in its own AskUserQuestion call. Section 3a has kept the work in this flow by now, so the answer always serves a branch. When the answer is Create a ticket, run the create procedure in that subsection before deriving `planName`. On a pre-scaffolded note, write the answer to its `ticket` key at once with the atomic write, so a rerun neither asks again nor creates a second ticket. On a fresh brief, keep it with section 2's answers for section 5. Derive `planName` per `plan-guide` naming and build the args: `brief`, `repoRoot` as an absolute path, `repoName`, `planName`, `recallHits`, and the optional `knownEvidence` (facts this session already verified, each with its file:line, and the crawl sections the next paragraph names), `approveIf` (one goal sentence the plan must meet, only when the user gave one), and `maxRounds` (revise rounds, default 2), and `models` (the `agents` object the resolver run in the next paragraph prints. If the resolver is missing or fails, the flow reports its stderr and stops, and launches nothing).

Whenever the brief comes from a brief note, on a run started from the plan flow offer that ends `crawl` section 4 or on any by-name run, `knownEvidence` also carries the note's Current Context, Assumptions and Open Questions, which crawl wrote into the note, each under its own heading, after this line: `Crawl checked the brief against the repo. Where these sections correct the brief, the correction holds.` The brief stays the brief note's verbatim text above the lead's notes, so the crawl's corrections and open questions reach plan-builder only through `knownEvidence`.

Append one line to `brief` that names the branch shape: `Ticket: <ticket>. The branch is <type>/<ticket>-<slug>.` for a key or `issue-<n>`, and `No ticket. The branch is <type>/<slug>.` for `none`, with the project's no-ticket token in the ticket's place when the project's rules name one.

When the section 2 options carry `e2e: required`, append this line to `brief`: `End-to-end tests are required: mark each Validation Step that needs the running local stack with [e2e] directly after its number.`

Run `scripts/resolve-models.sh` as `plan-guide` § Run options defines, from the `worker_model`, `verifier_model` and `verifier_effort` values this flow read or asked there, and pass the printed `agents` object as `models`. On a fresh brief the values are the answers section 2 keeps in conversation, because section 5 writes the note keys and the cache only after the launch.

When the note carries a `parent` value, read the parent note, which is `plan - <parent>.md` beside this note. When its Current Context holds a block under the line `Agreed in the grill check:`, add that block, from that line to its last line, to `knownEvidence` after this line: `The parent plan's grill check settled these points before the work was split. They are settled.` When an expedition's work note, `work - <name>.md`, sits beside this note and holds a block under that line, add that block to `knownEvidence` the same way, after this line: `The expedition's stage 3 grill settled these points. They are settled.`

Take the args file's path from `python3 -I <plugin-root>/scripts/run-files.py path --family plan-flow --file args --plan '<planName>' --scratchpad '<scratchpad>'`, which prints `PATH` and the path. Write the args as one JSON object to that path with the Write tool before any launch, and before each launch run `python3 -I <plugin-root>/scripts/run-files.py check --family plan-flow --file args --plan '<planName>' --scratchpad '<scratchpad>'`. `CHECKED` goes on. `BAD_FILE` names a missing key, a key outside the plan flow's args or a value of the wrong type, so fix the file and check again. `NO_FILE` means the file was not written. Any other line from `path` or `check` stops the flow with the status line quoted. Read each launch's args from that file, so `brief`, `recallHits`, `knownEvidence` and `models` are the same text in both launches. The parent note is read before the args file is written, so its block is part of that one text.

### Discovery launch

First run `python3 -I <plugin-root>/scripts/run-files.py clear --family plan-flow --plan '<planName>' --scratchpad '<scratchpad>'`, which withdraws the `workflow-run` fact an earlier plan flow run left, so the draft launch's `show` can name only a run this run recorded. `CLEARED` and NO_RUN go on. On any other line, quote it in the report and launch the draft with no `resumeFromRunId`. When this run started from the plan flow offer that ends `crawl` section 4 and the crawl's evidence with its file:line refs is still in this conversation, the crawl's evidence is the discovery: say so in one line and launch nothing here. When the note already counts as grilled per `plan-guide` § Planning grill, launch nothing here either, because the draft launch runs discovery itself. In every other case, launch the script with the args file's args plus `discoveryOnly: true`.

When `repoRoot` contains `plugins/toolkit/workflows/plan-builder.js`, launch `{scriptPath: "<repoRoot>/plugins/toolkit/workflows/plan-builder.js"}`, otherwise `{name: "toolkit:plan-builder"}` with the `scriptPath` fallback `red-team` uses. That fallback is `{scriptPath: "<plugin-root>/workflows/plan-builder.js"}`, used if name resolution fails. At once after the Workflow tool returns a `runId`, before reading the result, run `python3 -I <plugin-root>/scripts/run-files.py record --family plan-flow --plan '<planName>' --scratchpad '<scratchpad>' --run-id '<runId>' --script '<script>'`, where `<script>` is `toolkit:plan-builder` for a name launch and the absolute script path for a `scriptPath` launch, which is the repoRoot builder or the plugin-root fallback. `RECORDED` goes on. `BUSY`, `STATE_UNREADABLE`, `STATE_REFUSED`, `REFUSED_SCRIPT` and a refused value or scratchpad leave the run going with no fact, and the report quotes the status line, because a later launch then cannot resume this one.

The result is `{discovery, incomplete}`, and `discovery` holds `areas`, `uncovered` and `evidence`. A dead discovery launch resumes with `resumeFromRunId`. When `uncovered` or `incomplete` is not empty, tell the user in one line before the grill, and add that the draft launch runs each dead explorer again. When the result carries a `plan` key, the script at that path predates the args: stop and report it.

### Planning grill

Run the planning grill per `plan-guide` § Planning grill (`<plugin-root>/skills/plan-guide/SKILL.md`). When the note counts as grilled there, say so in one line, use its block, and go to the draft launch. Otherwise load `grill` (`<plugin-root>/skills/grill/SKILL.md`) and run its loaded grill inline in this session on the brief, the note's sections, the recall hits, and the discovery evidence, which is `discovery.evidence` from the discovery launch or the crawl's evidence. Print the outcome line first, as plain text in this turn, one line that starts `Outcome:` and states the outcome of the work as the grill understands it. It comes before the first question, or before the line that nothing needs an answer, and never goes inside a question form. On a wayfinder child stub, a note with a `parent` value, grill's Phase-scoped rule scopes it to the child's issue codes, and the parent note's block that `### Args` read is settled, so the grill asks none of its points again.

In a worker session a question goes to the lead by message, as plan-guide § Planning grill defines, and in a session that is not a worker the user answers it directly. Accept a grill answer the lead sends by message, and record on each answer line who answered, `(answered by the user)` or `(answered by the lead)`.

When the grill hands back, and before any write to the note, re-apply the route rubric as the route re-check in `plan-guide` § Planning grill defines, on every run including one started from the crawl's plan flow offer. When the re-check asks section 3a's question and the answer is Wayfinder, follow section 3a's Wayfinder hand off, add the discovery evidence and the grill's hand back to what wayfinder receives, pass a ticket this section already settled as the parent's `ticket`, write no block into the note, and stop this flow.

Otherwise build the block under the line `Agreed in the grill:` as `plan-guide` § Planning grill defines. On a pre-scaffolded note, write the block into Current Context at once by `plan-guide`'s changed-lines path and run `validate-plan.py`. On a fresh brief, keep the block for section 5.

### Draft launch

Read the args file at the path `run-files.py path --family plan-flow --file args` printed, add `grill`, write the file back with the Write tool, run the `run-files.py check` call again, and launch by the discovery launch's path rule with the file's args. `grill` is the block from the line `Agreed in the grill:` to its last line, followed by these three lines:

- `Where a grill answer changes the brief or the known evidence above, the answer holds.`
- `The plan's Current Context repeats this block under the same line, and its Implementation Steps write the block's glossary terms and decisions as glossary and ADR files on the plan branch, at the locations doctrine/repo-artifacts.md defines.`
- `Name each new decision record by its kebab title with NNNN in place of its number. The step that writes the file takes the number as max-plus-one over docs/decisions/ on the plan branch, and one Validation Step finds the file by its title and fails on a number two files share or on a number not above the highest number on the default branch.`

Run `python3 -I <plugin-root>/scripts/run-files.py show --family plan-flow --plan '<planName>'`. When it prints `RUN` under this session's id, which names this plan's discovery launch, pass `resumeFromRunId` with the run id `run-files.py show --family plan-flow` printed, launching `{name: "<script>"}` when the printed script starts with `toolkit:`, else `{scriptPath: "<script>"}`. When it prints `STALE_SCRIPT` under this session's id, never launch the stored script: launch by the discovery launch's path rule afresh with `resumeFromRunId` set to the printed run id. The Discover agents then return from the resume cache, because their prompts and options are what they were in the discovery launch, and only the draft and critique stages run. Never rebuild `knownEvidence` from the note between the two launches, because the note's Current Context now holds the block and a changed `knownEvidence` runs every explorer again.

When the Discovery launch step above took the crawl's evidence as the discovery and launched nothing, pass `skipDiscovery: true` and no `resumeFromRunId`, and `knownEvidence` carries the crawl's facts, which the script requires to be non-blank. When `show` prints `NO_RUN` or a run of another session for another reason, which is a new session or a note that already counted as grilled, build the args fresh, launch with no `resumeFromRunId` and no `skipDiscovery`, and say in one line that discovery runs in this launch. When `show` prints STATE_UNREADABLE, launch the same way and quote its status line in the report, because discovery then runs again.

Run the discovery launch's `run-files.py record` call for this launch at once, before reading the result. A dead draft launch resumes with `resumeFromRunId` and the args file unchanged, because a resumed run returns cached agents by prompt. When the discovery launch's `incomplete` was empty and this result's `discovery.areas` differs from the discovery launch's, tell the user in one line that discovery ran again.

The result is `{plan, branch, relatedTopics, discovery, rounds, tripwires, walkAway, coldObjections, coldVerdict, finalVerdict, openObjections, critiqueStale, blocked, approveIf, incomplete}`:

- `discovery.uncovered` lists the discovery areas that no explorer covered.
- `finalVerdict` is `proceed`, `revise`, `stop`, or `incomplete`.
- `coldVerdict` is the cold red team's verdict string, or null.
- `openObjections` lists the objections left unapplied, each with `section`, `claim`, `evidence`, `fix`, and `material`.
- `critiqueStale` is true when the returned plan differs from the draft that the last returned Invert critique saw.
- `blocked` lists plain-sentence reasons that the plan must not be auto-approved, and is empty when nothing blocks.

## 5. Write the plan note

Load `plan-guide`. Create the directory and note per its naming and atomic write rules: Write the note to a `.tmp.md` file beside the destination, then move it into place with `vault-fs.sh mv`.

For a pre-scaffolded note, create no directory and no new note. Write the whole filled note to the `.tmp.md` file beside it, then move it into place with `vault-fs.sh mv`. This is the fill exception of `plan-guide`'s atomic write rule, because the sections are most of the note. Keep the frontmatter values that are already set, such as `ticket`, `repo`, `created`, and `branch`, and fill the empty ones. A `branch` value that the scaffold already set wins over the result's `branch`, so the shape check below applies only when the scaffold left `branch` empty, and the ticket insertion after it applies to either branch.

Map each section to its heading:

| `plan` key | Heading |
|---|---|
| `objective` | Objective |
| `plainLanguageSummary` | Plain Language Summary |
| `currentContext` | Current Context |
| `assumptions` | Assumptions |
| `affectedFiles` | Affected Files |
| `implementationSteps` | Implementation Steps |
| `validationSteps` | Validation Steps |
| `risks` | Risks |
| `rollbackNotes` | Rollback Notes |
| `openQuestions` | Open Questions |
| `relatedTopics` | Related Topics |

Check that the written Current Context holds the grill block under the line `Agreed in the grill:`. When the planner's text lacks it, append the block and tell the user.

Add Plan Changes During Execution and Linked Artifacts, both empty at creation as `plan-guide` requires. Write the full frontmatter per `plan-guide`, with `status: planning` until the gate. On a fresh brief, write the frontmatter without run option keys, and on a pre-scaffolded note keep the run option keys it already holds, as for every other set value. Once the note is in place, run `python3 -I <plugin-root>/scripts/run-options.py write --note '<plan note path>' --plan '<planName>' --scratchpad '<scratchpad>'`, on a fresh brief with one `--answer '<question id>=<option id>'` per answer kept from section 2, and on a pre-scaffolded note with no answers, because its cache holds them. It writes each missing key, a toolkit-default model or effort answer as a bare key, and the cache for `planName`, and never changes a key the note already holds. A missing `ceiling` or `tag_merge` comes only from the user's own answer, which the lead passes on. On STILL_OWED, rerun the same `write` with one `--answer` per question id the line names, taken from the answers this flow kept from its section 2 opening. When the flow does not hold a kept answer for every named id, as after a compaction, it writes no run option key, goes on with section 5, and names the still-owed keys in its report, so the next flow's opening asks them. Section 5 never stops on STILL_OWED. Write the ticket the brief names, else the expedition work note's `ticket` inside an expedition, else section 4's ticket answer, to `ticket`. Before writing the frontmatter, check `branch` against the git-safety branch shape: `<type>/<TICKET>-<slug>` or `<type>/<slug>`, lowercase kebab-case apart from the ticket key. If `branch` does not match, write `feat/<planName>` and tell the user. Then, when `ticket` holds a key or `issue-<n>` and the part of `branch` after the type prefix does not start with `<ticket>-` in any letter case, insert `<ticket>-` after the type prefix and tell the user, so `feat/example-change` with `issue-48` becomes `feat/issue-48-example-change`. When it starts with the ticket in another letter case, write the ticket as `ticket` records it. When `ticket` is `none` and the project's rules name a no-ticket token, the same insertion applies with that token. When the scaffold set `branch` and that branch already exists, locally per `git branch --list '<branch>'` or on origin per `git ls-remote --heads origin 'refs/heads/<branch>'`, skip the insertion and leave `branch` as it is. Check that each `relatedTopics` entry is a plain name with no brackets and no slashes. If an entry carries brackets or a slash, write it without the brackets and with only its last path segment, and tell the user. Write `branch` to `branch` and `relatedTopics` to `related_topics` as plain strings.

Append the tripwires to Validation Steps and the walk-away checks to Risks, one line each. If `critiqueStale` is true, end each of those tripwire and walk-away lines with the sentence "Written against an earlier draft, re-check against the final plan." List every `openObjections` entry under Risks as an open objection, one line each with its section, claim, and fix. List every `coldObjections` entry that the final plan does not resolve under Risks, one line each with its section and claim.

Record the session entry per `plan-guide`, with the id taken from the scratchpad path. When the gate in section 6 sets `status: approved`, the session summary must say that the approval came from the `approveIf` judge and quote the goal sentence, so a reader knows that a model judged the plan against a goal the user wrote and that no human read the note first. Create stubs for unresolved Related Topics per the topic command (`<plugin-root>/commands/topic.md`).

Then run `python3 -I <plugin-root>/scripts/validate-plan.py "<plan note path>"` and require exit 0. A failure is reported with the validator output, never patched silently.

## 6. Gate

Set `status: approved` and `approved: <today>` only when `approveIf.meets` is true and `blocked`, `incomplete`, and `discovery.uncovered` are all empty. In every other case, set `status: review` and stop. A run without `approveIf` returns `approveIf: null`, which lands in `review`. If the status is approved, write the session summary that section 5 requires in the same change, and add the line `Approved by the approveIf judge against "<goal>"` under Plan Changes During Execution, because a later flow in this session rewrites the same session entry. Write the status change by `plan-guide`'s changed-lines path, `vault-fs.sh cp` to the `.tmp.md` copy, an Edit on the copy, then `vault-fs.sh mv`, with the session summary and the approval line in the same copy when the gate approves, and run `validate-plan.py` again, requiring exit 0.

Whatever the gate result, state to the user the `finalVerdict`, the `coldVerdict`, every `blocked` reason, every `incomplete` marker, and every `discovery.uncovered` area. On the crawl route `discovery.areas` is empty, so state that the crawl's evidence was the discovery. State a null `coldVerdict` and each empty list as "none". When `approveIf.meets` is false, also state its `reasons` and `unmetGoals`. If the status is approved, say so.

Then print the note's Plain Language Summary verbatim under the heading `Plain language summary`. If the gate left the status at `review` or `planning`, follow the summary with the approval ask: "Approve this plan as written, or tell me what to change?" The user approves from that summary. The lead, not this flow, writes `approved_by`. The approval follows the `plan-guide` lifecycle, so an approval here sets `status: approved` and `approved: <today>` with the same changed-lines write and validation as the gate. Once the status is `approved`, by the gate or by the user, end the reply with the post-approval question that `plan-guide` § After approval defines (`<plugin-root>/skills/plan-guide/SKILL.md`), and act on the user's typed answer as that subsection says.

In a worker session, whose first prompt names its lead, skip the approval ask and the post-approval question and report to the lead in the three-line worker shape that orchestration § Lead and worker sessions defines, with `Next: approve the plan in the lead` when the status is `review`.

## Boundary

The flow never writes repo files and never runs a git command that changes state. Prose rules bind the note. Not for a plan note whose sections are filled (`plan-guide` owns that) and not for a standalone review of a written plan (`plan-critic` owns that). An approved status never starts execution on its own. The next step waits on the user's typed answer to the post-approval question or on the user's own ask. On a reply that picks running the execute flow here, this flow ends and the `execute-flow` skill takes over under its own boundary. An approved status set by the gate records a mechanical judgement against the user's own `approveIf` sentence, not a human reading of the note. The human approval rule in `plan-guide` still governs execution, and the user can revert the status to `review`.
