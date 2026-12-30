# Docs index

Every page under `docs/`, with what each covers. The root [`README.md`](../README.md) covers install, setup and updating.

## The components

- [`prerequisites.md`](prerequisites.md): the CLI prerequisites, what each is for, and the install and auth commands.
- [`skills.md`](skills.md): the skills, what each does and when it fires.
- [`brief-template.md`](brief-template.md): the shape of the brief that opens a piece of work.
- [`agents.md`](agents.md): the 14 worker agents and the conductor and leaf-worker model.
- [`commands.md`](commands.md): the nine slash commands, among them `/toolkit:setup`, `/toolkit:topic`, `/toolkit:override`, `/toolkit:report-bug` and the thinking tools.
- [`hooks.md`](hooks.md): the sixteen hooks that run once the plugin is installed, with no opt-in: what each blocks, what it only asks, its environment variables, and how it fails safe.
- [`rules.md`](rules.md): the write-time rules injected into every session and every worker.
- [`scripts.md`](scripts.md): the shipped scripts and their guardrails.
- [`workflows.md`](workflows.md): the multi-agent workflows, which are the review engine, the plan flow, the execute flow and the ship flow.

## How it works

- [`../plugins/toolkit/README.md`](../plugins/toolkit/README.md): the conductor-and-workers model and the design decisions behind it.
- [`../plugins/toolkit/CLAUDE.md`](../plugins/toolkit/CLAUDE.md): the doctrine index, one concern per file under [`doctrine/`](../plugins/toolkit/doctrine).
- [`overrides.md`](overrides.md): how to replace any doctrine file, rule, agent or skill with your own copy, and how `/toolkit:override` works.
- [`context-economics.md`](context-economics.md): how prompt-cache mechanics drive cost, and the practices and doctrine that follow from it.
- [`../VERIFY.md`](../VERIFY.md): the live-session verification checklist. The mechanical battery is `verify.sh`.
- [`../REVIEW.md`](../REVIEW.md): the review rules the review panel reads from the default branch, and the high-risk paths that pick the full six-reviewer panel.

## Glossary

- [`glossary.md`](glossary.md): the terms the docs, skills and doctrine use with one fixed meaning.

## Decision records

- [`0001`](decisions/0001-jira-transport-jira-cli-over-acli.md): Jira transport, community jira-cli over official acli.
- [`0002`](decisions/0002-worker-resume-vs-fresh-spawn.md): Worker resume vs fresh spawn.
- [`0003`](decisions/0003-run-options-on-the-plan-note.md): Run options on the plan note.
- [`0004`](decisions/0004-execute-flow-asks-nothing-after-approval.md): Execute flow asks nothing after approval.
- [`0005`](decisions/0005-approval-offers-the-execute-flow.md): Approval offers the execute flow.
- [`0006`](decisions/0006-ship-flow-merges-unattended.md): Ship flow merges unattended.
- [`0007`](decisions/0007-ticket-question-and-creation-on-yes.md): Ticket question and ticket creation on the user's yes.
- [`0008`](decisions/0008-crawl-session-is-the-parent.md): Crawl session is the parent. Superseded by [`0015`](decisions/0015-lead-and-worker-sessions.md).
- [`0009`](decisions/0009-seat-queue-in-the-git-common-dir.md): Seat queue in the git common dir.
- [`0010`](decisions/0010-plans-span-several-repos.md): Plans span several repos.
- [`0011`](decisions/0011-execute-flow-caps-runs-per-plan.md): Execute flow caps runs per plan.
- [`0012`](decisions/0012-grill-is-a-fixed-step-of-planning.md): Grill is a fixed step of planning.
- [`0013`](decisions/0013-rewrite-history-in-place-before-going-public.md): Rewrite history in place before going public.
- [`0014`](decisions/0014-versioned-releases-on-the-maintainers-decision.md): Versioned releases on the maintainer's decision.
- [`0015`](decisions/0015-lead-and-worker-sessions.md): Lead and worker sessions.
- [`0016`](decisions/0016-opus-model-ceiling.md): Opus model ceiling.
- [`0017`](decisions/0017-bot-thread-modes.md): Bot thread modes. Amends [`0006`](decisions/0006-ship-flow-merges-unattended.md).
- [`0018`](decisions/0018-seat-run-covers-several-repos.md): Seat run covers several repos. Amends [`0010`](decisions/0010-plans-span-several-repos.md).
- [`0019`](decisions/0019-draft-mr-opens-at-first-push.md): Draft MR opens at first push. Amends [`0006`](decisions/0006-ship-flow-merges-unattended.md).
- [`0020`](decisions/0020-lead-owns-plan-worktrees.md): Lead owns plan worktrees. Amends [`0015`](decisions/0015-lead-and-worker-sessions.md) and [`0009`](decisions/0009-seat-queue-in-the-git-common-dir.md).
- [`0021`](decisions/0021-lead-removes-workers-through-a-script.md): Lead removes workers through a script. Amends [`0020`](decisions/0020-lead-owns-plan-worktrees.md).
- [`0022`](decisions/0022-lead-makes-the-worktree-for-every-file-writing-worker.md): Lead makes the worktree for every file-writing worker. Amends [`0020`](decisions/0020-lead-owns-plan-worktrees.md).
- [`0023`](decisions/0023-lead-never-runs-the-plan-or-execute-flow.md): Lead never runs the plan or execute flow. Amends [`0005`](decisions/0005-approval-offers-the-execute-flow.md) and [`0015`](decisions/0015-lead-and-worker-sessions.md).
- [`0024`](decisions/0024-seat-run-before-push.md): Seat run before push. Amends [`0004`](decisions/0004-execute-flow-asks-nothing-after-approval.md), [`0020`](decisions/0020-lead-owns-plan-worktrees.md) and [`0022`](decisions/0022-lead-makes-the-worktree-for-every-file-writing-worker.md).
- [`0025`](decisions/0025-lead-directs-and-never-does-the-work.md): Lead directs and never does the work. Amends [`0015`](decisions/0015-lead-and-worker-sessions.md), [`0023`](decisions/0023-lead-never-runs-the-plan-or-execute-flow.md) and [`0024`](decisions/0024-seat-run-before-push.md).
- [`0026`](decisions/0026-every-worker-question-goes-through-the-lead.md): Every worker question goes through the lead. Supersedes the Questions bullet of [`0015`](decisions/0015-lead-and-worker-sessions.md).
- [`0027`](decisions/0027-brief-note-is-the-leads-desk.md): Brief note is the lead's desk.
- [`0028`](decisions/0028-merge-grant-comes-from-the-leads-spawn-call.md): Merge grant comes from the lead's spawn call.
- [`0029`](decisions/0029-post-merge-runs-gate-the-release.md): Post-merge runs gate the release.
- [`0030`](decisions/0030-one-job-per-worker.md): One job per worker. Amends [`0015`](decisions/0015-lead-and-worker-sessions.md) and [`0028`](decisions/0028-merge-grant-comes-from-the-leads-spawn-call.md).
- [`0031`](decisions/0031-run-state-in-one-local-state-file.md): Run state in one local state file.
- [`0032`](decisions/0032-one-release-and-no-reader-for-old-run-state.md): One release and no reader for old run state.
- [`0033`](decisions/0033-run-facts-append-only-with-checked-kinds.md): Run facts append-only with checked kinds.
- [`0034`](decisions/0034-ship-opening-reads-facts-and-checks-worktrees.md): Ship opening reads facts and checks worktrees.
- [`0035`](decisions/0035-worker-records-follow-the-lead-chain.md): Worker records follow the lead chain. Amends [`0015`](decisions/0015-lead-and-worker-sessions.md), [`0020`](decisions/0020-lead-owns-plan-worktrees.md), [`0021`](decisions/0021-lead-removes-workers-through-a-script.md), [`0022`](decisions/0022-lead-makes-the-worktree-for-every-file-writing-worker.md) and [`0023`](decisions/0023-lead-never-runs-the-plan-or-execute-flow.md).
- [`0036`](decisions/0036-receipts-are-observed-not-reported.md): Receipts are observed, not reported.
- [`0037`](decisions/0037-held-findings-settle-by-ruling.md): Held findings settle by ruling.
- [`0038`](decisions/0038-validation-steps-declare-what-they-cover.md): Validation Steps declare what they cover.
- [`0039`](decisions/0039-lower-bar-paths-and-one-test-for-untested-findings.md): Lower-bar paths and one test for untested findings.
- [`0040`](decisions/0040-the-lead-reads-its-next-step-from-a-script.md): The lead reads its next step from a script. Amends [`0015`](decisions/0015-lead-and-worker-sessions.md) and [`0027`](decisions/0027-brief-note-is-the-leads-desk.md).
- [`0041`](decisions/0041-watcher-scripts-take-a-test-clock.md): Watcher scripts take a test clock.
- [`0042`](decisions/0042-the-lead-reads-back-the-users-typed-words.md): The lead reads back the user's typed words. Amends [`0028`](decisions/0028-merge-grant-comes-from-the-leads-spawn-call.md).
- [`0043`](decisions/0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md): The ship spawn folder comes from the lead's worktree fact. Amends [`0028`](decisions/0028-merge-grant-comes-from-the-leads-spawn-call.md) and [`0034`](decisions/0034-ship-opening-reads-facts-and-checks-worktrees.md).
- [`0044`](decisions/0044-the-plan-note-shows-a-status-block-printed-from-the-state-file.md): The plan note shows a status block printed from the state file.
- [`0045`](decisions/0045-flows-route-on-the-flow-outcome-fact.md): Flows route on the flow-outcome fact. Amends [`0034`](decisions/0034-ship-opening-reads-facts-and-checks-worktrees.md).
- [`0046`](decisions/0046-workflow-run-ids-are-state-facts.md): Workflow run ids are state facts.
- [`0047`](decisions/0047-the-merge-gate-reads-plan-paths-from-record-commits.md): The merge gate reads plan paths from record commits.
- [`0048`](decisions/0048-the-ship-runner-keeps-the-remote-branch.md): The ship runner keeps the remote branch. Amends [`0006`](decisions/0006-ship-flow-merges-unattended.md).
- [`0049`](decisions/0049-public-text-strict-stops-the-carried-commit-for-a-read.md): Public text strict stops the carried commit for a read.
- [`0050`](decisions/0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md): The worktree fact is the one source of the plan worktree. Amends [`0009`](decisions/0009-seat-queue-in-the-git-common-dir.md), [`0010`](decisions/0010-plans-span-several-repos.md), [`0022`](decisions/0022-lead-makes-the-worktree-for-every-file-writing-worker.md), [`0034`](decisions/0034-ship-opening-reads-facts-and-checks-worktrees.md) and [`0043`](decisions/0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md).
- [`0051`](decisions/0051-runner-results-carry-codes.md): Runner results carry codes.
- [`0052`](decisions/0052-the-merge-grant-is-read-in-a-window-at-the-spawn-offset.md): The merge grant is read in a window at the spawn offset. Amends [`0028`](decisions/0028-merge-grant-comes-from-the-leads-spawn-call.md).

## Context notes

- [`context-execute-flow-adjudication.md`](context/context-execute-flow-adjudication.md): Execute flow adjudication.
- [`context-git-tree-state-capture.md`](context/context-git-tree-state-capture.md): Git tree state capture.
- [`context-github-issue-commands.md`](context/context-github-issue-commands.md): GitHub issue commands.
- [`context-hooks-test-suite.md`](context/context-hooks-test-suite.md): Hooks test suite.
- [`context-macos-script-portability.md`](context/context-macos-script-portability.md): macOS script portability.
- [`context-model-routing.md`](context/context-model-routing.md): Model routing.
- [`context-note-line-kinds.md`](context/context-note-line-kinds.md): Note line kinds.
- [`context-plan-note-section-checks.md`](context/context-plan-note-section-checks.md): Plan note section checks.
- [`context-planning-scripts.md`](context/context-planning-scripts.md): Planning scripts.
- [`context-plugin-packaging.md`](context/context-plugin-packaging.md): Plugin packaging.
- [`context-review-scoring.md`](context/context-review-scoring.md): Review scoring.
- [`context-run-rulings.md`](context/context-run-rulings.md): Run rulings reader.
- [`context-script-status-lines.md`](context/context-script-status-lines.md): Script status lines.
- [`context-ship-flow-constraints.md`](context/context-ship-flow-constraints.md): Ship flow constraints.
- [`context-state-file.md`](context/context-state-file.md): State file.
- [`context-watch-mr.md`](context/context-watch-mr.md): Watch MR script.
- [`context-worker-records.md`](context/context-worker-records.md): Worker records.
- [`context-worker-session-entries.md`](context/context-worker-session-entries.md): Worker session entries.
- [`context-worker-templates.md`](context/context-worker-templates.md): Worker templates.
- [`context-worker-watch.md`](context/context-worker-watch.md): Worker watch internals.
- [`context-workflow-script-authoring.md`](context/context-workflow-script-authoring.md): Workflow script authoring.
- [`context-worktree-seat.md`](context/context-worktree-seat.md): Worktree seat.

## Outside tools the docs name

- Mission Control: the maintainer's separate session dashboard. Some docs name it because it launches sessions or reads plan notes, and nothing in the toolkit requires it.
- Warden: an open source Docker environment for Magento. The execute flow detects it and runs the Composer install inside its `php-fpm` container.
