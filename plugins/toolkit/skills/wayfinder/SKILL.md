---
name: wayfinder
description: >-
  Use when the user explicitly asks to map, scope, or break down a large multi-part
  investigation, incident, or migration before planning it (for example "map out this
  incident before we plan fixes", "scope this migration into tickets", "break this
  investigation down before we plan each piece"), or when the crawl skill routes here
  with a user-confirmed route and evidence in hand. Investigates to establish facts
  (or consumes the crawl's evidence), aligns with the user on outcome and success
  before decomposing, builds an issue register of classed issues each mapped to a
  prospective task, then writes a parent umbrella plan note plus child plan stubs
  using plan-guide's frontmatter and naming rules, one stub per task. Does not fire
  on an ordinary single-feature task, even a large one. Those go straight to
  plan-guide instead. Never automatic: only an explicit request, or a crawl route or
  plan-flow route check the user confirmed.
---

# Wayfinder

Wayfinder is the front-half discipline for a large, multi-session investigation, incident, or migration. It turns one big fuzzy thing into a mapped set of tickets before any of them gets planned in detail. It investigates, builds an issue register, and writes a parent umbrella plan note plus child plan stubs, one per prospective task, then hands each child off to `plan-guide` for its own planning, approval, and execution.

Wayfinder does not implement anything. It does not run `plan-critic`. It does not approve anything. It does not even fully plan the children, it stubs them and stops. For a single bounded task, use `plan-guide` directly. Wayfinder only earns its keep when the work is too big and too fuzzy to plan as one thing.

Because wayfinder creates plan notes (the parent and every child stub), `plan-guide` must be loaded before any of this runs. The routing rule forbids writing a plan note without `plan-guide` loaded, and wayfinder is not an exception.

## Trigger and scope

Fire only when the user explicitly asks to map, scope, or break down a large multi-part investigation, incident, or migration before planning it — or when the `crawl` skill routes here, which counts as explicit because crawl presents its evidence and recommended route and the user confirms it before wayfinder loads. A `plan-flow` route check the user confirmed counts as explicit the same way. Do not self-fire because a task looks big or touches many files. Size or fuzziness alone is not a trigger, only an explicit map, scope, or break-down request is. An ordinary single-feature task, even a large one, goes straight to `plan-guide`. If unsure whether the user wants decomposition or a single plan, ask rather than assume.

## 1. Investigate to establish facts

Before building the issue register, establish what is actually true.

When the `crawl` skill routed here, its evidence (verified facts, corrections to the brief, gaps, open questions) IS this step's output — consume it, spot-check anything load-bearing, and fill only the gaps it declared. Do not re-run the investigation crawl already did.

1. Recall first. Search the vault for topic notes and prior plan folders tied to the same incident, system, or migration, the same recall `plan-guide` runs before it explores. Read the hits.
2. Read code, config, logs, and prior notes for what recall did not already settle.
3. Delegate the gaps. Use the `explorer` agent for evidence gathering, scoped to specific gaps rather than re-deriving what recall already found — read-only search across code, config, and logs, with a per-invocation model escalation when a gap needs deep tracing (orchestration model policy). The `planner` agent gathers nothing here; it comes in later to draft plan material from the evidence.
4. Split the result into known facts and gaps. State a gap as a gap, do not paper over it with a guess. Gaps that stay open become Open Questions on the parent plan.

This step produces the raw material for the alignment session and the issue register below. Do not build either from assumption.

## 2. Align before decomposing

When a grill session already ran (an expedition's stage 3, a standalone grill that stopped at alignment depth, a crawl's grill check, or a planning grill whose flow moved the work to wayfinder), its agreed outcome, success definition, and rough sequencing ARE this step. Consume them, restate them in one block for a final confirm, and move on. Run the full checkpoint below only when no grill preceded this.

A lightweight agreement checkpoint with the user — a shared-understanding session, not grill's one-question-at-a-time depth. Present, in one block, confirm-or-correct style:

- **The lay of the land.** What the investigation (or crawl) established, in a few sentences: what exists, what is broken or missing, the corrections to the original brief.
- **The task as understood.** One paragraph stating what wayfinder believes the work actually is.
- **What a successful outcome looks like.** The observable end state — what is true when this whole effort is done. This becomes the umbrella plan's acceptance bar.
- **Rough sequencing.** The coarse order things must happen in (what unblocks what), without committing to task boundaries yet.

Proceed to the issue register only after the user agrees, corrects, or amends each point. Record the agreed outcome and success definition in the parent plan's Objective and Current Context, and let the agreed sequencing drive the Task Roadmap's initial order. If the user's corrections change the facts materially, go back to Investigate before registering.

This step exists because decomposing an effort nobody agrees on produces confidently wrong tickets. Two minutes of alignment beats re-stubbing the family.

## 3. Build the issue register

Enumerate every distinct issue the investigation surfaced. Group or class them (by root cause, by affected area, by severity, whatever grouping the investigation actually supports), and give each one a short code (for example `ISS-01`) so later sections can reference it without repeating the description.

Map every issue to exactly one prospective task, the child plan that will eventually close it. Some tasks close more than one issue, but every issue closes under some task. An issue with no task is a gap, not a register entry. Go back to Investigate.

This is the same shape as a real umbrella investigation register: classed issues, each pointing at the task that closes it. The register lives in the parent plan's body, not as a separate note.

## 4. Emit the parent umbrella plan

Write the parent plan note through `plan-guide`'s mechanics exactly. It is a normal plan note, `plan - <plan-name>.md`, in the canonical vault plan location, with the full required frontmatter and no run option keys, and the full required sections (Objective, Plain Language Summary, Current Context, Assumptions, Affected Files, Implementation Steps, Validation Steps, Risks, Rollback Notes, Open Questions, Plan Changes During Execution, Related Topics, Linked Artifacts). When a crawl handed over run option answers, then run `python3 -I <plugin-root>/scripts/run-options.py write --partial --note '<parent note path>' --plan '<plan-name>' --scratchpad '<scratchpad>'` with one `--answer '<question id>=<option id>'` per handed-over pair of that form and one `--set '<key>=<value>'` per free-text pair, which writes the run option keys (`plan-guide` § Run options) on the parent note and leaves any cache as it is. No pairs means no call. `WRITTEN` goes on. `NOT_OWED`, `REFUSED_VALUE`, `REFUSED_SCRATCHPAD`, `NOTE_UNREADABLE` and `ENV_OLD` stop with the status line quoted and the parent note without run option keys, `NOTE_CHANGED` runs the same call again once the other write is done, and `STILL_OWED` never comes from `--partial`. Derive and check the plan name the same way `plan-guide` does (ticket prefix if one exists, kebab-case, vault-unique) — EXCEPT inside an expedition, where the name and directory were derived at ingestion: the parent takes that exact name and lands in that directory, or every child's `parent:` link fails the validator's directory-suffix check. When the caller hands over a pre-scaffolded root scaffold, a note whose directory name equals its plan name or ends in `-<plan name>`, write the parent plan into that note in place, so its name stands and its directory is the plan directory. Only a root scaffold can hold the parent, because the validator requires each child of a parent to sit in a directory whose name ends in the parent's name. When the scaffold's name does not match its directory's suffix, write the parent in the canonical location as usual, and record the scaffold as the first child stub in the parent's directory.

The brief note that crawl wrote is kept and never rewritten. When its name differs from the parent plan's name, the parent records `brief: <brief-name>`. When no brief note exists for the work, write `brief - <plan-name>.md` beside the parent now (the verbatim brief plus its source reference). When the expedition's work note carries Parked Items, drain them while emitting the stubs in step 5: move each item into the stub that owns it (Open Questions or Current Context) and clear it from the work note.

Add two sections to the body, placed after Current Context and before Implementation Steps:

- **Issue Register**: every issue from step 3, grouped and coded.
- **Task Roadmap**: a table, one row per prospective child task, with columns for task code, child plan slug, the issue codes it closes, and status (`not started` until the child stub exists).

The Brief itself (what happened, what is being investigated, why it matters) goes into Objective and Current Context, `plan-guide`'s existing sections. Do not invent a new section for it.

When a crawl, a planning flow or an expedition's work note, through its block under the line `Agreed in the grill check:`, handed over a grill's answers, glossary terms and decisions, write them once into the parent note's Current Context under the line `Agreed in the grill check:`. Write one line per answer, each term with its definition, and each decision with its kebab title, its rationale and the alternatives weighed. The block goes into no child stub.

Implementation Steps on the parent describes the decomposition work itself (investigate, register, stub children, hand off), not the fix work. The fix work belongs to the children.

## 5. Emit child plan stubs

For every row in the Task Roadmap, write the stub's Objective (what this task closes), its Current Context (the issue codes it addresses, and a pointer back to the parent), and its Assumptions if any are obvious from the investigation to files in `<scratchpad>` with the Write tool, then create the stub with `python3 -I <plugin-root>/scripts/plan-note.py new --parent-note '<parent note path>' --repo '<repo name>' --plan '<child-slug>' --scratchpad '<scratchpad>' --objective-file '<objective file>' --context-file '<context file>'`, with `--assumptions-file '<assumptions file>'` when there are any, and `--first-child` on the first row that gets a call. `new` writes `plan - <child-slug>.md` in the parent's plan directory with full plan frontmatter, `parent: <parent-plan-name>`, `status: planning`, a blank `ticket`, a copy of each run option key the parent holds with a value and no other run option key, and all 13 required headings, the rest of them empty, because that detail belongs to the child's own planning session. Child slugs are kebab-case and vault-unique, the same rule as any other plan name, and `new` refuses a taken one. Prefixing the child slug with the parent's plan name or a short investigation code keeps the family visually grouped in the vault, but `plan-guide` does not require it. A row whose stub already exists, such as the scaffold section 4 records as the first child, gets no call. `CREATED` prints the stub path. `TAKEN` names the note that holds the slug, so pick a more specific slug and run the call again. `NOTE_EXISTS`, `PARENT_UNREADABLE`, `VAULT_UNREADABLE`, `REFUSED_PATH`, NOTE_UNREADABLE, REFUSED_VALUE, REFUSED_SCRATCHPAD and ENV_OLD stop with the status line quoted. ENV whose detail reads `another call holds this plan name or its note, nothing was written, run the same call again` runs the call once more, and a second ENV, or any other ENV, stops with the status line quoted.

Children never inherit the parent's ticket. If a child has its own ticket, pass it as `--ticket '<ticket>'`. If it does not, `ticket` stays blank, so the child's plan flow asks the ticket question in `plan-guide` § Run options. A parent names no branch, so it records a ticket the brief names or leaves `ticket` blank, and no skill asks the ticket question for it.

When the parent note holds the grill check block from step 4, `--first-child` puts one fixed line in the first stub's Current Context that points to the parent's grill check block, and no stub carries a copy of the block.

Update the parent's Task Roadmap row for each child once its stub exists (status becomes `stubbed`, slug filled in).

## 6. Hand off

Once the parent and every child stub exist, stop and hand off. Tell the user each child now flows through `plan-guide` on its own: its own topic recall, its own planning grill, its own `planner` delegation if needed, its own `plan-critic` pass, its own approval, its own execution. Wayfinder does not pick which child gets planned first, the Task Roadmap order does.

Each child's own planning flow runs the planning grill at its start, scoped to that child's issue codes, and treats the umbrella's agreed outcome, the grill check block it reads from the parent note and every earlier grill's answers as settled. Wayfinder fires no grill for a child. When a worker session plans the child, its planning grill questions go to the lead by message and the lead answers or asks the user, as grill's Loaded grills paragraph and `plan-guide` § Planning grill define, and each answer line records who answered. In a session that is not a worker, the user answers the question form directly.

Name the parent and every child stub exactly, for example:

```
Handoff, one worker-plan-<key>-t<n> worker session per child, offered by the lead in Task Roadmap order:
- Parent: plan - checkout-outage.md
- plan - checkout-outage-t1-payment-gateway.md (closes ISS-01, ISS-02)
- plan - checkout-outage-t2-inventory-lock.md (closes ISS-03)
```

After the block, the lead offers planning for the first child in Task Roadmap order whose dependencies are met, in `crawl` section 4's worker form for the plan flow offer, as `worker-plan-<key>-t<n>` with `<key>` from the `plan-guide` § After approval key rule, and handles the reply and the spawn outcomes as `crawl` section 4 and `plan-guide` § After approval define. The lead offers one child at a time.

Then stop. Wayfinder does not continue into planning a child in the same turn.

## Boundary

Wayfinder reuses `plan-guide`'s frontmatter, naming, and child-plan mechanics exactly. It never redefines them. There is no wayfinder-specific plan schema.

Wayfinder does not:

- Implement anything. No code, no config changes, ever.
- Run `plan-critic`. That happens per child, inside that child's own `plan-guide` session.
- Approve anything. Approval is the user's, per plan, same as always.
- Fully plan a child. It stubs each one and stops. The child's own planning session does the rest.

For a single bounded task, use `plan-guide` (`<plugin-root>/skills/plan-guide/SKILL.md`) directly. `<plugin-root>` is `../..` from this skill's base directory when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in this session's context, else the installed root that `jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json` prints. Wayfinder only earns its keep when one thing is actually many things.
