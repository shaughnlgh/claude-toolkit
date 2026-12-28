---
name: testing-gate
description: >-
  Reads the tests run option from the plan note or the session cache, asking once only when neither has it, to determine whether tests are required or manual verification
  is sufficient. Use when starting a feature, bugfix, or refactor to decide upfront whether
  automated tests are needed.
---
# Testing Gate (Ask Once Per Task Session)

When this skill is active, before writing or editing code, read `tests`. When a plan note exists, read it per the reading rule in `plan-guide` § Run options (`<plugin-root>/skills/plan-guide/SKILL.md`): from the note, else from `<scratchpad>/flow-run-options` when that file's `plan:` line equals the note's `plan:` value. `<plugin-root>` is `../..` from this skill's base directory when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in this session's context, else the installed root that `jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json` prints. When no plan note exists, read the `tests:` line of `<scratchpad>/flow-run-options` only when that file's `plan:` line is blank. If the value is `required` or `manual`, do not ask. Otherwise ask exactly once:

> Do we require tests for this task, or is manual verification sufficient?

Present this question via the AskUserQuestion form per the communication doctrine, recommended answer first. When a plan note exists, record the answer as `tests: required` or `tests: manual` on the note with `python3 -I <plugin-root>/scripts/run-options.py write --partial --note '<plan note path>' --plan '<planName>' --scratchpad '<scratchpad>' --answer 'tests=<unit|manual>'`, which writes the note key and never the cache. When no plan note exists, run `python3 -I <plugin-root>/scripts/run-options.py blank --scratchpad '<scratchpad>' --set 'tests=<required|manual>'`, which writes the cache as a blank `plan:` line followed by the `tests:` line and keeps any `ticket:`, `ticket_work:`, `session_model:` and `session_effort:` lines the file already held, so no plan flow reads that cache. When `blank` prints `PLAN_CACHE`, the cache serves a plan and stays as it is, and this skill keeps the answer in conversation and does not ask again in this session.

Status lines: `WRITTEN` means the answer is recorded. `NOTE_CHANGED` runs the same call again once the other write is done. `NOT_OWED`, `REFUSED_VALUE`, `REFUSED_SCRATCHPAD`, `NOTE_UNREADABLE` and `ENV_OLD` leave the answer unrecorded, so keep it in conversation for this session and quote the status line. `STILL_OWED` never comes from `--partial`. `SIDE_FIX` never comes from a `tests` call, because `blank` prints it only for a `ticket` and `ticket_work` call. The key and its values are defined in `plan-guide` § Run options.

## After the answer is known
- If tests are required: use the test setup that already exists in the repo, and follow the `test-first` skill for the red-green-refactor loop
- If manual verification is sufficient: proceed without adding tests, but do not ask again in this session

## Notes
- Do not invent a test framework or test pattern that is not already present in the repo
- If the repo has project-specific testing commands or tooling, use those
- For upgrade or migration work, manual verification plus smoke testing is often acceptable even without new automated tests
