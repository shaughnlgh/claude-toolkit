---
title: State file
summary: Where the toolkit's one local state file lives, its append-only fact layout and checked kinds list, who writes it, how concurrent writers, backups, upgrades, downgrades and prune work, the minimum Python and SQLite versions, and the rule that a recorded fact is never a permission source.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-30
source_refs:
  - plugins/toolkit/scripts/state.py
  - plugins/toolkit/scripts/tests/state/run-tests.sh
  - plugins/toolkit/scripts/tests/state/test-kinds.json
  - plugins/toolkit/commands/setup.md
  - plugins/toolkit/scripts/ship-opening.py
  - plugins/toolkit/scripts/worker-records.py
  - plugins/toolkit/scripts/note-record.py
  - plugins/toolkit/scripts/direct-steps.py
  - plugins/toolkit/scripts/worktree-fact.py
---
<!-- managed-by: toolkit -->

# State file

The state file holds the run facts of the toolkit's flows and the lead's worker records: one SQLite file per Claude config folder that only scripts and hooks write, through `scripts/state.py`. Notes keep the prose. The usage, the outcome codes and the guardrails of `state.py` are in [scripts.md](../scripts.md), and the status-line pattern it follows is in [context-script-status-lines.md](context-script-status-lines.md).

## Boundary

The state file is a log with lookups and never a scheduler. No script reads it to decide on its own what runs next without a caller asking, and nothing polls it. It records only what Claude Code cannot tell a script, so session liveness comes from the agents list. The seat queue stays in the git common dir, owned by `seat-queue.sh`, because every worktree of a clone sees it there and it goes with the clone, while this file serves one machine, keeps a log, schedules nothing and offers no compare-and-set to grant a turn under a lock. The end state is a fixed runner that drives the steps and calls the model only for judgement, with the state file as its journal.

## Location

The file is `<Claude config dir>/toolkit/state.db`, where the Claude config dir is `CLAUDE_CONFIG_DIR`, else `~/.claude`. One file serves every session and every repo that runs under that config dir. The folder is created with mode 0700 and the file with mode 0600, on the first write. A read, `where` and `check-env` create nothing. The plan note writers keep their note lock files in `note-locks/` in the same folder and make the state folder and its `note-locks/` folder when they are missing, as the Note lock paragraph of [scripts.md](../scripts.md#note-recordpy) says.

The file sits outside any synced folder. WAL mode needs every writer on one host and on a local disk, and a sync service copies the file and its `-wal` and `-shm` files on its own schedule, not as one consistent set. `state.py` refuses a state folder inside the vault with `REFUSED_LOCATION` on every subcommand that touches the file, `where` included, so setup check 5 reports such a folder as not ready. It checks the vault only, so a Claude config dir that itself sits in a synced or network folder passes the check, and the config dir must be on a local disk.

`TOOLKIT_STATE_DIR` overrides the folder for tests only.

## Layout

- `facts` holds one row per fact: `id`, `at`, `plan`, `repo`, `run`, `kind`, `kind_version`, `key`, `value`, `writer`, `session`, `withdrawn` and `txn`. `key` is a compact JSON array of the kind's key field values in order, `value` is JSON text, and `txn` is one id shared by every row one call wrote.
- Two triggers, `facts_no_update` and `facts_no_delete`, refuse every update and delete. A withdrawn fact is a new row with `withdrawn` set to 1 and a reason, never a change to the old row.
- The `latest` view keeps the newest row for each plan, repo, kind and key, and drops a key whose newest row is a withdraw. A reader asks for the latest value by default, or for every row with `--history`.
- `meta` holds one `created_by_schema` row, the layout version that created the file.
- Indexes cover plan with kind, key and repo, session, and run.
- `PRAGMA user_version` holds the file's layout version.

The value is checked in Python against the kind's fields, with no dependency on SQLite's JSON functions.

## Kinds

The `KINDS` list in `state.py` is the one checked list of fact kinds. Each kind names:

- Its writers: `script`, `hook` or `person`.
- Its plan scope: `required` or `empty`. A required plan is a plan slug, and `--plan -` stands for no plan on a kind whose plan scope is empty.
- Its repo scope: `required`, `optional` or `empty`. An optional repo scope takes an empty repo on a one-repo note and the repo's path on a several-repos note.
- Its key fields, in order. The key fields are fields of the value too, and the latest view keeps one row per value of them.
- Its version and the field form of every version it still accepts.
- Its session option, when it has one: `required` takes `--session`, `uuid` takes the writing session's full id, and `env` takes the session from `CLAUDE_CODE_SESSION_ID` for every writer, on `put` and `withdraw`, and prints `REFUSED_WRITER` when that variable is unset or a `--session` or stdin `session` differs from it.
- Its `requires` rules, when it has them: a field that holds a listed value needs the named optional fields too, else `REFUSED_VALUE` with the expected form, which names the rule.
- Its `label`, on every plan-scoped kind: the short words that `note-record.py` prints for the kind in a plan note's Run status block. A kind with no label prints its name. No label equals a note line kind, which `verify.sh` checks.
- Its `history`, on `reviewed-by-user` only: `union`, so the Run status block prints the union of the kind's values over its history, as its reader takes it.

A value with an unknown field, a missing field, a wrong type, or a plan or repo outside the kind's scope prints `REFUSED_VALUE` with the kind's expected form. No kind field is a yes or no answer. A later task adds its kinds to this list with its own suite cases and no layout change. `state.py kinds` lists them.

| Kind | Writers | Plan | Repo | Key fields | Value fields |
|---|---|---|---|---|---|
| `reviewed-by-user` | person | required | optional | none | `shas`: sha40 list |
| `validation-step-accepted` | person | required | empty | `step` | `step`: text, `reason`: text |
| `execute-cap-raised` | person | required | empty | none | `reason`: text |
| `resume-from-journal` | person | required | empty | `run_id` | `run_id`: token, `from_stage`: token, optional |
| `merge-permission-recorded` | script | required | empty | `worker` | `worker`: worker name, `ceiling`: text |
| `plan-closed` | script | required | empty | none | the empty object |
| `flow-outcome` | script | required | empty | none | `code`: one of the flow outcome codes, `run_id`: token, optional |
| `ship-commit` | script | required | required | `name` | `name`: text, `sha`: commit sha |
| `ship-post-merge-state` | script | required | required | `sha`, `name` | `sha`: commit sha, `name`: text, `state`: one of `green`, `red`, `pending`, `unread`, `none` or `skipped` |
| `worker-entry` | script, person | empty | empty | `worker_session` | `worker_session`: uuid, `name`: worker session name, `type`: one of the worker types, `plan`: plan name or `-`, `lead_session`: uuid, `spawned_by`: uuid, `event`: one of `spawned`, `woken`, `adopted`, `removed` or `superseded`, `cwd`: text, `from_session`: uuid, optional |
| `lead-succession` | hook, script | empty | empty | `session` | `session`: uuid, `previous`: uuid |
| `message-sent` | hook, script | empty | empty | `worker_session`, `message_id` | `worker_session`: uuid, `message_id`: uuid, `lead_session`: uuid, `sent_at`: timestamp, `result`: one of `sent` or `failed`, `via`: one of `send`, `resume` or `observed` |
| `message-receipt` | script | empty | empty | `worker_session`, `message_id` | `worker_session`: uuid, `message_id`: uuid, `received_at`: timestamp, `shape`: one of `user-origin`, `queued-attachment` or `resume-user` |
| `worker-watch-state` | script | empty | empty | `lead_session`, `worker_session` | `lead_session`: uuid, `worker_session`: uuid, `sig`: text, `since`: timestamp, `pushed_at`: timestamp, optional, `reset`: token, optional, `unread_through`: timestamp, optional, `shape_at`: timestamp, optional |
| `lead-watch-state` | hook, script | empty | empty | `lead_session` | `lead_session`: uuid, `unowned`: uuid list, optional, `self_reset`: token, optional, `succession_checked`: timestamp, optional |
| `run-ruling` | script, person | required | empty | `run_id`, `finding` | `run_id`: token, `finding`: text, `outcome`: one of `did-not-matter`, `intentional` or `for-the-pr`, `reason`: text, `direction`: text, optional, required when `outcome` is `for-the-pr` |
| `seat-worktree` | script | required | required, the worktree's main checkout | none | `worktree`: text, the worktree path |
| `module-checkout` | script | required | required, the project's main checkout | `package` | `package`: text, `path`: text, the module checkout path, `branch`: text, `within`: text, the plan worktree that holds the checkout |
| `workflow-run` | script | required | empty | `family` | `family`: one of `execute`, `seat` or `plan-flow`, `run_id`: token, `script`: text, the family's runner as a `toolkit:` name, the word `replay` for an execute continuation, or an absolute path to the runner file, `note_sha`: token, optional, `script_sha`: token, optional, the runner file's sha256 for a path |
| `direct-step` | script | required | empty | `step` | `step`: one of `build`, `tests`, `red team`, `check`, `docs` or `remember`, `state`: one of `done`, `skipped`, `later`, `deferred` or `reopened`, where `reopened` reads as owed, `text`: text, optional, required when `state` is `done`, `skipped` or `later` |
| `direct-changed-path` | script | required | empty | `path` | `path`: text, a repo-relative path |

Each `reviewed-by-user` fact adds shas, so its reader takes the union of the shas over the `--history` rows that come after the newest withdrawn row. `merge-permission-recorded` also requires `--session` with the writing session's id. The six worker kinds carry the kind option `session: uuid`, so each requires the writing session as a full lowercase uuid. They also carry the kind option `withdraw: never`, so `state.py withdraw` refuses each of them with `REFUSED_WRITER`, whatever the writer, and each change to them is a new fact. [context-worker-records.md](context-worker-records.md) holds who writes each worker kind and how the records are read.

A `run-ruling` fact settles one held finding of one execute run. `finding` is the runner's `<file>: <title>` key, with the repo's root prefix on a several-repos note, so the repo scope stays empty. The lead writes its own ruling with `--writer script`, and the user's words go in through `--by-user`. Under the fixed `run_id` `ship-thread` the finding is `thread:<repo name>:<id>`, one review thread the ship runner may fix on the ruling's direction, with the repo name in the text field because a module repo's name holds a slash that a token refuses. The kind carries `session: env`, so both rows carry the session from the environment. Its one reader is `run-rulings.py`, which execute-flow section 8 and ship-flow section 7 run. No site writes both a fact and a note sentence for it, so it has no dual-write row.

A `seat-worktree` fact records a plan's worktree, and the session that readied the worktree writes it: the lead on the worker path, or a session that is not a worker on the run-here path. Only `worktree-fact.py record` writes it, after its read-only git checks, because `state.py put` refuses the kind from the command line, with the worktree's main checkout as the repo and the worktree path in `worktree`, and the kind carries `session: env`, so the row carries the writing session from the environment. `record` refuses a worker session with `WORKER_SESSION`. That refusal is a routing check that stops a misrouted call and no security boundary, and the permission prompt on `record`, which no setup rule covers, is the boundary. On a several-repos note the readying lead records one fact per top-level repo and one per external module checkout, keyed by each one's main checkout, so the kind needs no other key. Its readers are the ship spawn, a worker's `worktree-fact.py of --lead`, a session's own `of --scratchpad`, the ship opening, which takes the newest fact of the plan for each main checkout on either kind of note, and the merge guard's `cd` form through `of --exact --path`. The `of` reads take only facts and withdrawals of this kind that the lead chain wrote, with every session that has a worker entry or a worker transcript dropped from that chain, take the newest per plan among the facts whose main checkout's folder name is the note's repo key, which must name one main checkout, and accept the folder only while it is a linked worktree of that checkout under its .claude/worktrees folder and the only worktree that holds the note's branch, so the ship spawn refuses a fact that a worker or a session off the lead's chain wrote under its own id. A plain session's chain is itself alone, so a later run-here session that reads `NO_FACT` readies again and records the reused folder as its own fact. The row's session is the id in the environment, so this holds only as far as the session id check in [hooks](../hooks.md#block-dangerous-commandssh) keeps a command from setting that id, and a script file that the command runs stays out of that check's sight. So a fact's session is attributed and not proven, and anything that runs under the user's account can write a fact. The `--exact` reads of a `--merge` ship spawn and of the merge guard take only the exact lead session's fact, and a newer fact of any other session refuses with `OTHER_SESSION`, but they still read a place and never a permission.

A `module-checkout` fact records a nested module checkout inside a plan worktree on a several-repos note, one per package, with the project's main checkout as the repo. Only `worktree-fact.py record --module` writes it, because `state.py put` refuses the kind from the command line, and only after the checkout passes its path, own-repo and branch checks and its `within` folder is the plan's current worktree fact of the recording session. Its readers are the ship opening, which refuses a nested module whose fact names another checkout with `REFUSED_MODULE`, the `--exact` read of a `--merge` ship spawn, and the merge guard's `cd` form.

A `workflow-run` fact holds a plan's latest workflow run of one family, and only `run-files.py record` writes it, because `state.py put` refuses the kind from the command line, while `run-files.py clear` withdraws it before a fresh launch.

A `direct-step` fact holds one step's state on a straight to execute note, and the latest fact per step is that step's state. A `direct-changed-path` fact holds one file the build changed. Only `direct-steps.py put` writes either kind, because `state.py put` refuses both from the command line, and both carry `session: env` and `withdraw: never`.

The flow outcome codes sit in `FLOW_OUTCOMES` in `state.py`, one table from session summary prefix to code, and the longest prefix wins, so `ship-flow stopped: at commit` maps to `ship-stopped-at-commit` and every other `ship-flow stopped:` summary to `ship-stopped`. That table is the code list of the kind's `code` field. A reader treats a code it does not list as not accepted and stops, so a new code needs no kind version. The plan-guide Summary prefix table holds the same rows, and `verify.sh` holds the two equal both ways. `note-record.py record` is the one writer: it puts the fact and writes the summary in one call, and the flows route on the fact, never on the summary. A `flow-outcome` fact carries the run id when the flow has one. `NO_FACT_CAUSES` in `state.py` is the one no-fact sentence: `note-record.py outcome`, the ship opening and `run-rulings.py` each quote it when the plan has no fact on this machine, and `verify.sh` fails when another script defines it.

The two ship repo kinds, `ship-commit` and `ship-post-merge-state`, always carry the ship block's main checkout as the repo and the block's name as `name`, on a one-repo note too, and a reader always passes `--repo <main>` with the name as a key. For a top-level repo that is its main checkout and its name, for an external module its own checkout and the module name, and for a nested module the project's main checkout and the module name, because a nested module has no checkout outside the project worktree. Both survive the removal of the project worktree.

## Value types and timestamps

- `token`: letters, digits, dot, dash, underscore and colon, with no spaces.
- `text`: a non-empty string on one line.
- `timestamp`: the one UTC form `YYYY-MM-DDTHH:MM:SSZ`. `state.py` writes and parses it with the same `strptime` pattern, because Python 3.9's `datetime.fromisoformat` rejects a trailing `Z`. The `at` column uses the same form.
- sha40 list: a JSON array of at least one string of 40 hexadecimal characters.
- commit sha: 7 to 40 lowercase hexadecimal characters.
- one of: a string from the fixed list the kind names for that field.
- worker name: `worker-<type>-<key>`, the name `worker-spawn.sh` gives.
- worker session name: a worker name, which may also end in `-2` to `-9`, the suffix `worker-spawn.sh` adds on a name collision.
- uuid: a full lowercase session id in the form `8-4-4-4-12` hexadecimal characters.
- uuid list: a JSON array of at least one uuid, with no uuid twice.
- plan name or `-`: a plan slug, or `-` for a worker that has no plan.

A field marked optional may be left out. No field takes `null` except a timed kind's `ended_at`. A time inside a file name, in a backup or a set-aside name, uses the colon-free form `YYYYMMDDTHHMMSSZ`, because some file systems and sync services refuse a colon in a file name.

## Timed kinds

A kind marked `timed` records a step or a run. Its value always carries `run_id` (token), `started_at` (timestamp) and `ended_at` (timestamp, or `null` while the step runs) on top of its own fields, and `ended_at` is never before `started_at`. `put` copies `run_id` into the `run` column and puts it first in the key, so a second run's step never replaces the first run's in the latest view. `withdraw` of a timed kind takes the run id as its first `--key`. `get --run <id> --history` returns every fact of that run except the rows of a key up to that key's newest withdraw, so a step withdrawn and written again keeps its new row, ordered by `started_at`, with each fact's duration in seconds, so a later report of where a run's time went is a read with no transcript.

## Kind versions

Each kind carries its own version number, and each fact stores the version it was written with in `kind_version`. `put` always writes and checks the current version. A reader states the versions it handles with `--accept`, and the default is the current version only. A fact outside the accepted versions, of a version above what this copy knows, or of a kind this copy does not know is left out of the records and counted in the status line, as in `READ 3 skipped-version 1`, so a caller never gets a form it did not ask for. `withdraw` of a fact stored at a newer kind version prints `REFUSED_KIND`.

A new version of a kind is a change to its entry in the list plus a suite case, never a layout migration. The kind keeps the older forms until no reader accepts them, and the change that bumps a kind updates its readers.

## Writers

`--writer script` or `--writer hook` declares a script or hook writer. It is a declaration, not proof of who called, so the kinds list stops a typo or a wrong kind, not a caller that lies, and no kind grants anything.

A writer is a label the caller declares and not an identity check, for the worker kinds too, so any session that can run `state.py` can put a fact of any script or hook kind.

A person kind records something the user said. The lead records one only on the user's own typed words in the lead's session, with `--by-user`, which sets the writer to `person` and stamps `CLAUDE_CODE_SESSION_ID` as the session. `worker-entry` takes the person writer only for the user's own adopt, `worker-records.py adopt --by-user`, which writes event `adopted`, and every worker records read skips a person-written entry with another event. A worker never records a person kind. The worker templates state that rule as text, and no check reads the worker entries to refuse a worker's `--by-user`, so the rule is as strong as the template text, and the stamped session id makes a record traceable.

## Permission sources

A recorded permission, a person kind or a worker kind is never a permission source. No script reads `merge-permission-recorded` as a grant, no guard, grant or permission check reads `worker-entry`, `lead-succession`, `message-sent`, `message-receipt`, `worker-watch-state` or `lead-watch-state`, a `run-ruling` fact settles one held finding and no grant, merge, ceiling or cap reads it, and no subcommand answers whether a merge or anything else is allowed. The merge guard takes the grant only from the lead's spawn call, as decision record 0028 defines. Its one state read is the `worktree-fact.py of --exact` read of its `cd` form, which names a place that anything under the user's account can write and never permits a merge, so the guard's folder bound, the grant, the base rule and the review proof still decide. `verify.sh` keeps every other state file name out of the guard, the state file out of its grant library, and the worker kinds and `worker-records.py` out of the guard and every lib it sources. Beside that rule: the user's answer to where the ship flow stops and the user's answer to the worker session question are always the user's own, and no script fills either from a cache, the state file included. The `ship-commit` history is a merge-gate input: the ship runner widens the plan paths only toward its record commits on the branch, drops every sha that matches a known fix or carried sha, and the history never grants a merge and never passes a hands-off path.

## Concurrent writers

Every writer opens the file in WAL mode with a busy timeout, 10,000 ms by default or `--busy-ms`, and writes inside `BEGIN IMMEDIATE`. Facts that belong together go in one call, with `put --stdin`, and land in one transaction. A writer that waits past the bound prints `BUSY` and writes nothing, and its caller acts on the code, so no fact is dropped without one. `withdraw` checks for the latest fact inside the transaction that writes the withdrawn row, so of two withdraws of one key at once, one writes and the other prints `REFUSED_VALUE`. On a file at an older layout, `withdraw` also checks for the latest fact before the automatic upgrade, so a refused withdraw leaves the file at its layout and writes no snapshot.

Concurrent first writes on a new file are safe. Each writer creates the folder and opens the file with create but not exclusive, so concurrent creators share one empty file. The switch of a new file to WAL mode can fail at once with `database is locked`, because SQLite skips its busy wait when waiting could deadlock. `state.py` retries that switch every 50 ms until the busy bound runs out, then prints `BUSY`. WAL mode stays recorded in the file header, so the race happens once per file. The layout steps then run inside `BEGIN IMMEDIATE`, which reads the layout version again, so only the first writer applies them and `meta` gets one `created_by_schema` row. The suite proves this with 20 writers started at once against an empty folder, which must all print `WROTE`.

## The state lock

- Every connection takes an `flock` on `state.lock` beside `state.db`: a shared lock for reads and writes, an exclusive one for `set-aside`. It retries without blocking until the busy time runs out, then reports busy. The lock file never moves.
- `flock` belongs to an open file description, so inside one process an exclusive hold blocks that same process's next locked connect. That is why `set-aside` probes the file with an unlocked connection while it holds the exclusive lock, and why the pre-upgrade backup's read connection and the backup's destination connection stay unlocked.
- `flock` gives a waiting exclusive holder no preference, so new shared holders can still start while a `set-aside` waits.
- A read on an existing state file creates `state.lock` once, mode 0600. A read when no state file exists creates nothing.
- In a read-only folder that holds no lock file, the lock step takes no lock and the read goes on. SQLite cannot open a WAL-mode file in a read-only folder unless its `-wal` and `-shm` files already exist, whatever the lock does.

## The note lock

The plan note writers that take the note lock, its wait and its stop codes are in the Note lock paragraph of [scripts.md](../scripts.md#note-recordpy). These facts explain its design.

- The key is the device and inode of the note's folder plus the note's file name, never the note file's own inode. `vault-fs.sh mv` replaces the note with a new file on every write, so a file inode would change between two writers, and `plan-note.py new` locks a note that does not exist yet.
- The key needs the note's folder to exist. `note_lock_name` returns no name for a missing folder, so `lock_note` takes no lock and a later `write_note` refuses with `ENV`. `plan-note.py new` therefore makes the plan folder before it locks the note.
- `flock` belongs to an open file description, as [The state lock](#the-state-lock) says, so a second open and lock of one lock file in one process would wait on itself. `take_lock` keeps each held lock in `HELD` and returns at once for a name it already holds, so a second `lock_note` call on one note in one process never waits.
- The lock file descriptor comes from `os.open`, which Python makes non-inheritable, and no call passes it on with `pass_fds`. A child such as the `state.py put` or `vault-fs.sh mv` call that held the descriptor would keep the lock held after the writer exits, until that child exits too. The note-record suite's `fd` case checks that a child of the writer holds no descriptor on the lock file.
- Only `plan-note.py new` holds two locks, the plan name lock and then the note lock, and no writer takes a plan name lock while it holds a note lock, so the locks cannot wait on each other in a cycle.
- A writer polls a non-blocking `flock` every 50 ms rather than blocking on it, so the wait has the bound `LOCK_WAIT_MS`. The note-record suite checks that the wait the Note lock paragraph of [scripts.md](../scripts.md#note-recordpy) states equals `LOCK_WAIT_MS`, so a change to the constant changes that paragraph too.
- Every writer that takes the note lock writes the note through `note-record.py`'s note write, whose one temporary file is `plan - <planName>.record.tmp.md` beside the note. The write removes any file or link at that path first and then creates the temporary file exclusively, so a link planted there is replaced and never written through. All these writers share that one temporary path, and the lock keeps two of them off it at once, because the note write refuses with `ENV` a process that holds no lock on the note.
- The lock cases in the note-record, direct-steps and plan-note suites each carry their own copy of the `hold`, `release`, `seen`, `spawn`, `reap` and `sk` helpers, the run-options suite has its own `hold_ro`, and the worker-spawn suite has its own `nr_py`, `seen`, `hold_note` and `release_note`. A change to the contract of `TOOLKIT_NOTE_RECORD_TEST_HELD` or `TOOLKIT_NOTE_RECORD_TEST_BETWEEN` changes each copy in the note-record, direct-steps, plan-note and run-options suites. In the worker-spawn suite, `nr_py` loads `note-record.py` in process and `hold_note` calls its `lock_note` through `nr_py`, so a change to `lock_note`'s interface or to how `note-record.py` loads in process changes those two, while `seen` and `release_note` depend on no seam. That suite's lost-update case and its changed-note case use `TOOLKIT_NOTE_RECORD_TEST_BETWEEN`, so a change to that seam's contract changes them. The cases order every interleave through those two seams and signal files, never a fixed sleep. Only the note-record suite's record timeout case waits the real bound, and the other timeout cases shorten it with `TOOLKIT_NOTE_RECORD_TEST_WAIT`.

## Backup

There is no automatic backup apart from the pre-upgrade snapshot. `state.py backup --to <folder>` first runs the integrity check that `where` runs, SQLite's quick check over every page, and refuses a file that fails it with `NEEDS_SETUP`. It then writes a consistent copy through the SQLite online backup API, never a raw file copy, as `state-<stamp>.db` with the colon-free stamp. The copy is switched to a rollback journal, so it is one file with no `-wal` or `-shm` beside it and can sit in a synced folder. The backup refuses a target inside the state folder, which is where the live file and its `-wal` and `-shm` files always sit, a target that is not a folder, and a file name that exists.

## Upgrades

A file whose layout is behind this copy is upgraded on the first write after a plugin update, or by `state.py upgrade`, with no step for the user. Both run the integrity check that `where` runs before anything else and refuse a file that fails it with `NEEDS_SETUP`, so no snapshot or layout step runs on a file with a page SQLite cannot read. Before the first layout step, on a file above layout 0, `state.py` writes a snapshot of the file beside it as `state-before-v<N>.db`, where `N` is the layout it upgrades to. The snapshot is written to a temporary name and then linked to its kept name, and an existing snapshot is never replaced. So after a downgrade and a re-upgrade, the snapshot still shows the file before the first upgrade. Snapshots stay in the state folder until the user deletes them.

When a layout step or the snapshot fails, the transaction rolls back and the file stays as it was, at its old layout, so nothing is broken and nothing is lost. `state.py` prints `NEEDS_SETUP` with the failing step and its error, every call site tells the user to run `/toolkit:setup`, and the next write tries the upgrade again. Setup changes nothing without asking. Its check reports the path, the layout version and `upgrade pending`, and runs `upgrade` in the foreground only on the user's yes. When that run fails again, setup names two ways out and takes neither by itself:

1. Recommended: go back to the previous plugin version, which reads and writes the unchanged file, and report the failing step.
2. Only on a separate yes: `state.py set-aside` moves the file and its `-wal` and `-shm` files aside as `state-broken-<stamp>.db`, so the next write starts a fresh file. Setup says first that this leaves runs in flight without their recorded facts. Every state connection holds a shared lock on `state.lock` beside the file while it is open, and set-aside takes that lock exclusively before it moves anything, so no state command can commit into the moved file or remove the fresh file's `-wal` file by name. Set-aside waits up to its busy bound for open commands to close and prints `BUSY`, moving nothing, when one still holds the lock.

There is no restore from the snapshot, because in this case the snapshot equals the unchanged file.

A file that SQLite cannot read at all, such as a partial copy or a file a sync tool overwrote, raises SQLite's base database error. `where`, `get`, `backup`, `upgrade` and every writing subcommand then print `NEEDS_SETUP` naming the read error, and setup check 5 reports the State file row as not ready and offers only `set-aside`, on a separate yes, because neither an upgrade nor an older plugin copy can read the file. `set-aside` moves such a file too, and any other SQLite error on its lock probe prints `ENV` and moves nothing. `where`, `backup` and `upgrade` read every page through SQLite's quick check, so they also report a file whose header reads but whose later pages do not.

## Layout versions and downgrade

Each layout step in `MIGRATIONS` is a pair of up and down lists of single SQL statements, and applying step `n` sets `user_version` to `n` in the same transaction. A copy that finds a file at a newer layout reads it and refuses every write with `SCHEMA_NEWER`, naming both versions. A user who rolls back to an older plugin copy that writes an older layout runs `state.py downgrade --to <n>` from the newer copy first, which runs the down steps.

A later layout step only adds tables, columns, indexes or views, and never changes or drops what an older copy reads. That additive-only rule is what lets an older copy read a newer file. A later task that adds a layout step adds a migration and its test, and every user's file upgrades itself on its next write.

## Prune

`state.py prune --plan <slug>` deletes every fact of one plan whose latest `plan-closed` fact stands, then vacuums the file. It is the one delete: inside one transaction it drops the delete trigger, deletes the plan's rows and creates the trigger again. Nothing prunes on its own, and the user runs it to keep the file small.

## Minimum versions

The floors are Python 3.9 and SQLite 3.35.0. The SQLite floor exists because a down step must be able to drop a column, and `ALTER TABLE ... DROP COLUMN` arrived in SQLite 3.35.0. It leaves out a Python linked against an SQLite older than March 2021. `state.py check-env` proves both floors and prints `ENV_OLD` naming the floor when one fails, and for SQLite it says to install a Python linked against a newer SQLite. Every other subcommand runs the same gate first. Setup check 5 runs `check-env`.

`state.py` loads and reaches its gate on Python 3.8, so a user on 3.8 gets `ENV_OLD` instead of a traceback. It starts with `from __future__ import annotations` and uses no syntax or standard library call newer than 3.8 before the gate. The suite parses it at 3.8 and runs it under a Python 3.9 interpreter when one is installed.

## Tests

Tests and checks always set `TOOLKIT_STATE_DIR` or a temporary HOME with `CLAUDE_CONFIG_DIR` unset, so no test writes the developer's real state file. Two test seams work only when `TOOLKIT_STATE_DIR` is set:

- `TOOLKIT_STATE_TEST_KINDS` names a test-only kinds file whose kinds all start with `test-`, such as `scripts/tests/state/test-kinds.json`. `test-kinds-v1.json` holds one kind at an older version and stands in for an older plugin copy.
- `TOOLKIT_STATE_TEST_STAMP` fixes the stamp in a backup or set-aside file name.

`verify.sh` keeps both names out of every shipped file except `state.py` and the tests.

- A test kinds file writes each form version as a JSON string key, and `state.py` turns it into an int on load.
- A timed test kind leaves `run_id`, `started_at` and `ended_at` out of its form, because `state.py` merges those fields under the form of every timed kind and puts `run_id` first in its key.
- `scripts/tests/state/run-tests.sh` runs `state.py` through its `st` helper, which passes `HOME`, `TOOLKIT_STATE_DIR`, `CLAUDE_CONFIG_DIR`, both test seams and `CLAUDE_CODE_SESSION_ID` as environment variables on every call. `state.py` treats an empty value as unset, so a case clears a setting by leaving it empty.
- `st` also records each subcommand and outcome code pair a case sees, and the last case fails when `--outcomes` does not list a pair a case observed.
- Cases count through `expect` and `run` outside any subshell, because the `suite.sh` counters do not survive a pipeline or a command substitution.
- The kinds case that runs with `TOOLKIT_STATE_DIR` unset pins the number of registered kinds in its expected `KINDS <n>` status, so each new kind changes that number.
- A text-form record is tab-separated. Field 1 of a `kinds` record is the kind name. In a `get` record field 4 is the repo, field 9 the value JSON, and fields 10 and 11 the writer and the session.

## Several repos

Facts key by plan slug, and by a repo path for a repo-scoped or optional-repo kind. `--repo` resolves to the realpath of the repo's main checkout, so a worktree and its main checkout record the same repo. No fact keys by the session's cwd or by a git common dir path. The state file is one per Claude config folder, so two leads on two plans, or one plan across several repos, under one config folder write the same file and read their own facts by plan and repo. The worker kinds carry no plan and no repo, and a lead reads its workers by its lead chain, never by cwd or repo, as [context-worker-records.md](context-worker-records.md) states.

## Dual-write sites

A dual-write site is a step that writes a note sentence and the matching fact for one event, so the note's other readers keep working until they read the fact. The put runs first and the sentence second, with one exception: `direct-steps.py` writes the line first and the fact second, because that line holds the ship flow's seat cap. Each site carries the marker `dual write: <kind>` exactly once in its file, and `verify.sh` fails while the count of markers under `plugins/toolkit/` differs from the rows of this table.

| File | Sentence | Kind | Removed when |
|---|---|---|---|
| `plugins/toolkit/skills/plan-guide/SKILL.md` | the Closing step item 3 `Post-merge state: <state> on <sha>` line | `ship-post-merge-state` | plan-guide's closing step and rule 5 read only the fact |
| `plugins/toolkit/skills/ship-flow/SKILL.md` | the section 8 commit sha line | `ship-commit` | section 7 knownShas and recordedSha read the fact |
| `plugins/toolkit/skills/ship-flow/SKILL.md` | the section 8 `Post-merge state: <state> on <sha>` line | `ship-post-merge-state` | plan-guide's closing step and rule 5 read only the fact |
| `plugins/toolkit/scripts/direct-steps.py` | the `Step skipped:` and `Validation deferred:` lines that `put` writes before the fact | `direct-step` | ship-flow's preview and seat cap and execute-flow's seat run read the direct-step fact |

## Parent categories

Later tasks move these categories of run facts into the state file. The test kinds in `scripts/tests/state/test-kinds.json` stand in for each one, and the suite proves the layout holds them with no layout change. Worker entry, Message receipt, Worker watch state and Run id file are registered kinds now, and their rows name the kind and its key. Session summary is the `flow-outcome` kind, and the Updated stamp and Sessions entry rows stay note text that `note-record.py` writes in the same call. Every row's `session` column holds the writing session when the writer passes one.

| Category | Plan | Repo | Key fields | Session use |
|---|---|---|---|---|
| Worker entry, the `worker-entry` kind | empty | empty | `worker_session` | the writing session's full id, and the owning lead's id is the `lead_session` value field |
| Note line | required | optional | line kind | session column only |
| Session summary, the `flow-outcome` kind, written with the summary by `note-record.py` | required | empty | session id | the session id is the key |
| Run option | required | empty | option | session column only |
| Run id file, the `workflow-run` kind, written by `run-files.py` | required | empty | `family` | session column only |
| Message receipt, the `message-sent` and `message-receipt` kinds | empty | empty | `worker_session`, `message_id` | the writing session's full id |
| Brief item | required | empty | item | session column only |
| Updated stamp, note text that `note-record.py` writes with the flow-outcome fact, no kind | required | empty | none | session column only |
| Sessions entry, note text that `note-record.py` writes with the flow-outcome fact, no kind | required | empty | session id | the session id is the key |
| Worker watch state, the `worker-watch-state` kind | empty | empty | `lead_session`, `worker_session` | the lead's session id is a key field |

## Gotchas

- `state.py` never calls `executescript`, because `executescript` commits any open transaction before it runs. Each layout step runs its statements one at a time inside the `BEGIN IMMEDIATE` that also sets `user_version`.
- A downgrade to layout 0 leaves the `sqlite_sequence` table behind. The `AUTOINCREMENT` id of `facts` creates it, and SQLite does not allow that internal table to be dropped.
- `EXPLAIN QUERY PLAN` shows the `NOT EXISTS` subquery of the `latest` view answered from the covering index `facts_plan_kind_key_repo`. A change to that index or to the view must keep that plan.
- The pre-upgrade snapshot opens the live file read-only through a `file:` URI built from the percent-encoded path, so a state folder path with spaces works.
- `state.py` checks a plan slug with `SLUG_RE` from `validate-plan.py`, loaded through `importlib` because the hyphen in the file name blocks a plain import. The load can write a `.pyc` under `scripts/__pycache__`, which git ignores.
- `--outcomes` runs in `main()` before any SQLite or version gate and before the state location resolves, so `verify.sh` reads it on any interpreter with no `TOOLKIT_STATE_DIR`.
- `--repo` resolves the main checkout the way `worker-spawn.sh` does: `core.worktree` from the git common dir first, so a submodule keys as its own checkout, then the parent of a common dir named `.git`, then `--show-toplevel`. The lookup is cached per path, so `put --stdin` runs git once per distinct repo. A put on a repo-required kind whose `--repo` is not inside a git checkout prints `REFUSED_VALUE`.
- Every git read of `state.py` runs through `git_out` with a `GIT_READ_SECONDS` bound of 20 seconds and prints `READ_FAILED` past it, so no caller reads a hung git as an empty answer. Under `TOOLKIT_STATE_DIR`, `TOOLKIT_STATE_GIT_SECONDS` sets that bound for a test.
- The vault location check sources `hooks/lib/vault-config.sh` and treats any exit other than 0 or 1 as `ENV`, so a plugin copy that lacks the lib fails closed instead of skipping the check.
- A `timestamp` value passes only when formatting its parsed time gives back the same string, because `strptime` alone accepts unpadded fields and `state.py` compares timestamps as strings.
- Text-form `get` escapes a tab, LF or CR inside a record field as `\t`, `\n` or `\r`, so one record stays one tab-separated line.
- `where` and `check-env` on a file in WAL mode leave the state folder byte-identical.
- `resume-from-journal` is keyed by its own `run_id` field but is not a timed kind, so its `run` column stays empty.
- The kind-name ban in `verify.sh` finds the libs that `hooks/merge-guard.sh` sources with `grep -oE 'lib/[a-z-]+[.]sh'`, so a lib the guard starts to source joins the ban with no edit to the check.
- `REFUSED_VALUE` shows a one-of field in the expected form as `<one of: a|b|...>`.
- `verify.sh` reads the Dual-write sites table as every line that starts with `|` after the header and separator lines, with cell 1 as the repo-relative file and cell 3 as the kind. A second table, or a prose line that starts with `|`, in that section breaks the check.
- The plan-guide State put codes paragraph holds the only backticked copy in plan-guide of each `state.py put` code, because the call-site check allows each code on exactly one line, and the Closing step put and the outcome record rule defer to it. `note-record.py` takes `run_id` from the latest `workflow-run` fact of the code's family whose state row comes after the family's latest finished outcome, and compares row ids, because `at` holds whole seconds and two rows can tie.
- Every summary write line in `execute-flow`, `execution-guide` and `ship-flow` names the plan-guide outcome record rule, `ship-flow` under `<copy-root>` and the others under `<plugin-root>`. `verify.sh` matches those lines with its summary write phrase list and fails below a floor on their count, so a new summary write line carries the clause.
- Routing reads this machine's facts, so a run continues on the machine and toolkit version that recorded it. A second machine finds no fact and stops with the causes `NO_FACT_CAUSES` names. A summary that a session writes by Edit with a table prefix leaves no fact, and plan-guide § No fact recovery settles it on the lead's or the user's typed words.
- `UUID_RE` in `state.py` takes lowercase hexadecimal only and ends with `\Z` under `re.match`, so an uppercase id or a trailing newline fails. `WORKER_SESSION_RE` takes the `-2` to `-9` suffix after a 63-character base, which `WORKER_RE` refuses, and `merge-permission-recorded` still checks its `worker` field with `WORKER_RE`.
- `put` checks the value through `check_fact` before the writer, and the session last. So a writer case needs a valid value, and on a worker kind the full-id session check prints `REFUSED_VALUE` with `<kind> expects --session with the writing session's full id` only after the writer check passes. `withdraw` runs the same session check after its writer, key and reason checks, and refuses a worker kind with `REFUSED_WRITER` before any of them.
- The CLI `--writer` takes only `script` and `hook`, so `--writer person` prints `USAGE` with exit 2 before `put` runs. A person writer comes only through `--by-user`, and on a kind that takes no person writer the writer check prints `REFUSED_WRITER` before the session check.
- `slug_re()` loads `validate-plan.py` each time it runs, and the `plan name or -` value check calls it for each value it checks.
- `verify.sh` reads the worker-entry types with a `sed` that matches only a `"type": {"type": "one of", "values": [...]},` line, so a one-of field named `type` in any other kind would join that list. A new one-of field takes another name, as the run-ruling `outcome` field does.
- `direct-steps.py` writes through `note-record.py`'s functions, so a change to the Run status block, `append_lines` or `write_note` changes both scripts. `write_note` refuses a process that holds no lock on the note, so each script that writes through it calls `lock_note` before it reads the note, and `plan-note.py new` calls it before it creates one.
- `check_fact()` checks a kind's `requires` rules last, after every field and type check, and `expected()` shows each rule in the expected form as ` <field> <value> requires <fields>`.

## Related docs

- [scripts.md](../scripts.md) for the `state.py` usage, outcome codes and guardrails.
- [context-script-status-lines.md](context-script-status-lines.md) for the status-line and call-site pattern.
- [context-note-line-kinds.md](context-note-line-kinds.md) for the note line kinds, their writers and readers, and the task that moves each into a fact.
- [prerequisites.md](../prerequisites.md) for the Python and SQLite floors.
