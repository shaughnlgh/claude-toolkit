---
title: Worker records
summary: How a lead's worker sessions live in the state file as six checked kinds, how a lead finds them again through its lead chain after a session id change, how liveness, adopt, the unrecorded worker heal and receipts work, the transcript shapes they rest on, the watch's cursor file, retention, and the session-start time budget.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-16
source_refs:
  - plugins/toolkit/scripts/worker-records.py
  - plugins/toolkit/scripts/state.py
  - plugins/toolkit/scripts/worker-spawn.sh
  - plugins/toolkit/scripts/worker-watch.sh
  - plugins/toolkit/scripts/worker-remove.sh
  - plugins/toolkit/scripts/run-rulings.py
  - plugins/toolkit/hooks/message-sent.sh
  - plugins/toolkit/hooks/session-start.sh
  - plugins/toolkit/scripts/tests/worker-records/run-tests.sh
---
<!-- managed-by: toolkit -->

# Worker records

A lead's worker sessions, its messages to them and its watch state are facts in the [state file](context-state-file.md), written and read through `scripts/worker-records.py`. They replace the earlier scratchpad record, which a session id change left behind. The subcommands, their outcome codes and their output lines are in [scripts.md](../scripts.md#worker-recordspy), and decisions [0035](../decisions/0035-worker-records-follow-the-lead-chain.md) and [0036](../decisions/0036-receipts-are-observed-not-reported.md) give the reasons.

## Kinds

Six kinds hold the records, each at version 1, with plan scope empty and repo scope empty, and each requires the writing session as a full lowercase uuid. Every session id in a value is a full lowercase uuid too, never the 8-hex short id that `claude --bg` prints.

| Kind | Writers | Key | Written by |
|---|---|---|---|
| `worker-entry` | script, person | `worker_session` | `record` at spawn and wake, the heal in `watch-read`, `removed`, and `adopt --by-user` as person |
| `lead-succession` | hook, script | `session` | `session-start` as hook, and the self link as script |
| `message-sent` | hook, script | `worker_session`, `message_id` | `sent` from the `message-sent.sh` hook as hook, and `record --woken-from`, the heal and `watch-read` as script |
| `message-receipt` | script | `worker_session`, `message_id` | `watch-read` |
| `worker-watch-state` | script | `lead_session`, `worker_session` | `watch-write` |
| `lead-watch-state` | hook, script | `lead_session` | `watch-write` and the self link |

A worker entry carries `name`, `type`, `plan` (a plan slug or `-`), `lead_session` (the lead that owns it now), `spawned_by` (the lead that started it), `event`, `cwd` and an optional `from_session`. The events `spawned`, `woken` and `adopted` mark a live entry, and `removed` and `superseded` end it. Every change is a new fact, never a withdraw, so the end of a worker stays readable, and `state.py` refuses a withdraw of any of the six worker kinds with `REFUSED_WRITER`, whatever the writer. A reader takes each worker's latest entry and skips a person-written row whose event is not `adopted`. The plan is a value field and not the plan scope, because investigate and plan workers start with `--plan -`.

`message-sent` carries `lead_session`, `sent_at`, `result` (`sent` or `failed`) and `via` (`send`, `resume` or `observed`). `message-receipt` carries `received_at` and `shape` (`user-origin`, `queued-attachment` or `resume-user`). Both hold ids and times only, never message text, a first line or a file path. `worker-watch-state` holds the fields that change on a watch event: `sig`, `since`, `pushed_at`, `reset`, `unread_through` and `shape_at`. `lead-watch-state` holds `unowned`, `self_reset` and `succession_checked`.

A wrong worker record is repaired by a new fact. A wrong or looping `lead-succession` link is repaired by a `state.py put --writer script` of a new link for the same session key with a fresh `previous` id, which becomes the latest link for that key, because the hook and `worker-records.py succession` write no link for a session that already has one. A mis-recorded `worker-entry` is repaired by the user's `adopt --by-user` and then `worker-remove.sh`. A wrong `message-sent` or `message-receipt` fact is repaired by a newer fact for the same key. A wrong `worker-watch-state` or `lead-watch-state` fact is repaired by the next watch write. The last resort is the user's `state.py set-aside`, with its permission prompt.

## The lead chain

A session id changes on a fork, a resume, a compaction and possibly an account switch. A worker entry keeps the full id of the lead that holds it, and a lead finds its workers by walking `lead-succession` facts from its newest id back: each fact links a session to its `previous` id. The walk refuses a loop and a chain longer than 32 links with `CHAIN_BROKEN`. The heads of a chain are the newest ids whose chain holds the lead. A lead owns every live entry whose `lead_session` is on its chain. The chain answers only which entries a lead lists, watches and removes.

## The succession rule

`session-start` (writer hook) and the self link (writer script) link a session by one rule:

1. No transcript, an empty one, a worker transcript, no state file or a session already linked writes nothing, so each session id gets at most one fact and a worker never links.
2. The rule reads the message `uuid` fields in the last 32 MiB of the session's transcript. A transcript with user or assistant records and no `uuid` field prints `SHAPE`, and one with no message records prints `NONE`.
3. The candidates are the ids in succession facts and in the `lead_session` and `spawned_by` fields of worker entries that have a transcript in the same projects folder, newest file first, at most 16, each read in its last 4 MiB. A candidate whose own chain holds this session is skipped.
4. A candidate qualifies only when the newest `uuid` in its own tail appears in this transcript. Among qualifying candidates the one whose shared `uuid` sits latest in this transcript wins, then the newest file. So two sibling forks of one lead each link to their common ancestor, never to each other. When no candidate qualifies, the rule prints `NONE` and writes no link, because a predecessor that wrote after the fork may be a live lead. So a second fork of a lead that kept writing after both forks links to no one, and its earlier lead's workers stay on the outside line until the user's `adopt --by-user` takes them over.
5. A deadline that passes before every candidate is read, or before the write, prints `DEADLINE` and writes nothing.
6. A transcript that cannot be read ends the rule with an error, never with `NONE`.

## The self link

The start hook can miss a link by a timeout, a busy file or its deadline. So `record`, `resolve`, `removed`, `adopt`, `status` and `watch-read` first link the calling lead by the same rule, with writer script and a 5000 ms deadline, when no succession fact names it and its `lead-watch-state` holds no `succession_checked`. When the rule finds no predecessor, or prints `SHAPE`, the call writes `succession_checked`, so such a lead is searched once and not on every call. A read error writes nothing, so the next call searches again. The self link never changes the caller's outcome. A link it writes prints a `linked: <short id>` line.

## Session-start time budget

The hook's whole run has a 10 s timeout, and it already spends up to 3 s each on `seat-check.sh` and topic recall. The worker records call runs only when the payload carries both a `session_id` and a `transcript_path`, on `startup`, `resume` and `compact`, under `timeout 2` where the binary exists. Inside it, the link has a 1200 ms deadline, the call stops itself about 1800 ms after it starts, also where no `timeout` binary exists, the busy bound is 800 ms, the call makes one agents read cut at the time left, and the candidates are at most 16 tails of at most 4 MiB. On `resume` or `compact`, or after a link, when the lead owns a live worker or has a pending row, it adds one line that names up to three of the lead's workers with their state, the pending count and the outside count, plus the re-arm command for the watch. When the call fails or the brief cannot be built, the hook gives the could-not-list line with the status call and the re-arm command only to a session whose transcript is no worker's and names `worker-spawn.sh`.

## Liveness

Liveness comes from `claude agents --json --all` rows only, and no rule reads a transcript's age or a clock. A session id reads live when a row with that `sessionId` has a pid, gone when its row has no pid, `lead unproven` when no row names it, and unknown when the agents read fails. An interactive session has no row, so a plain terminal lead reads `lead unproven`, never gone. Over a recorded lead and the heads of its chain, any live id makes the lead live, else a failed read makes it unknown, else the lead is gone only when every head is gone, and `lead unproven` otherwise.

## Adopt

Adopt moves a worker to the calling lead. It runs only as `adopt --by-user`, which the lead runs only on the user's typed yes, and without the flag it prints `USAGE`. It requires `CLAUDE_CODE_SESSION_ID`, which must equal the lead id, and writes one worker entry with writer person, that stamped session, event `adopted` and `from_session` set to the previous lead. No state makes a takeover automatic. Its refusals:

- `LEAD_LIVE` when the recorded lead or a head of its chain is live. Every other lead state goes through, `lead unproven` included.
- `PROOF_UNREADABLE` when the agents read fails three times.
- `ALREADY_OWNED` when the entry is already on this lead's chain, or a row with no entry names this chain.
- `WORKER_NOT_LIVE` when the entry has ended, or a row with no entry is not a live background row with a worker name.
- `NO_ENTRY` when the id has no entry and no row.
- `UNREADABLE` when a row with no entry has a first user record that names no lead session id.
- `REFUSED_WRITER` with no `CLAUDE_CODE_SESSION_ID` or a lead id that differs from it.

Adopt of an existing entry reads no worker row, so a gone lead's worker whose process ended can be adopted and then removed.

## The unrecorded worker heal

`worker-spawn.sh` records a worker from one agents read, or from up to three reads one second apart for a `--merge` spawn, whose `STARTED` line needs the worker's full session id that the record reads. When the record fails, because the row is not listed yet, the read fails, the file is busy, the interpreter is below the floors or setup is needed, the spawn prints a `pending:` notice on stderr and exits 0, because the worker already runs. Each watch round passes its agents rows to `watch-read`, which records each live background row with a uuid `sessionId`, a `cwd` and no entry whose transcript's first user record, within its first 500 lines, opens with the worker template line and names a lead id on this chain:

- A row whose first user record has the same `uuid` as the first record of an owned entry is a copy that a wake started. It gets a `woken` entry with `from_session` set to the old id and a `message-sent` fact with `via` `resume`, whose `sent_at` is the first plain user record after the newest `uuid` the copy shares with the old transcript. The heal marks the old entry `superseded` only when the old session has no live agents row, so a running original keeps its live entry beside the copy.
- Any other row needs a name that follows the worker name pattern, and gets a `spawned` entry. Its plan comes from the `Plan note:` line of its first prompt, else `-`.

Status counts this lead's rows that the heal would record on its `pending:` line, never in the outside count. The heal needs python3 at the state file's floors, so on an older interpreter the spawn notice, the watch and status each say that worker records are unavailable on this machine.

## Receipts

A receipt is observed and never a step the lead or the worker performs. The `message-sent.sh` hook pipes each SendMessage payload to `sent`, which resolves the `to` field, or `recipient`, among this lead's live entries by name, full id or short id, and takes the newest entry on a reused name. It needs a boolean `success` in the tool response. A successful send with no uuid `msg_id` prints `SHAPE`, and a failed send gets a generated id and result `failed`. A recipient that is no live entry of this lead, or a machine with no state file, writes nothing. The hook never blocks or delays the send. When the fact cannot be written, the script cannot run or it gives no answer, the hook prints one line, and a running watch records the message as observed once the worker reads it. A response that is not one JSON object, to a live entry of this lead, prints `SHAPE`.

The watch records a receipt when an owned worker's transcript holds the message id on one of the two pinned receiver shapes. Both carry a lowercase uuid `msg_id`.

- Shape A, `user-origin`: a `type: user` record whose top-level `origin` has `kind` `peer` and `msg_id`. Its other `origin` keys vary between builds, with or without `hopChain`. Fixtures: `scripts/tests/worker-records/fixtures/transcripts/receipt-shape-a.jsonl` and `receipt-shape-a-hop.jsonl`.
- Shape B, `queued-attachment`: a `type: attachment` record with `attachment.type` `queued_command` whose `attachment.origin` has `kind` `peer` and `msg_id`. Fixture: `receipt-shape-b.jsonl`.

`origin.from` is a local socket address, never a session id, so no rule reads it. A peer record with a `handback` key and no `msg_id` is a sub-task handback and no receipt. A message sent by resume is received by the worker's first plain user record whose whole-second timestamp is at or after `sent_at`, recorded as `resume-user`.

The sender shape is a lead-side `type: user` record with a top-level `toolUseResult` object whose `msg_id` matches, with `success` beside it. Fixture: `sender.jsonl`. When a worker transcript holds a pinned message id that no `message-sent` fact names, the watch looks for that sender record in the last 32 MiB of the chain's transcripts and writes a `message-sent` fact with `via` `observed` and its receipt, so a send the hook missed still reads right.

A pending message whose id appears in a worker record of neither shape, or a peer user record with no `msg_id` after the oldest pending send, gives one `SHAPE` event, so a changed record shape shows itself and never reads as every message unread. A message with no receipt five minutes after it was sent gives one `UNREAD` event.

## The cursor file

`watch-read` keeps the transcript read position in `<scratchpad>/worker-watch.cursor`, one `<full session id>\t<byte offset>\t<mtime in ns>` line per owned worker, written through a temporary file and a rename with mode 0600. A line of any other form is skipped, and the first line of an id wins. A file whose size and mtime match the cursor is not read, a file that shrank is read from the start, and a new pending message sent after the cursor's mtime adds a 1 MiB look-back. A worker with no cursor line gets one read of its last 32 MiB.

The cursor is a cache and not a fact. A read position changes with every transcript write, which the append-only facts table could hold only with a row per round. No fact, status line or event is read from it, and every receipt it leads to is checked against the `message-receipt` facts before a write, so a lost cursor costs one tail read per worker and writes no duplicate receipt.

## Transition-only watch facts

`watch-write` writes a `worker-watch-state` fact only when one of its six fields differs from the worker's latest fact, and a `lead-watch-state` fact only when `unowned` or `self_reset` changes. It skips the state line of a worker that left the lead's ownership after `watch-read`. `worker-watch.sh` calls it only when the round's state text differs from what `watch-read` printed. So rounds with no event write nothing however much a transcript grows, and watch facts follow the worker's own turns, not the watch's rounds.

## Retention

The worker kinds are plan-empty, so the plan prune never reaches them, and no other delete exists. Each call reads every worker entry fact and only the latest fact of each other key, so superseded watch state costs space only. Message facts have one key per message, so each call's read time grows with the number of messages and worker entries ever recorded in the config folder.

## One state file per Claude config folder

The state file is one per Claude config folder, and the worker kinds carry no repo. A user with one `CLAUDE_CONFIG_DIR` per account keeps each account's records in that folder. In a config folder with no worker entries, status prints one `records:` line that names the state folder and says a lead started under another config folder keeps its records there.

## No kind is a grant

No guard, grant or permission check reads a worker kind or the lead chain, and `verify.sh` keeps the worker kinds and `worker-records.py` out of the merge guard and every lib it sources. One settle check does: `scripts/run-rulings.py` reads the worker-entry and lead-succession facts read-only, to find the lead whose run-ruling may settle a worker's held finding, and writes none. A kind's writer is a label the caller declares, as for every kind, and not an identity check. Any session that can run `state.py` can put a `lead-succession` or `worker-entry` fact. The worst outcome is that a lead lists, watches and removes a worker it did not start, or that a session links itself onto a lead's chain and then settles a worker's held finding with its own run-ruling, a for-the-pr direction included. A ruling grants no merge, cap or ceiling, so that bound is the trust already placed in every session that can write the state file, the same bound as a forged `CLAUDE_CODE_SESSION_ID`.

## Reader contract

Later readers of these records read these, all at version 1, and a change to any of them breaks those readers:

- The latest `worker-entry` per `worker_session`, skipping a person-written row whose event is not `adopted`.
- The lead chain through `worker-records.py chain --lead <id> --format json`.
- The `message-sent` and `message-receipt` pairs per worker and message id.
- The `sig` and `since` fields of `worker-watch-state`, and its `reset` field, which `resolve --live` hands to the `worker-spawn.sh --wake` limit check.
- The records of `worker-records.py status --format json`, where the `pending` record counts this lead's pending rows and the `outside` record is always last.
- `scripts/lead-next.py` and `scripts/brief-items.py` read worker facts only through `status --format json`, and take the last matching `worker` row as the newest live entry, because rows follow entry order: lead-next.py matches the short id of the line it advises on, and brief-items.py the plan, or the `--worker` short id.
- `scripts/worktree-fact.py` loads this script and reads the lead chain through `chain_of` and every recorded worker session through `worker_ids`, withdrawn entries included, so `of` drops each worker from the chain before it reads a worktree fact.

`lead-watch-state` and the cursor file belong to the watch, and no other reader reads them. A reader that needs more adds its own kinds and changes none of these.

## Several repos

A lead finds its workers by its chain, never by cwd or repo, so a lead in a projects root with two repos lists, watches and removes workers in either repo, and each status line shows the worker's cwd. The watch's `UNOWNED` event stays scoped to the cwd of the lead's own agents row and skips every recorded entry of any lead. The outside count on status's last line is counted machine-wide: live entries outside this lead's chain plus live background rows with no entry whose name follows the worker name pattern or whose first user record carries the worker template's lead line.

## Gotchas

- `worker-records.py` maps the `REFUSED_VALUE` of `state.py` per subcommand through `REFUSED_VALUE_AS`: `USAGE` for `record` and `removed`, `UNREADABLE` for `adopt`, `SHAPE` for `succession`, `session-start` and `sent`, `PARTIAL` for `watch-read`, `BAD_LINE` for `watch-write`, and `ENV` for any other subcommand. `NEEDS_SETUP`, `REFUSED_LOCATION` and `SCHEMA_NEWER` from `state.py` all print `NEEDS_SETUP`. A base `sqlite3.DatabaseError`, which a file that is no database raises, prints `NEEDS_SETUP`, another busy SQLite error prints `BUSY`, and an `OSError` prints `ENV`.
- The version gate runs before the script loads `state.py`, so an interpreter below the floors prints the plain-words `ENV_OLD` line, and the `pending:` notice of `worker-spawn.sh` passes that line on.
- A flag given twice prints `USAGE` through the `Once` argparse action.
- In the succession rule, candidates are sorted newest file first and then by id, so a full tie on shared offset and file time keeps the lower id.
- `orchestration.md` backticks the `worker-records.py` codes only on its Worker status bullet. Its other bullets write ENV_OLD without backticks, because the call-site check allows each code on exactly one line of a file. plan-guide points at that bullet and never names the status call itself.
- `verify.sh` allows only `scripts/state.py` and `scripts/worker-records.py` among the shipped `.sh`, `.py` and `.js` files outside `tests/` to name a worker kind. A file named after a kind, such as `hooks/message-sent.sh`, must not spell the kind name in its comments or its output. The six names sit once in `WORKER_KINDS` in `verify.sh`, which the merge guard lib ban shares.
- `verify.sh` requires that `worker-records.py`, `worker-watch.sh`, `worker-remove.sh`, `lead-next.py` and `brief-items.py` hold no git invocation, and that `worker-spawn.sh` runs git only for `rev-parse` and `config --get`, so the scripts a lead calls stay outside its git limit.
- `worker-spawn.sh` matches only the `Scratchpad moved:` prefix of the carry-over line from `hooks/lib/session-scratchpad.sh`, so a change to the rest of that line keeps spawn's fixed stderr text.
- Decisions 0015, 0020, 0021, 0022 and 0023 keep the earlier scratchpad record wording in their bodies under their `Amended by [0035]` lines, so a grep for the old terms hits those bodies by design.

## Suites

- The worker-records suite exports a temporary `HOME`, `CLAUDE_CONFIG_DIR` and `TOOLKIT_STATE_DIR`, and `case_` moves `CLAUDE_CONFIG_DIR` and `TOOLKIT_STATE_DIR` to a folder of the case's own. Transcripts sit under `$CLAUDE_CONFIG_DIR/projects/-work`, and the suite never sets `TOOLKIT_PROJECTS_DIR`.
- The suite leaves `TOOLKIT_AGENTS_FILE` unset, so its stub `claude` answers through the perl path of `agents-list.sh`. The stub's call count therefore counts real agents reads, and a stub sleep of 10 s is cut by the process group kill at the time left before `--total-ms`.
- `BUSY` cases hold the write lock with `scripts/tests/state/hold-lock.py`.
- Every case sits under one `if suite_case main` gate, so `--only main` gives the full count. The `real-use.sh` check-mode cases sit under that gate too, so they run in a full run and never under `--only real-use`.
- The `run-all.sh` seam cases call `hooks/tests/run-all.sh` under the suite's stub git. `--only` still sources every hook check file, so a check file that runs git when it is sourced fails their no-git case.
- A session-start fixture that expects nothing injected uses an empty agents list. The brief counts an unrecorded live row with a worker name as outside, so a lead with no workers still gets a worker line.
- The worker-spawn suite shares one state folder, `$T/state`, and isolates its cases by the newest fact id, which `case_` takes as `TOP`, not by deleting the file, so every write of the run stays readable. Its record and wake cases use distinct worker ids for the same reason.
- The worker-remove suite sets `TOOLKIT_STATE_DIR` per case with a plain assignment, which reaches child processes only through the export at its top. Its held-lock case takes the state file's write lock from inside the stub `claude rm`, after resolve and before `removed`, through `$HOLD_PY` with a 30 s cap, because `removed` waits up to the default `--busy-ms` of 10000.

## Real-use check

- `scripts/tests/worker-records/real-use.sh` exits 0 `OK`, 1 `FAIL <assert>`, 2 when not enabled, 3 on a failed spawn argv, 4 `NESTED`, 5 `DENIED`, 6 `BUDGET`, 7 `PLUGINS`, 8 `TIMEOUT` and 9 `NOSEND`.
- `bounded()` runs each `claude` call in the background, polls it with `kill -0` once a second and kills its own child past the 540 s deadline, because macOS ships no `timeout` binary.
- `has_fact` asserts a fact with a jq condition over `state.py get --history --format json`, with `.v` as the parsed value, so a case checks the writer and session columns of the adopted fact directly.
- The fork's model-output assert matches the JSON-escaped tab of stream-json with `grep -F`.
- `state.py get` on a missing state file prints `READ` with no records and creates no file, so the first read is safe on a fresh machine.

## Related docs

- [context-state-file.md](context-state-file.md) for the facts table, kinds, writers and permission sources.
- [context-worker-watch.md](context-worker-watch.md) for the watch's internal encoding and suite rules.
- [context-worktree-seat.md](context-worktree-seat.md) for the fields of an agents row.
