<!-- managed-by: toolkit/grill -->
# Context

## Glossary

### Base branch

The branch a repo's work starts from and its MR targets, named by the repo's `Base branch:` line or, for the plan note's own repo, the note's `base_branch` key, which may differ from the host's default branch.

### Brief

The verbatim planning input: the user's words plus any ticket content, captured exactly and never paraphrased. Every piece of new work enters the planning workflow as a brief, whatever its source. Crawl stores it as a [brief note](#brief-note).

### Brief note

The note crawl creates first, before any plan exists, in a directory named for the brief. It holds the user's words verbatim at the top and the lead's notes below them, and its frontmatter `status` is `open` or `closed`. See [ADR 0027](decisions/0027-brief-note-is-the-leads-desk.md).

### Build worker

The worker session `worker-build-<key>` that runs straight to execute in a worktree the lead made. It never ships: on the user's yes to the ship question the lead removes it and starts a ship worker. A `chain` type in an older record reads as `build`.

### Ceiling

The `ceiling` run option on a plan note: `none`, `mr`, or `merge`. It is the stage the ship flow stops at and the limit on what any flow may do in git. `merge` with `tag_merge: true` adds the tag stage, which the ship runner calls `release` internally and which also creates the host release entry for the tag. `merge` also reads the post-merge runs before the tag stage and runs the ship runner's cleanup after the merge, which removes the plan's worktree, switches a main checkout on the plan branch to the target branch, the base branch when one is named and else the default branch, fast-forwards a main checkout on the target branch, deletes the merged branch locally, and keeps the remote branch, for which the report hands a delete that names the merged head. Defined in `skills/plan-guide/SKILL.md` § Run options.

### Closing step

The lead's step after the user says a plan is merged or abandoned. Its stop item removes the plan's workers, it runs the cleanup, and on a merged plan a ship worker started with `--main` runs the ship flow with the closing cleanup ask. On a merged plan it also reads the post-merge runs of the merge commit and reruns a failed one once, under any ceiling. A several-repos plan runs it once per repo from the projects root, hands each repo's cleanup, and finalizes only once every repo is settled. See [ADR 0020](decisions/0020-lead-owns-plan-worktrees.md) and [ADR 0021](decisions/0021-lead-removes-workers-through-a-script.md).

### Covers line

The body line `Covers: <path>, <path>` in a Validation Step, naming the repo files, or directories ending in `/`, whose change makes the step rerun in a middle validation pass. A step without one reruns in every middle pass, and in the last pass only when it has no real result on the final tree. See [ADR 0038](decisions/0038-validation-steps-declare-what-they-cover.md).

### Draft MR

An MR or PR the ship flow opens as a draft when the plan asks for one, marks ready once the pipeline is green, and assigns to its reviewer once the bot threads are settled. See [ADR 0019](decisions/0019-draft-mr-opens-at-first-push.md).

### Dual-write site

A step that writes a note sentence and the matching [run fact](#run-fact) for one event, kept until every other reader of the sentence reads the fact, when the sentence goes. Each site carries a `dual write: <kind>` marker, and [the state file context](context/context-state-file.md) lists them.

### Fact kind

One named shape of [run fact](#run-fact) in the [state file](#state-file)'s checked list of kinds, with its value fields and the writer it allows: a script, a hook, or a person. The list lives in `scripts/state.py`, and each kind carries its own version number.

### Flow

A skill whose name ends in `-flow`, driven by a Workflow script under `plugins/toolkit/workflows/`. A flow reads its run options, the ceiling first, from the plan note, else from the session cache when the cache names the same plan, and asks only for the keys neither has. The `## Flows` section of `doctrine/git-safety.md` defines what each ceiling permits. The toolkit ships three flows. `plan-flow` runs no git command that changes state, under any ceiling. `execute-flow` asks nothing after it reads the run options. It mutates git only to open a worktree on a held or dirty seat, or on a free, clean seat whose main checkout sits on its default branch on a run from approved or start-work, through `git fetch` and `git worktree add` for an existing branch and `git worktree add -b` for a branch that exists nowhere, run only under `mr` or `merge` and handed over as paste-ready commands under `none`, then enters it with EnterWorktree `path`, and for the seat run's switches, fix commit, and restore under `mr` or `merge`, and for the seat fix commit in the plan's worktree under `mr` or `merge`. Otherwise its agents run in the target repo only the read-only git commands that section lists. Apart from those commands, `ship-flow` is the only flow that mutates git, only under `mr` or `merge`, and its agents run each stage's commands under a rule that names only that stage's commands.

### Flow outcome

The fixed code a flow records in the [state file](#state-file) when it writes its session summary, taken from one list held with the `flow-outcome` kind in `scripts/state.py`. `scripts/note-record.py` records it together with the summary, and every flow routes on it. See [ADR 0045](decisions/0045-flows-route-on-the-flow-outcome-fact.md).

### flow-run-options

The file at `<scratchpad>/flow-run-options` that caches a plan note's run option keys for the session. Its first line is `plan: <slug>`, naming the plan it serves, and a flow reads it only for that plan. One `key: value` line follows per key. A missing file means unasked. A missing, empty, or unrecognised `ceiling` line reads as `none`. On work with no plan note, the file holds a blank `plan:` line followed by the testing gate's `tests:` line, the ticket question's `ticket:` and `ticket_work:` lines, or both, and no plan flow reads it. A resumed session keeps its scratchpad and so keeps the cache. A new session reads the plan note. `run-options.py` is its only writer. See [scripts](scripts.md#run-optionspy).

### Grill check

The grill the crawl runs on the wayfinder route, before the work is split into children. It is the same grill the planning grill runs.

### Guide

A skill whose name ends in `-guide`, the manual a session follows by hand. `plan-guide` holds the plan note contract: artifact locations, naming, frontmatter and sections, the planning steps, the status lifecycle, session recording, and session closure. `execution-guide` holds the execution steps, the progress report format, the Doc Update Pass, and the runtime-evidence debugging method. The flows run the same work for you, and `plan-flow` and `execute-flow` read these guides where they need the contract.

### Hold

The state of a confirmed finding at or above its hold bar, its `bar` when that is above 0, else 0.6, so a doc finding's bar of 0 holds at 0.6, that is still open after its one fix round. The execute run records a `Finding held:` line and finishes its stages, and the finding stays unsettled until a [ruling](#ruling), the cap split, or the ship run's fix under a for-the-pr ruling settles it. See [ADR 0037](decisions/0037-held-findings-settle-by-ruling.md).

### Investigate

The route for a brief whose outcome is a finding and not a change, run by an `investigate` worker that changes no repo file and reports the finding to the lead.

### Items line

One bullet under a brief note's `### Items` of the form `- <item> | <direction> | <worker or -> | <plan note link or -> | <state>`. `scripts/brief-items.py write` writes or replaces one such line and fills the worker field from the worker records. See [Brief note](#brief-note).

### Lead chain

The sessions one lead has run under, linked by lead-succession facts from the newest id back. See [context-worker-records.md](context/context-worker-records.md).

### Lead chores

The work a lead does itself. It talks to the user, crawls, decides, starts, steers and removes workers, keeps the brief note, passes the user's typed word on to the worker that performs a refused git step, and decides when the closing step runs. It runs no flow. Its only git commands are the `git worktree add` that [ADR 0022](decisions/0022-lead-makes-the-worktree-for-every-file-writing-worker.md) gives the lead, run through its implementer subagent, and the read-only `git ls-remote` and `git rev-parse` reads the closing step needs. It runs no other git command. Everything else is work, and a worker does it. See [ADR 0025](decisions/0025-lead-directs-and-never-does-the-work.md).

### Lead session

The session the user starts that can start worker sessions, because its `claude --help` lists `--bg`, and whose transcript does not open as a worker. It owns the worker sessions it spawns, is the gate between their phases, and runs no flow itself and does only its chores. A session that cannot start worker sessions, or that holds `TOOLKIT_LEAD_FLOWS=1`, is not a lead. It may carry the optional `lead-<name>` name that crawl suggests, with a name for the whole job.

### Lead's desk

All brief notes of a project whose `status` is open.

### Lead's notes

The `## Lead's notes` section of a brief note, below the user's words, with the items, the decisions made on the user's behalf, and what waits on the user. The lead never edits the user's sections above it.

### Lower-bar path

A path listed under `## Lower-bar paths` in `REVIEW.md` on the base branch, where the reproduction and fix bar for a code finding is 0.3 instead of 0.6. A repo with no such section has none. See [ADR 0039](decisions/0039-lower-bar-paths-and-one-test-for-untested-findings.md).

### Model ceiling

The strongest model any agent or worker session a lead starts may run on, Opus, unless the user named a higher model in a run option or in their own `~/.claude/toolkit-models.json`. See [ADR 0016](decisions/0016-opus-model-ceiling.md).

### Module checkout fact

The `module-checkout` fact that the lead records with `worktree-fact.py record --module` after the execute report of a several-repos note, one per nested module checkout inside a plan worktree, holding the package, the checkout path, its branch and the plan worktree that holds it. Like a [worktree fact](#worktree-fact) it names a place and is no permission. See [ADR 0050](decisions/0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md).

### Next-step script

`scripts/lead-next.py`, which reads the status lines of one worker script call and prints the one action the lead takes for each line and its reason, and never acts. It also prints crawl's plan flow offer form through its `offer` subcommand. See [ADR 0040](decisions/0040-the-lead-reads-its-next-step-from-a-script.md).

### Note line kind

One kind of line that a flow writes under Plan Changes During Execution, such as `Launch:` or `Remember:`, listed with its writer, its readers and the task that moves it into a fact. See [the note line kinds](context/context-note-line-kinds.md).

### Once step

A Validation Step marked `[once]` after its number, a paid or slow step that the execute run runs in exactly one pass, its own `verify:once` pass on the final tree. A failed once step is held, and it never runs again without the user's `Once step rerun:` line. See [ADR 0038](decisions/0038-validation-steps-declare-what-they-cover.md).

### Outcome code

The code a toolkit script prints first on its one status line, paired with a fixed exit code, which the calling instruction acts on. It is not the grill's [outcome line](#outcome-line). See [the status line pattern](context/context-script-status-lines.md).

### Outcome line

The one-line statement of the outcome as the grill understands it, always shown for the user to correct, even when nothing else needs asking.

### Outside writer's line

A note line or summary that a tool outside the toolkit writes, which a flow reads as text because that writer records no fact. The one such line is the `start-work:` summary. See [the note line kinds](context/context-note-line-kinds.md#outside-writers-lines).

### Owed question

A run option question that `run-options.py owed` prints for a plan because the note and a cache for the same plan leave its keys missing. See [scripts](scripts.md#run-optionspy).

### Pack

The prepared material an agent receives so that it does not search for it.

### Person kind

A [fact kind](#fact-kind) that records something the user said, such as a review or a raised cap. The lead records it only on the user's own typed words, and it is never a permission source.

### Plan paths

The paths the ship runner's merge gate lets a fix commit change: the files of every [record commit](#record-commit) plus the current shipping record's paths. See [ADR 0047](decisions/0047-the-merge-gate-reads-plan-paths-from-record-commits.md).

### Plan worktree

The worktree the lead creates with `git worktree add` under `.claude/worktrees/<planName>` from the main checkout, or under ceiling `none` hands the command to the user. It outlives its workers until the closing step. See [ADR 0020](decisions/0020-lead-owns-plan-worktrees.md).

### Planning grill

The grill that runs in every planning flow, after discovery and before the plan is drafted, one question at a time with a recommended answer each.

### Post-merge run

A workflow run or pipeline that the push of a merge commit to the merge target starts, read on that merge commit. The merge target is the default branch unless `baseBranch` is set. The ship runner reads every one before it tags, reruns a failed one once, and holds the tag and the release entry while one stays red, and the closing step makes the same read. See [ADR 0029](decisions/0029-post-merge-runs-gate-the-release.md).

### Read-back

The script output that quotes the user's own typed turns and answered question forms from the lead's current session transcript, verbatim with their times, after a compaction. It grants nothing and no guard reads it. See [ADR 0042](decisions/0042-the-lead-reads-back-the-users-typed-words.md).

### Readying

The read-only checks and the add commands that make a plan's worktree ready before a session enters it, ending in the [worktree fact](#worktree-fact). See [ADR 0050](decisions/0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md).

### Receipt

The state file's record that a worker's model received a lead message, observed from the worker's transcript by script. See [ADR 0036](decisions/0036-receipts-are-observed-not-reported.md).

### Record commit

A commit the ship runner's commit stage made from a shipping record, as the `ship-commit` fact history lists them. A commit made by a fix stage of the runner is never a record commit.

### Remember guard

The `remember-guard.sh` Stop hook. It warns the user when a reply has a line that begins `Suggested commit` while the session's in-progress plan note has no `Remember:` line and no `Remember pass owed:` line under Plan Changes During Execution. It only warns and never blocks. `validate-plan.py` enforces the line at completion: it rejects a plan at status completed, created on or after 2026-10-18, that has no `Remember:` line there, or whose `Remember pass owed:` line has no `Remember:` line after it.

### Remember pass

The once-per-slice step that routes the durable facts a slice surfaced. One `implementer` stages shareable facts about the repo as proposed `docs/context/` content behind the conductor's consent gate, and folds every other fact into vault topic notes. `red-team` step 7b or the execute flow runs it after the doc pass, or `plan-guide` Session Closure runs it if neither has. A `Remember:` line records that it ran. A `Remember pass owed:` line with no `Remember:` line after it records that the execute flow could not finish the pass and a later session's Session Closure owes it. The Doc Update Pass keeps existing docs accurate about what changed. The remember pass records what the slice learned.

### Result code

The kebab word from the ship runner's frozen `CODES` table that names one stop reason, carried in `blockedCodes` at the same index as its sentence in `blocked`. Readers branch on the code, never on the sentence, and fail closed on a code the table lacks. See [ADR 0051](decisions/0051-runner-results-carry-codes.md).

### Reviewed by user

A `Reviewed by user: <sha>` plan note line naming a commit the user read, which the ship flow's merge check accepts as part of the shipping record. Only the user writes it, or the lead on the user's typed word.

### Ruling

A `run-ruling` [fact](#fact-kind) that settles one held finding as did not matter, intentional or for the PR, written by the worker's lead or on the user's own words, and read only by `run-rulings.py` for execute-flow section 8 and the ship flow's direction read. It is never a permission. See [ADR 0037](decisions/0037-held-findings-settle-by-ruling.md).

### Run fact

One recorded fact about a run, such as a worker's state, a step's result or a seat's holder. The [state file](#state-file) holds it.

### Seat queue

The order in which sessions wait for a repo's main checkout, kept by `scripts/seat-queue.sh` as one file per joined session in the git common dir. Each entry is named `<join epoch seconds>-<sessionId>`, and sessions outside the main checkout take turns sorted by entry name, so an earlier join second comes first, and joins in the same second go in session id order. A lock lets one session at a time take its turn. An entry is seated from its session's turn until the release, and a seated entry holds the seat. An entry drops out once two reads of the live session list, 5 seconds to 10 minutes apart, miss its session. A session in the main checkout with no entry holds every waiter until it ends or moves into a linked worktree. The waiting run's own lead holds no seat and never blocks it. The run waits for any other such session as for any other holder, up to the wait bound that [scripts.md](scripts.md#seat-queuesh) states. Only a live session can join, one whose agents row lists a pid, and only from a shell that can signal other sessions' pids, which a sandboxed shell cannot. The seat run waits in the queue through a background watcher.

### Seat run

Section 11 of the `execute-flow` skill. It runs the Validation Steps that a worktree run deferred, against the running local stack, from a session in the main checkout, which a session inside the plan's worktree reaches by waiting in the seat queue for its turn and then leaving it with ExitWorktree keep. It runs after the slice is committed and before it is pushed: the ship flow commits and stops, and a pass lets it go on from the push. It checks the committed plan branch out in a free and clean main checkout, runs the steps through the execute runner's panel and cold read with the failing names the worktree run carried, and restores the branch the main checkout was on. Under a lead it writes no repo file in the main checkout and runs no fix round, so a failing step or a held finding is fixed by a worker in the plan's worktree, which commits before the next seat run. With no lead it fixes and commits in the main checkout under `mr` or `merge`. A pass records `Seat run passed:` with the plan branch tip, which lets the ship flow push that commit and lifts its cap at mr. On a several-repos note it covers every repo, after every repo commits and before any push, and points each module's installed copy at the module's plan commit. See [ADR 0018](decisions/0018-seat-run-covers-several-repos.md) and [ADR 0024](decisions/0024-seat-run-before-push.md). An `[e2e]` step is a Validation Step that carries `[e2e]` directly after its number, which marks it as needing the running local stack. A worktree run defers it, and the `e2e` run option and the seat run read the same marker.

### Seat worker

The execute worker `worker-execute-<key>-seat` that the lead starts with `--seat` and `--cwd` in the main checkout, or with `--seat` and `--cwd` in the projects root on a several-repos note, to run the seat run. It starts after the ship flow's commit and before its push, and it writes no repo file. The lead removes it once it accepts its report. See [ADR 0020](decisions/0020-lead-owns-plan-worktrees.md) and [ADR 0024](decisions/0024-seat-run-before-push.md).

### Standing grant

The user's own words, recorded in a brief note's Lead's notes, that let the lead approve the plans and merge the PRs of a named set of items. It ends when those items close or on his word, and it never covers a release, anything destructive, a ticket filing or an edit of his own files.

### State file

The one local file that holds the facts of a run, written only by scripts and hooks. It sits at `<Claude config dir>/toolkit/state.db`, one per machine, and `scripts/state.py` writes and reads it. See [scripts.md](scripts.md#statepy).

### Status block

The read-only part of a plan note that a script prints from the [state file](#state-file), under its own `## Run status` heading, with a stored hash. Nothing reads it back as a record. See [ADR 0044](decisions/0044-the-plan-note-shows-a-status-block-printed-from-the-state-file.md).

### Straight to execute

The route that builds with no plan note, run by a build worker in a worktree the lead made. Its note records `route: execute`, and `direct-steps.py` records and reads its step facts. An older note that records `direct-chain` or `direct-drive` finishes on the older version.

### Test clock

A clock file inside a test's own temp folder that a watcher script, `worker-watch.sh`, `watch-mr.sh` or `seat-queue.sh`, reads in place of the wall clock, and whose wait moves forward without sleeping. A watcher script that runs from a plugin install never reads it. See [ADR 0041](decisions/0041-watcher-scripts-take-a-test-clock.md).

### Thread mode

The `thread_mode` run option, `manual` or `automatic`, which decides how the ship flow handles third-party review bot threads. Manual reports a verdict and a recommendation per thread and posts nothing. Automatic fixes the real threads, posts a pushback on the false ones, and resolves them. A note without the key reads as manual. See [ADR 0017](decisions/0017-bot-thread-modes.md).

### Thread ruling

A `run-ruling` fact with the `run_id` `ship-thread`, the finding `thread:<repo name>:<id>`, outcome `for-the-pr` and a direction, which the lead writes and which lets the ship runner fix that one review thread. Its fix is spent once a `Carried fix: ... Ruled thread <id>` line is on the note.

### Ticket Adapter

A skill that turns an external ticket reference into a brief. Fetching and recording is the adapter's job. It creates a ticket only on the user's yes to a draft it showed, and never judges or changes an existing ticket.

### Ticket question

The one question, asked before any branch or plan name is derived for work with no ticket, whether to use an existing ticket, create one, or go without. The answer is recorded once, on the plan note's `ticket` key or in the session cache beside the work it answers, so it is never asked twice for the same work.

### Topic recall

The lookup `scripts/topic-recall.py` runs over the vault's topic notes and, when given `--repo-root`, the repo's `docs/` folder. It ranks hits by the query words found in each title and summary. The session-start hook injects the top hits for the current repo. `plan-guide`, `execution-guide`, and `crawl` run it with the task words before they read code.

### Untested finding

A review finding no verifier returned a verdict on, recorded `Finding untested:`. An important one is held for a [ruling](#ruling), and any other stays under To settle. An unreproduced finding differs: a verifier tried it and could not reproduce it. See [ADR 0039](decisions/0039-lower-bar-paths-and-one-test-for-untested-findings.md).

### Vault

The folder of markdown notes that the toolkit writes plan notes and topic notes into. Any folder works, and no note-taking app is required.

### Worker entry

The state file's record that a lead started a worker session, keyed by the worker's full session id, carrying its name, type, plan and the spawning lead's full session id. See [ADR 0035](decisions/0035-worker-records-follow-the-lead-chain.md).

### Worker session

A background session a lead spawns with `claude --bg` on the user's typed yes, named `worker-<type>-<key>`, which reports to its lead by message. It has one job, which its template states as its sole purpose, so a later phase runs in a fresh worker session of that phase's type, and only a ship worker merges. See [ADR 0030](decisions/0030-one-job-per-worker.md). It is not a subagent: the doctrine's plain word "worker" names a subagent. The lead removes it with `worker-remove.sh`, which runs `claude stop` and `claude rm`, once it accepts its report, and a plan worker once the user approves the plan or drops it.

### Workflow run fact

The state file fact of kind `workflow-run` that holds the run id and launched script of a plan's latest workflow run of one family, written only by `run-files.py`. See [ADR 0046](decisions/0046-workflow-run-ids-are-state-facts.md).

### Worktree fact

The `seat-worktree` fact that the session which readied a plan's worktree records, the lead on the worker path or a session that is not a worker on the run-here path. On a several-repos note the readying lead records one per top-level repo and one per external module checkout. It is the one source of those worktrees for the ship spawn folder, the ship opening, the merge guard's `cd` form and every re-entry. It names a place and is no permission: its session is attributed and not proven, so the merge guard's folder bound, the grant, the base rule and the review proof decide a merge. See [ADR 0050](decisions/0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md).
