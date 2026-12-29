---
title: Plan note section checks
summary: How the toolkit's validator and hooks find a line inside a plan note section, gate new content rules on the plan's created date, and test those rules.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-27
source_refs:
  - plugins/toolkit/scripts/validate-plan.py
  - plugins/toolkit/hooks/remember-guard.sh
  - plugins/toolkit/scripts/note-record.py
  - plugins/toolkit/scripts/direct-steps.py
  - plugins/toolkit/scripts/tests/validate-plan/
  - plugins/toolkit/hooks/tests/remember-guard-check.sh
---
<!-- managed-by: toolkit -->

# Plan note section checks

`validate-plan.py` and the `remember-guard.sh` Stop hook both look for a line under a named `## ` section of a plan note. The rules each one enforces are in [scripts.md](../scripts.md) and [hooks.md](../hooks.md). This page covers how they read a section, how a new content rule avoids breaking older plans, and how the tests for such a rule are built.

## Reading a section

- A scan for a section line is fence-aware in both directions. A line inside a fenced code block never counts as the line, and a `## ` line inside a fence never ends the section.
- `fence_mask(lines)` in `validate-plan.py` is the one Python fence rule: it marks each line inside a fenced code block or on a fence line. `strip_fences` drops the marked lines, and the Run status check and `note-record.py` read the mask directly, so all three apply one rule.
- `validate-plan.py` gets this by stripping fences first. `section(body, heading)` receives the body with fenced code removed and returns the text after the first `## <heading>` line, up to the next `## ` heading.
- A `### ` subheading does not end a section.
- `section()` reads only the first unfenced heading with that name.
- `remember-guard.sh` cannot call the Python helper, so its `has_remember_line` awk applies the same fence rule as `fence_mask`. A fence opens on three or more backticks or tildes plus an optional info word. It closes on a bare run of the same character that is at least as long.
- The awk scan checks every `## Plan Changes During Execution` heading in the note, not only the first. A plan with that heading twice and the line only under the second one passes the hook but fails the validator.

## The Run status section

- A plan note may hold one optional `## Run status` section, placed directly before `## Plan Changes During Execution`. Only `note-record.py` writes it, from this machine's state file. `direct-steps.py put` is a second caller of `note-record.py`'s printer and note writer, so it prints the same block. A note with no such heading is an older note that validates as before. The required-heading check refuses no extra heading, so a note with the section also validates on an older validator.
- The section holds a printed block between an opening marker and a hash marker, `<!-- toolkit:status-block sha256:<hex> -->`, whose hex is the sha256 of the lines between the two markers. `STATUS_HEADING`, `STATUS_OPEN`, `STATUS_HASH_LINE`, `STATUS_HASH_RE` and `CHANGES_HEADING` in `validate-plan.py` are the one copy of each literal, and `note-record.py` builds its block from them.
- `check_status_block` prints a `FINDING:` line, with exit code unchanged, for a second unfenced `## Run status` heading, a block with no opening or hash marker, and a block whose lines differ from the stored hash, which is a hand edit. The next `note-record.py` write prints the block again and removes a second section that holds only a printed block or nothing. It refuses any Run status section, the first one included, that holds text outside its printed block.
- No script, hook or prompt reads the block back as a record. The block sits outside Plan Changes During Execution, so no reader of that section counts a printed line.

## Gating a new content rule

- Every validate-plan content rule added after plans already exist is gated on the frontmatter `created` date through a `*_SINCE` constant, such as `PLAIN_LANGUAGE_SUMMARY_SINCE` and `REMEMBER_LINE_SINCE`.
- A plan is exempt only when `created` is a parseable `YYYY-MM-DD` date earlier than the constant. A blank, missing, or malformed `created` is not exempt.
- Without the gate, a new rule fails every plan written before the convention existed.
- A rule on an optional frontmatter key needs no gate. The run option keys that plan-guide § Run options defines are value-checked only when they carry a value, so a note that lacks them or leaves them blank passes whatever its `created` date.
- A frontmatter key that a rule checks must be in `VALIDATED_KEYS` in `validate-plan.py`. The parser consumes the indented block of any other key opaquely, so a check on that key never sees a list. For a key in the set, a bare `key:` parses as an empty string and an indented list under it parses as a list, which `check_run_options` reports as `must be a single value, not a list`.
- `MODEL_RE` and `EFFORTS` in `validate-plan.py` mirror the model value regex and the effort set in `scripts/resolve-models.sh`, where `inherit` is handled before the effort check. No check compares them, so a change to one must be made in the other.

## Covers, held and carried lines

- `parse_covers_line` in `validate-plan.py` returns `(entries, error)` and checks, in order, an empty line, an empty entry, a glob character, an absolute entry, a `.` or `..` segment, whitespace inside an entry, and then a duplicate entry. `check_covers` runs only on unfenced lines of the Validation Steps section, and refuses a second `Covers:` line after a step start, a `###` heading or a `N.` or `N)` line at column 0. `plan-index.py` loads `validate-plan.py` through `importlib` for this parser, and `validate-plan.py` never loads `plan-index.py`, because it sits in the ship opening's `COPY_SET` and the copy holds no `plan-index.py`.
- `SETTLE_RE` counts only `Finding fixed:`, `Finding intentional:`, `Finding did not matter:` and `Finding for the PR:` as settle lines, so `Finding refuted:`, `Finding unreproduced:` and `Finding untested:` never settle a `Finding held:` or `Finding confirmed:` line.
- `open_confirmed` opens a key on a `Finding confirmed:` line tagged `important` and closes it on a later settle line or a later `Finding held:` line for that key, because `open_held` then tracks it. Under an `execute-flow finished:` summary each list gets its own violation, and `run-rulings.py` and the ship opening read only `open_held`.
- `carried_pending(body, prefixes, name)` reads only unfenced lines under Plan Changes During Execution. Only the latest `Carried validation:` line of a repo name can settle its fixes: a `passed` line, or a `failed` line with a later `Validation step accepted: <n> (` line for each step it names. That line settles the last `Carried fix:` of its sha and every earlier fix, and shas compare by prefix in both directions. A malformed `Carried validation: <sha> ...` line, one that `CARRIED_VAL_ANY_RE` matches and the full pattern does not, still counts as the latest line and settles nothing.
- A `Finding for the PR: <file>: Carried validation failed on <short sha>` line spends the one fix exit only when it belongs to this repo, by its `<name>: ` lead or its root prefix, and no settled carried validation follows it.

## Testing a section rule

- A fixture set for a "line in a section" rule needs a positive case, a grandfathered case, and three shapes that target one code path each: the line under the wrong section, the line only inside a fence, and the bare form beside the bullet form.
- Each shape must be the only case that fails under the mutation it targets. For example, removing the fence handling must fail the fenced case and no other case.
- When a hook check sets up a negative case to prove one guard, build it so only that guard can stop it. `remember-guard-check.sh` names its non-repo directory after the test repo, so the vault folder check passes and only the git check blocks.
- The validate-plan fixture tree holds one more plan note than it has directories, because `2026-01-02-example-parent` holds a parent note and a child note. The fixture count on the suite's Tests line counts `plan - *.md` files, not directories.
