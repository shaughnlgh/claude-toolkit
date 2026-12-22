---
title: Watcher scripts take a test clock
summary: worker-watch.sh, watch-mr.sh and seat-queue.sh read a test clock file when TOOLKIT_TEST_CLOCK names one inside a test's temp folder and the script does not run from a plugin install, so their suites skip waits in place of sleeping through them, with at least one real-clock case per script.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-22
---

# 0041. Watcher scripts take a test clock

Date: 2026-12-21

Status: Accepted

## Context

The behavior suites of `worker-watch.sh`, `watch-mr.sh` and `seat-queue.sh` slept through bounds, intervals and settle delays of 2 to 20 s, about 300 s of each suite run. A PATH stub for `date` cannot help two of them: `watch-mr.sh` and `seat-queue.sh` compare bash's `SECONDS`, which no stub reaches. `seat-queue.sh` also ages its own `.miss-<sid>` marks by file mtime, so a clock that moves only `date +%s` and `SECONDS` would read a mark stamped with a plain `touch` older by the skew it was written at.

## Decision

- The three scripts source `scripts/lib/test-clock.sh` and call `clock_init <name>`. The lib reads its own physical folder from `BASH_SOURCE` when it is sourced, and the test clock stays off, with nothing on stderr, whenever that folder lies in a `plugins/cache` install tree or cannot be read, whatever the environment holds. Elsewhere the test clock is on only when `TOOLKIT_TEST_CLOCK` names an existing file, not a symlink, called `test-clock` that holds whole seconds and sits in a folder below the temp folder (`TMPDIR`, else `/tmp`). Any other value, a set variable with no such file included, leaves the real clock on.
- A script on the test clock prints `<name>: on the test clock <path>` as its first stderr line.
- `now` prints `date +%s` plus the clock's skew. `nap <n>` sleeps on the real clock, and on the test clock adds `n` to the skew and to `SECONDS`, writes the skew to the file and returns at once. The scripts read `now` and `nap` in place of `date +%s` and `sleep` for every bound, interval, settle delay, round time and entry stamp.
- `clock_age` and `clock_touch` age and stamp a mark the script ages itself on the same clock as `now`. `seat-queue.sh` uses them for its miss marks.
- Lock staleness stays on the real clock: the `age()` of `worker-watch.sh` and `seat-queue.sh` reads the lock it checks against `date +%s`, and the `seat-queue.sh` lock retry still sleeps 1 s, because both wait on another process.
- Each suite runs its cases on the test clock through its run helpers and keeps at least one case per script on the real clock and the real `sleep`, and the context docs name each one. One case per script proves that a faked clock ends in the bound outcome and never in a pass. A case that measures a real polling rate stays on the real clock, because `nap` on the test clock never sleeps.
- `verify.sh` and the three suites unset `TOOLKIT_TEST_CLOCK` at their top, and a `verify.sh` check keeps the variable name out of every shipped file other than the lib and the tests.

## Rationale

The skipped waits remove most of the time the three suites spent. The gate keeps a stray variable in a real session from changing any wait unless a `test-clock` file that holds whole seconds also sits in a folder below the temp folder. A repo's project settings can set environment variables for a real session and the repo can ship a `test-clock` file, so the file checks alone would let a repo turn every installed watch into a loop with no sleep. The install path check closes that for an installed plugin, because the environment cannot move the lib out of the `plugins/cache` tree. The residual remains only for a checkout or a `--plugin-dir` run, where the repo's own code already runs: there a session that sets the variable on purpose can move the clock, and `seat-queue.sh` stamps a miss mark that reads ahead of its clock again at the current time.

## Alternatives weighed

- No script change, with the waits hidden only by running suites side by side. The watch-mr suite would stay the floor of the whole run at about 4.5 minutes.
- Fractional intervals. They need parser changes in three scripts and still wait for real.

## Consequences

- The test clock covers only the script's own clock reads and the marks it stamps itself. A helper such as `worker-records.py` stamps facts on the real clock, so a suite fixture written after a clock call must take its time from the suite's clock helper.
- A no-bound `worker-watch.sh wait` on the test clock would loop with no sleep, so the suites run their no-bound cases with no clock variable.
- [context-worker-watch.md](../context/context-worker-watch.md) and [context-watch-mr.md](../context/context-watch-mr.md) hold the suite rules for the test clock.
