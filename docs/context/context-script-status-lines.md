---
title: Script status lines
summary: The status line, outcome codes, outcomes list, machine form, call-site rule and suite pattern that every new toolkit script and the text that calls it follow, and how verify.sh checks them.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-11
source_refs:
  - plugins/toolkit/scripts/state.py
  - plugins/toolkit/scripts/tests/lib/suite.sh
  - verify.sh
---
<!-- managed-by: toolkit -->

# Script status lines

Every toolkit script added from `state.py` on follows this pattern, and so does the skill, template, doctrine or command text that calls it. The script prints what happened as a code, and the calling text keeps one short instruction per code, so a model acts on a code and never on its reading of a sentence. `state.py`, `ship-opening.py` and `run-rulings.py` follow the pattern, and [scripts.md](../scripts.md) holds their tables.

## The status line

A script prints one status line: an outcome code, then a space and the detail, on one line. A read may follow the status line with its records, one per line. The outcome code is a code, never a sentence a caller matches, and the detail is for the person reading.

Each outcome code has one fixed exit code. The reserved numbers hold across every new script:

| Exit | Outcome codes |
|---|---|
| 0 | every success code, such as `WROTE` or `READ` |
| 2 | `USAGE`, a bad subcommand, option or option value |
| 3 | `ENV`, an environment the script cannot work in, such as a missing module or a file system error |
| 10 and up | every other outcome code, one number per code |

`verify.sh` requires the `### Outcome line` heading in `docs/glossary.md`, so the glossary keeps that heading while these docs call the code an outcome code on a status line.

## The outcomes list

`<script> --outcomes` prints every outcome code the script can print, one per line, and exits 0. It takes one of two forms:

- `<subcommand> <CODE> <exit>`, one line per code each subcommand can print, for a script with subcommands. `state.py --outcomes <subcommand>` limits the list to one subcommand.
- `- <CODE> <exit>`, for a script with no subcommands.

A script prints one form, never both. A suite reads the exit of a code from this list, as the lib's `want_code` does, and never hard-codes the number.

## Machine form

A script that another script calls offers one machine form, `--format json`: one JSON object on one line with `outcome`, `exit`, `detail` and, on a read, `records`. The text form stays the default, because a model reads it. A script offers no other machine form.

## Marker and frozen legacy list

Each new top-level script under `plugins/toolkit/scripts/` carries the line `# toolkit-outcomes` on a line of its own near the top. The 18 scripts that predate the pattern print no outcomes list and sit on the frozen `legacy_scripts` list in `verify.sh`: `git-ro.sh`, `merge-conflict-overview.py`, `override.sh`, `plan-index.py`, `resolve-models.sh`, `run-checkpoint.py`, `seat-check.sh`, `seat-queue.sh`, `slice-capture.py`, `topic-recall.py`, `validate-brief.py`, `validate-plan.py`, `vault-fs.sh`, `vault-index.py`, `watch-mr.sh`, `worker-remove.sh`, `worker-spawn.sh` and `worker-watch.sh`. The list never grows. `verify.sh` fails when it holds more than 18 names, and fails on a top-level script that has no marker and is not on the list. A `.template` file is not a script. A legacy script that moves onto the pattern takes the marker, and its name may then leave the list.

The check reads top-level files only. A file under `scripts/lib/` or `scripts/design-detector/` is a sourced helper or a vendored tool and is not discovered.

## Call sites

`outcome_sites_bad` in `verify.sh` reads every `skills/*/SKILL.md`, `doctrine/*.md`, `templates/*.md` and `commands/*.md` under `plugins/toolkit/`. It skips the agents, workflows, hooks, rules and the scripts themselves, and everything under the repo's `docs/`, so this page and `scripts.md` name codes freely.

The match rule: a file calls `<script> <subcommand>` when the script's file name, one space and a subcommand from its outcomes list appear with no letter, digit, `_`, `.` or `-` right before the name and no letter, digit, `_` or `-` right after the subcommand. A path prefix such as `<plugin-root>/scripts/` or an interpreter such as `python3 -I` before the name does not change the match. For a script with no subcommands, any mention of its file name is a call. A placeholder such as `<subcommand>` or a flag such as `--outcomes` after the name names no subcommand, so it holds the file to no code.

For each call, the calling file holds every outcome code of that call except `USAGE` and `ENV` as a backticked code on exactly one line, the code's instruction line. A code on no line or on two lines fails the check. Two calls of the same subcommand in one file share their instruction lines. A path written as `<plugin-root>/scripts/<name>`, `${CLAUDE_PLUGIN_ROOT}/scripts/<name>` or `plugins/toolkit/scripts/<name>` in a scanned file names a file that exists, so a misspelt script path fails too.

A code that the calls of two scripts share in one file counts once across both calls, so one instruction line serves both, as `NOTE_UNREADABLE` and `STATE_UNREADABLE` do for `ship-opening.py open` and `run-rulings.py read` in the `ship-flow` skill. `state.py put` and `state.py withdraw` print the same nine codes besides `USAGE` and `ENV`, so a file that calls both carries one line per code. The check is generic, so a new call site needs no `verify.sh` edit. A new code in a script's `--outcomes`, or a new call site, fails `verify.sh` until each code sits on exactly one line of every file that calls the script.

Every call site of a `state.py` subcommand whose outcomes list holds `NEEDS_SETUP`, which is each writing subcommand and `get`, `where` and `backup`, carries one `NEEDS_SETUP` line that tells the user to run `/toolkit:setup`. The one exception is `commands/setup.md` itself, whose `NEEDS_SETUP` line names the two ways out of an upgrade that failed again: the previous plugin version first, and `state.py set-aside` only on a separate yes. For a file that `where` reports SQLite cannot read, the same line offers `set-aside` alone.

The check fails closed. It fails on an empty list of scanned files, on a scripts folder with no marked script, on a marked script whose `--outcomes` prints nothing, prints a line in neither form or mixes both forms, and on an unmarked script that is not on the frozen list. Its self-test in `verify.sh` builds a fixture for each of these failures and stops the battery with exit 2 when the check passes one of them.

The call-site check covers call sites only. It proves nothing about what a script does, so each script keeps its own suite that runs it for real against fixtures.

## Python files

Every new Python file under `plugins/toolkit/scripts/`, test helpers included, has `from __future__ import annotations` as its first statement after any module docstring. It lets an annotation such as `Path | None` load on an older interpreter, so a script with a version gate reaches the gate and prints its code instead of a traceback. `verify.sh` checks every `.py` file under `scripts/` except six older files on a frozen exempt list: `merge-conflict-overview.py`, `plan-index.py`, `run-checkpoint.py`, `slice-capture.py`, `validate-brief.py` and `validate-plan.py`.

## Suites

A new script's suite sources `plugins/toolkit/scripts/tests/lib/suite.sh`, which runs under bash 3.2. It sets `SUITE_SCRIPT` to the script under test and uses the lib's helpers:

- `suite_tmp` makes a temporary folder in `SUITE_TMP` that the shell removes on exit.
- `ok`, `no` and `skip` print one `ok`, `FAIL` or `SKIP` line per case and count it. `skip` takes the reason, and only a case the machine cannot run gets one, such as a case that needs an interpreter the machine lacks. A flaky case is a defect to fix, never a skip.
- `run` sets `OUT`, `STATUS` and `CODE` from one call, and `want_code` passes when `CODE` is the exit the script's outcomes list gives for a code.
- `wait_for` polls for a file on a bounded number of tries.
- `suite_end` prints `RESULT: <n> passed, <n> failed, <n> skipped` and exits 1 on any failure.
- `suite_args "$@"` takes no argument or `--only <pattern>`, and exits 2 on anything else. A block wrapped in `if suite_case <name>; then ... fi` runs only when `<name>` holds the pattern as literal text, never as a glob, and `suite_end` counts one failure when the pattern matched no case. A suite with this seam keeps its existing cases under `suite_case main` and ends with a `# Review cases` heading before `suite_end`, where a case added in review goes under its own name so that `--only <name>` runs it alone.
- Call `suite_tmp` directly, never inside `$(...)`. A command substitution runs in a subshell, so `SUITE_TMP` and the EXIT trap that removes the folder are lost there.
- The pass, fail and skip counters live in the suite's own shell, so a case that calls `ok`, `no` or `skip` inside a pipeline or a subshell is not counted.
- `want_code` reads field 2 of each `--outcomes` line as the code and field 3 as the exit, so it handles both outcomes forms.
- `suite_pass` in `verify.sh` reads the passed and failed counts of the `RESULT` line and ignores the trailing skipped count.
- On macOS, `mktemp -d -t suite.XXXXXX` keeps the literal X's and adds a random suffix, so the folder name stays unique.

A suite sets a temporary HOME or state folder before its first case, so no case touches the developer's real files.

## Registering a new script

A new script needs, in the same change:

- The `# toolkit-outcomes` marker and an outcomes list in one of the two forms.
- A row in The set of [scripts.md](../scripts.md) and a `## <name>` section with its usage, its Line, Exit and Meaning table, its guardrails and its tests line. The docs coverage check in `verify.sh` fails on a script that `scripts.md` does not name.
- A `suite_ok "<name> behavior suite" "$out" <floor>` line in `verify.sh`, whose floor counts the cases that pass on every machine and leaves out a case that may skip, and a raise of the battery's pass and skip floor on the last line of `verify.sh` by the checks the change adds.
- The suite listed in `VERIFY.md`.
- One instruction line per code at each call site, as above.

## Permission sources

A recorded permission or a person kind is never a permission source. No script reads a fact to decide whether something is allowed, and no subcommand answers whether it is. A merge grant comes only from the lead's spawn call, as decision record 0028 defines. Beside that rule: the user's answer to where the ship flow stops and the user's answer to the worker session question are always the user's own, and no script fills either from a cache, the state file included.

## Boundary

The state file is a log with lookups and never a scheduler. No script reads it to decide on its own what runs next without a caller asking, and nothing polls it. It records only what Claude Code cannot tell a script, so session liveness comes from the agents list. The end state is a fixed runner that drives the steps and calls the model only for judgement, with the state file as its journal.

## Related docs

- [context-state-file.md](context-state-file.md) for the state file that `state.py` writes.
- [scripts.md](../scripts.md) for each script's usage and outcome table.
