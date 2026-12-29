---
name: plan-guide
description: >-
  MANDATORY companion for plan work. Invoke BEFORE creating, filling in, updating, or
  closing out any plan note (plan - <name>.md) in the vault — including
  pre-scaffolded plan notes — and at the start and end of any planning or
  execution session tied to a plan. Contains the canonical artifact locations, naming
  rules, plan frontmatter and sections, planning steps, status lifecycle, session
  recording, and session closure rules. Do not write or edit
  a plan note without this loaded. A request naming the plan flow or the plan workflow
  goes to the plan-flow skill, which loads this guide for the plan note contract.
---

# Plan Guide

This skill is the single source of truth for the plan-first workflow: where artifacts live, how they are named, what a plan note contains, the planning steps, the status lifecycle, and session closure. The always-loaded invariants (plan-first, approval gate, orchestration rules, git safety) live in the toolkit's CLAUDE.md doctrine and your global config; this file holds the mechanics.

## Workflow: Plan → Execute → Session

For non-trivial development tasks, use a plan-first workflow.

Do not begin implementation until the plan has been written and explicitly approved by the user. The straight to execute route the user picks at `crawl`'s route question is the one exception, as the `route` key under Required plan frontmatter defines.

### Canonical artifact location

Workflow artifacts are written directly into the vault, at the location the vault config defines, `~/.claude/toolkit-vault.json`, or `~/.claude/obsidian-sync.json` when that file is absent, (`vault_path` + `plan_folder_template`):

    <vault_path>/<plan_folder_template>
    e.g. with the default template: <vault_path>/AI/Claude-Code/Projects/{repo_name}/{date}-{plan_name}/

The plan name must be short, lowercase, kebab-case, and derived from the task purpose. The date is the local date (YYYY-MM-DD) when the plan is created. The plan name must match: `^[a-z0-9][a-z0-9-]*$`

### Artifact naming

Every artifact filename embeds the plan name so note names are unique across the vault and wiki links resolve unambiguously:

    {artifact} - {plan_name}.{ext}

Canonical artifact:

- `plan - <plan-name>.md`

Optional sibling artifacts created by other skills (e.g. `handoff - <plan-name>.md` from the handoff skill) and supporting notes created inside a plan directory follow the same pattern: `{artifact} - <plan-name>.md` (e.g. `security-review - example-sso-login.md`, `flow-diagrams - abc-123-example-feature.md`). The artifact part is short kebab-case.

Never create generically named artifacts (`plan.md`, `handoff.md`, `security-review.md`) in the vault. Generic names collapse into indistinguishable graph nodes and make wiki links ambiguous across plans.

Because filenames derive from the plan name, plan names must be unique across the entire vault, not just within one repo. Check for collisions with `plan-naming.py name --check-vault` (§ Plan name derivation) before creating a plan directory, and if it prints TAKEN, derive a more specific name.

### Child plans (parent/child directories)

A plan directory MAY contain child plans alongside the parent note — the shape for umbrella work like an incident investigation that spawns many remediation tasks:

- The parent is `plan - <plan-name>.md` where `<plan-name>` matches the directory suffix. Children are additional `plan - <child-slug>.md` notes in the same directory, each with FULL plan frontmatter (own `plan:`, `status`, `branch`, `modules:`, `sessions:`).
- Child slugs follow the same rules as plan names (kebab-case, vault-unique).
- Children carry `parent: <plan-name>` in frontmatter.
- Children never inherit the parent's ticket. Each child links its own ticket or has none.
- Children are full plans in their own right (own approval, stage, branch/MR tracking, reviews, worklogs). Tooling that visualizes plans should group them under their parent.

### Plan name derivation

If the user provides an issue, ticket, Jira key, GitHub issue number, or task ID, include it at the start of the derived plan name.

Derive the name with `python3 -I <plugin-root>/scripts/plan-naming.py name --words '<words that name the work>' --ticket '<ticket value>'`, and add `--check-vault --kind plan` to check the vault per § Artifact naming. A ticket goes in `--ticket` in any form `plan-naming.py ticket` reads, so `#789` becomes `issue-789`, and any other prefix, such as `MAG_321`, stays in `--words`. Output must match: `^[a-z0-9][a-z0-9-]*$`. `NAME` prints the plan name. `TAKEN` names the note that already holds the name, and `VAULT_UNREADABLE` means the vault config or its notes root cannot be read. REFUSED_VALUE means the words give no name that matches the pattern or the ticket is not a value the Ticket subsection of § Run options records.

Examples:

- `CR-123 Runtime error handling` → `cr-123-runtime-error-handling`
- `SHOP-456 credit memo source selection` → `shop-456-credit-memo-source-selection`
- `#789 fix loader bug` → `issue-789-fix-loader-bug`
- `MAG_321 URL rewrite regeneration` → `mag-321-url-rewrite-regeneration`

If no ticket or issue is provided, the asker that the Ticket subsection of § Run options names settles it first with the ticket question, and the name comes from the task only when the answer is `none`. A wayfinder parent and an incident take their names from the task only, because neither names a branch. A plan whose note already exists keeps its name. If the ticket format is ambiguous, ask before writing.

Example (with the default template):

    <root_folder>/Projects/my-repo/2026-05-19-cr-123-runtime-error-handling/

Resolve the vault path and folder template from the vault config: `~/.claude/toolkit-vault.json`, or `~/.claude/obsidian-sync.json` when that file is absent.

### Repo-local plans directory

Do not write workflow artifacts (plan, handoff, and session notes) to repo-local `.claude/plans/`. The vault is the only location for these workflow artifacts; it does not govern repo-owned knowledge artifacts (facts, decisions, playbooks, glossary), which follow `doctrine/repo-artifacts.md` instead.

### Built-in plan directory

`~/.claude/plans/` is Claude Code's built-in plan mode directory. It is not part of this workflow.

## Required Artifacts

The one required artifact, written to the vault plan directory:

- `plan - <plan-name>.md` — the single source of truth. A living document: kept current during execution (decisions, gaps, deviations) so it records both what was intended and what actually happened. Carries its own session history and worklogs in frontmatter.

Other skills may create optional sibling artifacts in the same directory (e.g. `handoff - <plan-name>.md`); each is linked from the plan's Linked Artifacts section when — and only when — it is actually created.

The plan note plus git (the branch diff and, after a squash-merge, the squashed commit) plus the session ids recorded on the plan are the complete record of what was done. Execution details belong in the plan note under "Plan Changes During Execution". Topic notes (the cross-plan knowledge layer) are maintained during planning and execution, not written at finalization.

Write every vault file atomically. To create a file, Write the content to a `.tmp.md` file beside the destination, then move it into place with the toolkit's `scripts/vault-fs.sh mv`. To change an existing plan note or evidence note, send only the changed lines: copy the note to its `.tmp.md` sibling with `vault-fs.sh cp`, Read the copy with `offset` and `limit` around each change, Edit the copy, then `vault-fs.sh mv` it over the note. Every skill that changes an existing plan note takes this changed-lines path, with one exception: a fill of most of a note's sections, such as `plan-flow`'s fill of a pre-scaffolded note, Writes the whole filled note to the `.tmp.md` file, because its new lines are most of the note. Topic notes keep the whole Write that `commands/topic.md` and the execute runner's remember pass define. `vault-fs.sh index` prints a plan note's section heading lines, and the frontmatter ends before the first section. Read the copy in ranges, because a whole-file Read of a long note costs context and the Read tool refuses a file over its size cap. Each Edit anchor must be unique in the copy. If the Edit tool or the Write tool refuses the copy, remove the copy with `vault-fs.sh rm`, Write the whole content to the same `.tmp.md` path as a new file, then `vault-fs.sh mv` it over the note, because the Write tool refuses an existing file that the session has not read. The Read of the copy needs Read permission on the vault, and `/toolkit:setup` check 6 offers a vault Read rule. The vault path can contain spaces. The `.tmp.md` suffix keeps the markdown hooks firing on the temporary write. `vault-fs.sh` takes paths relative to `vault_path` plus `root_folder` from the vault config, `~/.claude/toolkit-vault.json`, or `~/.claude/obsidian-sync.json` when that file is absent, so a plan note path starts at `Projects/<repo>/...`. `<plugin-root>` is `../..` from this skill's base directory when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in this session's context, else the installed root that `jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json` prints. Worked example with the default template:

    Write tool target: <vault_path>/<root_folder>/Projects/my-repo/<date>-example-feature/plan - example-feature.tmp.md
    bash <plugin-root>/scripts/vault-fs.sh mv "Projects/my-repo/<date>-example-feature/plan - example-feature.tmp.md" "Projects/my-repo/<date>-example-feature/plan - example-feature.md"
    Change: bash <plugin-root>/scripts/vault-fs.sh cp "Projects/my-repo/<date>-example-feature/plan - example-feature.md" "Projects/my-repo/<date>-example-feature/plan - example-feature.tmp.md"
    Read with offset and limit, then Edit: <vault_path>/<root_folder>/Projects/my-repo/<date>-example-feature/plan - example-feature.tmp.md
    Then the mv line above.

## Plan Sync

After creating or refining the plan note, it is written directly to the vault plan directory. There is no separate sync step for new plans.

If the plan note cannot be written to the vault (vault missing, path error, sync issue), stop and report the failure. Do not write repo-local workflow artifacts.

### Do not write if

- The active plan directory is ambiguous.
- The plan note does not exist or has not been created yet. (Exception: an expedition's `work - <name>.md` and `brief - <name>.md`, and an incident investigation's `incident - <name>.md`, precede the plan note by design. Each derives the plan name at ingestion per this skill's naming rules, so the artifact carries the eventual plan name and lands in the eventual plan directory.)
- The vault config is missing.
- Sensitive data may be present in the artifacts.
- The user explicitly says not to write.

If writing is skipped, state exactly why.

### Validate the plan note

The toolkit's `scripts/validate-plan.py` (same directory as vault-fs.sh; resolve the plugin root the same way) mechanically checks a plan note against this contract: filename and slug, required frontmatter keys, status lifecycle values, parent/child directory shape, session-entry structure and id uniqueness, required headings, and no retired-artifact links. Read-only, zero dependencies beyond python3:

    python3 -I <plugin-root>/scripts/validate-plan.py "<plan note path>"

Run it and require exit 0:

- after creating or changing a plan note, before treating the write as successful;
- before presenting a completed plan for approval (setting `status: review`);
- before beginning execution of an approved plan;
- before declaring session closure complete.

A failure is corrected or reported to the user — never silently ignored. The validator proves the mechanical contract only; whether the content is a good plan remains human and model judgment.

## Plan note (`plan - <plan-name>.md`)

The plan must be written before implementation begins.

Writing style for the plan note follows the vault rules (same as topic notes): plain sentences. Never use em dashes or semicolons to split text. Use separate sentences or commas instead. Never hard-wrap prose: write each paragraph as one continuous line and let the editor soft-wrap. This applies to every markdown file, not just plan notes.

### Required plan frontmatter

```yaml
---
type: plan
date:
created:
updated:
project:
repo:
plan:
status:
approved:
tool: Claude Code
branch:
ticket:
mr:
modules:
repos:
sessions:
tags:
related_topics:
---
```

- `ticket`: the ticket key as the tracker writes it (e.g. `CR-123`), `issue-<n>` for an issue number, or `none` once the user chose to go without (§ Run options, Ticket). Blank means no ticket was given and no answer is recorded, so the next asker the Ticket subsection names asks.
- `approved`: the date (YYYY-MM-DD) the plan was approved. Leave blank until then; it is stamped (by you or tooling) when status moves to `approved`.
- `mr`: the merge/pull request URL once one is opened for the plan's branch. Leave blank until then; record it when the draft MR is created.
- `modules`: for plans that also change owned vendor modules (each its own git repo) **nested under the project repo**, the list of modules touched. Leave blank for single-repo plans (the common case). Each entry has `name` (composer package), `path` (§ Repos and modules), `branch`, and `mr`. Track each module's branch/MR alongside the project's. Example:

```yaml
modules:
  - name: acme/module-payments
    path: vendor/acme/module-payments
    branch: fix/payment-timeout
    mr:
```

- `repos`: for plans that span multiple **sibling top-level repos** (each its own `<projects root>/<repo>`, not nested under another), the list of code repos touched. Use this when `repo` is a grouping rather than a single code repo (e.g. a storefront umbrella covering a backend repo plus a PWA repo). Each entry has `repo` (the directory name under the projects root), `branch`, and `mr`. Each is its own work component with its own branch/MR. Use `modules` for nested vendor modules and `repos` for sibling repos; a plan can use either, both, or neither. § Repos and modules defines the repo set, the branch default and the ship order. Example:

```yaml
repos:
  - repo: shop-backend
    branch: feature/content-types
    mr:
  - repo: shop-pwa
    branch: feature/content-type-renderer
    mr:
```

- `sessions`: the Claude Code work session(s) tied to this plan, oldest first, at most one entry per session id. A plan can span many sessions; most have just one for now. Each entry has `date`, a one-line `summary`, optionally `id` (the session id / transcript file), and optionally `name` (this session's own name as a double-quoted string, per Record the session on the plan). The entry is created when a work session starts (planning and execution alike) and its summary is updated to the real outcome as the session ends (see Record the session on the plan), so the plan carries its full session history. The `id` is the reference point back into the actual transcript if the blow-by-blow is ever needed. Example:

```yaml
sessions:
  - date: 2026-06-14
    summary: Initial plan + first implementation pass
    id:
    name: "worker-execute-csv-export"
```

- `related_topics`: plain strings, not wiki links. Use wiki links only in the body.
- `route`: optional, and not part of the block above. `plan` or `execute`, the route the user picked at `crawl`'s route question. Blank or absent means `plan`. An older note whose `route` is `direct-drive` or `direct-chain` reads as `route: execute` for the ship flow, and `execution-guide` runs no step on it. A note whose `route` is `execute` is a straight to execute note: `execution-guide` § Straight to execute (`<plugin-root>/skills/execution-guide/SKILL.md`) runs it, and a session that opens it loads that section, whose Resume rule says which session resumes from its step facts. A straight to execute note goes from `status: planning` to `in-progress` at the route answer with `approved` blank, and it needs no filled Implementation Steps or Validation Steps and no approval, because the route answer is the user's go-ahead for the build. `validate-plan.py` checks the value against `plan`, `execute`, `direct-drive` and `direct-chain`.
- `approved_by`: optional. `user` or `lead-grant-<YYYY-MM-DD>`, who approved the plan. After approval the lead records `approved_by: user`, or under a recorded standing grant that covers the plan, `approved_by: lead-grant-<date>` after its check against the user's standing decisions. A worker never writes it.
- `brief`: optional. The brief name when the plan's name differs from it. `brief - <brief>.md` exists beside the note or in a sibling directory `*-<brief>`, and `validate-plan.py` checks that.
- Do not invent ticket values. Do not invent tags or topics — use obvious project/task topics only.

### Repos and modules

This subsection is the one definition of the repo set, the module path, the branch default and the ship order. The execute flow (execute-flow section 2b) and the ship flow (ship-flow section 3b) read them from here.

- Repo set: the `repos:` entries, or the note's `repo` when `repos:` is empty, plus each `modules:` entry, nested under the note's `repo`. With `repos:` set, the note's `repo` is a grouping name unless an entry names it. A note whose repo set holds two or more members is a several-repos note. The flows run a several-repos note from a session started in the projects root, the directory that holds each repo as `<projects root>/<repo>`.
- Module path: a module's `path` is where Composer installs the package in the project, and it ends with `vendor/<name>`, such as `vendor/acme/module-pay` or `src/vendor/acme/module-pay`. The path keeps that form even when the project keeps the module's working checkout elsewhere through execute-flow section 2b's `Module checkout path:` line.
- Seat run module sync: a module whose installed copy has no `.git`, a dist install, needs `Seat run module sync: <command>` and `Seat run module restore: <command>` lines in the project's `CLAUDE.md`. They are the fallback that puts the module's working checkout into the vendor path for the seat run and reinstalls the locked copy afterwards, with `<source>`, `<path>` and `<package>` as execute-flow section 11b defines them. A module whose installed copy has a `.git`, a source install, needs neither line.
- Branch default: an entry's `branch` wins, and a blank entry `branch` takes the plan-level `branch`.
- Ship order: the `repos:` entries in list order, with each repo's modules, in `modules:` order, directly before the repo they nest under. On a note with no `repos:` list, the order is the modules in list order and then the note's `repo`. List the repos in the order they must merge, such as a back end before the app that calls it. The ship flow opens every repo's PR or MR before it merges any, then merges in this order.
- The ship flow records each repo's PR or MR in its entry's `mr` field. In a several-repos plan, each Implementation Step names the repo it changes.

### Required plan sections (each as a `##` heading)

- Objective
- Plain Language Summary — immediately after Objective, first sentence exactly "This section is for non-technical readers. The technical detail below it can be skipped.", then one to three short jargon-free paragraphs a non-technical stakeholder can read
- Current Context
- Assumptions
- Affected Files, which may hold one `Protected paths: <path>, <path>` line of repo-relative paths, which the ship flow adds to the paths no fix commit may change before an unattended merge
- Implementation Steps
- Validation Steps
- Risks
- Rollback Notes
- Open Questions
- Plan Changes During Execution — initially empty; updated during execution if reality diverges from the plan (changed assumptions, changed affected files, deviations, validation changes). On a straight to execute note it also holds the `Step skipped:` and `Validation deferred:` lines that `direct-steps.py` writes, and the Run status block shows each step and changed file.
- Related Topics — use `[[wiki links]]` here
- Linked Artifacts — the heading is present from creation but starts with no links. It lists the sibling artifacts actually created for this plan (e.g. `[[handoff - <plan-name>]]` when the handoff skill writes one) and the repo doc paths promoted from it under Finalize. Link an artifact only once it exists — never speculatively.

A note may also hold one optional `## Run status` section, directly before Plan Changes During Execution. Only `scripts/note-record.py` writes it, from this machine's state file. Nobody edits it by hand, and no flow reads it as a record. `validate-plan.py` names a hand edit in a `FINDING:` line, and the next record or print writes the section again.

### Implementation Steps must show the code, not just describe it

A plan a reader cannot see the code off is not finished. In Implementation Steps, include the concrete artifacts that make the change buildable and reviewable:

- Representative code snippets for the load-bearing or novel changes — the key function, the signature, the tricky bit — not whole files.
- A directory-tree layout for any new files, modules, or moved structure.
- Signatures, schemas, or an example input to output for new contracts and APIs.
- The exact commands, config keys, migrations, or env vars the change adds or changes.

Show enough that plan-critic and the human can judge the approach from the plan, and the implementer builds from it without re-deriving the design. Prose alone is not enough for non-trivial work.

Every Implementation Step in a plan the execute flow runs is work an implementer finishes inside the plan's worktree, such as code, config, tests, docs or a migration file. A wayfinder parent plan is never executed, so its decomposition steps fall outside this rule. A deploy, a production change, or any other action a person takes after the merge goes in Rollback Notes under a line that reads `After merge, for you:`. That line holds only what no flow does under the note's `ceiling`, so it never repeats the merge tag the ship flow pushes under `tag_merge: true`. The execute flow hands each Implementation Step to an implementer, so a step the implementer cannot finish blocks the run.

### Validation Steps

- Number the steps 1, 2, 3, so the execute runner reads each as its own step.
- A step is a unit step unless `[e2e]` follows its number on the step's own first line, as in `3. [e2e] Run npx playwright test checkout.spec.ts against the local site`. An intro paragraph before the list does not hide that marker.
- An end-to-end step needs the running local stack: the site's URL, a browser, or the repo's own end-to-end command. Mark every step that needs the stack, because a worktree run defers a marked step by rule and an unmarked one only when its verifier judges that it needs the stack, so an unmarked one can run in the worktree and fail there.
- A step whose command the repo's rules run only from the main checkout carries `[e2e]`, because only the main checkout runs it. Such a step runs only under `e2e: required`, where the worktree run defers it and the seat run runs it. Under `e2e: skip` the execute report names it as not run. The seat run reports a failing `[e2e]` step as fail, never pre-existing.
- The toolkit installs no end-to-end tool. The repo supplies the command a step names.
- If a step needs a cache flush, a rebuild, or a sync wait first, the step names that command.
- An end-to-end step writes no file into the repo unless an ignore rule covers that file.
- An end-to-end step whose screenshots serve user acceptance carries `[shots]` directly after `[e2e]`, as in `3. [e2e] [shots] Run E2E_SHOTS=1 npx playwright test checkout.spec.ts --output tests/playwright/reports/s3 against the local site`. The execute flow copies the screenshots of `[shots]` steps only, pass or fail, into the vault and the evidence note. The screenshots of every other step stay in the repo.
- A `[shots]` step names its own output directory under a path the repo ignores. Playwright clears its output directory at the start of every run, so a step that shares the config's directory loses its images to the next step's run before the flow attaches them.
- A `[shots]` step names a command that captures on pass. Playwright has no command-line screenshot option, so the repo's config reads a switch, such as `screenshot: process.env.E2E_SHOTS ? 'on' : 'only-on-failure'`, or the spec calls `page.screenshot({ path: testInfo.outputPath('checkout.png') })`. When the repo captures only on failure, an Implementation Step adds that switch.
- A vault may sync to a cloud service and the evidence note is meant for sharing, so a `[shots]` step runs against anonymised or fixture data. If the local stack holds unmasked customer data, the plan names that data under Risks as needing the user's explicit acceptance, and the user's approval of the plan with that Risk in it is the acceptance.
- A step may declare the repo paths it covers on one body line `Covers: <path>, <path>`. Each entry is a repo-relative file or a directory that ends in `/`, with no glob, no absolute path, no `.` or `..` segment and no space, and no entry appears twice. On a several-repos note each entry carries its repo's root prefix. A step without a Covers line declares nothing and reruns in every middle validation pass. The execute runner's first validation pass runs every step, and its last pass runs every step with no real result on the final tree. A middle pass, and a validation after a section 8 fix or a carried fix of the ship flow, reruns a step only when it declares nothing, did not pass last time, or a changed path equals one of its entries or sits under one, and carries every other step's last result forward. validate-plan.py refuses a malformed Covers line and a second Covers line in one step.
- A paid or slow step carries `[once]`, directly after its number or after `[e2e]` or `[e2e] [shots]`, as in `4. [once] Run the paid smoke test against the sandbox account`. A once step runs in exactly one pass, the last, in its own `verify:once` stage. A failed once step is held, not blocked, and settles as a held Validation Step does. A once step never reruns by itself: a later fix that reaches its entries marks its result stale for the lead, and it runs again only after the user's `Once step rerun: <first line> (<reason>)` line.
- A step that a runner verifier cannot run on the plan's tree, such as a step that needs a live session after the run, names the evidence the verifier reports, so the runner reports it manual with that evidence instead of failing it.
- An end-to-end step runs against the running local stack. No flow runs one against staging, and a staging run happens only when the user asks for it after the MR opens.
- A step that needs a fixture plan note builds it in a scratch vault: a `mktemp -d` directory, a temporary `HOME` whose `.claude/toolkit-vault.json` points `vault_path` at that directory, and an `EXIT` trap that removes it, as `scripts/tests/vault-fs/run-tests.sh` does. The remember guard and any other tool that reads plan notes read the real vault config, and they count an open plan note there as work in flight.
- A manual check that needs a live Claude Code session reads the real config, so its notes go in the real vault under `Projects/<repo>-scratch/`. A flow files its notes under the basename of the repo's main checkout, so a check that launches a flow runs it in a scratch repo whose directory is named `<repo>-scratch`. Each fixture plan note the plan writes there carries `status: completed`, which the remember guard does not count as open. The plan's last Validation Step is a manual check that removes every entry that is not a folder under `Projects/<repo>-scratch/` with `vault-fs.sh rm`, then the emptied folders with `rmdir`, and fails unless the folder is gone, as below.

```
r="<vault_path>/<root_folder>"
(cd "$r" && find Projects/<repo>-scratch ! -type d) | while IFS= read -r f; do bash <plugin-root>/scripts/vault-fs.sh rm "$f"; done
find "$r/Projects/<repo>-scratch" -depth -type d -empty -exec rmdir {} \;
test ! -e "$r/Projects/<repo>-scratch"
```

- An end-to-end step may run in its own verifier, apart from the steps before it, so it names each path and process it relies on from an earlier step, and a step that needs a process starts it.
- A step asserts the behavior it proves, never a literal that a fix round or the doc pass can change while the behavior holds. A suite step asserts 0 failed and a pass count at or above a floor, never an exact count. A step that checks prose greps for an identifier, or for the absence of the stale text, across every file where the fact may live, never for one sentence's wording in one file. No Validation Step asserts a state that a later Implementation Step changes: a check of a value that an Implementation Step sets asserts the value the last such step leaves. The execute runner's final validation blocks on every fail, so a stale literal costs a full rerun.

### Reuse check (minimalism)

Before the plan proposes new code, apply the reuse ladder from the toolkit's minimalism doctrine (`<plugin-root>/doctrine/minimalism.md`): does it need to exist, does the codebase or the standard library or an already-installed dependency already do it. Record the result in a line or two (in Current Context or Implementation Steps) so a reviewer can see why each new file, abstraction, or dependency earns its place. Reach for the shortest change that satisfies the objective, not the most elaborate.

Stop after writing the plan and wait for explicit approval before changing implementation files.

### Feasibility gate

Every planned signal, detector, integration, or data source gets a check against real data (a query, an API call, a sample file) before design proceeds. When the signal or mechanism depends on something outside the repo (a credential, an API, a connector, a remote system), it also gets a named external dependency that the user confirms is available. A local input (a repository file, compiler or test output, an in-process metric) records "external dependency: none" and passes the gate on its real-data check alone. A known caveat is a blocker now, never a "revisit later" note. Record each check and its result in Current Context.

### Review readiness

A plan enters `status: review` only when Open Questions and Assumptions are settled. Each section reads "None" or names an external unknown the team cannot resolve (a vendor answer) together with its owner. An unresolved external dependency keeps the plan in planning until the user confirms access or the design drops the dependency. Answer internal questions during planning. Never carry one into review.

### Spec, not journal

The plan body describes the current design as if it had always been so. After a rename or a reversal, rewrite the affected sections in place. History lives only under Plan Changes During Execution. Banned in the body: "renamed from", "was originally", "the earlier X design", "rescoped", "now confirmed", "revised on", and any date used as narration. When the change touches a versioned artifact, state the kind of change it needs (patch, minor, or major), never a version number.

### The plan note as a living document

During execution, if implementation reality diverges from the plan, Claude must update the plan note rather than deferring deviations to a separate artifact. Record changes in the "Plan Changes During Execution" section. This keeps the plan as the single source of truth for what was intended and what actually happened. An amendment that adds new scope follows the changed-plan rule in § Planning grill.

## Run options

Twelve frontmatter keys record how the flows run a plan: `ceiling`, `worker_model`, `verifier_model`, `verifier_effort`, `session_model`, `session_effort`, `nits`, `tests`, `e2e`, `tag_merge`, `thread_mode`, and `draft_mr`. They are optional on every note and are not part of the Required plan frontmatter block, so a skeleton, an older note, and a note from another tool that writes plan notes still validate. A key is written only with a value, except that `worker_model`, `verifier_model` and `verifier_effort` may be written blank, meaning the models file decides. `validate-plan.py` reads a blank key as absent and checks a value only when one is present. This section is the only definition of the keys, the reading rule, and the session cache. The `testing-gate` skill owns a separate tests-only question for work with no plan note, and on work with a plan note it answers the `tests` question alone with `run-options.py write --partial`, which writes the note key and never the cache. Every other run option question lives only in this section, and a flow references this section by name and carries no copy of the question set. It also defines the ticket question, which writes the required `ticket` key and is not a run option key. Every `crawl` route but investigate asks the run options: the plan-guide and wayfinder routes, and the straight to execute route once after the route answer, the ticket question included. The investigate route asks only the worker session question.

`run-options.py` (`<plugin-root>/scripts/run-options.py`) computes the owed questions and writes every answer it is given, and never answers a question itself. At its opening a flow runs `python3 -I <plugin-root>/scripts/run-options.py owed --note '<plan note path>' --plan '<planName>' --scratchpad '<scratchpad>'`, asks the printed questions with this section's wording in the calls the printed lines place them in, then runs `python3 -I <plugin-root>/scripts/run-options.py write --cache-only` with the same three flags and one `--answer '<question id>=<option id>'` per asked question. `run-options.py write --cache-only` writes the cache and leaves the note as it is. At its existing note write the flow runs a plain `run-options.py write` with the same three flags, which puts every key the cache filled or an answer gave on the note and rewrites the cache. A `--set '<key>=<value>'` gives a free-text answer that names a valid value, and a question counts as answered through `--set` only when the `--set` flags write every key of that question the note still lacks. `run-options.py blank --scratchpad '<scratchpad>' --set '<key>=<value>'` writes the lines of the blank `plan:` cache that the Cache subsection defines.

Codes of `run-options.py owed`, `write` and `blank`: `OWED` prints one line per owed question after the status line, `<call> <question id> <option ids>`, where `<call>` is 1 or 2 and the option ids come in this section's order, and the flow asks those questions. `NOTHING_OWED` means the flow asks nothing. `WRITTEN` means the keys and the cache it names are written. `NOT_OWED` means an answer names a question that is not owed or a key the note or this plan's cache already holds, and the flow stops and quotes the line. `STILL_OWED` names the question ids no answer covered, and each call site says what it does then. `PLAN_CACHE` from `blank` means the cache names a plan and stays as it is. `REFUSED_SCRATCHPAD` means `--scratchpad` is not this session's own scratchpad, and the flow stops. NOTE_UNREADABLE, REFUSED_VALUE and NOTE_CHANGED stop the flow with the status line quoted, a refused value being a plan name, answer or held key outside this section's vocabulary, and on NOTE_CHANGED the same call runs again once the other write is done. ENV_OLD names the floor that failed and stops the flow.

### Values

- `ceiling`: `none`, `mr`, or `merge`. The stage the ship flow stops at, and the limit on what any flow may do in git. `none` suggests git commands and runs none. `mr` commits, pushes, opens the MR or PR, watches the pipeline, and works the bot threads. `merge` adds the merge. The `## Flows` section of the git-safety doctrine (`<plugin-root>/doctrine/git-safety.md`) defines what each value permits.
- `tag_merge`: `true` or `false`. Under `ceiling: merge`, `true` tags the merge commit, pushes the tag and creates the host release entry for it. Under any other ceiling the key has no effect.
- `worker_model`: blank, a Claude Code alias (`sonnet`, `opus`, `fable`, `inherit`), or a full model id, with an optional `[1m]` suffix. The implementer role's model. Blank or absent means the models file decides. `inherit` clears the models file's value, so a workflow call runs on the session model and an Agent-tool spawn uses a configured default subagent model, then the session model.
- `verifier_model`: the same vocabulary as `worker_model`. The verifier role's model.
- `verifier_effort`: blank, or `low`, `medium`, `high`, `xhigh`, `max`, or `inherit`. The verifier role's effort. Blank or absent means the models file decides.
- `session_model`: `opus`, `sonnet`, `fable`, or a full model id, with an optional `[1m]` suffix, and never `inherit` or haiku. The model of every worker session the lead starts for this task, plan, execute, ship and investigate alike.
- `session_effort`: `low`, `medium`, `high`, `xhigh` or `max`. The effort of those worker sessions.
- `nits`: `fix` or `skip`. Whether the review loops fix unreproduced nits and small findings. Under `fix`, the execute runner's fix round takes the panel's unreproduced nits and runs for them when no confirmed finding starts it, except on a seat run, where they ride only a round that a confirmed finding starts. The ship runner fixes a fixable bot thread that asks only for a cosmetic change, and the `red-team` skill sends the nits to its round. Under `skip`, none of them fixes a nit, and each lists the nits for the user. A reproduced finding is fixed under either value.
- `tests`: `required` or `manual`. Whether the slice needs automated tests, or manual verification is enough.
- `e2e`: `required` or `skip`. `required` means the plan marks at least one end-to-end step, and those steps run against the running local stack before the slice ships. `skip` means the runner reports each marked step as a manual check and never runs it. The Validation Steps subsection above defines the marker.
- `thread_mode`: `manual` or `automatic`. How the ship flow handles third-party review bot threads. `manual` reports a verdict and a recommendation per thread and posts nothing. `automatic` fixes the real threads, posts a pushback on the false ones, and resolves them.
- `draft_mr`: `true` or `false`. Under `mr` or `merge`, `true` opens the MR or PR as a draft at the ship flow's MR stage. The ship runner marks it ready once the pipeline is green or the host started no pipeline for the draft, watches the pipeline again after the ready event, and adds the reviewer once the bot threads are settled. On GitLab the ready event starts no pipeline, so the ship runner starts a merge request pipeline after it marks the draft ready and watches that pipeline. On GitHub a workflow that skips drafts runs after the ready event only when its `pull_request` types list `ready_for_review`, else the run blocks by name.

`haiku` is not accepted on any model key.

`session_model` and `session_effort` never reach `scripts/resolve-models.sh`, and `worker_model`, `verifier_model` and `verifier_effort` keep their meaning for the agents inside a flow.

`worker_model`, `verifier_model`, and `verifier_effort` reach `scripts/resolve-models.sh` (`<plugin-root>/scripts/resolve-models.sh`). The `agent-model.sh` hook reads them from the session cache for an Agent-tool spawn. Before a flow launches a workflow, it runs the resolver with `bash` and one flag for each of these values it read or asked that is not blank, `--worker-model '<value>'`, `--verifier-model '<value>'` and `--verifier-effort '<value>'`, and with no flags when it holds none. Each value must be single-quoted, because zsh reads an unquoted `[1m]` suffix as a glob and aborts the command with `no matches found`. The flow passes the printed `agents` object as the runner's `models` arg. `plan-note.py`, which builds the plan flow's args, runs only the plugin's own copy, never a copy inside `repoRoot`, because a repo's copy is code from that repo. If the resolver exits 0 and prints anything on stderr, the flow reports that output to the user before the launch. If the resolver is missing or exits non-zero, the flow reports its stderr and stops, and launches nothing.

### Repo overrides

Three optional frontmatter keys override a line of the note's `repo` for this plan only. `base_branch` is a ref name and overrides the repo's `Base branch:` line. `mr_reviewer` is a host login matching `^[A-Za-z0-9][A-Za-z0-9._-]*$` and overrides the repo's `MR reviewer:` line. `review_comment` overrides the repo's `MR review comment:` line, takes the same text rule, `^[A-Za-z0-9@][A-Za-z0-9 @._/-]{0,199}$` with no `..`. A value that breaks that rule is dropped at ship time and the repo's line is used in its place. A ship run with a review comment from either source and no valid `MR review bot:` line on the repo posts no review request and stops at mr. Write it as a double-quoted YAML scalar, such as `review_comment: "@codex security review"`, because YAML reserves a leading `@`. No flow asks for any of them, and none is a run option key. The `Review statuses:` line has no plan note key and is read from the repo's rules only.

The optional plan-wide key `public_text: strict` holds the ship runner's carried fix commit for a read before it leaves the machine. Under it the carried fix commit body names only the files and the count, the run stops after that local commit for a read before any push, and the push stage refuses to publish any commit that no read passed and the shipping record does not know. A pipeline fix commit and a review thread fix commit still push with no read, so their messages and diffs reach the public branch unread. `strict` is its only value, no flow asks for it, and it is not a run option key.

### Reading rule

A flow reads the run options per key. The five enum keys are `ceiling`, `nits`, `tests`, `e2e`, and `tag_merge`. A bare enum key, one with no value, counts as absent. The note holds the keys when all five enum keys are present with valid values. Then the flow asks nothing, and its `run-options.py write --cache-only` writes the session cache from the note. A recorded `ceiling: merge` sets the run's ceiling but is not the user's word for a `--merge` spawn, so before the run's first execute, `build` or ship spawn that takes neither `--seat` nor `--main` on such a note the lead asks the user one merge question in its own session, unless the user's own turn there already gave the merge, as the orchestration Grant rule defines. That answer gives the run's ship spawn its `--merge`, because only a ship worker merges. The ticket question follows the Ticket subsection, not this rule. `thread_mode` is not an enum key: an asker asks its question whenever it asks any run option question and the note lacks the key, a missing `thread_mode` never triggers a question on its own, and every flow reads a missing `thread_mode` as `manual`. `draft_mr` is not an enum key either: a missing `draft_mr` never triggers a question on its own, and every flow reads it as `false`.

When the note lacks one or more enum keys, the flow fills each missing key from the session cache, but only when the cache's `plan:` line equals the note's `plan:` value. A cache for another plan, or one with a blank `plan:` line, is never read by a plan flow. For each key still missing, the flow asks the matching question from the question set below, so a note with some keys gets one question set that covers only the gaps. A missing or blank model or effort key never triggers a question on its own, because blank means the models file decides. The exception is `session_model` and `session_effort`: when either is missing or blank, the asker asks the worker session question, always of the user, and a lead never answers it for the user, because the worker sessions would otherwise run on whatever model the lead or the machine default names. Whenever a flow asks any run option question, it also asks the question for every model or effort key the note lacks, and a `worker_model`, `verifier_model` or `verifier_effort` key written blank counts as answered. The flow records every filled or answered key on the note at its next write of the note, and `run-options.py write` rewrites the cache for this plan.

`run-options.py owed` is the one implementation of this rule, and the words above stay its definition. `owed` owes the worker session question alone, on a note that holds the five enum keys, only under `--session`, which only crawl and the lead's worker start pass.

A wayfinder child stub copies the parent's run option keys only when the parent carries values, so a child of a parent with recorded options never re-asks a run option question, and the child's lead still asks the one merge question of the orchestration Grant rule before its first execute, `build` or ship spawn. The user changes an option by editing the note.

### Question set

At most two AskUserQuestion calls carry the run option questions, up to seven of them, recommended answer first, per the communication doctrine. When crawl asks the ticket question, it rides in those calls, so they carry up to eight questions in all. Every other asker puts the ticket question in its own AskUserQuestion call, as the Ticket subsection says, and the create procedure asks its own questions only after a Create a ticket answer. Neither counts against the two calls. A flow asks only the questions whose keys are missing under the reading rule, and a question writes only the keys that were missing. A free-text answer that names a valid value counts as that value.

Each question has an id, and each option an option id, which `run-options.py` prints and takes:

| Id | Options | Keys |
|---|---|---|
| `stop` | `none`, `mr`, `merge`, `merge-tag` | `ceiling`, `tag_merge` |
| `testing` | `unit`, `unit-e2e`, `manual` | `tests`, `e2e` |
| `tests` | `unit`, `manual` | `tests` |
| `e2e` | `skip`, `e2e` | `e2e` |
| `nits` | `fix`, `skip` | `nits` |
| `worker` | `default`, `opus`, `sonnet`, `fable` | `worker_model` |
| `verifier` | `default`, `opus-xhigh`, `opus-high`, `sonnet-high` | `verifier_model`, `verifier_effort` |
| `session` | `opus-high`, `opus-xhigh`, `sonnet-high`, `fable-high` | `session_model`, `session_effort` |
| `threads` | `ready-manual`, `draft-manual`, `ready-auto`, `draft-auto` | `thread_mode`, `draft_mr` |
| `thread-mode` | `manual`, `automatic` | `thread_mode` |
| `draft-mr` | `ready`, `draft` | `draft_mr` |

Call one carries up to four questions:

1. `stop`: "Where does the ship flow stop?", asked when `ceiling` or `tag_merge` is missing, with the options "No git, suggest only (Recommended for a work repo)", which writes `ceiling: none` and `tag_merge: false`, "Commit, push and open the MR or PR", which writes `ceiling: mr` and `tag_merge: false`, "Through merge", which writes `ceiling: merge` and `tag_merge: false`, and "Through merge, then tag the merge commit", which writes `ceiling: merge` and `tag_merge: true`. When the note already holds a valid `ceiling` and lacks only `tag_merge`, the answer writes only `tag_merge`, `true` for the last option and `false` for any other, and the held `ceiling` stays as it is.
2. `testing`: "What testing does this slice need?", asked when both `tests` and `e2e` are missing, with the options "Unit tests, no end-to-end (Recommended)", which writes `tests: required` and `e2e: skip`, "Unit and end-to-end tests", which writes `tests: required` and `e2e: required`, and "Manual verification", which writes `tests: manual` and `e2e: skip`. When only `tests` is missing, ask `tests`, "Does this slice need unit tests?", instead, with the options "Unit tests (Recommended)", which writes `tests: required`, and "Manual verification", which writes `tests: manual`. When only `e2e` is missing, ask `e2e`, "Does this slice need end-to-end tests?", instead, with the options "No end-to-end (Recommended)", which writes `e2e: skip`, and "End-to-end tests", which writes `e2e: required`.
3. `nits`: "Fix the nits the reviewers raise?", asked when `nits` is missing, with the options "Fix (Recommended)", which writes `nits: fix`, and "Skip", which writes `nits: skip`.
4. `worker`: "Which model implements?", which joins the set when the note has no `worker_model` key, with the options "Toolkit default (Recommended)", which writes a blank `worker_model`, then "opus", "sonnet", and "fable", each of which writes that alias.

Call two carries the verifier question, then the worker session question, then the thread mode question, then the ticket question when crawl asks it. While call one carries fewer than four questions, each joins call one, the verifier question first, then the worker session question, then the thread mode question, and the asker makes one call when both fit.

1. `verifier`: "Which model and effort verifies?", with the options "Toolkit default (Recommended)", which writes a blank `verifier_model` and a blank `verifier_effort`, then "opus at xhigh", "opus at high", and "sonnet at high", each of which writes that alias and that effort.
2. `session`: "Which model and effort run the worker sessions?", asked when `session_model` or `session_effort` is missing, with the options "opus at high (Recommended)", "opus at xhigh", "sonnet at high" and "fable at high", each of which writes that alias as `session_model` and that effort as `session_effort`. One answer covers the plan, execute, ship and investigate workers of the task. A user who names another model or effort for one phase when the lead proposes that worker gets it for that worker only, and the note keeps its answer.
3. `threads`: "How does the ship flow open the MR and handle review bot threads?", asked when both `thread_mode` and `draft_mr` are missing, with the options "Ready MR, manual threads (Recommended)", "Draft MR, manual threads", "Ready MR, automatic threads" and "Draft MR, automatic threads", each writing both keys. When only `thread_mode` is missing, ask `thread-mode`, "How does the ship flow handle review bot threads?", instead, with the options "Manual: report a verdict per thread, post nothing (Recommended)", which writes `thread_mode: manual`, and "Automatic: fix the real threads, push back on the false ones and resolve them", which writes `thread_mode: automatic`. When only `draft_mr` is missing, ask `draft-mr`, "Open the MR or PR as a draft?", instead, with the options "Ready (Recommended)", which writes `draft_mr: false`, and "Draft", which writes `draft_mr: true`.
4. "Which ticket covers this work?", with the options the Ticket subsection lists for the repo's tracker. It is the same question every other asker puts in its own call.

### Ticket

The ticket question settles the ticket for work that has none, before any branch or plan name is derived. Its answer writes the required `ticket` key.

Each asker asks only when the brief names no ticket key, issue number, or ticket URL, and no plan note or expedition work note of the same work records an answer. Crawl asks it with the run options on the plan-guide route and on the straight to execute route, and runs any create it asks for before its section 4 derives the plan name. Inside an expedition, crawl takes the work note's `ticket` and asks nothing. The plan flow asks it in its own call at the start of its section 4, once section 3a has kept the work in the flow, and on a pre-scaffolded note only when the note's `ticket` is blank. The expedition skill asks it in its own call at ingestion, before it derives the work name, because that name becomes the plan name before any route exists. This skill asks it in its own call before it writes a fresh note by hand. On work with no plan note, git-safety asks it in its own call before it creates a branch, wherever HEAD is, when the cache holds no answer for the same work.

A wayfinder parent names no branch, so no skill asks the ticket question for it: crawl asks none on the wayfinder route, the plan flow asks none before section 3a settles the route, and the parent records a ticket the brief names, else the expedition work note's `ticket` inside an expedition, else leaves `ticket` blank. A wayfinder child stub never copies its parent's `ticket` and leaves it blank, so the child's plan flow asks. The execute and ship flows never ask the ticket question, and the incident-investigate skill never asks it, because an incident names no branch. A recorded answer is never asked again for the same work.

The lead session may answer a worker session's ticket question and same-area question by message. It never answers the worker session question, which § Run options asks only of the user. The create confirmation is the user's own, like plan approval: a worker session sends it to the lead by message, and the lead asks the user in its own session and never answers it itself.

Tracker: run `python3 -I <plugin-root>/scripts/plan-naming.py tracker --repo-root '<repoRoot>'`, with `--rules-name-prefixes` when the project rules loaded in the session name ticket key prefixes for the project's tickets, such as `<PREFIX>-` keys, which is the session's reading of its loaded rules. It reads the origin URL and `~/.claude/toolkit-trackers.json`, whose keys are `<host>/<path>` or `<host>` and whose values are `github`, `jira`, or `none`, a `<host>/<path>` entry winning over a `<host>` entry. With no entry, the tracker is `github` for `github.com`, `jira` for another host when `--rules-name-prefixes` is passed and the jira-cli config at `JIRA_CONFIG_FILE`, else its default path, exists, and `none` otherwise or with no origin. `TRACKER` prints the tracker, then `<host>/<path>` on `github` or `-` on the others, then `options` and the option ids in the order to ask them. `GIT_FAILED` means the origin read failed, and the asker stops with the status line quoted. An example file:

    {
      "gitlab.example.com/someone/side-project": "none",
      "github.com/example-co/storefront": "jira"
    }

Options: ask them in the order the `options` field prints, with the first one recommended.

| Option id | Label |
|---|---|
| `create` | Create a ticket |
| `existing` | Use an existing ticket |
| `none` | Go without a ticket |

A free-text answer that names a ticket key or an issue number counts as Use an existing ticket with that value. Use an existing ticket with no value asks for it in one plain-text line.

Values: `python3 -I <plugin-root>/scripts/plan-naming.py ticket --value '<answer>'` prints `TICKET` and the value to record: a Jira key as the tracker writes it, such as `CR-123`, an issue number, issue URL or `#48` as `issue-<n>`, so `#48` records `issue-48`, because YAML reads `#` as a comment, and `none` for Go without a ticket. REFUSED_VALUE means the answer is none of those, so ask for the value again in one plain-text line. On a plan route the value goes to the note's `ticket` key wherever a flow writes the note's frontmatter. On an expedition the value goes to the work note's `ticket` key, and the single plan or umbrella that takes the work name copies it. On work with no plan note it goes to a `ticket:` line under the blank `plan:` line of the cache, followed by a `ticket_work:` line that holds the `<slug>` of the branch the git-safety check suggests, and `run-options.py blank --scratchpad '<scratchpad>' --set 'ticket=<value>' --set 'ticket_work=<slug>'` writes both lines. The git-safety check derives the `<slug>` for the work at hand first and reuses the `ticket:` value only when `ticket_work:` equals it. For other work it asks again and replaces both lines. When the cache's `plan:` line names a plan, as for a side fix found during planned work, `run-options.py blank` prints `SIDE_FIX`, leaves the cache as it is and writes the same two lines to `<scratchpad>/side-fix-ticket` instead, which the git-safety check reads and replaces the same way.

Naming: the plan name starts with the value per Plan name derivation, and `none` adds nothing. A note that already exists keeps its plan name. The branch comes from `python3 -I <plugin-root>/scripts/plan-naming.py branch --plan '<plan name>' --type <type> --ticket '<value>'`, with `--no-ticket-token '<token>'` when the project's rules name one, which derives `<type>/<value>-<slug>`, or `<type>/<slug>` for `none` with the no-ticket token in the value's place when there is one. A `branch` the note already holds goes in `--given '<branch>'` with `--keep-existing --repo-root '<repoRoot>'`: a branch that exists locally or on origin stays as it is, and any other takes the value after the type prefix when it lacks it. Without `--keep-existing`, a given branch that fails the git-safety branch shape becomes `feat/<plan name>`, and a given branch that fails the ref rule always does. `BRANCH` prints the branch, `BRANCH_KEPT` a branch that already exists, and `BRANCH_REPLACED` the `feat/<plan name>` replacement with the value after the type prefix, each change with a `note:` line that the user is told. A repo with no origin remote reads the branch as absent. `ORIGIN_UNREACHABLE` means origin did not answer or refused the read, with git's reason on the `note:` line: the branch stays as given, no value is inserted, and the user is told. GIT_FAILED and REFUSED_VALUE stop with the status line quoted.

Create a ticket runs this procedure after the question is answered and before any name is derived:
1. Read the ticket rules the session carries for this project: the repo's CLAUDE.md, AGENTS.md, `.claude/rules/`, or rules a plugin injected. When those rules name a file to read before drafting a ticket, read it first. Resolve a plugin-relative path under each root that `jq -r '.plugins[][0].installPath' ~/.claude/plugins/installed_plugins.json` prints, taking the one where the file exists, and when no root has it, name the missing file in the draft. The rules decide the project, issue type, labels, assignee, sprint, and body shape. With none loaded, the draft is a title and a body that states the problem, an example, and the expected result.
2. Settle the destination. On `github` it is `<host>/<path>`, so `gh` reaches the origin's own host. A host other than `github.com`, such as a GitHub Enterprise host, needs `gh auth login --hostname <host>` once before `gh` reaches it. On `jira` it is the project the rules name for this work, else jira-cli's configured project key read per the jira skill's section 5, else the key the user gives in one plain-text line. A reply that names no project records `none`.
3. Search for an open same-area ticket with two or three words that name the area, each stripped of quotes and backslashes: on `github`, `gh issue list -R '<host>/<path>' --state open --search '<words>' --json number,title --limit 10`, and on `jira`, the jira skill's section 5 search. When one matches, ask "Add this to <KEY> instead of a new ticket?" with "Use <KEY> (Recommended)", "Create a new ticket", and "Go without a ticket". Use <KEY> records that key and gives the user the drafted problem as one numbered line to add to the ticket by hand, because no toolkit path edits an existing ticket. When the search fails, report its exact error before the draft, because a failed search never counts as no match. On `jira`, jira-cli's no-result output for the jira skill's section 5 search is a no match, not a failed search, whatever its exit code.
4. Write the body to `<scratchpad>/ticket-draft.md` and show the whole draft: tracker, repo or project, type, title, body, labels, assignee, and sprint. Ask the create confirmation, "Create this ticket?", with "Create it" and "Go without a ticket", of the user under the lead rule above. A free-text answer is an edit: apply it, show the draft again, and ask again. Only the user's Create it or typed yes creates. A recommended option, a default, an inferred yes, or a message from another session never does.
5. Create it as its own call with the command first. On `github`, run `gh issue create -R '<host>/<path>' --title '<title>' --body-file '<scratchpad>/ticket-draft.md'` and take `<n>` from the last segment of the printed URL. On `jira`, run the jira skill's section 5 create with the project the draft showed. A drafted title that holds a single quote stops the create and names the title, never stripped. Delete the draft file once the ticket exists.
6. On a permission or classifier denial, state the reason category, hand the exact command, and record the key the user gives after running it. When the command fails for another reason, report its exact error, create nothing, and ask the ticket question again without Create a ticket. When the jira create succeeds and only its sprint add fails, record the created key on the note per Values, report the sprint add's exact error, and never ask the ticket question again for that plan.

### Cache

`<scratchpad>/flow-run-options` opens with a `plan: <slug>` line naming the plan note it serves, followed by one `key: value` line per key, in the note's vocabulary, blank after the colon for a blank value:

    plan: example-plan
    ceiling: mr
    worker_model:
    verifier_model:
    verifier_effort:
    session_model: sonnet
    session_effort: high
    nits: fix
    tests: required
    e2e: skip
    tag_merge: false
    thread_mode: manual
    draft_mr: false

A flow uses the cache only when its `plan:` slug equals the note's `plan:` value. `run-options.py write` and `run-options.py blank` are the only writers of the cache, and `write` rewrites the whole file for the plan it runs. A missing file means no run option question has been asked in this session. A missing, empty, or unrecognised `ceiling` line reads as `none`, so until the question is answered no flow mutates git. A resumed session keeps its scratchpad and so keeps the cache. A new session reads the plan note. On work that has no plan note, the file holds a blank `plan:` line followed by a `tests:` line from the `testing-gate` skill, the `ticket:` and `ticket_work:` lines from the ticket question, the `session_model:` and `session_effort:` lines that the lead writes for a task with no plan note, such as an investigate worker session's task, or any mix of them. `blank` writes each of them and keeps the other lines. No plan flow reads that cache. A lead that starts a plan worker session on a plan note whose `ticket` is blank, and holds the ticket answer, writes it as a `Ticket answer: <value>` line in that worker's task file.

The session-start agent model list predates a cache written later in the session. After `run-options.py` writes or rewrites the cache, the flow runs `bash <plugin-root>/scripts/resolve-models.sh --list --options '<scratchpad>/flow-run-options'` and passes the `model` and `effort` that list prints on each later Agent-tool spawn of a `toolkit:` agent. If that run fails, the flow passes neither field and the `agent-model.sh` hook adds them.

    plan:
    tests: required
    ticket: none
    ticket_work: example-fix

## Topic links

Related Topics sections use `[[wiki links]]` to topic notes. Every topic linked from a plan note must resolve: if the topic note does not exist anywhere in the vault, create a stub during planning. The full topic note spec (location, frontmatter, structure, content rules, freshness validation, build process) lives in the toolkit's topic command (`<plugin-root>/commands/topic.md`) — Read it before creating or updating topic notes or stubs. Prefer fewer, better topic links over many noisy ones. Do not rely on note-app plugins for basic readability.

Stubs created during planning stay vault-side; promoting a topic's canonical facts into the project repo happens only through the `topic` command's own consent gate (Repo mode), never as a side effect of planning.

Use plain strings in the plan frontmatter `related_topics`, and `[[wiki links]]` in the body Related Topics section. Linked Artifacts follows its rule under Required plan sections (existing sibling artifacts only); never link bare generic names like `[[plan]]`.

## Planning Workflow

For non-trivial tasks, follow these steps before writing the plan note:

1. Topic recall: derive candidate topics from the task, run the toolkit's `scripts/topic-recall.py` with `--repo <repo>`, `--repo-root <repo root>`, and the task words, which reads the vault topics and the repo's `docs/` together, read the top hits, and search prior plan folders. Validate topic notes before relying on them (see the toolkit's topic command, `<plugin-root>/commands/topic.md`, § Freshness and validation). Split the result into known facts and gaps. Only the gaps need exploration. The conductor does this directly. It is one script run plus the reads, not a delegated task.
2. Read relevant code, config, docs, and existing patterns (see Docs-First Discipline in the toolkit's CLAUDE.md doctrine).
3. Invoke the `/toolkit:testing-gate` skill to determine the required testing level.
4. AFTER topic recall, delegate discovery and investigation, scoped to the gaps from step 1. Discovery and investigation (repo/doc scan, mapping how existing code works, answering factual questions from the codebase) goes to the `explorer` agent. Skip it when recall and your step-2 reads closed every gap, and say so. Escalate the explorer's model per invocation for genuinely hard tracing (orchestration model policy); evidence that needs commands run (a failing test, a repro) goes to the `verifier` agent instead, since explorer is read-only.
5. Run the planning grill on the evidence from steps 1 to 4, per § Planning grill below.
6. Drafting the reviewable plan itself (proposed steps, risks, verification approach) goes to the `planner` agent, fed with the recall facts, the explorer findings and the grill block so it does not re-derive them, except when the main challenge is choosing architecture, which the conductor keeps per orchestration doctrine. Skip delegation in steps 4 and 6 only when the task is obviously too small, and say why.
7. Write the plan note (`plan - <plan-name>.md`) to the vault plan directory. Create the plan directory per the canonical layout, or fill in a pre-scaffolded note where one exists. Create stubs for Related Topics links that do not resolve.
8. Include a suggested branch name.
9. Note project-specific high-risk areas from the project's `01-project-core.md`.
10. No implementation code changes in this mode.
11. Stop and wait for explicit user approval before execution.

On non-trivial plans, after drafting the plan note and before stopping for approval, run the `plan-critic` subagent to adversarially red-team the draft. Plan-critic applies the inversion pre-mortem structure and returns tripwires and walk-away checks. Fold its material objections into the plan's Risks / Assumptions / Open Questions. Copy its Tripwires block into Validation Steps, one line per failure mode, and its Walk-away checks block into Risks, one line per check, so the plan carries the measurable signal and the threshold that means stop. Then present for approval. This step is conductor-gated: skip it for trivial plans. It augments, and does not replace, the human approval gate.

### Planning grill

Every first-draft planning flow runs the planning grill once, after discovery and before the plan is drafted: step 5 above in hand-run planning, and section 4 of the `plan-flow` skill in the plan flow. The planning grill is the loaded grill that `<plugin-root>/skills/grill/SKILL.md` defines under Loaded grills, with its outcome line, its five triggers and its rule for what is settled. The flow prints the outcome line first, as plain text in that turn, one line that starts `Outcome:` and states the outcome of the work as the grill understands it. It comes before the first question, or before the line that nothing needs an answer, and never goes inside a question form. Reaching this step counts as the explicit request that grill's trigger requires.

In hand-run planning in the session that ran the crawl, while the crawl's evidence with its file:line refs is still in the conversation, that evidence is the discovery and no explorer runs again. In the plan flow, `plan-flow` section 4 decides when the crawl's evidence stands in for discovery. In any other case, discovery runs first, narrowed by what the note's sections settle.

A correction to the brief, a module or caller the brief missed, and an Open Questions entry that a crawl or another scaffold wrote into the note are findings, not answers. The planning grill asks about each one, as grill's Loaded grills paragraph states.

On a note with a `parent` value, read the parent note, which is `plan - <parent>.md` beside it, before the grill runs. A block under the line `Agreed in the grill check:` in the parent note's Current Context is settled for the child, and the child's note carries no copy of it. In the plan flow, `plan-flow` section 4 adds the block to `knownEvidence`. In hand-run planning, hand the block to the planner with the grill block.

A planning grill question in a worker session goes to the lead by message, as the `every-worker-question-goes-through-the-lead` decision defines. The lead answers what evidence, doctrine, earlier answers or a recorded standing grant settle, asks the user the rest as a question form with its pick, and may send the user to the worker for a grill with many questions that are his. In a session that is not a worker, the user answers the question form directly. Each answer line in the block ends `(answered by the user)` or `(answered by the lead)`, and a worker accepts an answer the lead sends by message and records who answered.

When the grill hands back, and before anything is written to the note, re-apply the route rubric in section 3 of the `crawl` skill to the discovery evidence plus the answers. When the work now reads as several independent workstreams, and the answers added a workstream that no earlier route question named, ask the Wayfinder or One plan flow question that `plan-flow` section 3a defines. On Wayfinder, load `wayfinder`, hand it the brief, the recall hits, the run option answers, the discovery evidence and the grill's hand back, write no block into the note, and stop planning this note. On One plan flow, or when the route holds, record the block and go on to the draft.

The grill's hand back goes into Current Context under the line `Agreed in the grill:`: one line per answer, each ending `(answered by the user)` or `(answered by the lead)`, each agreed glossary term with its definition, and each decision that passes grill's three-part ADR gate with its kebab title, its rationale and the alternatives weighed, or the one line `Nothing needed an answer.` On a note that exists, write the block at once with the changed-lines write. The plan's Affected Files list `docs/glossary.md` when the block agrees a glossary term and one `docs/decisions/NNNN-<kebab-title>.md` per decision, and its Implementation Steps write them on the plan branch at the locations `doctrine/repo-artifacts.md` defines.

A plan names a new decision record by its kebab title and never by number, because sibling plans drafted before an earlier one merges would each claim the same number. The Implementation Step that writes the file takes the number as max-plus-one over `docs/decisions/` on the plan branch at that time, as grill § Writing ADRs defines. One Validation Step finds the file by its title and fails when two files under `docs/decisions/` share a number or when the file's number is not above the highest number on the default branch.

A note whose Current Context holds a line that reads exactly `Agreed in the grill:` counts as grilled. Planning uses that block and asks nothing again. A block under the line `Agreed in the grill check:` holds answers from a grill that ran before this plan's planning. It sits in the parent note of a wayfinder child, in the expedition work note `work - <name>.md` beside a plan that an expedition's stage 3 grill preceded, or in the note's own Current Context when a crawl's grill check moved the work to the plan-guide route. Read the work note's block before the grill runs. In the plan flow, `plan-flow` section 4 adds it to `knownEvidence`. In hand-run planning, hand it to the planner with the grill block. Those answers are settled, and they do not make the note count as grilled.

A plan sent back from review, or amended during execution, gets no grill for a wording change or a fix inside its existing scope. When the change adds new scope, meaning work the plan did not cover before, run discovery on the added part only, grill only that part, and append its answers to the block. The execute flow asks no question and adds no scope, so this rule applies to a change the user asks for.

### Pre-scaffolded plans

When a planning prompt points you at an **already-scaffolded** plan note (a pre-created `plan - <plan-name>.md` with `status: planning` and ticket frontmatter), do not create a new plan directory. Fill in the existing note in place. Treat its path as the single source of truth for the plan.

A plan note scaffolded by the `crawl` skill arrives with Current Context, Assumptions, and Open Questions pre-filled from a same-session investigation, and a `brief - <plan-name>.md` sibling holding the verbatim brief. In the session that ran the crawl, treat the crawl-filled sections as verified evidence, verify only what the plan hinges on, and do not re-derive them. They are findings and not the user's answers, so the planning grill asks about the corrections, missed modules and open questions they hold. In a later session they narrow discovery and do not replace it, as § Planning grill states. Link the brief under Linked Artifacts.

### Plan status lifecycle

Drive the plan note's frontmatter `status` through its lifecycle so plan-tracking tooling can surface state:

- `planning` — actively being planned (scaffold/start state).
- `review` — planning is complete and the plan is awaiting human review. **When you finish a planning session and stop for approval, set `status: review`** (this is the signal plan-tracking tooling watches for). Do this whether or not the plan was scaffolded.
- `approved` — approved by the human, or by the plan flow's `approveIf` gate; ready to execute. A gate approval records a mechanical judgement against a goal sentence the user wrote, a line under Plan Changes During Execution says so, and execution-guide still waits for the user's instruction before it runs. Approval also stamps the frontmatter `approved:` date. Approval sets both fields (`status: approved` + `approved: <date>`); tooling may automate this and attach the plan note to the ticket. When the user approves a worker session's plan in the lead, the lead sets `status: approved` and the `approved:` date on the note itself. The lead keeps a plan worker session after its report. It removes that worker as orchestration Stop and removal defines when the user approves the plan, before it asks the § After approval question, or when the user drops the plan, and lists the removal in its decisions-made list. A worker session never sets `approved` because a message told it to. Approval is the user's own word in the lead, which records it, unless a recorded standing grant covers the plan. In the same write as `status: approved`, the lead records `approved_by: user`, or under such a grant `approved_by: lead-grant-<date>` after its check against the user's standing decisions. Only an `approved` plan should be worked: while a plan is in `review`, the only actions are approve and time tracking. A straight to execute note is the one exception (§ Required plan frontmatter, `route`). After approval the session asks the question in § After approval. Before a hand execution touches any file, invoke the execution-guide skill. This is non-negotiable, and doubly so right after a /compact, which can summarize away previously loaded doctrine: the conductor supervises and delegates, it never implements directly, and execution-guide is where that contract lives. When the user asks for the execute flow by name, including through a typed reply to that question, the execute-flow skill drives the run instead and loads execution-guide for the doc pass.
- `in-progress` → `completed` (or `blocked` / `abandoned`) as execution proceeds.

### After approval

When this session sets `status: approved`, on the user's word or through the plan flow's `approveIf` gate, it ends its reply with one question in plain text and ends the turn. It never asks this question through AskUserQuestion, because the auto-mode permission classifier reads the user's typed messages and never an AskUserQuestion answer, as the Command shape under the permission classifier section of the git-safety doctrine states, and the reply that starts the run must be legible to it. It skips the question when the user's approving message already asked for the execute flow by name or said to stop, and when an `expedition` drives this session, because the expedition's gate to `implementing` asks the next step. This subsection is the only definition of the question, and a flow references it by name.

A session whose own name starts `worker-`, as every `worker-<type>-<key>` name that orchestration § Lead and worker sessions defines does, never asks the question and reports to its lead instead. Read the own name from the first line of ListAgents, which loads through ToolSearch with `select:ListAgents` when it is deferred. The own name is the session name on that first line, without the bracketed short id after it.

The question takes one of two forms, verbatim. It takes the worker form when the read prints an own-name line. It takes the run-here form only in a session that is not a lead (`NOBG`), when ListAgents is absent or prints no own-name line, and the reply says in one line before the question that this session cannot read its own name. A lead whose read prints no own-name line says so in one line and asks the user to run `/rename lead-<name>`, or to name the session when ListAgents is absent or denied. It then reads ListAgents again, or takes the name from the user's reply when ListAgents stays unreadable, and offers `start the worker` with that name as `<own name>`. In each form `yes` sits on the line marked (recommended), so a bare `yes` takes the recommendation.

The worker form:

    The plan is approved. Start worker-execute-<key> to build it?
    - `start the worker` or `yes`: starts worker-execute-<key> in the background, in the plan's worktree that this session makes, or on a several-repos note in the projects root, to run the execute flow, and after its report a fresh worker-ship-<key> to run the ship flow up to the note's ceiling `<ceiling>` (recommended). The ceiling you picked is your permission, so it does not ask you again. I tell you here when it needs you, finishes, or stops.
    - `stop` or `no`: nothing runs. Ask for a worker or for the execute flow by name when you are ready.

The run-here form is the fallback for a session that is not a lead (`NOBG`) and cannot start a worker, and the reply says why in one line before the question:

    The plan is approved. Run the execute flow here now?
    - `run the execute flow here` or `yes`: builds the plan in this session now (recommended). The build runs in its own worktree when another session is using the main checkout, when the main checkout holds changes, or when it sits on its default branch.
    - `stop` or `no`: nothing runs. Ask for the execute flow by name when you are ready.

`<key>` is the note's `ticket` in lowercase when it holds a tracker key or `issue-<n>`, else the plan name, and on a note with a `parent` value whose plan name holds a `-t<n>-` segment a ticket key gets `-t<n>` appended. `<ceiling>` is the note's `ceiling`.

The user's next typed message answers the question:

- `start the worker`, or a bare `yes` in the worker form, starts the worker session as Starting the worker below defines.
- In a session that is not a lead (`NOBG`), `run the execute flow here` or a bare `yes`, in the run-here form, is the user asking for the execute flow by name. After a gate approval it is also the user's instruction that the human approval rule requires. In a lead, `run the execute flow here` starts the worker. In a session that is not a lead, load the `execute-flow` skill (`<plugin-root>/skills/execute-flow/SKILL.md`) and follow it from its section 1 on this plan note.
- `stop` or `no` ends the turn. The next step waits on the user.
- Any other reply starts nothing. The session handles it as an ordinary message and starts no flow.

A later ask for a worker session on an approved note gets the same proposal and needs its own yes.

Starting the worker. First run `python3 -I <plugin-root>/scripts/run-options.py owed --session --note '<plan note path>' --plan '<planName>' --scratchpad '<scratchpad>'`. When it prints a `session` item, ask the worker session question of § Run options of the user, ask no other printed question, and pass the answer to `worker-spawn.sh` as `--model` and `--effort`. This start writes no note key and no cache. Write the one-line task `Build the approved plan in the plan note.` to `<scratchpad>/worker-task.md` with the Write tool, then run, as its own call with the command first:

    bash <plugin-root>/scripts/worker-spawn.sh --scratchpad '<scratchpad>' --type execute --key '<key>' --plan '<planName>' --note '<plan note path>' --lead-name '<own name>' --model '<session_model>' --effort '<session_effort>' --cwd '<wt>' --task-file '<scratchpad>/worker-task.md'

Pass no `--merge`, because only a ship worker merges, and keep the call one plain line.

Readying the worktree. `<main>` is the main checkout of the repo that the note's `repo` names. A lead creates a plan's worktree only while it sits in the main checkout. Before the spawn on a single-repo note, this session runs `python3 -I <plugin-root>/scripts/worktree-fact.py ready --for lead --note '<plan note path>'` from its own directory, which does every read in `<main>` and prints one of `REUSE`, `ADD`, `IN_WORKTREE`, `NOT_OWNED`, `BRANCH_IN_MAIN`, `BRANCH_ELSEWHERE`, `BAD_REF`, `SET_HEAD`, `NO_START`, `MANY_PLANS`, `SEVERAL`, `WRONG_REPO`, `NO_VAULT` or `READ_FAILED`, and this session acts on it as below. `MAIN` and `HELD_DIRTY` print only under `--for run`. A `warning:` record is told to the user in one line before the spawn. This session calls no EnterWorktree.

- REUSE `<wt>`: this session runs the record call below.
- ADD `<wt>`: under `mr` or `merge`, one `toolkit:implementer` runs the `run:` lines in `<main>`, each as its own call, and a failed line starts no worker and names its error. After the lines succeed, this session runs the record call. Under `none` this session hands the user the `run:` lines paste-ready with `! ` and ends the turn. On the next turn it runs the same `ready` call, which prints REUSE with its `branch:` record, and then the record call, so the record always takes `--branch` from the call right before it.
- IN_WORKTREE: this session sits in a linked worktree. It says so in one line that names `<main>` as the place to start a lead for this plan, creates no worktree, starts no execute worker and ends the turn.
- BRANCH_IN_MAIN: this session starts no worker, hands the switch line the outcome prints paste-ready with `! `, or, when it prints none, asks the user to switch `<main>` to another branch, says that git refuses a second checkout of the plan's branch, and ends the turn.
- READ_FAILED: this session starts no worker and names the failed read.
- Every other code (NOT_OWNED, MANY_PLANS, NO_VAULT, REFUSED_PATH, BRANCH_ELSEWHERE, BAD_REF, SET_HEAD, NO_START, SEVERAL, WRONG_REPO): this session starts no worker and names the outcome line, with any `run:` line it prints handed paste-ready.

To record the worktree fact, this session runs the record call `python3 -I <plugin-root>/scripts/worktree-fact.py record --scratchpad '<scratchpad>' --plan '<planName>' --path '<wt>' --branch '<branch value>'` itself, where `<branch value>` is the `branch:` record of the `ready` call that ran right before it. It writes `<branch value>` into the note's `branch` first when that key is blank, and on any outcome but `RECORDED` starts no worker and names the outcome line. `RECORDED` is also the line on which the `note-record.py record` call of § Record the session on the plan goes on. `REFUSED_PATH` means the path is not a linked worktree of the repo, `WRONG_BRANCH` means git shows another branch at that path, `NOTLEAD` means the call did not run in this session with its own scratchpad, and `WORKER_SESSION` means a worker session ran it, because only the session that readied the worktree records it. No setup rule covers this call, so it asks the user for permission each time it runs, and the lead names that prompt when it readies the worktree. On a several-repos note this session records nothing.

The worker enters `<wt>` through the worktree fact re-entry of execute-flow section 1, and gets its install command from its own re-entry call there. On a several-repos note (§ Repos and modules), pass `--cwd '<projects root>'`, the directory that holds this session's main checkout, in place of `--cwd '<wt>'`, and the worker makes its worktrees as execute-flow section 2b defines. Every worker that writes repo files starts in a worktree this way, because Claude Code refuses a background session's writes in the main checkout and `worker-spawn.sh` refuses such a start there. The straight to execute hand-off of `crawl` section 4 follows Readying the worktree for its `build` start.

`<session_model>` and `<session_effort>` are the recorded answer, or the model and effort the user named for this worker session. They are never this session's own model or effort. When `<main>`, the scratchpad path, the plan note path or the own name holds a single quote, start no worker session, and in a lead say why in one line, name the user's fix and offer `start the worker` again. On `STARTED`, say in one line which worker session started and that this session will tell the user when it needs them, then start the watch per orchestration § Lead and worker sessions. On `NOBG` the session is not a lead and offers `run the execute flow here`. On `NOMODE`, `INMAIN <cwd>`, exit 2, exit 3 or `UNTRUSTED`, the lead says why in one line, quoting the `error:` line on exit 2 or 3, names the user's fix and offers `start the worker` again. On `UNTRUSTED` it hands the trust step again, as crawl's Trust check defines, and runs `--check` again on the user's done, as orchestration Spawn says. On `UNRECORDED <name>`, handle it as orchestration § Lead and worker sessions defines, and offer no run here, because that worker session runs the execute flow. On a classifier denial of the spawn, state the reason category per git-safety and end with the line: Type `start the worker` to ask again.

The seat while an execute worker session runs:

- When this session runs in the main checkout, it holds the seat, so the worker session's execute flow re-enters the plan's worktree from the worktree fact with no question. This session has no queue entry and holds no seat, because a worker session's seat run counts it as no holder through the session id its first prompt carries, never through its name. The seat run waits for this session as for any other holder, up to the seat queue's wait bound, only when that id is missing or not valid. When a report names the seat run, this session ends every worker in the plan's worktree and starts a seat worker in the main checkout, as orchestration Seat defines.
- When this session runs in a linked worktree, it does not hold the seat. Such a lead creates no plan worktree, as Readying the worktree says, and starts a seat worker from where it sits with no worktree of its own.
- When this session runs in the projects root of a several-repos note, it holds no repo's seat. When a report names the seat run, this session ends every worker in the plan's worktrees and starts a seat worker in the projects root, as orchestration Seat defines.
- This session runs no flow on the plan while the worker session runs it, and edits nothing in a checkout the worker session is writing.
- The seat run also needs the main checkout to itself. It waits in the seat queue while any other live session sits in `<main>`, a coordinating session above this one and a worker session that is still planning included. Such a session has no queue entry, so the wait ends only when it ends or moves into a linked worktree, or stops when the watcher's bound runs out, and the wait start names each such session.

Reports. When an execute worker's report holds no blocked reason and its `Next:` line names a ship worker, the lead removes the execute worker as orchestration Stop and removal defines and starts the ship worker that line names, because each worker session runs one flow. It starts it as `worker-ship-<key>` with `worker-spawn.sh --type ship --cwd '<wt>'`, where `<wt>` is the path of the lead's worktree fact, which `worktree-fact.py record` or `of` prints, or `<projects root>` on a several-repos note, and starts a fresh one the same way when a ship continue message cannot be sent because the ship worker session has ended or been removed. Append `--merge` only when the orchestration Grant rule gives the merge, and keep the call one plain line. The user's yes to the worker form covers that ship worker, so the lead lists the start in its decisions-made list and tells the user in one line. A plan worker's report is accepted only once the user approves the plan or drops it, and the lead keeps that worker until then. Otherwise the lead judges the report against the plan note. When it accepts it, it removes the worker as orchestration Stop and removal defines, lists the removal in its decisions-made list and names it in the report line. After a ship report with a `Merged:` sha and no blocked reason, it then asks one question in plain text: run § Closing step for `<planName>` now, with that answer first and marked recommended, and the sentence that every worktree and both branches of each repo stay until it runs. Where orchestration § Close lets the lead start the step without the user's word, it starts it and says so in place of the question. When a ship report's blocked reason is an auto mode refusal of a step the ceiling allows, the worker stops at mr and the lead runs nothing itself, per the Grant rule of orchestration § Lead and worker sessions, and names the refusal as a template defect in its final summary. No worker session writes a `Reviewed by user:` line.

### Record the session on the plan

Record the session id UP FRONT, not at the end. Your session id is the UUID directory segment of this session's scratchpad path (shown in your system prompt) — derive it from there; do not wait to be told it. The list holds at most one entry per session id: create your entry once at session start, then only ever update that same entry — never add a second entry for the same session.

At session start:
- If your current session id is already on the list (a resumed conversation that kept its id), update that entry — do not append.
- A worker session started by `worker-spawn.sh` finds its entry already on the note when the spawn wrote one before it started the worker (the spawn may have printed a warning and written none), written with its name and a blank `id:`. It claims that entry by filling only `id` and `name`, leaves the summary `<name>: in progress` as written until a flow records its own summary, and never appends a second entry for the same session. An entry with the same name and a different id belongs to an earlier session, because a name is reused after `claude rm`.
- Otherwise append one new entry (date, a short "in progress" summary, your session id, and `name` per the Session name paragraph below). If the plan note does not exist yet (no scaffold), derive the plan name and create the note skeleton (the full 18-key frontmatter, blank values except `type: plan` and `status: planning`, which the validator requires non-blank, carrying that `sessions:` entry, and all 13 required `##` headings present but empty, so it passes the validation gate) as one of the FIRST actions of the session, before deep exploration, then fill the body in as planning proceeds.
- If resumption minted a genuinely new session id (a new transcript), that is a new session: append a new entry for it.
- Every live session has an id — the scratchpad path is always in your context, so derivation always succeeds. Never leave `id:` blank on an entry you create, and never invent a placeholder value: if you truly cannot locate the scratchpad path, that is an error to surface to the human, not a reason to skip the id. A blank id appears only on a manually pre-scaffolded entry or on the entry `worker-spawn.sh` wrote, until the worker claims it.

Session name: each time this session creates, claims, or updates its entry, read its own name from the first line of ListAgents, which loads through ToolSearch with `select:ListAgents` when it is deferred, and write it as the entry's `name` when it differs. The own name is the session name on that line, without the bracketed short id after it. Always write the value as a double-quoted YAML scalar, such as `name: "PROJ-12 Fix checkout: totals"`, because a session name can hold spaces and a colon, and a plain scalar such as `123` or `true` reads as a number or a boolean. Plan-tracking tooling reads it: a name that starts `worker-` marks a worker session, and any other name marks a lead, including the optional `lead-<name>` that crawl suggests. An older `parent-` name reads as a lead and an older `child-` name as a worker session. When ListAgents is absent, prints no own-name line, or prints a name that holds a double quote, a backslash, or a control character such as a tab or a newline, write no new `name` and leave the entry's existing `name` as it is. Never escape a character inside the quotes, and never write a blank or guessed name.

During the session and before stopping, update that same entry's summary to the real one-line outcome, except a spawn placeholder, which a flow's own summary replaces. A summary that begins with a prefix in the table below is never written by Edit, only by the outcome record rule. A summary with no table prefix records no outcome and may be written by Edit. A record a session skipped is recovered by § No fact recovery. If the note carries a blank-id entry that carries this session's own name or is clearly this session's work, claim it: fill in your id and `name` rather than appending a duplicate; if ownership is ambiguous (say, two blank-id entries on the same date and none carries this session's own name), stop and report the ambiguity rather than guessing. Record the id yourself. Do not rely on tooling to backfill it.

Outcome record rule. When the summary about to be written begins with a prefix in the table below, write the step's new Plan Changes During Execution lines to `<scratchpad>/record-lines-<planName>.md` with the Write tool, then write the summary only with `python3 -I <copy-root>/scripts/note-record.py record --note '<plan note path>' --plan '<planName>' --summary '<summary>' --lines-file '<scratchpad>/record-lines-<planName>.md' --scratchpad '<scratchpad>' --name '<own name>'`, leaving `--name` out when the own name holds a quote, a backslash or a control character, and `--lines-file` out when the step has no new line. Longest prefix wins. The script takes this session's id from `CLAUDE_CODE_SESSION_ID`, and the run id from the latest `workflow-run` fact of family `execute` for an `execute-flow` prefix or `seat` for a `seat-run` prefix, only when that fact's state row comes after the family's latest finished outcome. The script puts the flow-outcome fact, then writes the summary of this session's `sessions` entry, the `updated` stamp, the Run status block and the lines in one atomic note write. A step that replaces an existing line in place, such as a shipping record that a later capture replaces, makes that one change by Edit before the record, and its sentence names the state a refused record leaves: the replaced line stands while the latest flow outcome is the older code. A step whose record write also changes a frontmatter key or a Linked Artifacts line, such as the execute-flow section 5 status write and the section 7 write-ahead, makes those changes by Edit through the changed-lines path before the record, and its sentence names the state a refused record leaves: the frontmatter or link change stands while the latest flow outcome is the older code, or while the plan has no fact on a fresh run, which execute-flow section 1 reads as no fact and stops on. The summary holds no double quote, single quote, backslash or line break, and a session rewords one that would. `<copy-root>` is the copy root the running flow names, else `<plugin-root>`. When this skill is followed from a copy, `vault-fs.sh` runs as `<copy-root>/scripts/vault-fs.sh`, and every script outside the copy keeps the running flow's `<plugin-root>`. From the copy every `vault-fs.sh` subcommand works except `index` and `topic-index`, which run scripts the copy does not hold. The first put on a machine creates the state file, so a session with no state file needs no setup. A worker reaches this rule through the clause on its flow's summary write sentence. A lead reaches it the same way when a summary it writes begins with a table prefix. RECORDED means the fact, the entry, the stamp, the block and the lines are written, and the step goes on. A refused call leaves the note as it was, and the step stops with the status line: `NOTE_UNREADABLE` when the note is missing or its frontmatter does not parse, `REFUSED_NOTE` when the note's `plan` key, its `sessions` list, its `updated` key or its Plan Changes During Execution heading does not take the write, `STATE_UNREADABLE` when the state file read fails, `NOTE_CHANGED` when the note changed between the call's read and its write or another writer held the note past the wait, so the same call runs again once the other write is done, and a refused value as § State put codes says. A `STATE_REFUSED` line, which carries the put's own code, follows § State put codes. A note write that fails after the put, whose detail says the fact is written and the note is not, runs again as the same call.

| Summary prefix | Code |
|---|---|
| `execute-flow run started` | `execute-started` |
| `execute-flow finished: seat fix` | `execute-finished-seat-fix` |
| `execute-flow finished:` | `execute-finished` |
| `execute-flow blocked:` | `execute-blocked` |
| `execute-flow adjudicating:` | `execute-adjudicating` |
| `execute-flow stopped:` | `execute-stopped` |
| `seat-run started` | `seat-started` |
| `seat-run finished:` | `seat-finished` |
| `seat-run blocked:` | `seat-blocked` |
| `direct-route finished: seat fix` | `direct-finished-seat-fix` |
| `direct-route finished:` | `direct-finished` |
| `ship-flow stopped: at commit` | `ship-stopped-at-commit` |
| `ship-flow stopped:` | `ship-stopped` |
| `ship-flow finished: closing cleanup` | `ship-finished-cleanup` |
| `ship-flow finished:` | `ship-finished` |

State put codes. A `state.py put` that a flow runs, and the put inside the `note-record.py record` call, whose STATE_REFUSED line carries the put's code, are handled one way. `WROTE` goes on to the next call. `BUSY`, `REFUSED_KIND`, `REFUSED_VALUE`, `REFUSED_WRITER`, `SCHEMA_NEWER` and `REFUSED_LOCATION` stop the step with no line written by the record call, and the report shows the status line and says the record was not written. `REFUSED_VALUE` from the record call itself, a summary or name with a refused character, a summary with no table prefix, a lines file that is not plain lines or a note outside the vault root folder, stops the step the same way. A change the step made by Edit before the record, the replace-in-place change and the frontmatter and Linked Artifacts changes that the outcome record rule names, stays, which is the state that the step's sentence names. `NEEDS_SETUP` does the same and points to `/toolkit:setup`. `ENV_OLD` does the same and names the floor that failed. On a continue from the lead or the user's typed words in this session, the step runs again from the call that failed, so a `state.py put` that printed `WROTE` does not run twice and no line is written twice. A `note-record.py record` call whose detail says the flow-outcome fact is written and the note is not runs again whole, and its second put writes an identical fact, which changes no route.

Run files. `run-files.py` (`<plugin-root>/scripts/run-files.py`) names and checks the plan flow's args file and the seat run's return file, and records each execute, seat and plan flow workflow run as a `workflow-run` fact in the state file, which replaces the scratchpad run id files. `run-files.py path --family <family> --plan '<planName>' --scratchpad '<scratchpad>' --file <args|return>` prints `PATH` and the file's path, which the model writes with the Write tool. `run-files.py check` with the same flags prints `CHECKED` and the file's sha256, `BAD_FILE` when the content is not the plan flow's args object or one existing absolute directory path, and `NO_FILE` when the file is missing. `run-files.py record --family <family> --plan '<planName>' --scratchpad '<scratchpad>' --run-id '<runId>' --script '<script>'` prints RECORDED, where `<script>` is the family's runner as the name form such as `toolkit:execute-runner`, the word `replay` for an execute continuation, or an absolute path to the runner file in the plugin root's or the repo's workflows folder or, as a byte copy of the plugin-root runner, in the caller's scratchpad. For a path the fact also stores the file's sha256 as `script_sha`, and any other script prints `REFUSED_SCRIPT` and writes nothing. `run-files.py clear --family <family> --plan '<planName>' --scratchpad '<scratchpad>'` withdraws the fact before a fresh launch and prints `CLEARED`, or NO_RUN when no fact was there, and either goes on. `run-files.py show --family <family> --plan '<planName>'` reads the fact from any session and any directory and prints `RUN` followed by the run id, the session id, the note sha256 or `-`, and the script, or `NO_RUN` when the plan has no run of that family on this machine. When the stored script no longer passes that rule or its file no longer holds `script_sha`, `show` prints `STALE_SCRIPT` with the run id, the session and the note sha256 and no script, and the flow works out its launch afresh. REFUSED_SCRATCHPAD, a refused value, BUSY, STATE_UNREADABLE and STATE_REFUSED stop a `path`, `check` or `show` step with the status line quoted. On any line from `record` or `clear` other than RECORDED, CLEARED or NO_RUN, each call site says what it does then. ENV_OLD names the floor that failed.

No fact recovery. A `NONE` from `note-record.py outcome`, a FACT_MISSING from the ship opening and a NO_OUTCOME from `run-rulings.py` each quote the causes, and a `SUMMARY_DIFFERS` from `note-record.py outcome` or the ship opening names a summary whose code differs from the latest fact. The call prints `OUTCOME` with the latest code, or `START_WORK` for a launcher's start-work entry that no later fact follows, when no recovery is owed. On a recovery code the flow stops, and the report quotes the detail and the note's last sessions entry summary. When the lead or the user answers in typed words that a session on this version wrote that summary without the record call, the session that owns the step, or the session the answer names, runs `note-record.py record` with the summary the step meant to write, and the flow is asked again. A run recorded by an older version or on another machine continues there.

## Session Closure

The record of the work is the plan note (kept current during execution), git (the branch diff, and the squashed commit after merge), and the session ids on the plan.

### What Claude must do as a session ends

1. Make sure the plan note is current: decisions, gaps, and deviations recorded in "Plan Changes During Execution"; Validation, Risks, and Open Questions up to date.
2. On a note whose `route` is `execute`, `direct-drive` or `direct-chain`, skip this step, because the `remember` step of `execution-guide` § Straight to execute owns the pass and an owed or later `remember` step stays owed. If Plan Changes During Execution holds no `Remember:` line for this slice, the remember pass has not run. Run it now (topic command, § Remember pass) and record its `Remember:` line there. Capture the slice diff for its brief as red-team step 2 does: `git diff HEAD` plus each untracked file. A `Remember pass owed: <path>` line with no `Remember:` line after it means the execute flow left the pass owed, whatever earlier `Remember:` line the section holds. The session that recorded that line does not run this step for the slice, because its own pass already tried once. A later session runs the owed pass the standard way (topic command, § Remember pass), with the lines of the file that line names, the `remember-material - <planName>.md` copy beside the plan note, as the brief's Topic note material returns. `git diff HEAD` is empty once the slice is committed, so capture the diff of an owed pass by the state the note records. With no commit sha recorded, capture `git diff HEAD` plus each untracked file, and when that capture is empty because the user committed the slice from a suggested commit, capture `bash <plugin-root>/scripts/git-ro.sh <repo> diff <default>...<branch>`. With a commit sha and no merge sha recorded, capture `bash <plugin-root>/scripts/git-ro.sh <repo> diff <default>...<branch>`. With a merge sha that equals the recorded commit sha or a recorded fix sha, which a fast-forward merge records, capture `bash <plugin-root>/scripts/git-ro.sh <repo> diff <commit sha>^1 <merge sha>`, because a fast-forward may carry several commits. With any other merge sha, capture `bash <plugin-root>/scripts/git-ro.sh <repo> diff <merge sha>^1 <merge sha>`, because `git show` prints no diff for a merge commit. Record the `Remember:` line after the owed line, which stays as history.
3. Update this session's `sessions:` entry with the real one-line outcome (append one only if it is somehow missing — never a second entry for the same session id). A summary that begins with a prefix in the § Record the session on the plan table is written only by the outcome record rule, never by Edit. A summary with no table prefix records no outcome and may be written by Edit. A record a session skipped is recovered by § No fact recovery.
4. Report that execution is complete.

### Closing step

Trigger: the user tells this session the plan is merged or abandoned, or answers yes to the Reports question. When this session opens or reads a plan note whose Plan Changes During Execution holds a `Closing step owed:` line with no later `Closing step done:` line, it asks the Reports question, one question with running this step now first and marked recommended. Only the user's answer starts the step, except where orchestration § Close lets the lead start it. After a worker's in-run merge at `ceiling: merge` this step is required, because only it removes the worktree and the local branch and hands the remote branch delete. It runs only from the main checkout, or on a several-repos note from the projects root as the Several repos paragraph below says. A lead in a linked worktree says so in one line, as Starting the worker reads it, and stops. On a single-repo note the step runs `python3 -I <plugin-root>/scripts/worktree-fact.py ready --for close --note '<plan note path>'`, which reads an existing plan folder as `--for lead --detached` reads it, so it also finds the plan's worktree that a seat run left detached, and which prints no `run:` line. The step takes one of three lanes from that line, and before item 1 it inventories what the line names. A REUSE line gives `<wt>`, the path it names, which may be a worktree on the plan's branch that the execute flow adopted under another folder name or one left detached, and one `toolkit:verifier` in `<main>` runs `git worktree list --porcelain` and `bash <plugin-root>/scripts/git-ro.sh '<wt>' status`, and the lead names `<wt>`, its branch or detached commit and its changed paths. `NO_LINKED_WORKTREE` means git lists no linked worktree on the plan's branch and none under `.claude/worktrees` detached at its tip, and the step goes on with no `<wt>` and keeps every branch and commit check below. A detached worktree under another folder name off the branch tip, or one left after the local branch was deleted, still reads as `NO_LINKED_WORKTREE`. When a `checkout:` record follows the REUSE or `NO_LINKED_WORKTREE` line, the main checkout holds the plan's branch and the work may sit there, so one `toolkit:verifier` in `<main>` runs `git branch --show-current` and `bash <plugin-root>/scripts/git-ro.sh '<main>' status -- ':(exclude,top).claude/worktrees/'`, which leaves out the worktrees under `.claude/worktrees` as the toolkit's other reads of a main checkout do, and the lead names that checkout's path, its branch and its changed paths before item 1 names leftovers. When that read lists any changed path, the step stops there under every ceiling: the lead names those paths and says that the user commits them or sets them aside and then asks for the step again, and the step hands no switch and no pull, writes no `Closing step done:` line, changes no status and makes no record call. A read of either inventory that exits non-zero stops the step in the same way, and the lead names that read and its error in place of the paths. The runner's own cleanup under `ceiling: merge` already leaves that state incomplete. Every other line, READ_FAILED, BRANCH_ELSEWHERE, NOT_OWNED and WRONG_REPO among them, stops the step: the lead quotes the line word for word and ends the turn, and the step removes nothing, hands no command, writes no `Closing step done:` line, changes no status and records no outcome, so the worktree, its files and the plan's recorded outcome stay as they were. The step makes no record call. `<branch>` is the note's `branch` and `<base>` is the named base branch, else the default branch, as execute-flow section 2a defines them, and each passes the section 1 ref-name rule before any command names it. When a check fails, the step ends the turn with one line that names the value. The step runs in this order:

```text
1. Abandoned gate  abandoned plan only: name the leftovers, wait for the typed yes
2. Stop            worker-remove.sh on every worker of the plan
3. Cleanup         the closing cleanup ask, the handed commands, or the abandoned handoff
4. Remove          worker-remove.sh again on each refused worker
5. Finalize        merged plan only
```

1. Abandoned gate, on an abandoned plan only. When `<branch>` is blank, no branch exists to name: the verifier runs no `ls-remote` and no PR or MR read, the lead names no PR, MR, remote branch or commit and says so, and item 3 hands no `git branch -D`. When the step took no `<wt>`, the lead names no worktree path or commit, runs no `git-ro.sh '<wt>'` read, and item 3 hands no `git worktree remove`. A missing worktree changes nothing about the remote reads. When `<branch>` is not blank, one `toolkit:verifier` in `<main>` runs `git remote get-url origin`, `git ls-remote --heads origin '<branch>'`, and on GitHub `gh pr list --head '<branch>' --state open --json number,url` or on GitLab `glab mr list --source-branch '<branch>' -F json`. On another host or with no origin it runs no PR or MR read and the lead says so. A read that exits non-zero is not an empty read: the lead names its error and says that the remote branch or open PRs or MRs it could not read stay unchecked, and never says there are none. When `<branch>` is not blank and the worktree exists, the lead names the commits from `bash <plugin-root>/scripts/git-ro.sh '<wt>' log 'origin/<base>..<branch>'`, which compares against the remote base that the plan's branch was cut from, and, when the worktree exists, the paths from `git-ro.sh '<wt>' status`. When a `checkout:` record followed the line, the lead also names the commits from `bash <plugin-root>/scripts/git-ro.sh '<main>' log 'origin/<base>..<branch>'`, so the typed yes sees them before item 3 hands any delete. A log read of this item that exits non-zero is no empty read: the lead names its error and says that the branch's commits stay unchecked, and item 3 hands no `git branch -D '<branch>'`. Whenever `<branch>` is not blank, the lead names each open PR or MR by URL and the remote branch when `ls-remote` prints it. It says that the commands below lose the local work and leave the named PR, MR or remote branch until the user closes or deletes them, and waits for the user's typed yes.
2. Stop. Read the plan's workers by the orchestration Worker status bullet for `<planName>`, and run `bash <plugin-root>/scripts/worker-remove.sh --scratchpad <scratchpad> --id <id>` on each, as its own call. `REMOVED` is done. A `REFUSED` line leaves the worker stopped or running as the line shows, so name it with the failing command's first output line, and item 4 reruns the script on it. Every other status line is handled as the orchestration Stop and removal bullet states. A stop that fails because the session already ended is no failure.
3. Cleanup. Merged plan under `ceiling: merge`: the lead starts `worker-ship-<key>-close` with `--main --cwd '<main>'` and the task `<planName>: run the closing cleanup`, as the orchestration Close bullet defines, and removes it on its report. Ship-flow section 1 accepts that ask on an `in-progress` or `completed` note and section 3 starts at `release`, and the runner pushes no tag when origin already holds the version tag on the merge commit, and blocks with a reason that names both commits when the version tag sits on another commit. The runner's post-merge stage also reads the runs of the merge commit and makes the one rerun there, as ship-flow section 7 describes. Merged plan under `mr` or `none`: when the note's `mr` is not blank, one `toolkit:verifier` in `<main>` reads the PR or MR state, merge commit and head commit with `gh pr view '<branch>' --json state,mergeCommit,headRefOid` or `glab mr list --source-branch '<branch>' --all -F json`, and a state that is not merged ends the turn naming it. Record `Merged: <sha>` with that merge commit, or with the sha the user names when the note has no PR or MR, under Plan Changes During Execution and hand the cleanup commands paste-ready as ship-flow section 9 lists them. In those commands `<head sha>` is the full head commit of the merged PR or MR, the `headRefOid` field of that `gh pr view` read or the `sha` field of the merged entry that the `glab mr list` read printed, never the merge commit, because the local branch sits at the PR or MR head. On a note with no PR or MR, the same verifier, or one `toolkit:verifier` in `<main>` when it ran no read, runs `git rev-parse 'refs/heads/<branch>'` and then `git merge-base --is-ancestor <branch sha> <merged sha>`, with the sha the rev-parse printed and the full `Merged:` sha. When the ancestry check exits 0, that branch sha fills `<head sha>` and the commands are handed as usual. When the ancestry check exits anything but 0, or the rev-parse fails, the commands carry no local branch delete, no config remove and no remote delete, and one sentence names each branch that still exists and says it stays because no read proves its tip merged: the local branch only when the rev-parse printed a sha, and the remote branch only when `git ls-remote --heads origin '<branch>'`, which the same verifier runs, prints it. Under `mr` or `none`, one `toolkit:implementer` in `<main>` also reads the runs that the push of the merge commit started on `<base>` and makes at most one rerun, because the merge already happened on the user's word and a rerun moves no ref. Under `ceiling: merge` the closing cleanup's runner start makes this read and its rerun, so this step makes neither, unless the note's latest `Post-merge state:` line on the merge sha still reads `unread` once the closing cleanup worker reports. In that case the same implementer read and its one rerun run on the merge sha that line names, and each of its blocked reasons makes the cleanup incomplete. The implementer makes its own reads, because this path runs no ship-flow section 3. It runs `git remote get-url origin` and derives `<host>` and `<remotePath>` from it by the ship-flow section 3 rules for the host, the stripped user or token segment and `remotePath`, and `<project>` is the URL-encoded `<remotePath>`. It runs the ship-flow section 3 push-trigger read on the merge commit, which holds the merge target's tree after the merge: `git ls-tree -r --name-only <full merge sha> -- .github/workflows .gitlab-ci.yml`, then `git show <full merge sha>:<path>` on each listed `.yml` and `.yaml` path under `.github/workflows/`, and on GitLab `glab api 'projects/:id'` for `ci_config_path`. It skips the watch only when that read finds no push trigger, as `noPostMergeCi` defines it, and any failed read, such as a merge commit that the main checkout has not fetched, means it watches. It makes no rerun when Plan Changes During Execution holds a `Post-merge run:` line with `rerun yes` on the merge sha. It runs `bash <plugin-root>/scripts/watch-mr.sh <host> <remotePath> <number> post-merge --sha <full merge sha> --branch '<base>' --bound 9 --none 2` as one Bash call with the timeout parameter set to 600000, with `0` for `<number>` when the note has no PR or MR. It then reads the run ids with `gh run list --commit <full merge sha> --branch '<base>' --event push -R <remotePath> --limit 100 --json databaseId,workflowName,status,conclusion,attempt` on GitHub, or with `glab api 'projects/<project>/pipelines?sha=<full merge sha>&ref=<base>&source=push'` on GitLab, where the first entry is the newest pipeline. On a `RED` exit it runs `git ls-remote origin 'refs/heads/<base>'` before any rerun. When the sha it prints is not the merge sha, it makes no rerun, and the blocked reason is the ship-flow sentence `The merge target <base> moved past <sha> to <head>, so no rerun of <name> was made and no tag or release entry was made, and the rerun command is <cmd>.` per red run. The closing report hands no paste-ready rerun command for that sentence and says that a rerun would deploy the older commit over the newer one, and that the newer commit's own post-merge runs decide whether the release went out. Otherwise it runs, once per red run, `gh run rerun <run id> --failed -R <remotePath>` on GitHub or `glab api -X POST projects/<project>/pipelines/<id>/retry` on GitLab, then the same watch again with one `--rerun <id>:<attempt>` per rerun run, where `<attempt>` is the run's `attempt` field from the read before the rerun on GitHub, and on GitLab the highest job id that `glab api 'projects/<project>/pipelines/<id>/jobs?per_page=100'` prints when the implementer runs it once before the retry, because the host can answer the first read after a rerun with the old result. `BOUND` (exit 12), a failed read (exit 2 or 3, or any exit other than 0, 10, 12 and 13), a refused or failed rerun, and a run still red after the rerun are each a blocked reason at the top of the closing report, with the exact rerun command handed when a rerun applies and the merge target has not moved. Record one `Post-merge run: <name> <conclusion>, rerun <yes|no> on <sha>` line per run read, as ship-flow section 8 does. Before the state line below, the lead first runs `python3 -I <copy-root>/scripts/state.py put --writer script --session '<session id>' --stdin` with the line `{"plan":"<planName>","repo":"<main>","kind":"ship-post-merge-state","value":{"sha":"<full merge sha>","name":"<repo name>","state":"<state>"}}`, where `repo` is that repo's main checkout, or the project's main checkout for a nested module, and `name` is the `name` of that repo's or module's record in the ship-flow section 3 opening, which on a one-repo note is the main checkout's directory name, then writes the line. Here `<copy-root>` is `<plugin-root>`, unless the lead follows this skill read by path from inside the plan's worktree: then, before this item starts the cleanup worker, the lead copies each `COPY_SET` file from that worktree's plugin root to `<scratchpad>/toolkit-copy-<planName>/` with the ship-flow section 1 hash check, and `<copy-root>` is that copy, because the cleanup removes the worktree before this put. The note writes of this step then run `<copy-root>/scripts/vault-fs.sh`. The put codes act as § State put codes says, and a failed put writes no `Post-merge state:` line and makes the cleanup incomplete with the put's status line named. This put is the `dual write: ship-post-merge-state` site. Record one `Post-merge state: <state> on <sha>` line with the full merge sha, where `<state>` is `green`, `red`, `pending` or `none` from the last watch's exit 0, 10, 12 or 13, and no state line after any other exit. Under `mr` or `none` the cleanup is incomplete while such a post-merge blocked reason stands. Whatever `mr` holds, the same verifier, or one `toolkit:verifier` in `<main>` when `mr` is blank, also runs `git worktree list --porcelain` and, when the entry for `<wt>` is locked with a reason that reads `claude session <name> (pid <n> ...)` or `claude agent <name> (pid <n> ...)`, also `ps -p <n> -o pid=`, `bash <plugin-root>/scripts/seat-check.sh '<main>' --self <session id> --worktree '<wt>'` and `git -C '<wt>' status --porcelain -uall`, and returns each output and exit code. A read proves nothing unless it exits with a code its proof names: `ps` exit 1 with empty output proves the pid is gone, a seat-check exit 0 or 10 is a read, and any other exit proves nothing. The remove stands alone when the entry is not locked. The handed commands carry `git worktree unlock '<wt>'` before the remove only when the `ps` read exited 1 with no output, the seat-check read exited 0 or 10 with no `occupant:` line, and the status read exited 0 with no output, which are the runner's two proofs and its clean-tree condition, and when the entry is locked and a proof fails, they leave the unlock and the remove out and quote the lock reason. The cleanup is complete once the user confirms the handed commands ran and, when they carried no branch delete, answers that the named branches stay, or once one `toolkit:verifier` in `<main>` reads that `test -d '<wt>'` fails and `git branch --list '<branch>'` prints nothing, and `git ls-remote --heads origin '<branch>'` exits 0 and prints nothing when origin exists, because a non-zero exit cannot tell a deleted branch from an unreachable remote. Under `ceiling: merge`, name every `cleanup.skipped`, `cleanup.failed` and `cleanup.notRun` item and each blocked reason, a post-merge sentence first, and the cleanup is incomplete when the run blocked, `cleanup` is null, or any of those three lists is not empty. Name every `cleanup.stayed` sentence too, which never makes the cleanup incomplete. When `cleanup.remoteDelete` is set, hand it paste-ready behind `cd '<main>' &&`, one line per repo on a several-repos note, because the runner keeps the remote branch and the user runs that delete. Abandoned plan: hand `git worktree remove --force '<wt>'` and `git branch -D '<branch>'` paste-ready, each only as item 1 allows, plus `gh pr close <number>` or `glab mr close <iid>` for each open PR or MR item 1 listed and `git push --force-with-lease='refs/heads/<branch>:<head sha>' origin --delete '<branch>'`, where `<head sha>` is the sha that item 1's `git ls-remote --heads origin '<branch>'` read printed, and no remote delete when that read printed no sha, post one ticket comment that the plan was abandoned when the note has a ticket, and set `status: abandoned`. When a `checkout:` record followed the line and the main checkout read listed no changed path, `git switch '<base>'` comes first, before `git branch -D '<branch>'`, because git refuses to delete the branch a checkout holds.
4. Remove. Rerun the script on each worker whose `REFUSED` line stands from acceptance or item 2. A worker whose rerun prints `REFUSED` again gets `! claude stop <id>` then `! claude rm <id>`, because the refusal may come from the stop. An abandoned plan ends here: no Finalize, no remember pass, no promote check and no `completed`.
5. Merged plan only, and only when item 3's cleanup was complete: Finalize per § Finalize, running only the parts the note does not already record. Post the ticket comment and transition only when the note has a ticket and holds no `Ticket closed:` line. Run the remember pass only when the note holds no `Remember:` line for this slice, or holds a `Remember pass owed:` line with no `Remember:` line after it. Run the promote check only when Linked Artifacts names no promoted path and does not read "Nothing to promote". Record `Closing step done: <date>` under Plan Changes During Execution. Set `completed` only when the status is not already `completed`. When the cleanup was incomplete, run none of this: record no `Closing step done:` line, set no `completed`, name each leftover, and say that the user asks for the closing step again once it is settled.

Several repos. On a several-repos note (§ Repos and modules), the step runs from a session started in the projects root, as the Projects root rule of execute-flow section 2b defines it, and a lead that sits inside any checkout says so in one line and stops. Items 1, 3 and 4 run once per repo in ship order. For each top-level repo, `<wt>` is the last `Seat: worktree` line under that repo's main checkout and passes the seat path rule for that repo. `<branch>`, `<base>` and the PR or MR are that repo's own, from its `repos:` or `modules:` entry and its main checkout as execute-flow section 2b and ship-flow section 3b define them, and each passes the ref-name rule. A nested module has no worktree of its own and takes no `git worktree remove`. An external module's worktree is the `<mw>` path of its `Module checkout:` line. Item 1 names every repo's leftovers before it waits for the one typed yes. Item 3 never sends the closing cleanup ask on such a note, because ship-flow section 3b runs no cleanup on a repo it counts as merged. It hands each repo's cleanup commands paste-ready behind `cd '<that repo's main checkout>' &&`, as ship-flow section 9 lists them, with that repo's own PR or MR head as `<head sha>`, read as item 3 reads it under `mr` or `none`, and records each `Merged:` line with that repo's `<name>: ` prefix. The cleanup is complete once item 3's completion reads hold for every repo. Item 5 runs only once every repo is merged and its cleanup is complete. Until then the step records no `Closing step done:` line, sets no `completed`, names each unsettled repo, and says that the user asks for the closing step again once every repo is settled.

### Finalize

Mark a plan done once the MRs are merged: post a comment to the ticket, transition the ticket status, record `Ticket closed: <date>` under Plan Changes During Execution so a later Finalize skips both, and set the plan frontmatter to `completed`. Tooling may automate these steps. validate-plan.py rejects a completed plan whose Plan Changes During Execution has no Remember: line, or holds a Remember pass owed: line with no Remember: line after it, so run the remember pass first. Plans created before 2026-10-18 are exempt. Before the final MR merges, promote what outlives the plan as the handoff skill's "Promote what outlives the plan" item describes, so Linked Artifacts names each promoted path, or reads "Nothing to promote", before the plan is set to `completed`.

### Do not mark a plan complete if

- There is no plan for this session, or the plan is ambiguous.
- The vault config or vault is missing.
- The MRs are not actually merged.
- Plan Changes During Execution has no Remember: line, or holds a Remember pass owed: line with no Remember: line after it, for a plan created on or after 2026-10-18.

If completion is skipped, state exactly why.

### Guardrails

- The plan note in the vault is the source of truth for the work.
- Do not invent a plan name. If the active plan is ambiguous, ask before writing.
- Keep this discipline only for real planned work, not trivial Q&A or explanation-only sessions.
