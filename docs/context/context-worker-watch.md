---
title: Worker watch internals
summary: How worker-watch.sh encodes a usage limit line internally, and what a change to its behavior suite must keep so the limit and hold cases stay deterministic.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-08
source_refs:
  - plugins/toolkit/scripts/worker-watch.sh
  - plugins/toolkit/scripts/tests/worker-watch/run-tests.sh
---
<!-- managed-by: toolkit -->

# Worker watch internals

`scripts/worker-watch.sh` is the lead's watch over its worker sessions. Its arguments, events, usage limit rules and exit codes are in [scripts.md](../scripts.md). This page lists the internal encoding of a limit line and the rules its behavior suite follows.

## Limit encoding

- `limit_of()` prints three space-separated fields for a session whose newest assistant line is a `usage_limit_reached` error: the reset epoch, the line's `uuid` or `timestamp` as its key, and its `rateLimitType`. A line with no type prints `none` as the third field.
- `LIMIT_OBJ` turns that string into `{at, key, type}`. An empty key reads as `none`, so it never matches an empty stored reset. An empty type also reads as `none`, and the account-wide hold counts a `none` limit the same as a `five_hour` one.

## Suite rules

- The `limit()` helper in `tests/worker-watch/run-tests.sh` sets `LAT` to the reset it writes, computed from its own `date +%s` read on each call. A case that writes two limit lines and compares its output with both resets gives each call a different offset and saves each reset right after its own call, then compares each output line with its own reset. The case for a lead limit and a worker limit passes 180 seconds for the lead and 120 for the worker and saves the lead's reset in `LLAT`, so a self line that printed the worker's reset fails. A case that gives both calls the same offset and compares both lines with the last `LAT` fails whenever a second boundary falls between the two calls, which happens under heavy CPU load, and a `sleep 1` between the two calls reproduces that failure on every run.
- Two limit holds make the watch skip the round: the lead's own limit, and the account-wide hold of a worker limit of type `five_hour` or `none`. While either stands, every worker's line in the state file keeps the signature it had before the hold. A case for one of these holds reads that signature with `sig_of` and expects the value from before the hold, and expects every held event on the first round after the hold ends. A worker limit of another type, such as the weekly `seven_day`, holds only that worker. The round still runs, so another worker's event fires, and the state file stores `sig: "limit"` for the limited worker.

## Related docs

- [scripts.md](../scripts.md) for the `worker-watch.sh` arguments, events, usage limit rules and exit codes.
- [context-macos-script-portability.md](context-macos-script-portability.md) for the shared agents-list library the watch reads its rows through.
