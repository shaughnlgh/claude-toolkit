---
title: Worker watch internals
summary: How worker-watch.sh encodes a usage limit line internally, how it reads and writes its state through worker-records.py, and what a change to its behavior suite must keep so the limit, hold and state file cases stay deterministic.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-21
source_refs:
  - plugins/toolkit/scripts/worker-watch.sh
  - plugins/toolkit/scripts/worker-records.py
  - plugins/toolkit/scripts/tests/worker-watch/run-tests.sh
  - plugins/toolkit/scripts/lib/test-clock.sh
---
<!-- managed-by: toolkit -->

# Worker watch internals

`scripts/worker-watch.sh` is the lead's watch over its worker sessions. Its arguments, events, usage limit rules and exit codes are in [scripts.md](../scripts.md). This page lists the internal encoding of a limit line, the state file rows the watch reads and writes, and the rules its behavior suite follows.

## Limit encoding

- `limit_of()` and `LIMIT_OBJ` live in `scripts/lib/usage-limit.sh`, which `worker-watch.sh` and the `worker-spawn.sh --wake` check source after `scripts/lib/test-clock.sh`, so both read a limit one way. The wake calls no `clock_init`, so it always reads the real clock.
- `limit_of <sessionId> <projects root>` prints three space-separated fields for a session whose newest assistant line is a `usage_limit_reached` error: the reset epoch, the line's `uuid` or `timestamp` as its key, and its `rateLimitType`. A line with no type prints `none` as the third field.
- `LIMIT_OBJ` turns that string into `{at, key, type}`. An empty key reads as `none`, so it never matches an empty stored reset. An empty type also reads as `none`, and the account-wide hold counts a `none` limit the same as a `five_hour` one.

## State file rows

- Each round pipes its agents rows to `worker-records.py watch-read --rows -`, which prints tab-separated sections: `owned` (short id, name, type, plan, the entry's epoch, full id), `recorded` (the full id of every worker entry whose session has an agents row this round, which the `UNOWNED` scope skips), `healed`, `state` (full id, sig, since, pushed, reset, unread, shape), `pending` (full id, message id, sent epoch, `ok` or `shape`), `scan`, `lead` (the unowned ids and the lead's limit key) and `cursor`. The jq `READ` program reads only the sections it needs by name and field count.
- The round writes back `state` lines of 8 fields and one `lead` line of 3 fields through `watch-write`, and only when that text differs from the `state` and `lead` lines `watch-read` printed. `watch-write` refuses any other line with `BAD_LINE`, skips the state line of a worker that is no longer owned, and writes a fact only for a changed field, so a round with no event writes nothing however much a transcript grows. A failed `watch-write` counts as a bad round, and the round's events wait for the next stored round.
- The read position of each worker's transcript lives in `<scratchpad>/worker-watch.cursor`, never in a fact, as [context-worker-records.md](context-worker-records.md#the-cursor-file) states.
- The watch counts only a background row whose `sessionId` is a full lowercase uuid as unowned, so a row with another id never ends the watch.
- The watch checks for python3 beside `jq`. Without it the watch exits 3 with `python3 not found, so worker records are unavailable on this machine`, because no later round can heal or read a worker.
- A `watch-read` answer of `ENV_OLD` or `CHAIN_BROKEN` ends the watch at once. Any other non-zero `watch-read` result counts toward the three bad rounds, the same counter that failed agents reads use.
- The third field of the `lead` line is the lead's own limit key, and `pushed` stores the epoch of the push, not a flag.
- In the event order `UNREAD` is 3 and `SHAPE` is 4. `UNREAD` fires once for each pending `ok` message that is more than 300 s old and newer than the worker's `unread_through`, and the round then raises `unread_through`. Any pending `ok` message newer than `unread_through` keeps the watch open.

## Suite rules

- The `limit()` helper in `tests/worker-watch/run-tests.sh` sets `LAT` to the reset it writes, computed from its own `tnow` read on each call. A case that writes two limit lines and compares its output with both resets gives each call a different offset and saves each reset right after its own call, then compares each output line with its own reset. The case for a lead limit and a worker limit passes 180 seconds for the lead and 120 for the worker and saves the lead's reset in `LLAT`, so a self line that printed the worker's reset fails. A case that gives both calls the same offset and compares both lines with the last `LAT` fails whenever a second boundary falls between the two calls, which happens under heavy CPU load, and a `sleep 1` between the two calls reproduces that failure on every run.
- Each case starts with its own state folder, seeds worker entries and stored watch state through `state.py put` with no state folder prefix of its own, and reads the stored signature back from the state file with `sig_of` and the fact count with `nf`. The suite unsets `CLAUDE_CONFIG_DIR` and exports `TOOLKIT_STATE_DIR` at its top level, so no case writes the developer's real state file.
- Two limit holds make the watch skip the round: the lead's own limit, and the account-wide hold of a worker limit of type `five_hour` or `none`. While either stands, every worker's latest `worker-watch-state` fact keeps the signature it had before the hold. A case for one of these holds reads that signature with `sig_of` and expects the value from before the hold, and expects every held event on the first round after the hold ends. A worker limit of another type, such as the weekly `seven_day`, holds only that worker. The round still runs, so another worker's event fires, and the latest `worker-watch-state` fact of the limited worker holds `sig: "limit"`.
- Each case sets `TOOLKIT_STATE_DIR=$T/state.$N` with a plain assignment and no export, and the value reaches the watch through the top-level export.
- The NOSTART case runs with `--start-grace 0`, and the watch stores the state of its seeded entry, whose row reads idle, on the first round. A change that sends the watch's writes to another state folder fails that case.
- Each case runs the watch on the test clock of [ADR 0041](../decisions/0041-watcher-scripts-take-a-test-clock.md) through `run` and `watch`: `case_` writes `$CASE/test-clock` holding 0, and `announced` checks that the first stderr line is the announce line and drops it. A fixture time that a case writes after a clock call, such as a stored state time, a sent time, a limit reset or a transcript mtime through `ago`, comes from `tnow`, which reads that clock, never from `date +%s`.
- A lock fixture is stamped on the real clock through `ago_real`, because the watch reads lock staleness on the real clock. The case named "a live lock with the test clock 100 s ahead still gives RUNNING" fails when the lock age moves to the test clock.
- `REAL=1` runs a call on the real clock through a clock path that does not exist. The real-clock cases are "a future reset holds a waiting worker with no NEEDS and no state change until the bound on the real clock" and "list is no longer a subcommand and exits 2".
- The PATH `date` stub cases, whose stub reads a day later on every `date +%s`, and the no-bound case run with no clock variable, because a no-bound watch on the test clock would loop with no sleep.
- `SIG` keys agents rows by `.sessionId`, so `seat_signal` in `functional-test.sh` takes a full session id, and `seat_new_sid` makes `SEAT_SID` a lowercase uuid when `CLAUDE_CODE_SESSION_ID` is unset.
- `worker-watch.sh` rejects an unknown subcommand with exit 2 before it sources `lib/test-clock.sh`, so that exit prints no announce line. The case "list is no longer a subcommand and exits 2" runs with `REAL=1` for that reason, because `run` checks and drops the announce line only on the test clock.

## Related docs

- [scripts.md](../scripts.md) for the `worker-watch.sh` arguments, events, usage limit rules and exit codes.
- [context-macos-script-portability.md](context-macos-script-portability.md) for the shared agents-list library the watch reads its rows through.
- [context-worker-records.md](context-worker-records.md) for the worker kinds, the heal, the receipt shapes and the cursor file.
