# Scripts

The toolkit ships a small set of scripts under `plugins/toolkit/scripts/`. Most are plain bash and stdlib-only Python with no dependencies. One is a vendored Node design-detector under `scripts/design-detector/` (the one piece of third-party code here — see below). Skills and the user invoke them directly rather than reimplementing the logic inline.

All of them are called through the plugin root, resolved once and reused. A skill, command, or agent names the root of the copy Claude Code loaded, so a `claude --plugin-dir` session runs that copy's scripts. A `/toolkit:override` copy of a skill or agent sits outside the plugin, so it runs the installed root's scripts. A shell outside them resolves the installed root:

```bash
PLUGIN_ROOT="$(jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json)"
bash "$PLUGIN_ROOT/scripts/<script>.sh" ...
```

Each entry below assumes `$PLUGIN_ROOT` is already resolved.

## The set

| Script | What it does | Guardrails |
|---|---|---|
| `vault-fs.sh` | Vault file ops `rm`, `mv` and `cp`, image attachments `attach`, vault reads `sha256` and `index`, and the topic index write `topic-index` | Refuses absolute paths, `..` traversal, symlink escape from the vault (canonical containment), non-regular-file targets, missing sources, unknown subcommands; attach: PNG or JPEG of at most 10 MiB from inside a git checkout, never over an existing file |
| `git-ro.sh` | Read-only git in any directory — `status`, `diff`, `log`, `show` | Subcommand allowlist; refuses write options (`--output`/`-o`/`--ext-diff`); neutralizes pager, fsmonitor, ext-diff and textconv (the execute-on-read vectors) |
| `seat-check.sh` | Reports which live Claude sessions hold a repo's main checkout, with its branch and dirty count | Read-only; never writes a file; reads sessions through `claude agents --json`; needs only `jq` and `git` |
| `seat-queue.sh` | Keeps the queue of sessions that wait for a repo's main checkout, and waits for a session's turn | Writes only `toolkit-seat-queue/` in the git common dir: one file per joined session, empty while the session waits and holding `seated` once its turn came, one `.miss-<sessionId>` marker per session that one read missed, the `.grant` lock directory while a grant step or a leave runs, and `.grant.break` while a contender removes a stale lock; removes only its own entry and the entries of sessions that two reads missed; reads liveness and the seat through `seat-check.sh`; needs `git`, `stat`, and the `jq` that `seat-check.sh` needs |
| `worker-spawn.sh` | Fills a worker type's template from `templates/`, starts the worker session with `claude --bg`, records its worker entry in the state file through `worker-records.py`, wakes a recorded worker with `--wake`, and adds the worker's `sessions` entry to the plan note before the start | Requires `--model` and `--effort` with no default and runs `--wake` only in the session of the lead that `--scratchpad` names; refuses an unfilled placeholder, a lead name with a double quote, a backslash or a control character, and a note with no ceiling; for a ship worker that takes no `--main` refuses a note with ceiling `merge` and no `--merge`, and `--merge` on any other ceiling, and refuses `--merge` with `--main` or on another type, because only a ship worker merges; refuses `--worktree` and a `build`, `execute` or `ship` worker whose `--cwd` is a repo's main checkout unless an execute worker passes `--seat` or a ship worker passes `--main`, and refuses `--main` with `SEATED` while a seat run holds the main checkout, starts a ship worker that takes no `--main` only in the folder of the lead's worktree fact, or in the projects root on a several-repos note, and refuses a `--merge` ship spawn whose worktree or module checkout fact another session recorded, and with `--wake` refuses a worker that is running, waiting or held by a usage limit that has not reset, and a session list it cannot read; starts the worker only in the mode the `worker-spawn-mode.sh` hook recorded; records the worker entry through `worker-records.py`, which never fails a started spawn, and writes one `sessions` entry on the plan note through `note-record.py placeholder`, under the note's lock, and removes its own entry again the same way when the start fails, while a note it cannot write gets one warning and the worker still starts; with `--check --cwd <dir>` it only reads the repo's trust record from `~/.claude.json` and prints `READY`, `NOBG` or `UNTRUSTED`; needs `jq`, `git` and `python3` |
| `worker-watch.sh` | The lead's watch over the worker entries on its lead chain, which exits with one line per event, plus `name` | Reads the session list, the worker records through `worker-records.py` and the tail of each watched session's transcript. Writes only watch, receipt, sent-message, lead-succession and healed worker facts through `worker-records.py`, and the `worker-watch.cursor` file and the `worker-watch.lock` directory in `--scratchpad`. Never stops or messages a session. Needs `jq` and `python3` |
| `worker-remove.sh` | Stops and removes one worker session that a worker entry on the lead's chain records, and records its removal | Acts only on an 8-hex or full id that one live worker entry on the lead's chain records, and runs no `claude` command for any other id. Runs `claude stop <id>` and `claude rm <id>` with no other argument and takes no option that forces a removal. Refuses a call whose `CLAUDE_CODE_SESSION_ID` is unset or names a session other than the one `--scratchpad` names. Writes only the removed worker entry through `worker-records.py`. Needs `jq` and `python3` |
| `worker-records.py` | Keeps the lead's worker records in the state file: worker entries, the lead chain, sent messages, receipts and watch state, and prints the lead's worker status | Stdlib only. Reads and writes only the six worker kinds through `state.py`, reads the session list through `scripts/lib/agents-list.sh` and transcripts under the projects folder, and writes the cursor file only in `watch-read`, and only as `worker-watch.cursor` inside a folder named `scratchpad`. Runs no git. No kind it writes is a permission source, and `adopt` runs only with `--by-user` |
| `watch-mr.sh` | Waits on one GitLab MR or GitHub PR until its pipeline settles, a bot review lands, or a bot review in progress ends, or on the runs that the push of a merge commit started, then prints one status line | Reads only, through `gh` and `glab`, which hold their own auth; never reads or prints a token; validates every argument; exits on a wall-clock bound |
| `override.sh` | Copy a plugin doctrine, rule, agent, or skill into `~/.claude/` to override it (drives `/toolkit:override`) | Name only (no paths); refuses unknown/ambiguous names; won't clobber an existing override |
| `merge-conflict-overview.py` | Overview + side-by-side of git conflict markers | Read-only — never edits, stages, or commits |
| `validate-plan.py` | Validates a plan note against the plan-guide contract | Read-only — never edits the note; no network, no config, stdlib only |
| `validate-brief.py` | Validates a brief note's shape, lists the open brief notes of a project, and prints a brief's text above the lead's notes | Read-only, never edits a note; no network, no config, stdlib only |
| `lead-next.py` | Prints the lead's one next step for each status line of one call of a worker script, the condition it holds under and its reason, and with `offer` prints crawl's plan flow offer form and Lead rename line | Advice only: never starts, stops, removes, merges or grants. Stdlib only, runs no git, reads worker facts only through `worker-records.py status --format json`, reads a watch exit from Claude Code's task output file without changing it, and deletes only its own `lead-next.in` input file in the calling session's scratchpad. `offer` reads only the frontmatter of one plan note, a file named `plan - <planName>.md` under the notes root, through `note-record.py`'s reader |
| `brief-items.py` | Writes or replaces one Items line of a brief note, with the worker field read from the worker records | Stdlib only, runs no git, resolves the vault root by the rule `vault-fs.sh` uses, refuses a path outside `Projects/` under that root, a symlink and a note that is not a desk note, writes the note only through a temporary file beside it and a rename, and writes nothing when the note changed between its read and the check before the rename |
| `plan-index.py` | Indexes a plan note for the execute runner: its sha256, the line of every section heading, and each step's heading and start line, and per Validation Step its `e2e`, `shots` and `once` flags, its `covers` entries and any `coversError`, and with `--changed <file> [--prefix <root prefix>]` its `reached` flag for the paths that file lists, one per line or NUL-separated | Read-only, stdlib only, loads `validate-plan.py` beside it for the Covers parser, prints one JSON object with no section text, exits 1 on a file that is not UTF-8 and 2 on a usage error, such as a `--changed` line that is absolute, holds a `..` segment or is C-quoted |
| `run-checkpoint.py` | Prints an execute-runner Workflow run's checkpoint from its journal, and with `--replay` writes a runner copy that replays the recorded results | Reads only the run folders it is given and their run summaries, refuses a folder that is not a run folder under the projects root, stdlib only, writes only the `--replay` copy, and refuses a replay of a run that may still be live, died inside a stage that edits the tree, whose run summary lacks the args or the `const REPLAY = null` line, whose recorded `pluginRoot` is gone, or that another plan or checkout recorded, and with `--tree-hash` refuses a tree that changed since the run blocked |
| `slice-capture.py` | Captures the uncommitted diff of one or several repo roots into one file and prints its hash, its paths, a content hash per path, and one part hash per repo | Runs only read-only git, writes only `slice-<hash12>.diff` under `--scratch`, refuses a repo outside `--root`, stdlib only |
| `state.py` | Writes and reads the run facts of the one local state file per Claude config folder, lists the fact kinds, reports the file's path and layout version, proves the Python and SQLite floors, and runs the backup, prune, upgrade, downgrade and set-aside the user asks for | Stdlib only. Writes only `toolkit/state.db` and its `-wal` and `-shm` files and the `toolkit/state.lock` file in the Claude config dir, the kept pre-upgrade snapshot and set-aside copy beside it, and a backup copy in the folder the user names. Refuses a state folder inside the vault, a value that does not match its kind, a writer the kind does not allow, a write to a newer layout and a backup target inside the state folder. Never updates or deletes a fact except in the prune of a closed plan. No subcommand answers whether anything is allowed |
| `note-record.py` | Records a flow outcome on a plan note: puts the `flow-outcome` fact and writes the session entry summary, the `updated` stamp, the Run status block and the step's lines in one note write. Also prints the Run status block alone, reads where a plan's run stands for execute-flow section 1, and adds or removes a worker spawn's placeholder entry | Stdlib only, runs no git. Writes only the note named `plan - <plan>.md` under the vault root folder, through `vault-fs.sh mv`, and only the `flow-outcome` kind, through a `state.py put` child process, besides, from `record`, `print` and `placeholder`, the note's lock file under `<state dir>/note-locks/`, and the state folder and its `note-locks/` folder when they are missing. Refuses a summary with no flow outcome prefix or with a quote, backslash or control character, and a note that changed between its read and its write. Its note reader also serves `lead-next.py offer`, and its reader, note writer and Run status block printer also serve `direct-steps.py`, which loads them in process |
| `run-options.py` | Works out which run option questions a plan owes from the plan note and the session cache, and writes the answers it is given to the session cache `<scratchpad>/flow-run-options` and to the run option keys the plan note lacks | Stdlib only, runs no git and never answers a question. Writes only the cache and the `side-fix-ticket` file in the scratchpad folder named for the caller's session, through a temporary file and a rename, and only the run option keys the plan note lacks, through `note-record.py`'s note write and `vault-fs.sh mv`, besides, from `write` without `--cache-only`, the note's lock file under `<state dir>/note-locks/`, and the state folder and its `note-locks/` folder when they are missing. Refuses a scratchpad folder not named for the caller's session, as given or once its links are resolved, a key outside the twelve run option keys, a change to a key the note or this plan's cache holds, a value outside the plan-guide vocabulary, and a blank form write over a cache that names a plan, which for the two ticket lines goes to `<scratchpad>/side-fix-ticket` instead |
| `run-files.py` | Names and checks the plan flow's args and result files and the seat run's return file, and records, clears and shows each execute, seat and plan flow workflow run as a `workflow-run` fact in the state file | Stdlib only, runs no git, and reads the args, result and return files but never writes them. Writes only `workflow-run` facts, in process through `state.py`, and only from `record` and `clear`. Refuses a scratchpad folder not named for the caller's session, as given or once its links are resolved, a family or file outside its lists, a run id that is no token, and a script that is neither an existing absolute file nor a `toolkit:<name>` workflow name. No guard reads the kind |
| `plan-naming.py` | Resolves the ticket tracker and its option order, normalises a ticket value, derives a plan name with the vault-wide uniqueness check, and applies the one branch rule | Stdlib only, writes nothing. Runs only read-only git through the read lists in `lib/observe.py`, reads the origin with a time bound, and never reads an unreachable origin as a missing branch. Every branch it prints passes the ref rule of `worktree-fact.py` |
| `plan-note.py` | Builds the plan flow's args file, creates a plan note or a wayfinder child stub, fills a plan note from a plan-builder result, and prints the gate verdict | Stdlib only. Writes the args file only in the caller's own scratchpad and notes only under the notes root's `Projects` folder through `note-record.py`'s note write, besides, from `new`, `fill` and `gate`, the lock files under `<state dir>/note-locks/`, and the state folder and its `note-locks/` folder when they are missing. `fill` and `gate` take only a note at status `planning` or `review`, `gate` writes only `status: review` and `updated`, and no subcommand writes approval. Every frontmatter value it writes passes the frontmatter value check, and the result is untrusted text wherever it is read from |
| `worktree-fact.py` | Readies a plan's worktree with read-only git, records the worktree fact of the session that readied it, and prints the folder a re-entry or a ship worker starts in | Stdlib only. Runs only read-only git and never runs a `run:` line it prints, writes only a `seat-worktree` or `module-checkout` fact through `state.py` and only from `record`, which no setup rule covers and which refuses a worker session, and records nothing when a check fails |
| `direct-steps.py` | Records the steps and changed files of a straight to execute plan note as state file facts, and prints the `Done:`, `Owed:` and `Deferred to the seat:` lines, the next owed step and the ship question from those facts | Stdlib only, runs no git. `put` writes only the `direct-step` and `direct-changed-path` kinds, in process through `state.py`, and on the note only the `Step skipped:`, `Validation deferred:` and `Remember: skipped by the user:` lines and the Run status block, through `note-record.py`'s note write, with a note line written before its fact, besides, from `put`, the note's lock file under `<state dir>/note-locks/`, and the state folder and its `note-locks/` folder when they are missing. It reads the user's words and the paths only from fixed file names in the caller's own scratchpad. `put`, `read` and `ship-question` refuse a note whose route is not `execute`, whose status is not `in-progress`, a several-repos note and a note started on an older toolkit version. It writes no status, approval, ceiling or merge key |
| `compact-state.py` | Prints the state header of a compact handoff: repo, branch, plan note, git ceiling and the uncommitted paths | Stdlib only, reads only and writes no file. Runs git only through the read lists in `lib/observe.py`, reads the ceiling from the run options cache in the caller's own scratchpad through `run-options.py`, and holds what it prints under the 3,000-byte handoff cap with 1,000 bytes left for the session's own lines |
| `read-back.py` | Prints the user's own typed turns and answered question forms from the calling session's own transcript after a compaction, and marks slash commands, `!` inputs, session prompts and turns whose pasted text cannot be set apart as items that never count | Stdlib only, writes nothing, reads only the calling session's own transcript under the Claude config dir's projects folder, runs only as one plain call, which `block-dangerous-commands.sh` enforces, and grants nothing |
| `ship-opening.py` | The ship flow's opening: reads where a ship resumes for every repo of a plan note and prints one status line with one record per repo in ship order | Stdlib only, changes no git state, no host state and no note. Runs git, `gh`, `glab` and `state.py get` only through the read lists in `lib/observe.py`, checks every value from the note, the remote or a `CLAUDE.md` line before a command names it, and strips any user or token part of a URL before anything prints |
| `ship-wait.py` | Decides ship-flow section 7b's wait, stop, relaunch and round budget for one ship-runner result from its result codes and from the `watch-mr.sh` exit code | Stdlib only, reads only the files it is handed, writes no file, puts no state and runs no host or git command, which a `verify.sh` check holds. Fails closed on a result whose `blocked` and `blockedCodes` differ, that lacks `blockedCodes`, or that holds a code or stage label its tables lack |
| `run-rulings.py` | Reads which run-ruling facts settle the held findings of one execute run, for execute-flow section 8 and, with `--key`, for ship-flow section 7, and with `threads` which review thread rulings of one repo the ship runner may fix | Stdlib only, read-only: reads the plan note, the run-ruling facts through `state.py` and the worker-entry and lead-succession facts through `worker-records.py`, and writes no note and no fact. Runs no git. `read` reads only `Finding held:` keys, so a ruling never settles a blocked reason or a Validation Step |
| `topic-recall.py` | Lexical topic search over the vault index, with a frontmatter fallback and an optional repo `docs/` source | Read-only against the vault and the repo, stdlib only, skips symlinks and non-regular files, INDEX.md included, reads at most 64 KiB of each scanned note or doc, stops at a 3-second deadline |
| `vault-index.py` | Writes the topic index `INDEX.md` at the vault root from the `type: topic` notes, run through `vault-fs.sh topic-index` | Stdlib only, reuses the scan and row parser of `topic-recall.py`, writes only `INDEX.md` through a temporary file and a rename, refuses an `INDEX.md` that is not a regular file, and leaves an `INDEX.md` without its marker line untouched |
| `toolkit-vault.json.template` | Vault config template `setup` instantiates to `~/.claude/toolkit-vault.json` | n/a — config, not an executable |
| `resolve-models.sh` | Resolves each shipped agent's model and effort from the template, the user file, and the plan note's run options, and prints one JSON map, or one line per agent with `--list` | Read-only; never writes a file; refuses Haiku and invalid values with a stderr warning; needs `jq` 1.6 or later, and a flow launch stops when it fails |
| `toolkit-models.json.template` | Default layer of per-agent model and effort routing for Agent-tool spawns and Workflow `agent()` calls | n/a, config, not an executable |
| `design-detector/` | Deterministic, no-LLM detector for AI-generated frontend anti-patterns (most of 46 rules) | Vendored from Impeccable (Apache-2.0, attributed); read-only; zero-dep by default |

## vault-fs.sh

Atomic file ops (`rm`, `mv`, `cp`), image attachments (`attach`) and the topic index write (`topic-index`) scoped to the vault, so skills like `plan-guide` and `handoff` never touch the filesystem with a raw shell command.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" rm <relpath>
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" mv <relpath-src> <relpath-dst>
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" sha256 <relpath>
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" index <relpath> [--changed <file> [--prefix <root prefix>]]
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" cp <relpath-src> <relpath-dst>
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" attach <checkout> <src-relpath> <dst-relpath>
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" topic-index
```

`vault-fs.sh sha256` prints the sha256 of a vault file, and `vault-fs.sh index` runs `plan-index.py` on a vault plan note and prints the index the execute runner reads ([workflows.md](workflows.md#execute-runnerjs)). Both take one vault-relative path, `index` also takes `--changed <file> [--prefix <root prefix>]`, which it passes to `plan-index.py` after it refuses a `--changed` file that is missing or a symlink, and both apply the containment and regular-file checks that `rm` applies. `vault-fs.sh topic-index` takes no argument and runs `vault-index.py` on the resolved vault root.

The vault root is resolved from `~/.claude/toolkit-vault.json`, or `~/.claude/obsidian-sync.json` when that file is absent (`vault_path` + `root_folder`, see the template below). If neither file exists or the resolved root doesn't exist as a directory, the script refuses outright.

Guardrails — this is the point of the script:
- **Refuses absolute paths and traversal lexically.** Any path starting with `/` or containing `..` is rejected before it's joined to the vault root — relative vault paths only. `attach` takes its checkout as an absolute path and its source relative to that checkout, and refuses a source with `..`.
- **Canonical containment, symlinks included.** Every effective source and destination is resolved to its canonical path (a not-yet-existing destination via its existing parent) and must remain inside the canonical vault root, compared path-aware (`/vault-other` does not count as inside `/vault`). A symlinked directory inside the vault pointing outside it is refused; a symlink resolving to another location inside the vault is allowed. Fails closed with a `refused:` reason when containment cannot be established.
- **Regular files only.** Directory sources and destinations, non-regular files, dangling symlink destinations, and a missing source are all refused.
- **`mv` replaces an existing destination file by design.** Write-to-`.tmp.md` then `mv` is the toolkit's atomic-write mechanism — do not expect a no-clobber guard.
- **`cp` replaces an existing destination like `mv`.**
- **`attach` is the one operation that reads outside the vault, and only an image inside a git checkout.** The checkout root must hold `.git` and must not be the home directory or one of its parents, the source must resolve inside it and open with PNG or JPEG bytes, it must be at most 10 MiB, the destination extension must match the image type, and an existing destination is refused.
- **Unknown subcommands are refused**, not silently ignored.
- Every path refusal (traversal, containment, directory ops, missing source, missing destination directory, non-regular file, dangling symlink destination) names the resolved vault root and the expected relative form (`Projects/<repo>/...`). The unknown-subcommand refusal is the one exception; it carries no hint.

What it does NOT provide, deliberately: directory creation, locking or concurrency control, content/frontmatter validation, or a general filesystem sandbox beyond these operations.

Tests: `bash plugins/toolkit/scripts/tests/vault-fs/run-tests.sh` (70 behavior cases in a temporary vault, also run by `verify.sh`).

## git-ro.sh

Read-only git access in any directory, without granting a general-purpose `git` call.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/git-ro.sh" <dir> status|diff|log|show [args]
```

Guardrails — this is the point of the script: only `status`, `diff`, `log`, and `show` are accepted as the subcommand. Anything else (`commit`, `push`, `reset`, `checkout`, etc.) is refused before it ever reaches `git`. Within those subcommands the write/exec options `--output`/`-o` (write a file), `--ext-diff` (external diff command), and `--textconv` (textconv driver — refusing it also stops a caller overriding the forced `--no-textconv`) are refused. And because a target repo's own config can execute on a "read", the call forces `core.pager=cat`, `core.fsmonitor=false`, a null `core.hooksPath`, and `--no-ext-diff --no-textconv` on the diff-capable subcommands — so `git status`/`diff`/`log`/`show` cannot run a pager, fsmonitor, external-diff, or textconv command from the target repo. The target directory is passed straight to `git -C`, so it works against any repo on disk. Note: this makes the wrapper safe against a repo you do not fully trust for these four read operations — it is not a general git sandbox.

Tests: `bash plugins/toolkit/scripts/tests/git-ro/run-tests.sh` (12 behavior cases in a temporary repo whose config wires every execute-on-read vector to a marker script; also run by `verify.sh`).

## seat-check.sh

Reports which live Claude sessions hold a repo's seat, the main checkout. The session-start hook and the execute flow call it, so the holder rule lives in one place.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/seat-check.sh" <repo path> [--self <sessionId>]... [--worktree <path>] [--live]
```

The repo path can be the main checkout, a directory under it, or a linked worktree of it. The script resolves the main checkout through the git common dir and resolves every path with `pwd -P`, so a symlinked path matches its target.

The holder rule: a session from `claude agents --json` holds the seat when it has a non-null `pid` that `kill -0` accepts, a `sessionId` other than each `--self` value, which can repeat, and a `cwd` that is the main checkout or a directory under it but not under `<main>/.claude/worktrees/`. A session in a linked worktree holds no seat. The script prints `status` and `kind` and never tests them.

`--worktree <path>` lists the live sessions that work in that worktree. A session is an occupant when it passes the same `pid` and `--self` tests and its `cwd` is that path or a directory under it. A session whose `cwd` is the main checkout is a holder and not an occupant. A path that is not a directory is an error. The execute flow reads it before section 1 re-enters or adopts a worktree, before section 2a enters one that `test -d` found, before the seat run detaches the plan's worktree, and before the release returns to the worktree it left. The ship flow's cleanup reads it before it removes the worktree.

`--live` lists every live session, the `--self` session included. A session is live when its `pid` is numeric and `kill -0` accepts it, whatever its `cwd`, so a session with `pid: null` gets no line. The flag changes no other line and not the exit code. `seat-queue.sh` reads liveness from it.

Output, one line each, in this order:

- `seat: free` or `seat: held`
- `main: <main checkout path>`
- `branch: <branch>`, or `branch: detached`
- `dirty: <count of git status --porcelain -uall lines in the main checkout outside .claude/worktrees/>`, read with the pathspec `':(exclude,top).claude/worktrees/'`, so a linked worktree there never counts, with or without an ignore entry
- one `holder: <name>\t<status>\t<kind>\t<sessionId>\t<cwd>` line per holder, tab separated because a session name can hold spaces
- with `--worktree`, one `occupant: <name>\t<status>\t<kind>\t<sessionId>\t<cwd>` line for each live session other than `--self` whose `cwd` is that path or under it
- with `--live`, one `live: <name>\t<status>\t<kind>\t<sessionId>\t<cwd>` line for each live session

Exit codes: 0 free, 10 held, 2 error. An error prints one `error:` line to stderr. The script errors on a path that is not a git repo, a missing `jq`, and a session source that is not a JSON array, which covers a missing or failing `claude` binary. Where `perl` exists, the script kills a `claude agents --json` call that runs past 3 seconds, which then counts as a failing binary.

A caller inside a worktree session must invoke the script by a path and arguments that contain no `git` token. The harness guard reads the command text and refuses a command that names `git`, but it does not read the script, so the script's own `git -C <main>` calls run.

`TOOLKIT_AGENTS_FILE` names a JSON file the script reads instead of running `claude agents --json`. It is the test seam.

`scripts/lib/agents-list.sh` is the one reader of `claude agents --json`. `seat-check.sh`, `worker-spawn.sh`, `worker-watch.sh` and `worker-remove.sh` source it, and `worker-records.py` runs it through `bash`, so the 3 second cap and the `TOOLKIT_AGENTS_FILE` seam live in one place.

Tests: `bash plugins/toolkit/scripts/tests/seat-check/run-tests.sh` (21 behavior cases in a temporary repo with one linked worktree and no ignore entry for it; also run by `verify.sh`).

## seat-queue.sh

Keeps the order in which sessions wait for a repo's main checkout, and waits in the background for a session's turn. The execute flow's seat run calls it, so the queue rule lives in one place.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/seat-queue.sh" join <repo path> --self <sessionId> [--lead <sessionId>]
bash "$PLUGIN_ROOT/scripts/seat-queue.sh" wait <repo path> --self <sessionId> [--lead <sessionId>] [--bound <n>] [--interval <seconds>]
bash "$PLUGIN_ROOT/scripts/seat-queue.sh" leave <repo path> --self <sessionId>
bash "$PLUGIN_ROOT/scripts/seat-queue.sh" list <repo path>
```

The queue is the directory `<git common dir>/toolkit-seat-queue/`, which every linked worktree resolves to the same path. Each joined session has one entry named `<join epoch seconds>-<sessionId>`, sorted by name, so an earlier join second comes first, and joins in the same second go in session id order. An entry is empty while its session waits. The queue writes `seated` into it when the session gets its turn, and the entry stays seated until the leave removes it. A join on a session that already has an entry keeps that entry and its place.

Liveness and the seat come from one `seat-check.sh <repo> --live` read per verdict, taken without `--self`, so the session's own `holder:` line tells the queue that the session sits in the main checkout. A seat check that exits anything but 0 or 10 counts as failed, so the queue never reads the empty output of a killed or missing seat check as every session gone. A seated entry counts as a holder for every other session, beside the `holder:` lines, whatever `cwd` the agents list reports for its session.

The grant step. `join` and every `wait` round take one verdict. A verdict lists the entries, reads the seat, then takes the lock, a `mkdir` of `.grant` in the queue directory, which either creates the directory or fails. Under the lock it applies the miss rule, reads each entry's state once, and writes at most one mark. A contender retries once a second for 15 tries, and removes a lock older than 10 seconds, because it belongs to a killed process. Only the contender that creates `.grant.break` removes it, after it reads the age again, so no contender removes a fresh lock. `leave` takes the same lock, and exits 0 at once when the queue directory does not exist. `wait` prints `LEFT` and exits 13 at once when the queue directory does not exist. A join creates its own empty entry without the lock, because a later verdict decides it. `list` only reads.

The miss rule. A verdict considers only the entries in the listing it took before its seat read. The first read that misses an entry's session writes `.miss-<sessionId>`. A read that finds the session live removes the marker. A miss that finds a marker 5 seconds to 10 minutes old removes the entry and the marker, and a marker older than 10 minutes counts as a first miss again. A missed entry keeps its state and its place until the removal, so a missed seated entry keeps holding the seat. A `wait` round whose read misses its own session waits a round instead of taking the turn. A `join` that creates its entry and finds no live row for its own session waits 5 seconds, writes the entry again, and reads once more. When that second read also misses its own row, it exits 2 and keeps no entry, so a session with `pid: null`, such as a background session, cannot join. A `join` that already had an entry keeps it and waits a round, as a `wait` round does.

The turn rule. A session outside the main checkout gets its turn when no waiting entry is ahead of it, no other session holds the main checkout or a seated entry, and its own session read live. A session already in the main checkout ignores order, because it holds the seat for every other session by its `cwd`, and waits only for the other holders. A `WAIT` verdict empties the session's own mark, so a run that lost a free seat to a session that never joined stops holding it.

An unqueued holder is a session in the main checkout with no entry, other than the caller. `--lead <sessionId>` names the caller's lead session. The own lead holds no seat, so the queue drops it from the holders and counts it as neither a holder nor an unqueued holder, and a lead that sits in the main checkout never blocks its own worker. Any other unqueued session in the main checkout still holds the seat. The script still accepts `--parent`, the option's earlier name, as the same option.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `TURN` | 0 | the session's turn, with its entry seated and a clean main checkout |
| `WAIT <ahead> <holders> <unqueued> <dirty>` | 10 | not yet: the waiting entries ahead, the other holders, the unqueued holders, and the dirty count (`join` only) |
| `DEADLOCK <sessionId>` | 11 | the caller sits in the main checkout beside a session whose entry waits, so each waits for the other |
| `BOUND <minutes> <ahead> <holders> <unqueued> <dirty>` | 12 | the bound ran out, with the counts of the last `WAIT`, or `unknown` for each count when no round read `WAIT` (`wait` only) |
| `LEFT` | 13 | the caller's entry is gone (`wait` only) |
| `DIRTY <dirty>` | 14 | the session's turn, with its entry seated, on a main checkout whose dirty count is above 0, which waiting does not clear |
| none | 3 | the seat check or the lock failed five `wait` rounds in a row: the queue's own `error:` line, last on stderr, names the last round's cause, after the seat check's `error:` line, when one exists, from each round whose seat check failed |
| none | 2 | error: the queue's own `error:` line, last on stderr, after the seat check's `error:` line when one exists, for a bad argument, a path that is not a git repo, a failed seat check on `join` or `list`, a lock that stayed taken on `join` or `leave`, a write that failed, a `join` whose session has no live row on two reads, or a `join` whose existing entry a leave or a sweep removed before its verdict read it, or a missing `scripts/lib/test-clock.sh` |

Exit 15, `LEAD`, is retired. `leave` exits 0 once the caller's entry and miss marker are gone. `list` exits 0 and prints one line per entry whose session is live, in queue order, as the `live:` fields of seat-check behind `seated: ` or `waiter: `, reading the seat check again after five seconds when a seated entry's row is missing, then one `unqueued: <name>\t<status>\t<kind>\t<sessionId>\t<cwd>` line for each holder with no entry, apart from the `--lead` session.

`--bound` takes minutes, or seconds with a trailing `s`, default 180. `--interval` takes seconds between rounds, default 30, floor 1. A `wait` exits on `TURN`, `DEADLOCK`, `LEFT` or `DIRTY`, and on the bound.

`TOOLKIT_AGENTS_FILE` reaches seat-check through the environment, so it fixes the session list for every round. It is the test seam.

`TOOLKIT_TEST_CLOCK` is the clock's test seam, read by `scripts/lib/test-clock.sh`: when it names a `test-clock` file inside a test's temp folder and the script does not run from a plugin install, the settle, interval and bound waits move that clock forward without sleeping, and the miss marks age on it, as [ADR 0041](decisions/0041-watcher-scripts-take-a-test-clock.md) records.

`/toolkit:setup` check 6 offers a prompt-free allow rule for the script, because the seat run calls `join`, `list` and `leave` in the foreground and `wait` in the background.

Tests: `bash plugins/toolkit/scripts/tests/seat-queue/run-tests.sh` (65 behavior cases against its own repo with two linked worktrees, with a stub `claude` on the `PATH` for the cases whose session list changes between rounds; also run by `verify.sh`).

## worker-spawn.sh

Starts one worker session for a lead. The lead runs it after the user's typed yes to its proposal, as `doctrine/orchestration.md` § Lead and worker sessions and `plan-guide` § After approval define.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/worker-spawn.sh" --scratchpad <dir> --type <investigate|plan|execute|ship|build> --key <key> --plan <planName|-> --note <plan note|-> --lead-name <name> --model <model> --effort <level> --task-file <path> [--cwd <dir>] [--seat] [--main] [--merge]
bash "$PLUGIN_ROOT/scripts/worker-spawn.sh" --wake <worker full session id> --scratchpad <dir> --task-file <path>
bash "$PLUGIN_ROOT/scripts/worker-spawn.sh" --check --cwd <dir>
```

- `--scratchpad` is the lead's own scratchpad, a directory named `scratchpad` whose parent is the lead's full session id as a lowercase uuid. The script takes the lead's session id from that parent, and every worker entry carries it, so another parent exits 2.
- `--model` and `--effort` are required and have no default, because the worker sessions' model and effort are the user's answer that the run option keys `session_model` and `session_effort` record. A missing one exits 2 with no spawn. The model follows the model rule of `resolve-models.sh`, a leading letter and an optional `[1m]` suffix, up to 80 characters, and refuses `inherit` and any value that names haiku, and the effort is one of `low`, `medium`, `high`, `xhigh` and `max`.
- `--note` is the plan note, a `plan - <slug>.md` file, and `-` for an investigate worker session. `--plan` is the plan name, or `-` for an investigate or plan worker session.
- `--lead-name` is 1 to 80 characters with no double quote, backslash, control character or `{{`. `--task-file` is a non-empty file of at most 4000 bytes with no `{{`, which the lead writes with the Write tool before each spawn.
- `--seat` takes no value and is for `--type execute` only, so any other type exits 2. It alone skips the `INMAIN` refusal for an execute worker, because the seat run needs the main checkout by design. The key does not matter to the refusal. The run's own lead holds no seat, so the script no longer refuses a seat worker while the lead sits in the main checkout.
- `--main` takes no value and is for `--type ship` only, with no `--seat`, so any other use exits 2. It skips the `INMAIN` refusal for the closing cleanup, which runs in the main checkout. It refuses with `SEATED <main>` and exit 18 while `seat-queue.sh list` shows a seated entry for that checkout, and exits 3 when that list fails.
- `--cwd` is the directory the worker session starts in, by default the current one. A `build`, execute or ship worker session starts in the plan's worktree, which the lead made with `git worktree add`, or, on a several-repos note, in the projects root, where it adopts the worktrees the lead readied, because Claude Code refuses a background session's file writes in a repo's main checkout. The script refuses those three types when `--cwd` is the main checkout of a git repo, which it reads from `git rev-parse --git-dir` and `--git-common-dir` being equal, and starts a `plan` or `investigate` worker, a worker in a linked worktree, a worker outside any git repo, an execute worker started with `--seat` and a ship worker started with `--main`, wherever `--cwd` is. A bare repo counts as a main checkout. The refusal runs before the note entry and the `claude --bg` call, so it writes no plan note entry and no worker entry. `--worktree` exits 2 and names `--cwd`, because Claude Code deletes a worktree it created together with the session that created it. A ship worker that takes no `--main` starts only in the folder that `worktree-fact.py of` prints: the worktree of the lead's worktree fact for the plan, or on a several-repos note the projects root. The script takes that folder when no `--cwd` is passed, refuses a `--cwd` that differs from it with `CWDDIFFERS`, and never falls back to a note line, because the folder bounds where the worker may merge. A `--merge` ship spawn reads with `of --exact`, so it takes only facts that this lead session recorded, on a several-repos note one worktree fact per top-level repo and external module and one module checkout fact per nested module, because the merge guard reads only the granting lead's facts. It refuses with `REREADY` when another session recorded the current fact, and the lead then readies and records each repo again and runs every owed `record --module` again.

Check. `--check --cwd <dir>` is a read-only mode that takes no other option and returns before the scratchpad, note, model and task-file checks. It resolves `<dir>` to its repo's main checkout, because Claude Code records trust for that path and a linked worktree runs under it, and prints one line. `READY <main>` exits 0 when `claude --bg` can start there. `NOBG` exits 12 when `claude --help` lists no `--bg` or the session holds `TOOLKIT_LEAD_FLOWS=1`, which a launcher sets for a session that runs one flow itself. `UNTRUSTED <main>` exits 16 when the repo's own entry in `~/.claude.json` (or `$CLAUDE_CONFIG_DIR/.claude.json`) lacks `hasTrustDialogAccepted: true`, because `claude --bg` refuses such a folder even when a parent folder is trusted. Any value but `true`, and a missing or unreadable file, reads as not trusted. A missing or bad `--cwd` exits 2 with one `error:` line and no `UNTRUSTED` line. The mode reads that file and never writes it. Trust comes only from Claude Code's own trust prompt, which the user accepts once by opening `claude` in the folder, and no agent and no toolkit script ever writes it. `crawl` runs this mode before it proposes the first worker.

Carry-over. Before it records a worker, the script runs the same carry-over as `session-start.sh`, so a lead whose session id changed and whose start hook missed it gets its `flow-run-options` file copied into `--scratchpad` from the latest earlier scratchpad that the lead's transcript names and shares a message `uuid` with. It copies the file only when `--scratchpad` lacks it, prints a fixed `Scratchpad moved:` or `Scratchpad carry failed:` line on stderr that names no folder, and copies nothing for a worker, for a scratchpad that already holds the file, or without such a candidate. The worker list needs no copy, because the record call links a lead whose start hook missed the link by the self link that [context-worker-records.md](context/context-worker-records.md#the-self-link) describes. The projects folder is `$TOOLKIT_PROJECTS_DIR`, else `$CLAUDE_CONFIG_DIR/projects`, else `~/.claude/projects`, the same folder `worker-watch.sh` reads. See [hooks](hooks.md#session-startsh).

Templates. The first prompt is `templates/worker-<type>.md` from the plugin root, one file per type: `worker-investigate.md`, `worker-plan.md`, `worker-execute.md`, `worker-ship.md` and `worker-build.md`. The `--type chain` of an older record reads as `build`. The script fills `{{worker_name}}`, `{{lead_name}}`, `{{lead_session_id}}`, `{{key}}`, `{{plan_note}}`, `{{ceiling}}`, `{{run_options}}`, `{{plugin_root}}`, `{{task}}` and `{{lead_transcript_offset}}`, and exits 2 on any `{{...}}` placeholder left after the fill, because no filled value may hold `{{`. `{{lead_transcript_offset}}` is the byte size of the lead's transcript, read before `claude --bg` starts, or `unknown` when the script cannot read it. `merge-guard.sh` reads it from the ship worker's `Lead transcript offset:` line and looks for the granting call only near that offset, so the value grants nothing.

Run options. The script reads the plan note's frontmatter, strips and unquotes each value as `validate-plan.py` does, puts every one of the twelve run option keys that holds a value into `{{run_options}}`, and takes `ceiling` for `{{ceiling}}`. A plan or investigate worker session with no ceiling gets `none`. An execute, ship or build worker session whose note records no ceiling of `none`, `mr` or `merge` exits 2, because the ceiling is the user's permission given in advance.

`--merge` is the lead's merge grant, which `merge-guard.sh` reads from the lead's transcript. For a ship worker, the script exits 2 when the note records ceiling `merge` and no `--merge` is passed, and when `--merge` is passed on a note whose ceiling is not `merge`. `merge-guard.sh` finds the lead's transcript by the scratchpad's parent folder, which `--scratchpad` requires to be a lowercase uuid. `--merge` exits 2 when `--note` is not already the note's absolute path with no `.` or `..` component and no double slash, so the call's `--note` text is the worker's `Plan note:` line, and exits 3 when the lead transcript cannot be sized, because the guard reads the grant only at the recorded offset. `--merge` with `--main` or on any type other than `ship` also exits 2, because only a ship worker merges, and the closing cleanup worker never merges. The `--main` worker and every other type start on a ceiling `merge` note with no `--merge`. The lead passes `--merge` only on the user's own word in its session, and passes it in one plain call, `bash <resolved plugin root>/scripts/worker-spawn.sh <arguments> --merge` on one line with an unquoted literal script path and literal values, because `worker-spawn-mode.sh` denies any other shape and `merge-guard.sh` counts only that one. The `$PLUGIN_ROOT` form of the Invoke line above is not that shape.

Mode. The script reads `<scratchpad>/worker-spawn-mode`, which the `worker-spawn-mode.sh` hook writes when the spawn command runs, and passes its mode as `--permission-mode`, with `default` passed as `manual`. A missing record, a record older than the task file, or an unknown mode stops the spawn with `NOMODE`, because the lead writes the task file before each spawn call, so an older record came from an earlier spawn.

Name. The name is `worker-<type>-<key>`. The script reads `claude agents --json --all` through `scripts/lib/agents-list.sh`, up to three times one second apart, because one call can stall past its 3 second cap, and exits 3 after three failed reads. When any listed row, a stopped one included, carries the name, it appends `-2` and up to `-9`, because a stopped worker session keeps its row and name until `claude rm`. The script sets no cap on how many worker sessions run.

Spawn. The script runs `claude --bg -n <name> --permission-mode <mode> --model <model> --effort <level>`, with the filled prompt, from `--cwd`. When the plugin root sits outside `~/.claude/plugins/cache`, it adds `--plugin-dir <plugin root>`, so a lead loaded by path gets a worker session on the same copy. It reads the 8-hex id from the `backgrounded · <id> · <name>` line, below any `Starting background service` line. `claude --bg` refuses a repo the user has not trusted, and the script then prints `UNTRUSTED <main>` and exits 16, as `--check` does. After the start it runs `worker-records.py record` with the 8-hex id, which reads `claude agents --json --all` once, or up to three times one second apart for a `--merge` spawn, and records a worker entry with the row's `sessionId` only when that is a full lowercase uuid that starts with the 8-hex id. A failed or refused spawn records nothing. Every record failure, which is a row not listed yet, a malformed `sessionId`, a failed agents read, a busy state file, `ENV`, `ENV_OLD`, `NEEDS_SETUP` or a missing python3, prints one `pending: <id> <name>: <reason>` notice on stderr before the last two stdout lines and still exits 0, because the worker runs and the watch records it on a later round. The `ENV_OLD` and missing python3 notices add no later-round clause, because the watch cannot record a worker on that interpreter. When `claude --bg` exits 0 but prints no 8-hex id, the worker session runs unrecorded, and the script prints `UNRECORDED <name>` with exit 14. Whenever the worker started, stdout holds only the `CWD` and `STARTED` lines. The `STARTED` line carries the worker's full session id after its name when the record named it. A `--merge` spawn whose record could not read the full id prints one `notice:` line on stderr, which says the worker holds no merge grant and stops at mr, and the start stands.

Wake. `--wake <full session id>` takes only `--scratchpad` and `--task-file` beside it. It runs only in the session of the lead that `--scratchpad` names, so `CLAUDE_CODE_SESSION_ID` must equal that lead's full session id, and any other value or an unset one prints `NOTLEAD` with exit 17 before the task file check, the resolve and any `claude` call, so it resumes and records nothing. The script resolves the id through `worker-records.py resolve` among the live worker entries on the lead's chain and prints `UNKNOWN <id>` or `NOTOWNED <lead id>` with exit 17 for an id it does not own. The resolve runs with `--live`, which adds the worker's session list state and the limit key the worker watch stored for it. The script then reads the worker's usage limit from its transcript through `scripts/lib/usage-limit.sh`, on the real clock, and refuses with exit 17 before any `claude` call: `LIMITED <id> <resetsAt>` for a worker whose newest assistant line is a usage limit whose reset plus 60 seconds has not passed or whose key the watch has not yet stored as reported, `ACTIVE <id>` for a worker the list shows running, a passed limit included, `WAITING <id>` for a worker the list shows waiting with no passed limit, and `NOLIST <id>` when three list reads failed. An idle, ended or unlisted worker wakes, and so does a waiting worker whose limit has passed. It exits 3 when the worker's recorded cwd is gone. It takes the sent time, then runs `claude --bg --resume <id>` with the task file as the prompt from that cwd and no other flag, because any other flag starts a copy. It then runs `record --woken-from <id> --sent-at <time>`, which writes a `woken` worker entry and a `message-sent` fact with `via` `resume`, plus a `superseded` entry for the old id when the resume started a copy and the old session has no live agents row. `WOKEN <id> <name>` means the session continued under its id, which keeps the lead's merge grant, and `COPIED <id> <name>` means a copy started under a new id, which has none. A record failure prints the same `pending:` notice and exits 0.

Plan note entry. Before it runs `claude --bg`, a script run with a `--note` adds one `sessions` entry to the plan note, at the end of the list, with today's date, the summary `<name>: in progress`, the worker's name as a double-quoted scalar and a blank `id:`, and it writes nothing to the note after the start, so a write the worker makes is never overwritten. The worker claims the entry by filling its `id` and `name`, and the summary stays until a flow records its own. The script writes the entry at the item indent of the existing entries, keeping CRLF line endings. A worker name is reused after `claude rm`, so each session gets its own entry. The script adds no entry when an entry with a blank id carries the name, and reads quoted ids and names as `validate-plan.py` does. When `claude --bg` exits non-zero or prints no 8-hex id, the script removes the entry it wrote, only while that entry is still as the script wrote it. It makes both edits through [`note-record.py placeholder`](#note-recordpy) under the note's lock, so the note must be a file named `plan - <slug>.md` under the notes root. A failed write or a failed removal prints one `warning:` line on stderr that names the cause and leaves the exit code and the last stdout line unchanged.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `CWD <path>`, then `STARTED <id> <name> <full session id>` | 0 | the worker session started, and it is recorded unless a `pending:` notice on stderr names why not. The full id is left off when the record could not read it, and then the worker holds no merge grant. The `CWD` line names the folder the worker started in, resolved with `pwd -P`, and `merge-guard.sh` reads it from the lead's transcript as the bound of the worker's merge. The `STARTED` line is always the last line, with the `CWD` line directly before it, because `merge-guard.sh` reads them only there |
| `NOBG` | 12 | `claude --help` lists no `--bg`, so this Claude Code cannot start a worker session, or the session holds `TOOLKIT_LEAD_FLOWS=1` and is no lead |
| `NOMODE` | 13 | no mode record newer than the task file, or an unknown mode |
| `INMAIN <cwd>` | 15 | a `build`, `execute` or `ship` worker was asked to start in a main checkout, which the script detects by comparing the resolved git dir with the resolved common dir, so it needs no `--path-format` support in git, with one line on stderr, and nothing started or recorded |
| `SEATED <main>` | 18 | `--main` was passed while a seat run holds the main checkout, with one line on stderr, and nothing started or recorded |
| `NOWORKTREE <plan>`, `STALEWORKTREE <path or plan>`, `CWDDIFFERS <path>`, `NOTROOT <cwd>`, `REREADY <plan>`, `READFAILED <plan>` | 19 | a ship worker with no `--main`: `worktree-fact.py of` found no worktree fact of the lead's chain for the plan, or on a `--merge` spawn none of this session for a repo or a nested module, found one whose worktree no longer passes its checks, found one whose worktree is not the passed `--cwd`, on a several-repos note found the folder inside a checkout, on a `--merge` spawn found a current worktree or module checkout fact that another session recorded, or failed a git or state read, with the detail on stderr, and nothing started or recorded |
| `UNTRUSTED <main>` | 16 | `--check` found no `hasTrustDialogAccepted: true` for the repo's main checkout, or Claude Code refused the spawn with `Workspace not trusted`, so the user opens `claude` in that folder once and accepts its trust prompt, and a refused spawn started and recorded nothing |
| `READY <main>` | 0 | `--check` only: `claude --bg` can start in that main checkout |
| `WOKEN <id> <name>` | 0 | `--wake`: the worker session continued under its own id |
| `COPIED <id> <name>` | 0 | `--wake`: `claude --bg --resume` started a copy under a new id, recorded as a `woken` entry for the new id, and as a `superseded` entry for the old one only when the old session has no live agents row |
| `UNKNOWN <id>`, `NOTOWNED <lead id>` | 17 | `--wake`: no live worker entry records the id, or the entry belongs to another lead's chain, and nothing started |
| `NOTLEAD` | 17 | `--wake`: `CLAUDE_CODE_SESSION_ID` is unset or is not the full session id of the lead that `--scratchpad` names, and nothing started or recorded |
| `ACTIVE <id>`, `WAITING <id>`, `LIMITED <id> <resetsAt>`, `NOLIST <id>` | 17 | `--wake`: the session list shows the worker running, or waiting with no passed limit, its usage limit has not reset by the worker watch's record, or the list could not be read, and nothing started or recorded |
| `UNRECORDED <name>` | 14 | the worker session started, but `claude --bg` printed no 8-hex id, so nothing was recorded and the watch records it on a later round while it runs, with one `error:` line on stderr |
| none | 2 | error: a bad or missing argument, a `--scratchpad` whose parent is no lowercase uuid, `--wake` with any option but `--scratchpad` and `--task-file` or with an id that is no full session id, a missing `--model` or `--effort`, a `--worktree` option, `--seat` with a type other than `execute`, `--main` with a type other than `ship` or together with `--seat`, `--merge` with `--main` or on a type other than `ship`, a ship worker session on a ceiling `merge` note with no `--merge` or with `--merge` on another ceiling, a `--merge` spawn whose `--note` is not already its absolute path, a note with no ceiling, `--plan -` for an execute, ship or build worker session, an unfilled placeholder, a `--cwd` whose resolved path holds a control character, a missing or bad `--cwd` with `--check`, or a missing `jq`, `scripts/lib/agents-list.sh` or `hooks/lib/session-scratchpad.sh`, with one `error:` line on stderr |
| none | 3 | failure: a missing template, three failed agents reads, no free name after `-9`, a non-zero `claude --bg` or `claude --bg --resume` exit other than a trust refusal, with its first line, or, with `--wake`, a missing python3, a failed resolve, an unreadable usage limit or a gone worker cwd, or, for a ship worker with no `--main`, a missing python3 or an `of` outcome other than the exit 19 ones, or a `--merge` spawn whose lead transcript cannot be sized, with one `error:` line on stderr |

Tests: `bash plugins/toolkit/scripts/tests/worker-spawn/run-tests.sh` (297 behavior cases against a stub `claude` first on the `PATH` that answers `--help`, the agents read, the spawn and the resume and records each call's argv, working directory and prompt, with worker entries in a temporary state folder, with its several-repos cases on the shared fixture that the several-repos suite below describes. `verify.sh` also runs it).

## worker-watch.sh

The lead's watch over the live worker entries on its lead chain in the state file, read and written through `worker-records.py`. The lead starts `wait` in the background, tells the user one line per event when it exits, and starts it again.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/worker-watch.sh" wait --scratchpad <dir> [--self <sessionId>] [--bound <n>] [--interval <seconds>] [--push-after <seconds>] [--start-grace <seconds>] [--hold <id>]...
bash "$PLUGIN_ROOT/scripts/worker-watch.sh" name <sessionId>
```

`--bound` takes minutes, or seconds with a trailing `s`, and has no default, so a watch without it runs until an event. `--self` takes the lead's own full session id and defaults to the session id that names the scratchpad's parent directory. `--interval` takes seconds between rounds, default 15, floor 1. `--push-after` defaults to 120 seconds and `--start-grace` to 300 seconds. `--hold <id>` takes a worker's 8-hex or full session id and can repeat. The watch needs `jq` and `python3`.

Each round reads `claude agents --json --all` through `scripts/lib/agents-list.sh` and passes those rows to `worker-records.py watch-read`, which links the lead's chain when needed, records any unrecorded worker of this chain that still runs, scans each owned worker's transcript for receipts, and prints the owned workers, their stored watch state and their pending messages. A worker that `watch-read` records is owned in the same round. The watch then reads each owned worker session's row. A row that waits on a permission prompt or a sandbox request reads as needing permission, and a row with any other `waitingFor`, a `waiting` status or a `blocked` state reads as needing input. A row that is missing, `failed` or `stopped` reads as gone, and a gone worker session is read again each round, so one read that misses a live row or a restarted worker session never ends its watch, a `working` row that is not idle reads as busy, and any other row reads as idle with its state. A row with no pid is read by its `state`, because Claude Code's supervisor ends the process of a worker session left unattached for about an hour and keeps its row.

Pending and settled. A worker session the watch has not yet seen busy or waiting stays pending with no event while it reads idle or is not listed, because a new worker session reads idle before it starts work. Once `--start-grace` seconds have passed since its spawn, the watch reports it with `NOSTART`. A worker session that sits idle in the same state as its last event, or is gone, is settled. When every owned worker session is settled or gone, `wait` exits `NONE`. `--hold <id>` keeps that worker session watched while it still reads as it did at the watch start, so a worker session that the lead just sent a continue message does not read settled before it turns busy.

Usage limits. Each round reads the last 64 KB of each owned worker session's transcript, found as `<projects>/*/<sessionId>.jsonl` so a worker session that moved into a worktree is still found, where `<projects>` is `TOOLKIT_PROJECTS_DIR` or `~/.claude/projects`. When the newest assistant line is a `usage_limit_reached` error, the watch reports `LIMIT` once for that line after its `resetsAt` plus a 60 second margin for clock skew has passed. A line with no `resetsAt` counts as reset five hours after its timestamp, or five hours from now when the timestamp is missing or unreadable. The watch reads the lead's own transcript, by the `--self` session id, the same way. While the lead's limit holds, or a worker's limit of type `five_hour` or of no type holds, the watch skips the session list and reports and stores nothing, so every held event fires on the first round after the hold and each limited worker gives its `LIMIT` line in the same exit. A worker limit of any other type, such as a weekly one, holds only that worker. The lead's `lead-watch-state` fact keeps the key of the lead's last announced limit line.

Watch state. One `worker-watch-state` fact per owned worker keeps its last reading, the time it began, when a push went out, the key of the last limit line it announced, the newest sent time it reported unread and when it reported a shape, and one `lead-watch-state` fact keeps the last unowned set and the lead's limit key. The watch reads its stored state from the latest fact whose lead is on its chain, so a re-armed watch, also under a new session id, never repeats an event. It calls `worker-records.py watch-write` only when the round's state differs from the stored state, and `watch-write` writes a fact only for a changed field, so rounds with no event write nothing. `<scratchpad>/worker-watch.cursor` holds each owned worker's transcript read position, a cache that [context-worker-records.md](context/context-worker-records.md#the-cursor-file) describes. The `worker-watch.lock` directory in the scratchpad lets one watcher run at a time, and a lock untouched for three intervals counts as stale and is removed.

Events, one line each, in this order within one exit:

- `NEEDS <name> <id> permission`, then `NEEDS <name> <id> input`
- `PUSH <name> <id> <permission|input> <minutes>m`, once for each wait on permission or input that lasts past `--push-after`
- `UNREAD <name> <id> <minutes>m <reading>`, once per lead message whose receipt the worker's transcript does not show five minutes after it was sent, with the worker's current reading
- `SHAPE <name> <id> receipt`, once per worker, when a pending message id shows in a transcript record of neither pinned receipt shape, so the receipt rule cannot read that worker's records
- `IDLE <name> <id> <state>` when a worker session turns idle
- `NOSTART <name> <id>` when a pending worker session passes `--start-grace`
- `GONE <name> <id>` when a worker session disappears or stops mid-task. A worker session that was idle before it went gives no `GONE`.
- `UNOWNED <count>: <name> (<id>), ...` when the set of live background sessions with a full lowercase session id that no worker entry of any lead records, other than the lead, changes and is not empty. Only sessions whose cwd equals the lead row's cwd or sits under it count, and the lead row is the one whose `sessionId` is `--self`. An interactive lead has no row in `claude agents`, so every unowned session counts.
- `LIMIT <name> <id> <resetsAt> <sessionId>` once per limit line of a worker session, after its reset and the lead's have passed, with the full session id to resume, and `LIMIT self - <resetsAt> <sessionId>` once per limit line of the lead, first among the `LIMIT` lines of its round

A round whose agents read, `watch-read` call or `watch-write` call fails is skipped, and a skipped round prints none of its events, so the next stored round prints them. After `MAX_BAD_ROUNDS`, three failed rounds in a row, `wait` exits 3, so one stalled call or one busy state file does not end the watch. `ENV_OLD` or `CHAIN_BROKEN` from `watch-read` and a missing python3 end it with exit 3 at once. When `watch-read` reports that the cursor file cannot be written, `wait` prints one warning line on stderr and goes on with full tail reads.

`name <sessionId>` prints `name: <name>` for the live session with that session id, and a worker session runs it to find its lead's current name when a report fails to send.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| one event line per event | 0 | `wait`: one or more events, and `name` on success |
| `BOUND` | 10 | `wait`: the `--bound` the caller passed ran out with no event |
| `NONE` | 11 | `wait`: every owned worker session is settled or gone; `name`: no live session has that session id |
| `RUNNING` | 12 | `wait`: another watcher holds the lock |
| none | 2 | error: a bad subcommand, option, duration, `--hold` id, `--self` id or session id, or a scratchpad whose parent is not a session id, with one `error:` line on stderr |
| none | 3 | failure: a missing `jq` or library, or one failed read in `name`. In `wait`, `MAX_BAD_ROUNDS` (three) failed rounds in a row, where a failed round is a failed agents read, a non-zero `watch-read` other than `ENV_OLD` or `CHAIN_BROKEN`, or a failed `watch-write` such as `BAD_LINE` or `BUSY`. These end `wait` at once: `ENV_OLD` or `CHAIN_BROKEN` from `watch-read`, a missing python3, a lock pid file that cannot be written, and a failed read of the usage limits, the held workers or the round's agents rows. Each prints one `error:` line on stderr |

`TOOLKIT_TEST_CLOCK` is the test seam for the watch's clock, read by `scripts/lib/test-clock.sh`: when it names a `test-clock` file inside a test's temp folder and the script does not run from a plugin install, each round's time and the `--bound` and `--interval` waits run on that clock, which moves forward without sleeping, while the lock's staleness stays on the real clock, as [ADR 0041](decisions/0041-watcher-scripts-take-a-test-clock.md) records.

Tests: `bash plugins/toolkit/scripts/tests/worker-watch/run-tests.sh` (behavior cases against per-case agents JSON through `TOOLKIT_AGENTS_FILE`, fixture transcripts through `TOOLKIT_PROJECTS_DIR`, worker entries and watch state in one temporary state folder per case, and a stub `claude` for the read failure cases; also run by `verify.sh`, which holds a floor on the pass count).

## worker-remove.sh

Stops and removes one worker session that the lead started. The lead runs it by its literal absolute path instead of a bare `claude stop` and `claude rm`, so a call that the permission rules cover is not sent to the auto mode classifier, and so a mistyped or mistaken id reaches no session. The entry check is not an authorization boundary, because a writer in the state file is a label the caller declares.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/worker-remove.sh" --scratchpad <dir> --id <8-hex id or full session id>
```

The script acts only on an `--id` that matches `^[0-9a-f]{8}$` or is a full lowercase session id, and that `worker-records.py resolve` finds as exactly one live worker entry on the lead's chain. It checks the entry before it runs any `claude` command. An id that no live entry records prints `UNKNOWN`, an entry on another lead's chain prints `NOTOWNED`, and a short id that matches two entries on the chain exits 2. It then reads `claude agents --json --all` through `scripts/lib/agents-list.sh`, up to three times one second apart, and exits 3 after three failed reads, because a failed read is not a worker that is gone. It also exits 3 when the array holds an element jq cannot read, such as a string. A worker counts as gone only when a second read, one second after the first, also lacks its full session id.

The scratchpad's parent directory must be the lead's full session id as a lowercase uuid. When `CLAUDE_CODE_SESSION_ID` is set and not empty, the script requires that parent to equal it and otherwise exits 2, so a mistaken scratchpad of another session is refused. With the variable unset or empty, the script exits 2. It gives `claude stop` and `claude rm` no stdin.

The script runs `claude stop <id>`, then `claude rm <id>`, with the 8-hex id of the worker's row, and then records the removal as a `removed` worker entry through `worker-records.py removed`, so `worker-watch.sh` reports no `GONE` line for a worker the lead removed. A stop that fails because the session already ended does not block the rm. A stop that fails while the row shows a running session, a non-null `pid` or the state `working` or `blocked` as `worker-watch.sh` reads it, prints `REFUSED` with stop's first output line, runs no `claude rm` and records nothing. A worker with no row in either read counts as removed, runs no `claude` command, and has its removal recorded, so an adopted entry whose worker row has no pid or no row is removed too. When `claude rm` exits non-zero, the script leaves the worker stopped and records nothing. When the removal cannot be recorded, the script prints `UNRECORDED`, and a rerun finds the row gone and records the removal with no `claude` call.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `REMOVED <name> <id>` | 0 | the session is removed or was already gone, and its removal is recorded |
| `REFUSED <name> <id> <first line of the failing command's output, or no output>` | 11 | `claude rm` exited non-zero, so the worker stays stopped, or `claude stop` exited non-zero on a running session and no rm ran, and the entry stays live either way |
| `UNKNOWN <id>` | 12 | no live worker entry records the id, and no `claude` command ran |
| `NOTOWNED <id> <lead id>` | 13 | the worker entry is on another lead's chain, and no `claude` command ran |
| `UNRECORDED <name> <id>` | 14 | the session is removed or gone, but `worker-records.py removed` failed, so the lead reruns the script |
| none | 2 | error: a bad or missing `--id` or `--scratchpad`, an unknown option, an option with no value, a scratchpad whose parent is not a full session id, a call with `CLAUDE_CODE_SESSION_ID` unset or empty, a scratchpad that belongs to another session than `CLAUDE_CODE_SESSION_ID`, or a short id that matches two entries, with one `error:` line on stderr |
| none | 3 | failure: a missing `jq`, `python3` or `scripts/lib/agents-list.sh`, a `worker-records.py resolve` call that gives no answer, three failed agents reads, an agents element jq cannot read, or an agents row with no 8-hex id, with one `error:` line on stderr |

Tests: `bash plugins/toolkit/scripts/tests/worker-remove/run-tests.sh` (56 behavior cases against a stub `claude` first on the `PATH` that answers the agents read, `stop` and `rm` and logs each call's argv, with worker entries seeded in a temporary state folder. `verify.sh` also runs it).

## worker-records.py

Keeps the lead's worker records in the state file: the worker entries, the lead chain, the messages the lead sent and their receipts, and the watch state. `worker-spawn.sh`, `worker-watch.sh`, `worker-remove.sh`, the `message-sent.sh` hook and `session-start.sh` call it, and the lead runs `status` itself. It loads `state.py` beside it through `importlib` and writes only the six worker kinds. [context-worker-records.md](context/context-worker-records.md) holds the kinds, the chain, the succession rule, liveness, adopt, the heal, the receipt shapes and the cursor file.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" status (--scratchpad <dir> | --lead <id>) [--plan <planName>] [--outside] [--brief]
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" adopt --by-user (--scratchpad <dir> | --lead <id>) --worker <full id>
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" chain --lead <id>
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" resolve (--scratchpad <dir> | --lead <id>) --id <8-hex id or full id> [--live]
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" record --lead <id> --short <8-hex id> --name <name> --type <type> --plan <planName|-> --cwd <dir> [--tries <1..3>] [--woken-from <full id> --sent-at <time>]
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" removed (--scratchpad <dir> | --lead <id>) --worker <full id>
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" succession --session <id> --transcript <path> [--deadline-ms <n>]
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" session-start --session <id> --transcript <path> --source <source> [--deadline-ms <n>] [--total-ms <n>]
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" sent < <hook payload>
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" watch-read --lead <id> --cursor <file> [--rows -]
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" watch-write --lead <id> < <state lines>
python3 -I "$PLUGIN_ROOT/scripts/worker-records.py" --outcomes [<subcommand>]
```

Every subcommand also takes `--busy-ms <n>`, default 10,000, and `--format text|json`, and refuses a flag given twice. Every session id is a full lowercase uuid. `--scratchpad` names a folder named `scratchpad` whose parent is the lead's full session id.

- `status` lists the lead's live workers and what each owes, after the self link. It reads the agents list up to three times and prints `PARTIAL` when every read fails. `--plan` keeps one plan's workers. `--outside` adds the outside workers. `--brief` prints the one line that session start injects.
- `adopt` takes a worker onto the calling lead's chain, and runs only with `--by-user`, on the user's typed yes. It writes a person-written `adopted` entry stamped with `CLAUDE_CODE_SESSION_ID`, which must equal the lead id. No setup rule covers it, so it refuses with `USAGE` an argument that holds a toolkit script path, which a narrower rule's tail could match.
- `chain` prints the lead's chain, newest id first.
- `resolve` finds one live worker entry on the lead's chain by its 8-hex or full id, for `worker-spawn.sh --wake` and `worker-remove.sh`. `--live` also reads the agents list up to three times and adds a `live` object to the JSON output, with the worker's `state` as `status` reads it and the `reset` key of its latest watch state, or `AGENTS_FAILED` when every read fails.
- `record` writes the worker entry at spawn from one agents read, or with `--tries <n>` from up to `n` reads one second apart that stop at the first one listing the 8-hex id, and with `--woken-from` and `--sent-at` the `woken` entry and the resume's `message-sent` fact of a wake. A wake that started a copy under a new id marks the old entry `superseded` only when the old session has no live agents row. `--sent-at` is a UTC time in the state file's timestamp form no more than 60 s after the clock.
- `removed` writes a `removed` entry for a live entry on the lead's chain.
- `succession` and `session-start` run the succession rule as the hook writer. `session-start` also prints the `brief:` line on `resume` and `compact` or after a link, when the lead owns a live worker or has one pending, and prints `brief: unlisted` when the brief cannot be built. It stops itself about 1800 ms after it starts.
- `sent` reads one PostToolUse payload on stdin and writes a `message-sent` fact for a SendMessage to a live worker entry of the payload session's chain.
- `watch-read` and `watch-write` are the watch's own read and write. `watch-read` takes the round's agents rows on stdin with `--rows -`, records unrecorded workers of the chain, writes receipts and observed messages, and keeps the cursor file. `watch-write` takes the round's `state` and `lead` lines on stdin and writes only changed facts. It skips a state line for a worker that is no longer owned, such as one removed during the round.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

Output: one status line, an outcome code then detail, then the subcommand's lines. With `--format json` the output is one JSON object on one line with `outcome`, `exit`, `detail` and `records`. `status` prints one `worker: <name>\t<id>\t<type>\t<plan>\t<state>\t<waitingFor>\t<owes>\t<cwd>` line per live worker, where state is `running`, `idle`, `waiting`, `ended` or `unlisted` and owes lists `receipt:<n>`, `answer:<what>` and `removal`, or reads `none`. A `pending: <n>` line follows, the count of this lead's live rows the watch records on a later round, or `unknown` when the agents read failed. With `--outside` it adds one `outside-entry: <name>\t<id>\t<lead id>\tlead <state>\t<full id>` line per live entry on another chain, where the lead state is `live`, `gone`, `unproven` or `unknown`, a note line when a lead reads unproven, and one `unrecorded: <name>\t<id>\t<cwd>\t<full id>\t<pending or ->` line per live background worker row with no entry. A config folder with no worker entries adds one `records: none under <state folder>.` line. The last line is always `outside: <n> (entries <a>, unrecorded rows <b>)`, counted machine-wide, with `unrecorded rows unknown` when the agents read failed. Its JSON records carry a `row` field: `worker`, `pending`, `outside-entry`, `unrecorded`, `records` and, always last, `outside`.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `STATUS`, `CHAIN`, `RESOLVED`, `RECORDED`, `ADOPTED`, `LINKED`, `NONE`, `SENT`, `SKIPPED`, `READ`, `WROTE` | 0 | the subcommand did its job. `NONE` means no link was needed or found, and `SKIPPED` means a payload that is no SendMessage to a live worker entry of the lead, or a machine with no state file |
| `USAGE` | 2 | a bad subcommand, option or value, `adopt` without `--by-user`, or an `adopt` argument that holds a toolkit script path |
| `ENV` | 3 | `state.py` or `validate-plan.py` could not load, or a file system error |
| `UNLISTED` | 10 | `record`: no agents row has the 8-hex id yet |
| `BAD_ID` | 11 | an id that is not a full lowercase session id or 8-hex id, a scratchpad whose parent is not one, or an agents row whose `sessionId` is not a full id starting with the 8-hex id |
| `AGENTS_FAILED` | 12 | `record` or `resolve --live`: the agents read failed |
| `BUSY` | 13 | another writer held the state file past the busy bound |
| `PARTIAL` | 14 | `status` or `watch-read`: the agents rows could not be read, so states and the heal are left out, or `watch-read`: `state.py` refused a fact the round would write |
| `NOT_OWNED` | 16 | the worker entry is on another lead's chain |
| `UNKNOWN` | 17 | no live worker entry records the id |
| `ENV_OLD` | 18 | Python is below 3.9 or SQLite below 3.35.0, and the detail says worker records are unavailable on this machine and why |
| `NEEDS_SETUP` | 19 | the state file needs `/toolkit:setup`, as `state.py` reports it |
| `CHAIN_BROKEN` | 20 | the lead chain loops or runs past 32 links |
| `DEADLINE` | 21 | the succession rule ran out of time and wrote nothing |
| `LEAD_LIVE` | 22 | `adopt`: the recorded lead or a head of its chain has a live agents row |
| `WORKER_NOT_LIVE` | 23 | `adopt`: the entry has ended, or a row with no entry is no live background worker row |
| `ALREADY_OWNED` | 24 | `adopt`: the worker is already on this lead's chain |
| `UNREADABLE` | 26 | `adopt`: the first user record of a row with no entry names no lead session id |
| `AMBIGUOUS` | 27 | `resolve`: a short id matches two entries on the chain |
| `SHAPE` | 28 | a transcript or payload in a shape the rules do not know, and nothing was written |
| `BAD_LINE` | 29 | `watch-write`: a line that is neither a state line of 8 fields with a full session id nor one lead line of 3 fields |
| `PROOF_UNREADABLE` | 30 | `adopt`: the agents read failed three times |
| `REFUSED_WRITER` | 31 | `adopt`: no `CLAUDE_CODE_SESSION_ID`, or a lead id that differs from it |
| `NO_ENTRY` | 33 | `adopt`: the id has no worker entry and no agents row |

A `REFUSED_VALUE` from `state.py` becomes a code in the subcommand's own list: `USAGE` for `record` and `removed`, `UNREADABLE` for `adopt`, `SHAPE` for `succession`, `session-start` and `sent`, `PARTIAL` for `watch-read` and `BAD_LINE` for `watch-write`.

Guardrails:

- No guard, grant or permission check reads a worker kind or the lead chain, and `verify.sh` keeps the worker kinds and this script out of `merge-guard.sh` and every lib it sources.
- `adopt` never runs on its own, writes person only for event `adopted`, and every read skips a person-written entry with any other event.
- Message-sent and message-receipt facts hold ids and times only, never message text, a first line or a file path. A worker entry holds the worker's name, plan and cwd beside its ids.
- The script runs no git, which `verify.sh` checks, so a lead can call it inside its git limit.
- A read on a machine with no state file creates nothing, and `session-start`, `sent` and the self link write nothing until a state file exists.

Tests: `bash plugins/toolkit/scripts/tests/worker-records/run-tests.sh` (401 behavior cases that run the script for real against a temporary state folder, HOME and config folder, with agents rows, transcripts in both receipt shapes and in the escaped and spaced uuid forms, hook payloads and cursor files under `fixtures/`. `verify.sh` also runs it under both bashes). `scripts/tests/worker-records/real-use.sh` is the bounded headless check that runs a lead on the plugin copy with `--plugin-dir`. It starts no session unless `TOOLKIT_REAL_USE=1`, and the suite runs its fixture-driven check modes.

## run-rulings.py

Reads which run-ruling facts settle the held findings of one execute run. Execute-flow section 8 runs it, and ship-flow section 7 runs it with `--key` to read the direction of a for-the-pr ruling and with `threads` to build the runner's `ruledThreads`. It loads `state.py`, `worker-records.py` and `validate-plan.py` beside it through `importlib`. [context-state-file.md](context/context-state-file.md) holds the `run-ruling` kind.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/run-rulings.py" read --note <plan note path> --plan <planName> --run <runId> [--key <key>] [--format text|json]
python3 -I "$PLUGIN_ROOT/scripts/run-rulings.py" threads --note <plan note path> --plan <planName> --repo <repo name> [--several] [--format text|json]
python3 -I "$PLUGIN_ROOT/scripts/run-rulings.py" --outcomes [read|threads]
```

The candidates are the open `Finding held:` keys under Plan Changes During Execution. With `--key`, the one candidate is that key when the note holds a `Finding held:` line for it, open or settled. The rows are the latest non-withdrawn run-ruling fact per finding of the plan whose `run_id` is `--run`.

After the candidates, the script reads the plan's latest `flow-outcome` fact in-process from the state file. No fact prints `NO_OUTCOME`, and the code `execute-blocked` or `seat-blocked` prints `REFUSED_BLOCKED`. It never reads a summary to route.

The mode comes from the note's sessions entry whose `id` equals `CLAUDE_CODE_SESSION_ID` and from the calling session's worker entry in the state file:

- `worker`: that entry's name begins `worker-`, or the state file holds a worker entry for the calling session whatever the name. The lead is the `lead_session` of the calling session's worker entry, and a row settles when its session is that lead or a later session on the lead's chain, and neither the row's session nor a session between it and the lead has a worker entry.
- `session`: that entry's name does not begin `worker-` and the state file holds no worker entry for the calling session. Only a person row that the calling session wrote settles.
- `pending`: no entry has that id, so no row settles. A calling session records its own sessions entry before the read.

A row stays open with one reason, checked in this order: `own-session` for a row stamped with the calling session in worker or pending mode, `worker-record-missing` in pending mode or when a worker has no worker entry, `direction-malformed` for a for-the-pr direction that is empty, runs past 1000 characters or holds ` [` or `]: `, `reason-malformed` for a reason that breaks the same rule, `not-on-lead-chain` for a worker row from another session, `worker-on-lead-chain` for a worker row whose session, or a session between it and the worker's lead, has a worker entry, `not-person` for a script row in session mode, and `other-session` for a person row from another session in session mode. A held key with no row is open with reason `no-ruling`. The bracket rule keeps a `Finding for the PR:` line parseable, because the ship flow ends the title at the last ` [` before `]: `.

Output: the status line `RULINGS <settled> <open>`, then one line per candidate, `SETTLED<TAB><key><TAB><outcome><TAB><writer><TAB><session8><TAB><direction or reason>` or `OPEN<TAB><key><TAB><reason>`, then, without `--key`, one `UNUSED<TAB><finding>` line per row that names no open held key. With `--format json` the output is one JSON object on one line with `outcome`, `exit`, `detail` and `records`, each record carrying a `row` field of `settled`, `open` or `unused`.

`threads` reads the thread rulings of one repo. A thread ruling is a run-ruling fact with the fixed `run_id` `ship-thread` and the finding `thread:<repo name>:<id>`, where `<repo name>` is the ship opening record's `name` and `<id>` the thread id the runner's `threads.verdicts` reported. The repo name sits in the finding because a module repo's name holds a slash, which a token refuses, and a repo name holds no colon, so the read takes the latest non-withdrawn rows whose finding starts with `thread:<--repo>:` and reads the rest as the id. `read` keeps only rows of the run it reads, so a `ship-thread` row never reaches a held finding read. A row stays open with the first reason that holds: `id-malformed` for an id outside `[A-Za-z0-9_=:-]{1,128}`, any reason of the `read` rule above, `not-for-the-pr` for another outcome, and `done` when a `Carried fix: <sha> for <file>: Ruled thread <id>` line of that repo names the id, so a spent ruling is never passed again. On a one-repo note the `done` read takes the unprefixed line, and with `--several` only the line whose `<name>: ` prefix is the `--repo` value. A settled row prints `SETTLED<TAB><finding><TAB>for-the-pr<TAB><writer><TAB><session8><TAB><direction>`, and its JSON record also carries `id` and the direction as `text`. A repo with no thread ruling row prints `NO_RULINGS`.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `RULINGS <settled> <open>` | 0 | the read ran, and its lines follow |
| `USAGE` | 2 | a bad subcommand, option or value |
| `ENV` | 3 | no `CLAUDE_CODE_SESSION_ID`, Python below 3.9, or a file beside the script could not load |
| `NOTE_UNREADABLE` | 10 | the note is missing, is not UTF-8, or has no frontmatter the validator parses |
| `REFUSED_BLOCKED` | 11 | the latest `flow-outcome` fact is `execute-blocked` or `seat-blocked` |
| `NO_HELD` | 12 | `read`: no open `Finding held:` line, or with `--key` no `Finding held:` line for that key |
| `STATE_UNREADABLE` | 13 | the state file could not be read |
| `CHAIN_BROKEN` | 14 | the lead chain of a row's session loops or runs past 32 links |
| `NO_OUTCOME` | 15 | no `flow-outcome` fact for the plan on this machine, and the detail quotes `NO_FACT_CAUSES` from `state.py` |
| `NO_RULINGS` | 16 | `threads`: no `ship-thread` row whose finding starts with `thread:<repo name>:` |

Guardrails:

- A ruling is never a permission. No guard reads a run-ruling fact, and `verify.sh` keeps `run-rulings` out of `merge-grant.sh`, `merge-guard.sh` and `session-scratchpad.sh`.
- The script writes nothing, with or without `--key`, and `threads` writes nothing either.

Tests: `bash plugins/toolkit/scripts/tests/run-rulings/run-tests.sh` (77 behavior cases that run the script for real against fixture notes and a temporary state folder, one case per refusal reason, mode and wake rule, and the `threads` cases for each open reason, `done` and the several-repos scope. `verify.sh` also runs it under both bashes).

## resolve-models.sh

Resolves the model and effort of every shipped agent, so the `agent-model.sh` hook and the workflow launchers apply one map. Every workflow runner requires its `models` arg and throws `<script> requires models: ...` without it, so a skill that launches a runner stops and reports the resolver's stderr when the resolver is missing or exits non-zero, and launches nothing.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/resolve-models.sh" [--agent <name>] [--options <file>] [--worker-model <m>] [--verifier-model <m>] [--verifier-effort <e>] [--alias] [--list]
```

The script reads three layers in order:

- `toolkit-models.json.template` beside the script, the default layer, or the file `TOOLKIT_MODELS_TEMPLATE` names, the path override the hook fixtures use
- the user file `~/.claude/toolkit-models.json`, or the file `TOOLKIT_MODELS_FILE` names
- the plan note's run options: `--worker-model` sets the implementer model, `--verifier-model` and `--verifier-effort` set the verifier entry

`--options <file>` names the plan-guide run options cache. The script reads its `worker_model`, `verifier_model` and `verifier_effort` lines and ignores its `plan:` line, and a flag wins over a line. With no flag and no options file, the script resolves the template and the user file only.

The per-field rule: the script picks `model` and `effort` separately for each agent, and a later layer wins over an earlier one. A blank value never overrides. `inherit` overrides the layers below and prints blank. A blank field is not passed on, so a Workflow `agent()` call inherits the session value, and an Agent-tool spawn with no model uses the agent definition's model, then a configured default subagent model, then the parent session's model. A user value can be a `{model, effort}` object or a bare string, which sets the model only. A model that contains `haiku`, a model that fails the model ID pattern, an effort outside `low`, `medium`, `high`, `xhigh`, `max`, a field that is not a string, and a value that is neither a string nor an object are each ignored with a warning, so the field keeps what the earlier layers set, and the field is blank when the template holds that value. A user key that is not a template agent is dropped with a warning, except the built-in types `general-purpose`, `Plan`, `Explore` and `claude`, which `agent-model.sh` reads from the user file and the resolver drops with no warning. A key other than `model` and `effort` inside a user object is ignored with a warning.

Output: one line on stdout, `{"agents":{"<name>":{"model":"...","effort":"..."},...}}`, with one entry per template agent in template order.

`--alias` turns each resolved model that is not an Agent-tool alias (`sonnet`, `opus`, `haiku`, `fable`) into the one family alias it names, or blank when it names none or several, and warns with the agent in square brackets. `agent-model.sh` runs the resolver with it. The workflow launchers do not, so the runners keep the full value. `--list` implies `--alias` and prints one line per agent in place of the JSON, such as `toolkit:implementer: model opus, effort high`, with `omit model` or `omit effort` for a blank field. `session-start.sh` adds that list to the session's context.

Warnings go to stderr, one `toolkit resolve-models:` line each. A warning about a value names its agent in square brackets, and `--agent <name>` prints only that agent's value warnings. A warning about a whole file or about a user agent name that matches no template agent names no agent and always prints. `--agent` filters warnings only: stdout still lists every agent. The script warns on a refused or invalid value, an unknown key inside a user object, a user agent name that matches no template agent, a malformed user file, a user file with no `agents` object, and a missing options file, and still exits 0 with the layers it could read.

Exit codes: 0 resolved, 2 error. An error prints one `error:` line to stderr. The script errors on an unknown option, a missing `jq`, a missing `hooks/lib/model-policy.sh`, and a missing or invalid template or one with no `agents` object.

Tests: `bash plugins/toolkit/scripts/tests/resolve-models/run-tests.sh` (37 behavior cases with per-case user files and crafted templates in a temporary directory; also run by `verify.sh`).

## watch-mr.sh

Waits on one MR or PR, or on the runs that the push of its merge commit started, until a terminal condition and prints one status line to stdout, once, at exit. Errors go to stderr.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/watch-mr.sh" <github|gitlab> <remotePath> <number> <pipeline|threads|review|post-merge> --sha <sha> [--branch <ref>] [--bound <n>] [--stuck <n>] [--settle <n>] [--none <n>] [--interval <seconds>] [--bot <login>]... [--review-status <name>]... [--pipeline <id>] [--requested] [--also-sha <sha>]... [--rerun <id>:<attempt>]...
```

- `remotePath` is `owner/repo` or `group/sub/repo`. The script URL-encodes the whole path once for the GitLab API. `glab` resolves the GitLab host from the git remote of the working directory, or uses its default host when run elsewhere, so run the script from the repo.
- `number` is the PR number on GitHub and the MR iid on GitLab. Post-merge mode takes it for the positional shape and reads nothing from it.
- `--sha` is required in every mode. It names the commit the result must belong to. The script lowercases it. A short sha matches the head by prefix, and once the script sees the full head sha, later rounds and reads compare against that.
- `--bound`, `--stuck`, `--settle` and `--none` take minutes, or seconds with a trailing `s` (`9`, `20s`). `--bound` defaults to 180, `--stuck` to 10 and `--settle` to 2, and `--none` has no default. `--stuck` applies to pipeline mode only, `--none` to pipeline and post-merge modes, and `--settle` to review mode only.
- `--none` ends a pipeline or post-merge watch early. Once it elapses while the last read showed no check, pipeline or run for `<sha>`, the script exits 13 `NONE` without waiting out `--bound`. Post-merge mode without `--none` reads a missing run at the bound as `BOUND`, and on GitLab it still exits 13 `NONE` at once when the push pipeline's status is `skipped`, which the ship runner reads as a pass. A read that failed in the latest round never ends `NONE`. A check or pipeline in the last read keeps the wait polling to `--bound`.
- `--branch` names the merge target branch. Post-merge mode requires it and every other mode refuses it. The run list reads only that branch and the `push` event, so a run that another branch or event started never counts. Post-merge mode refuses `--bot`, `--stuck`, `--settle`, `--requested`, `--review-status` and `--pipeline`.
- Post-merge mode reads the runs that the push of `--sha` started on `--branch`. On GitHub it lists them with `gh run list --commit <full sha> --branch <branch> --event push -R <remotePath> --limit 100`, and on GitLab it reads the newest pipeline of `projects/<path>/pipelines?sha=<full sha>&ref=<branch>&source=push` through the same verdict as pipeline mode. `--sha` may be short, and the script resolves it through the host. A run counts as green when it completed with `success`, `skipped` or `neutral`. The watch never ends `STUCK`. It ends `MOVED` only when a short `--sha` resolves to a commit that does not start with it, because the commits read also accepts a branch or tag name.
- `--rerun <id>:<attempt>` applies to post-merge mode only and can repeat. It names a run that was rerun and the attempt that run showed before the rerun: on GitHub the run's `databaseId` and its `attempt` field, and on GitLab the pipeline id and the highest id among its jobs and bridges. A named run whose read still shows that attempt or a lower one counts as still going, because the host can answer the first read after a rerun with the old result. A run that never moves past it waits to the bound and reads `BOUND`, never `RED`.
- `--interval` is the number of seconds between polling rounds and defaults to 30, with a floor of 1. The first round runs at once.
- `--bot` names a login whose review or note counts and can repeat. With one or more `--bot` logins, only those logins count, compared with any trailing `[bot]` removed from both sides, so `coderabbitai` matches `coderabbitai[bot]`. Without `--bot`, GitHub threads and review modes count an author whose `user.type` is `Bot`. GitLab threads mode requires `--bot`, because the GitLab notes API carries no bot flag on its basic user object. GitLab review mode without `--bot` counts the in-progress marker from any author and never reads `LANDED`, so the ship runner passes its `botAuthors` as `--bot` to review mode.
- `--review-status` names an external commit status that a GitLab pipeline watch does not wait on, and can repeat. It applies to pipeline mode only, and GitHub pipeline mode accepts and ignores it.
- `--pipeline` names a GitLab pipeline id that the pipeline watch reads in place of the MR's head pipeline. It applies to GitLab pipeline mode only and takes a number. A pipeline whose `sha` is not `--sha` reads as no pipeline.
- `--requested` takes no value and applies to review mode only. It floors the settle window at ten minutes, so a wait for a review the run just requested does not end `QUIET` early. On GitHub it needs exactly one `--bot`, the asked account, and lands only by the ship runner's review rule, which [context-watch-mr.md](context/context-watch-mr.md) states: a counting review of that account from the GraphQL reviews read on a bound commit, else that account's issue comment that carries the receipt marker and names a bound commit in prose. When neither exists and a review or marked comment on a bound commit comes from an account of the same name and the other account type, it exits 17 `MISMATCH` at once. Threads mode and plain review mode keep their own landing, because those waits only time the thread fetch and prove no merge. On GitLab it keeps the username match.
- `--also-sha <sha>` applies with `--requested` only and can repeat. It takes 7 to 64 lowercase hex characters and binds a review or a marked comment to that commit as well as to `--sha`, so the watch and the ship runner read one commit set, the runner's `reviewShas`.
- Review mode is busy while a comment carries the marker `review in progress by coderabbit.ai`: on GitHub an issue comment by a bot, and on GitLab a non-system note, from a `--bot` login when any are given. Issue comments count only in review mode.

| Exit | Line | Meaning |
|---|---|---|
| 0 | `GREEN <sha>` | post-merge mode: every run of the push completed green. Pipeline mode: on GitLab the pipeline for `<sha>` is `success`, or every own job and bridge finished green and every external commit status finished too, except the names given with `--review-status`. External statuses come from the commit statuses API filtered by pipeline with `all=true`, as the latest entry per name that matches no own job or bridge. On GitHub every check passed or was skipped |
| 0 | `LANDED <sha> <author>` | threads mode, and review mode while no comment carries the marker: on GitHub, the first bot review whose commit is `<sha>` and whose body does not say it did not review, or under `--requested` the asked account's counting review or marked comment on a bound commit; on GitLab, a non-system note from a `--bot` login created at or after the anchor, which is the head pipeline's creation time or, without a pipeline, the commit date. A note with a `position.head_sha`, such as a diff note, counts only when that sha is the head, and a note that carries the marker never counts. In review mode on GitLab only a `--bot` login lands. |
| 10 | `RED <sha> <names>` | post-merge mode: every run completed and the named workflows, or on GitLab the failing job names, concluded otherwise. Pipeline mode: a job or bridge failed, was cancelled, or timed out; on GitLab a finished blocking failure among the own jobs and bridges reads RED once every own job finished, whatever an external status shows, and a finished failed unlisted external status reads RED too; a failed pipeline whose only failed status is one named with `--review-status` reads GREEN. `<names>` is the comma-joined list of those entries |
| 11 | `STUCK <sha> <minutes>` | pipeline mode: for `--stuck`, at least one job exists and every job is terminal while the pipeline status is not. On GitHub the jobs are the Actions runs for `<sha>`, so a repo whose checks come only from another CI never reads as stuck. On GitLab the entries are the own jobs and bridges plus the unlisted external statuses, so an empty list while the pipeline is being created never reads as stuck, and an unlisted external status that still runs holds the watch. |
| 12 | `BOUND <sha> <minutes>` | `--bound` elapsed in any mode, with a run still going or, in post-merge mode, with no run and no `--none`, unless the last read showed no pipeline for `<sha>` (13) or a refusal on `<sha>` with no review in progress (16) |
| 13 | `NONE <sha>` | post-merge mode: no run started within `--none`, or on GitLab the newest push pipeline for `<sha>` is `skipped`, with or without `--none`. Pipeline mode: the last read showed no pipeline for `<sha>` when `--none` elapsed or at the bound, or the pipeline for `<sha>` is `skipped` |
| 14 | `MOVED <sha> <newHeadSha>` | the MR or PR head is no longer `<sha>`, and the script exits on the first round that sees it. Post-merge mode: a short `<sha>` resolved to `<newHeadSha>`, a commit that does not start with it |
| 15 | `QUIET <sha> <minutes>` | review mode: for the whole `--settle` window no comment carried the marker, no review landed, and no bot review on `<sha>` said it did not review |
| 16 | `UNREVIEWED <sha> <author> <text>` | threads and review modes: no bot review on `<sha>` landed and one said it did not review, on GitHub a Copilot refusal review and on GitLab a listed bot's note that carries CodeRabbit's `rate limited by coderabbit.ai` marker. Threads mode exits on the round that reads a refusal from every `--bot` login, else at the bound. Review mode exits when the settle window ends, or at the bound after a round with no marker. `<author>` is the first refusing bot and `<text>` its refusal sentence: for Copilot the sentence that opens its body, with whitespace joined to single spaces, cut at the first period after `this pull request`, and for CodeRabbit the sentence that holds `has exceeded the limit for the number of commits or files that can be reviewed`. |
| 17 | `MISMATCH <sha> <login> <type>` | review mode under `--requested` on GitHub: no counting review or marked comment from the asked account exists, and a review or marked comment on a bound commit comes from an account whose login equals the asked one with `[bot]` removed and whose type is the other one, `Bot` or `User` |
| 2 | (stderr message) | usage error: missing arguments, unknown host, unknown mode, bad number, missing or bad `--sha`, bad remotePath, bad duration, bad interval, unknown option, missing option value, `--none` outside pipeline and post-merge modes, `--branch` outside post-merge mode or missing in it, `--rerun` outside post-merge mode or not in the form `<id>:<attempt>`, a flag post-merge mode refuses, GitLab threads mode without `--bot`, `--also-sha` without `--requested` or not 7 to 40 hex characters, or `--requested` on GitHub without exactly one `--bot` |
| 3 | (stderr message) | tool error: `scripts/lib/test-clock.sh` is not found beside the script, checked before any argument, `jq` is not on PATH, checked before any API call, or `gh` or `glab` failed five rounds in a row, which includes a GitLab commit statuses reply that lacks an own job or bridge of the pipeline; the last error text goes to stderr |

The script never exits 1. Codes 0 and 10 to 17 are outcomes, and codes 2 and 3 are failures of the script itself. `<minutes>` is the whole minutes elapsed: since the start for `BOUND`, since the stuck condition first held for `STUCK`, and for `QUIET` since the first round with no marker, counted again after any round that sees one.

The ship-runner pipeline and threads verifiers run it as one blocking call with `--bound 9`, plus `--none 2` on the pipeline watch when the repo carries no CI configuration, and its post-merge verifier runs it in post-merge mode with `--bound 9 --none 2`. The ship-flow conductor runs the command that `ship-wait.py decide` prints, a background command with `--bound 180`, to wait out a pending pipeline, review or post-merge run.

`TOOLKIT_TEST_CLOCK` is the test seam for the watch's clock, read by `scripts/lib/test-clock.sh`: when it names a `test-clock` file inside a test's temp folder and the script does not run from a plugin install, the interval waits move that clock and `SECONDS` forward without sleeping, so the bound, stuck, settle and none windows pass with no real wait, as [ADR 0041](decisions/0041-watcher-scripts-take-a-test-clock.md) records.

Tests: `bash plugins/toolkit/scripts/tests/watch-mr/run-tests.sh` (228 behavior cases against stub `gh` and `glab` executables that answer from per-round fixtures, every row of the shared review table `scripts/tests/lib/review-landing.json` among them. `verify.sh` also runs it).

## override.sh

Backs the `/toolkit:override` command. Copies a plugin **doctrine, rule, agent, or skill** into `~/.claude/` so your copy overrides the plugin's for that concern.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/override.sh" [type] [name]
```

With no arguments it lists everything overridable, grouped by type. With a name it auto-detects the type and copies it (doctrine/rules/agents as a single `.md`, a skill as its whole directory); with a `<type> <name>` pair it forces the type for an ambiguous name (`security` is both a doctrine and a rule). How each takes effect: doctrine and rules are picked up by the session-start hook (doctrine announced, a rule's body injected in place of the plugin's); agents and skills are resolved natively by Claude Code for the bare name. Guardrails: name only (no paths or `..`), refuses unknown or ambiguous names, and never clobbers an existing override. It also refuses an agent copy when a user agent under another file name already carries that frontmatter `name`, and a skill copy when a personal skill under another directory name already carries it, because Claude Code resolves each by that name. Self-locating, so it needs no config.

## merge-conflict-overview.py

The merge-conflict overview helper the `resolving-merge-conflicts` skill drives before it resolves anything. It parses `<<<<<<<` / `|||||||` / `=======` / `>>>>>>>` markers and prints two things: a summary (conflicted file count, hunks per file, line counts per side) and a per-hunk view — side-by-side for a two-way conflict, stacked for a three-way (`diff3`) conflict or a narrow terminal.

Invoke:

```bash
python3 "$PLUGIN_ROOT/scripts/merge-conflict-overview.py" [file ...]
```

With no arguments it discovers conflicted files itself via `git diff --name-only --diff-filter=U`. Pass explicit paths to inspect a subset.

Notes:
- **Stdlib only** — `argparse`, `shutil`, `subprocess`, `sys`. No dependencies to install or vet.
- **Read-only.** It only reads and prints; it never edits a file, runs `git add`, or commits. Resolution and confirmation stay with the skill and the human.
- Binary or unreadable files are skipped with a note on stderr; files with no conflict markers are skipped the same way.

## validate-plan.py

Read-only validator for the canonical plan-note contract defined by the `plan-guide` skill. Takes exactly one plan-note path; never writes; needs no network, vault config, or packages (python3 standard library only).

    python3 -I <plugin-root>/scripts/validate-plan.py "<vault>/.../plan - my-slug.md"

Exit codes: `0` valid, `1` contract violation(s) (each printed as `VIOLATION: ...`), `2` usage error, unreadable path, or malformed frontmatter.

A `FINDING: ...` line names a problem in the optional Run status block and leaves the exit code unchanged: a second `## Run status` heading, a block with no opening or hash marker, or a block whose lines differ from the stored hash, which a hand edit leaves. A note with no Run status heading gets no finding. The next `note-record.py` write prints the block again. The check reads no fact out of the block, and a fenced block hides a heading or marker from it, by the same fence mask the other section reads use. [context-plan-note-section-checks.md](context/context-plan-note-section-checks.md) holds the rules.

**What it proves (mechanical contract only):** filename matches `plan - <slug>.md` with a kebab-case slug; a non-blank `plan:` matches the filename; `type: plan`; all 18 required frontmatter keys are present (`modules`/`repos` are validly blank for single-repo plans, but the keys must exist); `status` is a lifecycle value (`planning`, `review`, `approved`, `in-progress`, `completed`, `blocked`, `abandoned`); a `parent:` child sits in its parent's directory beside the parent note; session entries carry a date and summary with unique non-blank ids (blank ids allowed, never counted as duplicates); the twelve required headings exist; a thirteenth heading, Plain Language Summary, is also required, but only for plans whose frontmatter `created` date is on or after 2026-08-26 (the date the convention was adopted), so plans written before it are not retroactively broken; a plan at status completed carries a Remember: line (bullet or bare) under Plan Changes During Execution, outside a fenced block, after any Remember pass owed: line there, but only for plans whose frontmatter `created` date is on or after 2026-10-18 (the date the remember pass joined the workflow), so plans written before it are not retroactively broken; nothing links the retired `mr-description` artifact; and three optional keys are checked only when non-blank: `route` is `plan` or `execute`, with the old `direct-chain` and `direct-drive` still read as `execute`, `approved_by` is `user` or `lead-grant-<YYYY-MM-DD>`, and `brief` names a `brief - <name>.md` that sits beside the note or in a sibling directory. It also proves that a last sessions summary beginning `execute-flow finished:` leaves no `Finding held:` line and no `Finding confirmed:` line tagged `important` open under Plan Changes During Execution. Unknown frontmatter keys (Mission Control's `worklogs`, `tracking`, `mockups`, …) are tolerated whatever their shape.

**What it deliberately does not judge:** prose quality, whether Implementation Steps show real code, plan completeness, topic-link resolution, or status-transition ordering — those remain human and model judgment (plan-critic and the approval gate).

**Parser note:** the frontmatter parser is deliberately narrow — the exact subset the toolkit and Mission Control produce (top-level scalars, lists of scalars, lists of flat mappings). Unsupported structure under a *validated* key fails loudly with exit 2 instead of being silently misparsed.

When it runs: the `plan-guide` skill requires a passing validation after every plan-note write, before presenting a plan for approval, before starting execution, and at session closure.

Tests: `bash plugins/toolkit/scripts/tests/validate-plan/run-tests.sh` (99 behavior cases over 95 fixture notes plus a direct nonexistent-path case, also run by `verify.sh`).

## validate-brief.py

Read-only validator for brief notes, the lead's desk that `crawl` writes. It takes a brief note path, or one of two modes, never writes, and needs no network, vault config or packages (python3 standard library only).

    python3 <plugin-root>/scripts/validate-brief.py "<vault>/.../brief - my-brief.md"
    python3 <plugin-root>/scripts/validate-brief.py --desk "<vault>/Projects/<project>"
    python3 <plugin-root>/scripts/validate-brief.py --text "<vault>/.../brief - my-brief.md"

Exit codes: `0` valid, `1` shape violation(s) (each printed as `VIOLATION: ...`), `2` usage error or unreadable path.

**What it proves:** a note with no frontmatter, or with frontmatter and no `brief:` key, is a legacy brief and is valid. A note whose frontmatter holds `brief:` is a desk note, and its `brief:` value must equal the `<name>` of its `brief - <name>.md` file name, its `status` must be `open` or `closed`, a body that holds `## Lead's notes` holds it once, with `### Items`, `### Decisions made for the user` and `### Waiting on the user` in that order, each Items bullet reads `- <item> | <direction> | <worker or -> | <plan note link or -> | <state>` with a direction of `plan`, `execute`, `wayfinder`, `investigate` or `-`, and each standing grant bullet reads `- Standing grant <YYYY-MM-DD>: "<the user's words>" for <items>`.

**Modes:** `--desk <project dir>` prints the path of each desk note under the directory whose `status` is `open`, one per line, in sorted order, so the lead's desk is one command. A brief note that iCloud has evicted to a `.brief - <name>.md.icloud` placeholder has no readable status, so `--desk` names it on stderr with `validate-brief.py: not downloaded, so the desk cannot read its status: <path>` and still exits 0. `--text` prints the brief text above the `## Lead's notes` heading, which is what `plan-flow` reads as the brief.

Tests: `bash plugins/toolkit/scripts/tests/validate-brief/run-tests.sh` (21 behavior cases over fixture notes and desks).

## lead-next.py

Reads the status lines of one call of `worker-spawn.sh`, `worker-spawn.sh --wake`, `worker-watch.sh wait`, `worker-records.py status` or `adopt`, or `worker-remove.sh`, and prints one block per line with the action the lead takes, the condition it holds under and its reason. It advises and never acts: it starts, stops, removes, merges and grants nothing, and the orchestration doctrine's Spawn, Ownership and watch, Wake rule, Worker status and Stop and removal bullets point at it for their outcomes. [ADR 0040](decisions/0040-the-lead-reads-its-next-step-from-a-script.md) records the decision.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/lead-next.py" advise --source watch --task <task id> --scratchpad <scratchpad> [--exit <n>] [--repeat] [--busy-ms <n>]
python3 -I "$PLUGIN_ROOT/scripts/lead-next.py" advise --source spawn|wake|watch|status|adopt|remove --exit <n> --scratchpad <scratchpad> [--repeat] [--busy-ms <n>]
python3 -I "$PLUGIN_ROOT/scripts/lead-next.py" offer --route plan-guide --note '<plan note path>' --plan <planName> --own-name <own name or -> --check READY|NOBG
python3 -I "$PLUGIN_ROOT/scripts/lead-next.py" offer --route wayfinder --own-name <own name or ->
python3 -I "$PLUGIN_ROOT/scripts/lead-next.py" --outcomes [advise|offer]
```

Input forms:

- Watch exit: `--task <id>` reads `<session dir>/tasks/<id>.output`, the file where Claude Code keeps a background Bash call's stdout and stderr, with `<session dir>` the parent of `--scratchpad`. The file ends with a trailer, `[exited with code <n>]` or `[killed]`, that gives the exit, so `--exit` is optional and, when given, must match it. The script reads the file and never changes it. This layout is Claude Code's own and is not documented.
- Any other call: the lead writes the lines the call printed to `<scratchpad>/lead-next.in` with the Write tool and passes `--exit`. A leading `Exit code <n>` line, the Bash tool's wrapper, is dropped, and refused when it differs from `--exit`. Once a scan of the arguments, run before the version check and the argument parse, finds the one valid `--scratchpad` of this session, the script deletes `lead-next.in` on every exit, USAGE and ENV_OLD included, so a skipped Write gives USAGE and never advice on the previous event's lines. A symlink or a folder at that path is refused and left in place.
- `--repeat` marks the second call of a pair: a second `BUSY` from status, a second watch exit 3 and a second `REFUSED` from removal each get their own advice.

Output: the first line is `<outcome> <n> blocks, <m> unmatched`. Each block follows as three lines, `line:` with the input line or a synthetic label, `do:` with the action and `why:` with the reason. The last line is `lines <n> blocks <n>`, the count of input lines read and of the blocks that answer them, so the lead can compare it with the tool output it was shown and write the file again when a line has no block. A watch exit 0 adds a `(watch exit 0)` block that re-arms the watch first, a killed watch adds a `(watch killed)` block, and a call with no output gets a `(no output at exit <n>)` block.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `ADVISED` | 0 | every block has advice |
| `USAGE` | 2 | a bad argument, an input or task file that is missing, symlinked, oversized or cannot be opened, a task file with no trailer, or an exit that differs from the trailer or the wrapper |
| `ENV` | 3 | a stat of the input file failed, or a read failed after a file opened |
| `UNMATCHED` | 10 | at least one line matched no row, and the other blocks stand |
| `NO_RECORD` | 11 | an `IDLE`, `NOSTART` or worker `LIMIT` line names a short id that status does not list yet, and the other blocks stand |
| `RECORDS_UNREAD` | 12 | a line needs the worker's record and `worker-records.py status` gave neither STATUS nor PARTIAL, and the other blocks stand |
| `NO_EVENT` | 13 | a watch input at exit 0 holds no event line, so the line names the re-arm and the Write path |
| `ENV_OLD` | 18 | Python below 3.9 |

Offer: `offer` prints the one plan flow offer form that crawl ends its reply with, and the Lead rename line, and reads no worker record and no input file. `--route plan-guide` needs `--note`, `--plan` and `--check`, the word crawl's Trust check printed, and `--route wayfinder` takes only `--own-name`. `--own-name` is the session's own name from ListAgents, or `-` when none can be read. The rename line is due when the own name is `-` or does not start `lead-`. The first line names the form:

- `OFFER worker key <key>`: the worker form, which starts a plan worker, after the rename line when it is due. The key is the note's `ticket` in lowercase when it holds a tracker key or `issue-<n>`, else the `plan` value, and must be 1 to 63 lowercase letters, digits and hyphens.
- `OFFER two-option`: `--check NOBG`, so no worker can start and the form offers the plan flow in this session or planning by hand, after the rename line when it is due.
- `OFFER no-own-name`: `--own-name -` with `--check READY`, so the form asks for a rename before any worker starts.
- `OFFER rename` or `OFFER none`: the wayfinder route, with the rename line or with nothing.

On the plan-guide route the script reads the note through `note-record.py`'s reader, so the note must be a file named `plan - <planName>.md` under the notes root whose `plan` key equals `--plan`, and it reads only the note's frontmatter.

Offer codes:

| Line | Exit | Meaning |
|---|---|---|
| `OFFER <form>` | 0 | the form's lines follow |
| `USAGE` | 2 | a bad argument, or a route given flags it does not take |
| `ENV` | 3 | a file beside the script could not load, or the vault config names no notes root |
| `ENV_OLD` | 18 | Python below 3.9 |
| `NOTE_UNREADABLE` | 19 | the note is missing, is not UTF-8, or has no frontmatter the validator parses |
| `REFUSED_VALUE` | 20 | a plan that fails the slug rule, a note path outside the notes root or with another file name, a single quote in `--own-name` or `--note` on the worker form, or a worker key that fails the key rule |
| `REFUSED_NOTE` | 21 | the note's `plan` key differs from `--plan` |

The first line carries the worst block's outcome, in the order UNMATCHED, RECORDS_UNREAD, NO_RECORD, then ADVISED. Each block stands alone: an unmatched, unrecorded or unread block quotes its line, gives no action on any worker it names and says in its `why:` that the other blocks stand, and the lead carries out each `do:` line whose condition holds whatever the first line reads.

Refusals: `--task` is for `--source watch` only and takes 1 to 32 letters and digits, `--exit` is required without `--task` and is a whole number from 0 to 255, and `--scratchpad` must be given once as a folder named `scratchpad` inside a folder named for the lead's full session id, the id in `CLAUDE_CODE_SESSION_ID` when that is set. Each flag is refused when given twice. The input file and the task file are read without following a symlink and only up to 64 KiB. Every USAGE of a call that carries `--task` names `lead-next.in` as the fallback, so a lost task file costs one Write and never an event.

Lines it reads, keyed on source, first word and exit together, because the same word carries different exits across scripts:

| Source | Lines |
|---|---|
| `spawn` | `CWD`, `STARTED` with or without the full id, and `READY` at 0, `NOBG` 12, `NOMODE` 13, `UNRECORDED` 14, `INMAIN` 15 with its stderr preamble, `UNTRUSTED` 16, `SEATED` 18, `NOWORKTREE`, `STALEWORKTREE`, `CWDDIFFERS`, `NOTROOT`, `REREADY` and `READFAILED` at 19 with any stderr line at that exit, `error:` at 2, 3 and 14, `pending:` and the no merge grant `notice:` at 0, and `warning:`, `Scratchpad moved:` and `Scratchpad carry failed:` at any exit, whose advice says no worker started at an exit other than 0 and 14 |
| `wake` | `WOKEN` and `COPIED` at 0, `NOBG` 12, `UNRECORDED` 14, `UNTRUSTED` 16, `NOTLEAD`, `UNKNOWN`, `NOTOWNED`, `ACTIVE`, `WAITING`, `LIMITED` and `NOLIST` at 17, `error:` at 2, 3 and 14, and `pending:` at 0 |
| `watch` | the events `NEEDS`, `PUSH`, `UNREAD`, `SHAPE`, `IDLE`, `NOSTART`, `GONE`, `UNOWNED` and `LIMIT`, the lead's own `LIMIT self` included, at 0, `BOUND` 10, `NONE` 11, `RUNNING` 12, `error:` at 2 and 3, `warning:` at any exit, and no output at 130, the exit a signal gives, which re-arms like a killed watch |
| `status` | each code of `worker-records.py --outcomes status` at its exit, and at 0 or 14 the `worker:`, `linked:`, `pending:`, `note:`, `records:`, `outside:`, `outside-entry:` and `unrecorded:` lines |
| `adopt` | each code of `worker-records.py --outcomes adopt` at its exit, and `linked:` at 0 |
| `remove` | `REMOVED` 0, `REFUSED` 11, `UNKNOWN` 12, `NOTOWNED` 13, `UNRECORDED` 14, and `error:` at 2 and 3 |

The script runs `worker-records.py status --format json` once, and only when an `IDLE`, `NOSTART` or worker `LIMIT` line needs the worker's type, name or plan. `--busy-ms <n>`, a whole number from 1 to 59999, below the 60 s timeout of that call, passes that call its busy wait, which is otherwise the 10,000 ms default of `worker-records.py`. The script cannot read a worker's report, so the advice for an `IDLE` or `NOSTART` worker states its conditions. A plan worker's advice names no removal before the user approves or drops the plan. For an execute, build or ship worker the `do:` line sends the lead to the orchestration Seat bullet first, then names the continue case, then any other blocked reason, then a question and no message, and names the `worker-remove.sh` command last. A worker whose name ends in `-seat` or `-seat-2` to `-seat-9` gets no remove command, because the Seat bullet decides its removal.

Tests: `bash plugins/toolkit/scripts/tests/lead-next/run-tests.sh` (320 behavior cases that run the script for real against a lead session folder with a scratchpad and a tasks folder, a stub `claude` and a stub `git` first on the `PATH`, and worker entries in a temporary state folder. Its drift cases read every status word from `worker-records.py --outcomes` and from `worker-spawn.sh`, `worker-watch.sh` and `worker-remove.sh`, read the `--wake` words of `worker-spawn.sh` under `wake` and its other words under `spawn`, and fail when a word has no row at its exit. `verify.sh` also runs it under both bashes and holds a floor on its pass count).

## brief-items.py

Writes or replaces one Items line of a brief note, the `- <item> | <direction> | <worker or -> | <plan note link or -> | <state>` bullet under `### Items` in the lead's notes, with the worker field read from the worker records. Crawl's Items passages point at it.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/brief-items.py" write --note 'Projects/<repo>/<folder>/brief - <name>.md' --item <text> --direction plan|execute|wayfinder|investigate|- --plan <planName>|- --state <text> [--scratchpad <scratchpad>] [--worker <8hex>]
python3 -I "$PLUGIN_ROOT/scripts/brief-items.py" --outcomes [write]
```

Output: `WROTE added <item>`, `WROTE replaced <item>` or `SAME <item>`, then `line:` with the Items line.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `WROTE` | 0 | the line was added or replaced |
| `SAME` | 0 | the note already holds that exact line, and nothing was written |
| `USAGE` | 2 | a bad argument, or a line that would break the note's shape |
| `ENV` | 3 | the vault config cannot be read or names a root that is not a folder, or a file step failed |
| `NO_VAULT` | 10 | no vault config |
| `BAD_PATH` | 11 | `--note` breaks the path rule, or the note is a symlink, not a regular file or outside the vault root |
| `NO_NOTE` | 12 | the note does not exist |
| `EVICTED` | 13 | iCloud has evicted the note to a `.<file name>.icloud` placeholder |
| `NOT_DESK` | 14 | the note is not UTF-8, fails `validate-brief.py`, has no `brief:` key or does not hold one `## Lead's notes` heading |
| `DUPLICATE_ITEM` | 15 | two Items lines already name the item |
| `RECORDS_UNREAD` | 16 | `worker-records.py status` gave neither STATUS nor PARTIAL, or lists no live worker with the `--worker` short id, and nothing was written |
| `NOTE_CHANGED` | 17 | the note changed while the call ran, and nothing was written |
| `ENV_OLD` | 18 | Python below 3.9 |

Vault root: the script finds the config through `vault_config_file` in `hooks/lib/vault-config.sh`, `~/.claude/toolkit-vault.json` and then `~/.claude/obsidian-sync.json`, and takes the root as the real path of `vault_path` joined with `root_folder`, with no `~` expansion, the rule `vault-fs.sh` uses. A change to one rule must change both, and the suite's root rule cases, which run both scripts on each form of the config, fail when they part.

Path rule: `--note` is vault-relative, starts with `Projects/`, holds no empty, `.` or `..` part and no control character, and ends in a `brief - <name>.md` file name. The note's folder must resolve under the vault root, and the note must be a regular file there and not a symlink.

Fields: `--item` and `--state` are each non-empty, with no ` | ` and no control character, at most 300 and 8000 characters. `--direction` is one of the directions `validate-brief.py` accepts. `--plan` is `-` or a plan slug by `state.py`'s rule, and a plan gives the plan field `[[plan - <planName>]]`. A line whose item text matches an existing Items line replaces it, and any other line goes after the last Items bullet.

Worker field: `-` with `--plan -` and no `--worker`. Otherwise the script runs `worker-records.py status --scratchpad <scratchpad> --format json`, with `--plan <planName>` for a plan, and takes the name of the last `worker` row, the plan's newest live entry, or with `--worker <8hex>` the row with that short id. With no such row the field is `-` for a plan, and a `--worker` call answers RECORDS_UNREAD and writes nothing, so a later write for an item whose worker the lead removed leaves out `--worker` and gives `-`. `--worker` is for `--plan -` only, so an investigate worker started with `--plan -` still gets its name in the field, and `--scratchpad` is required with a plan or `--worker`.

Atomic write: the script writes the new note to `.<note file name>.<pid>.brief-items.tmp` beside the note, a name that does not end in `.md`, with exclusive create and the note's mode, and syncs it. It then hashes the note again and, when the note changed since its read, removes the temporary file and answers NOTE_CHANGED, else it renames the temporary file over the note. A crash leaves the note whole and at most one temporary file.

Tests: `bash plugins/toolkit/scripts/tests/brief-items/run-tests.sh` (63 behavior cases that run the script for real with a temporary HOME whose vault config points at a temporary vault, a stub `claude` and a stub `git` first on the `PATH`, and worker entries in a temporary state folder. `verify.sh` also runs it under both bashes and holds a floor on its pass count).

## topic-recall.py

Lexical search over the vault's topic notes and, when asked, a repo's `docs/` folder. Session start, plan-guide, crawl, and execution-guide run it to recall what earlier sessions recorded about a repo or a task.

Invoke:

```bash
python3 "$PLUGIN_ROOT/scripts/topic-recall.py" [--repo <name>] [--repo-root <path>] [--top N] [--format text|json] [--version] [query words...]
```

Defaults are `--top 10` and `--format text`. The vault root comes from `~/.claude/toolkit-vault.json`, or `~/.claude/obsidian-sync.json` when that file is absent (`vault_path` plus `root_folder`).

`--version` prints the toolkit content version to stdout and exits 0 before the script reads any config. The script resolves symlinks in its own path and treats the directory above `scripts/` as the plugin root. If the parent of that root is named `toolkit`, as in the plugin cache, the script prints the name of the root directory, which is the install version. Otherwise it prints `git rev-parse --short=12 HEAD` of the root, or `unknown` if git is missing or finds no commit.

Source: the script reads `<vault_path>/<root_folder>/INDEX.md`. Three facts govern it. First, `vault-fs.sh topic-index` (see `vault-index.py` below) or another tool writes the index, and the script reads both kinds the same way. Second, a toolkit-written index, one that holds the generator's marker line, is used only while no folder and no `.md` file under the root folder has a newer modification time than the index. Otherwise the script treats it as out of date and scans the frontmatter instead, so a note added, edited, moved or deleted by hand after the last index write is never hidden. An index without the marker is used whenever it has topic rows. Third, the generator writes nothing while a topic note cannot be written as a row or while two topic notes share a name, so recall stays on the frontmatter scan in those states. Only rows under `## Topics by domain` count, up to the next level-2 heading, so sections such as `## Projects` that another tool may add stay out. The script reads the parenthesized meta of each row by content, not by position. A segment that starts with `verified` or `unverified` is the verified state, a segment that equals `stale` after the script strips the `⚠` sign and whitespace marks the row stale, and any other segment is the comma-separated repo list. A row with no repos omits the repo segment, so rows ending in `(unverified)` or `(verified 2026-08-10; ⚠ stale)` parse with no repos. The script reads a regular INDEX.md whole. If INDEX.md is missing, unreadable, a symlink, not a regular file, has no topic rows, or is an out-of-date toolkit-written index, the script walks the root folder instead and keeps files whose frontmatter says `type: topic`. If INDEX.md exists but is a symlink, is not a regular file, or cannot be read, the script prints one line naming the path to stderr before it falls back. Text output from the fallback starts with `source: frontmatter scan (INDEX.md unavailable or out of date)`, and every fallback row reports `stale` as false.

File reads: the frontmatter fallback walk and the repo docs walk skip symlinked files, symlinked directories, and any entry that is not a regular file, such as a FIFO or a device. The script reads at most 64 KiB of each file, drops a leading UTF-8 byte order mark, and keeps at most the first 120 lines of that. It ignores frontmatter that does not close within those lines. Frontmatter values can be plain scalars, `[a, b]` lists, `- item` lists, or YAML block scalars (`>`, `>-`, `>+`, `|`, `|-`, `|+`). The script joins the indented lines of a block scalar with spaces.

Repo source: if `--repo-root <path>` is given, the script adds the Markdown files under `<path>/docs` to the vault rows before ranking. The script makes the path absolute first, so `--repo-root .` names the repo of the current directory. If `--repo` is not passed, it defaults to the basename of that absolute path. The walk visits directories and files in sorted order, skips directories that start with `.` or are named `node_modules`, keeps files at most 4 path components below `docs/` (the files `find -maxdepth 4` lists), and skips `.md` files that start with `.`. The walk lists the files of a directory before it enters its subdirectories, and the 400-file cap applies in that order, so the files directly under `docs/` count first. A missing `docs/` adds nothing. The title is the frontmatter `title`, else the first `# ` heading after the frontmatter, else the file name without `.md`. The summary is the frontmatter `summary`, else the first paragraph after the frontmatter that does not start with `#` or `<!--`. The script joins the lines of that paragraph with spaces up to the first blank line. Either summary is cut at 200 characters. A doc whose frontmatter does not close within the first 120 lines gets the file name as its title and an empty summary. Each repo row lists the repo basename as its only repo, reports `verified` as `repo`, and carries `source: repo`. Vault rows carry `source: vault`.

Scoring: the script lower-cases the query, splits it on `[a-z0-9]+`, and drops tokens shorter than 3 characters. Each distinct query token found in a title adds 8, and each distinct query token found in a summary adds 3. For a vault row, a `--repo` value listed in the row's repos adds 6 once. A repo row gets no repo bonus, because every repo row lists the repo. The repo row for `<repo-root>/docs/README.md` adds 2 if it has at least one token hit, so the docs index leads its folder on equal hits. With no query words, every repo row scores 0. Rows that score 0 are dropped. Hits sort by score, highest first, then by title. A stale or unverified row scores the same as a verified one.

Output: text prints three lines per hit. The first line is the title, the repos in brackets, then `[vault]` and the verified state for a vault row, or `[repo]` for a repo row, and it ends with `(score N)`. The summary and the absolute note path follow. JSON prints a list of objects with `title`, `summary`, `repos`, `verified`, `stale`, `path`, `source`, and `score`. The path is blank in JSON, and `(no local file)` in text, when no `<Title>.md` exists under the root folder, for example when a sync client has evicted the note. The script writes stdout as UTF-8 whatever the locale, and replaces any character it cannot encode.

Exit codes: `0` with hits or with none, or after `--version`, `2` if the vault config (`~/.claude/toolkit-vault.json`, or `~/.claude/obsidian-sync.json` when that file is absent) is missing or unreadable, or the vault root is not a directory, and `3` if the run passes its internal 3-second deadline. The script sets that deadline with `SIGALRM`, so a platform without `SIGALRM` has no exit 3. On exit 2 or 3 the reason goes to stderr and nothing goes to stdout.

Embedding seam: `rank()` is the only function an embedding backend replaces. It receives the candidates, the query words, the repo name, and the docs index path. Loading, path resolution, and rendering stay as they are, so the CLI and its output do not change.

Tests: `bash plugins/toolkit/scripts/tests/topic-recall/run-tests.sh` (64 behavior cases in temporary vaults and repos with an overridden HOME, the index generator's cases included). `verify.sh` also runs it.

## run-checkpoint.py

Reads the checkpoint of an execute-runner Workflow run from the runtime's own records, so a run that died with its session continues from a new session. The execute-flow skill runs it before a continuation.

Invoke:

```bash
python3 "$PLUGIN_ROOT/scripts/run-checkpoint.py" [--from <label>] [--tree-hash <hash12>] [--replay <out.js> --plan <planName> --repo-root <path>] -- <run-folder>...
```

Each run folder is `<projects root>/<project slug>/<session id>/subagents/workflows/<runId>/`, oldest first when one run continued another. The projects root comes from `state.py`'s `projects_dir()`, so it honors `TOOLKIT_PROJECTS_DIR` and `CLAUDE_CONFIG_DIR`, and with neither set it is `~/.claude/projects`. Each folder argument must be an absolute path, and the execute-flow skill passes the folders after `--`, so a folder value that begins with `-` is never read as an option. The script refuses, with exit 1, a folder argument that does not begin with `/`, or a folder whose real path is not exactly that layout under the real path of the projects root, so a symlink inside it that resolves elsewhere is refused too. The script reads the folder's `journal.jsonl` and the run summary `<session id>/workflows/<runId>.json`, which the runtime writes when a run ends and rewrites when a resumed run ends. The summary's `timestamp`, an ISO 8601 UTC time, is the time the run ended.

A stage is one agent call: a `started` journal entry with its label and phase. Its state is `done` when a `result` entry carries the same agent id, or a `failed` entry does, because the agent returned nothing and the run carried on, so the stage replays as null. Otherwise it is `open`. A last journal line that is not JSON is a write torn by a dying session, so the script ignores it and its stage stays open. Every journal line begins `{"type":`, so a torn line that begins `{"type":"result"` lost only part of a result whose `started` entry is intact. A line that is not JSON anywhere else exits 2. A stage whose phase begins `▸ ` belongs to a child workflow, which the runtime records under the phase `▸ <child name>`. An open stage of an older run is dropped, because the run that continued it ran that stage again. When a later run's `REPLAY` record holds a `from` label, that run was a journal resume, so the stages before it are cut at that label as `--from` cuts them, and only its own live stages follow.

Output: one JSON object with `runs` (each run id with its summary `status`, null when no summary exists), `done` (the count of done stages), `open` (the labels of open stages), `stages` (run, label, occurrence, phase and state of each), `changedPaths` (the union, in first-seen order, of every done runner stage's `changedPaths`), `capture` (the label, `hash12` and `paths` of the newest done capture, a runner result that carries `diffPath` and `paths`, or null), `replay` (null without `--replay`), `from` (the `--from` label or null), and `blockedTree` (the `hash12` of the newest run's done `diff:blocked` capture, or null).

`--from <label>` cuts the recorded stages for a journal resume of a blocked run. The label must match `^[a-z][a-z0-9-]*(:[a-z0-9-]+)*$`. A runner label keeps every stage before its first runner occurrence, so that stage and every later one runs live. `review` keeps the runner stages before the first `review-mr` child and only that child's results, the child stages from its first stage up to the next runner stage, so only its agents that died run again, and `review:<label>` does the same and also drops that child label, looked for only among those stages, so a verifier result a settle made stale runs again. A reviewer's own label begins `review:`, so `review:<label>` with no child of the stripped label names the child whose label is the whole value, as the `stages` output prints it. The fix round after such a cut runs live, so the runner stops replaying and the verify:untested child runs with no replay, and its recorded results, which the runner would leave unused, are dropped. `review:untested:<label>` exits 1 with `refused: the verify:untested child is not a resume point`, because that child runs only after the fix round and the cold read. `plan:index` and a label with no recorded stage exit 1.

`--tree-hash <hash12>` takes the `hash12` of a live capture of the tree and exits 1 unless it equals `blockedTree`, so a resume never replays validation or review results over a tree that changed since the run blocked. A run with no `blockedTree` exits 1 too. `--replay` with `--from` needs `--tree-hash`.

`--replay <out.js>` needs `--plan` and `--repo-root`, the plan and checkout the continuation is for, and writes a copy of the first run's own script, taken byte for byte from its run summary, with the line `const REPLAY = null` replaced by the recorded run: the first run's args, the newest `plan:index` result as `index`, each runner and child label's done results in call order, and the `--from` label as `from` when one was given. The runner continues on those args with the launch's own `scratchDir`, runs `plan:index` live, and blocks when the step headings differ from the recorded index. Each call takes the next recorded result for its label until the first label with none left, then calls agents from there on. The child `review-mr` gets the child results as its `replay` arg. The `replay` field reports the copy's `path`, its 12-character `sha256` prefix, and the `runnerResults` and `childResults` counts.

Before it writes the copy, `--replay` checks that:

- the newest run has a summary whose status is not `running`, whose `timestamp` parses, and whose run folder's `journal.jsonl` was last modified no more than 1 second after that `timestamp`, which the runtime cuts to the millisecond, else the run may still be live, because a resume keeps the runId and writes into the same folder behind the summary of the run it resumed
- the first run's summary holds `args` and a `script` with the `const REPLAY = null` line exactly once
- in every run folder, the recorded `args.planName` equals `--plan`, and the real path of `args.repoRoot` equals the real path of `--repo-root`, so a run folder that another plan or checkout recorded is never replayed. A continuation launches with `scratchDir` alone, so for a run whose script holds a non-null `REPLAY` record, the script reads the args from that record alone and refuses when the record holds none
- the recorded `pluginRoot` still holds `scripts/vault-fs.sh`, because the copy runs on the recorded args and the plugin cache keeps no old versioned directory, so the execute-flow skill falls back to a fresh rerun
- no journal ends in a torn line that does not begin `{"type":"result"`, because such a line can be the `started` entry of a writer stage
- no open runner stage is `implement:<n>`, `fix:<round>`, `fix:validation` or `doc:pass`, whose partial edits have no record
- some run recorded a `plan:index` result
- every recorded capture's diff file still exists

`WRITER` holds `edit:check`, `implement:<n>`, `fix:<round>`, `fix:validation` and `doc:pass`. The writer-stage labels in it never change once a runner with a `REPLAY` line has shipped, because that runner's journals carry them. A renamed writer stage keeps its old label in `WRITER`.

Exit codes: `0` on success, `1` when `--replay` refuses, a `--from` label has no recorded stage or names the verify:untested child, `--tree-hash` does not match the run's blocked tree, or a run folder is not `<slug>/<session id>/subagents/workflows/<runId>` under the projects root, `2` on a `--replay` without `--plan` and `--repo-root`, a `--replay` with `--from` but no `--tree-hash`, a malformed `--from` or `--tree-hash`, an unreadable journal or summary, a non-JSON summary, a non-JSON journal line other than the last, or a journal entry that lacks a field the script reads, and `3` when `--replay` finds that the newest run may still be live. Every refusal goes to stderr as a `refused:` line.

Tests: `bash plugins/toolkit/scripts/tests/run-checkpoint/run-tests.sh` (78 behavior cases over synthetic journals and summaries, among them a run folder under a `CLAUDE_CONFIG_DIR` root, a run folder under a `TOOLKIT_PROJECTS_DIR` root and a session started in a parent folder of several repos). `verify.sh` also runs it.

## slice-capture.py

Captures the uncommitted diff of one or several repo roots into one file, so the execute runner's captures, execute-flow section 8 and ship-flow section 4 compare the same bytes. The runner's capture prompt runs it, and both skills brief a verifier with that prompt.

Invoke:

```bash
python3 "$PLUGIN_ROOT/scripts/slice-capture.py" --scratch <dir> --base <HEAD|sha> --root <dir> [--repo <dir>]... [--repo-base '<dir>=<sha>']... [--since <file>]
```

- `--scratch` is an absolute directory, created when missing, that receives `slice-<hash12>.diff`.
- `--base` is `HEAD` or a 7 to 40 character lowercase hex sha, the commit each root's tracked diff starts from.
- `--root` is the run root, an existing absolute directory. With no `--repo`, it is the one repo captured, and the capture is `git diff <base>` plus one `git diff --no-index -- /dev/null <file>` per untracked file, with `.claude/worktrees/` excluded.
- Each `--repo` is an existing absolute directory equal to `--root` or under it, given once. With one or more, the script captures each in the order given, prefixes each diff header and each listed path with the repo's path relative to `--root`, and excludes from each repo every other `--repo` nested inside it, so a nested module is captured once.
- Each `--repo-base '<dir>=<sha>'` gives one repo its own base in place of `--base`. The script splits it at the last `=`, `<dir>` must equal a given `--repo`, `<sha>` takes the same form as `--base`, and a dir is given once. A repo with no `--repo-base` keeps `--base`.
- `--since <file>` names a file that holds an earlier output of the script, and the output then gains `changedSince`. A missing, unreadable or malformed file, or one with no `pathHashes` list, exits 2 with a `slice-capture: --since ...` line.

Output: one JSON line with `diffPath`, `hash12` (the first 12 hex characters of the sha256 of the whole capture), `empty`, `paths` (each changed and untracked path, relative to `--root`, read with `core.quotePath=false`), and `pathHashes`, one `{path, hash12}` per entry of `paths` in the same order, where `path` is the same string and `hash12` is the first 12 hex characters of the sha256 of the file's content under its own repo root, `link-<12 hex>` of a symlink's target, or `absent` for a path with no file. With `--since`, `changedSince` lists, sorted, each path whose hash differs from the earlier output or that appears in only one of the two lists, because a path in neither list equals the base in both trees. With `--repo`, it adds `parts`: one `{root, hash12, empty}` per repo for the bytes that repo added, so a change in one repo leaves the other parts' hashes unchanged. Exit `2` with one `slice-capture: <reason>` line on stderr for a bad argument, a failed git call, or a failed write. [context-git-tree-state-capture.md](context/context-git-tree-state-capture.md) lists the git quirks it handles.

Tests: `bash plugins/toolkit/scripts/tests/slice-capture/run-tests.sh` (30 behavior cases over fixture repos: one root byte for byte as the single-repo capture, sibling and nested roots, per-repo bases, odd file names, part hashes, per-path hashes, `--since`, and bad arguments). `bash plugins/toolkit/scripts/tests/several-repos/run-tests.sh` (71 cases) runs the `run:` lines and the base warning that `worktree-fact.py ready --repo` prints, the execute-flow section 2a, 2b and 11b command forms, the nested module commands on a single-branch clone among them, the ship-flow cleanup commands, the plan-guide Closing step ancestry check and the ship-runner commit stage's staged-removal read, each checked verbatim against the skill or the runner that writes it, on fixture repos with no network, and ends with a five-root capture. `verify.sh` runs both. `scripts/tests/lib/several-repos-fixture.sh` is the shared several-repos layout that this suite, the worker-spawn suite and the merge guard suite source: a projects root that is no checkout, two repos with a bare origin and a plan worktree each, and a plan note whose `repos` key names both repos. Its `several_repos_facts` helper records both worktrees as worktree facts through `worktree-fact.py record` for a suite that needs them.

## state.py

Writes and reads run facts in the state file, one SQLite file per Claude config folder at `<Claude config dir>/toolkit/state.db`, where the Claude config dir is `CLAUDE_CONFIG_DIR`, else `~/.claude`. Each fact is one append-only row of a kind on the checked list in the script, with its plan, repo, key fields and a JSON value checked against the kind's fields. [context-state-file.md](context/context-state-file.md) holds the layout, the kinds, the concurrency rules, the upgrade path and the several-repos case. The six worker kinds are written and read through `worker-records.py`. The script's `projects_dir()` is the one Python resolver of Claude Code's projects root, `TOOLKIT_PROJECTS_DIR`, else `<Claude config dir>/projects`, which `run-checkpoint.py`, `worker-records.py` and `plan-note.py` call. [context-script-status-lines.md](context/context-script-status-lines.md) holds the status-line pattern this script follows.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/state.py" put --plan <slug|-> --kind <kind> --value '<json>' [--repo <dir>] (--writer script|hook [--session <id>] | --by-user) [--busy-ms <n>] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/state.py" put --stdin (--writer script|hook [--session <id>] | --by-user) [--busy-ms <n>] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/state.py" withdraw --plan <slug|-> --kind <kind> [--key <value>]... [--repo <dir>] --reason '<line>' (--writer script|hook [--session <id>] | --by-user) [--busy-ms <n>] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/state.py" get [--plan <slug|->] [--kind <kind> [--key <value>]...] [--repo <dir>] [--session <id>] [--run <id>] [--accept <n>[,<n>...]] [--history [--limit <n>]] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/state.py" kinds [--format json]
python3 -I "$PLUGIN_ROOT/scripts/state.py" where
python3 -I "$PLUGIN_ROOT/scripts/state.py" check-env [--versions <python> <sqlite>]
python3 -I "$PLUGIN_ROOT/scripts/state.py" backup --to <folder>
python3 -I "$PLUGIN_ROOT/scripts/state.py" prune --plan <slug>
python3 -I "$PLUGIN_ROOT/scripts/state.py" upgrade
python3 -I "$PLUGIN_ROOT/scripts/state.py" downgrade --to <n>
python3 -I "$PLUGIN_ROOT/scripts/state.py" set-aside [--busy-ms <n>]
python3 -I "$PLUGIN_ROOT/scripts/state.py" --outcomes [<subcommand>]
```

- `put` writes one fact, or with `--stdin` one fact per line as `{"plan", "kind", "value", "repo"?, "session"?}`, all in one transaction. `--plan -`, or `"plan": "-"` on a stdin line, writes a fact with no plan. `--repo` resolves to the realpath of the repo's main checkout, which for a submodule is the folder its `core.worktree` names. Each git read of that lookup, in every subcommand that takes `--repo`, ends after 20 seconds, and a read past that bound prints `READ_FAILED`, never an empty answer. A session id must be a token, and a full lowercase uuid for a kind with the `session: uuid` option, which every worker kind carries.
- `--by-user` records a person kind on the user's own typed words. It stamps `CLAUDE_CODE_SESSION_ID` as the session and refuses a `--session` or a stdin `session` that differs from it. A worker never records a person kind.
- No setup rule covers `prune`, `downgrade`, `set-aside` or a `--by-user` write, so each of them refuses with `REFUSED_VALUE` an argument or a `--stdin` line that holds a toolkit script path, which a narrower rule's tail could match.
- `withdraw` writes a new row that marks the latest fact for one key as withdrawn, with one `--key` per key field of the kind, and refuses a key that has no latest fact. It checks the latest fact inside the same `BEGIN IMMEDIATE` transaction as the write, so of two withdraws of one key at once, one writes and the other is refused. On a file at an older layout it checks for the latest fact before the automatic upgrade as well, so a refused withdraw leaves the file at its layout and writes no snapshot. A withdraw of any of the six worker kinds refuses with `REFUSED_WRITER`, whatever the writer, because each change to them is a new fact.
- `get` prints the latest value for each key, or every row with `--history`. `--accept` names the kind versions the caller reads, and defaults to the kind's current version. `--run` adds each record's duration in seconds and orders the records by start time, and with `--history` it leaves out every row of a key up to that key's newest withdraw. `--limit <n>` keeps the last `n` records of that order.
- `kinds` lists each kind with its version, writers, plan scope, repo scope, key fields and expected value.
- `where` prints the file's path and layout version. It creates nothing when no state file exists, and on an existing file it creates `state.lock` beside it once, as every read does. It reads every page through SQLite's quick check, so a file whose header reads but whose later pages do not prints `NEEDS_SETUP`, as a write on it would. Like every subcommand that touches the file, it refuses a state folder inside the vault.
- `check-env` proves the floors, Python 3.9 and SQLite 3.35.0, and creates nothing. `--versions` checks the two given versions instead of the running ones.
- `backup` writes a consistent copy through the SQLite backup API as `state-<stamp>.db` in the folder the user names, where the stamp is UTC with no colons. It first runs the same quick check `where` runs and refuses a file that fails it with `NEEDS_SETUP`, so it never copies a file whose later pages are corrupt.
- `prune` deletes every fact of one plan whose latest `plan-closed` fact stands, then vacuums the file.
- `upgrade` runs the pending layout steps in the foreground. The first write after a plugin update runs them on its own. Both first run the quick check that `where` runs, refuse a file that fails it with `NEEDS_SETUP`, and then write the kept `state-before-v<N>.db` snapshot beside the file.
- `downgrade` runs the down steps to layout `<n>`, for a user who rolls back to an older plugin copy.
- `set-aside` moves the file and its `-wal` and `-shm` files aside as `state-broken-<stamp>.db`, so the next write starts a fresh file, also when the file is not a database SQLite can read. Setup runs it only on the user's separate yes. Every state connection holds a shared lock on `state.lock` beside the file for as long as it is open, and set-aside takes that lock exclusively before it moves anything, so no state command can commit into the moved file or remove the fresh file's `-wal`. It waits up to `--busy-ms` for open commands to close and prints `BUSY`, moving nothing, when one still holds the lock. Any other SQLite error on its lock probe prints `ENV` and moves nothing.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

Output: one status line, an outcome code then detail. With `--format json` the output is one JSON object on one line with `outcome`, `exit`, `detail` and, for `get` and `kinds`, `records`. Each `get` record holds `id`, `at`, `plan`, `repo`, `run`, `kind`, `kind_version`, `key`, `value`, `writer`, `session`, `withdrawn` and `txn` in that order, plus `duration` with `--run`. In the text form each record follows the status line as one tab-separated line in the same order, with a tab, line feed or carriage return inside a field written as `\t`, `\n` or `\r`.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `WROTE <count>` | 0 | `put` or `withdraw` wrote that many rows in one transaction |
| `READ <count> skipped-version <n>` | 0 | `get` found that many records, and skipped `n` rows whose kind version the caller does not accept or this copy does not know. No file reads as zero records |
| `KINDS <count>` | 0 | `kinds` listed that many kinds |
| `AT <path> layout <n>` | 0 | `where`: the file's path and layout version, `layout none` when no file exists, and ` upgrade pending` at the end when the layout is behind this copy, or ` newer than this copy` when a newer plugin copy wrote it |
| `ENV_OK python <version> sqlite <version>` | 0 | `check-env`: both floors hold |
| `BACKED_UP <path>` | 0 | `backup` wrote that copy, or `no state file` |
| `PRUNED deleted <n>` | 0 | `prune` deleted that many rows, or `no state file`, or `deleted <n> vacuum skipped: <error>` after a delete whose vacuum failed |
| `UPGRADED <detail>` | 0 | `upgrade`: `layout <a> to <b>`, `current`, or `none` when no file exists |
| `DOWNGRADED layout <a> to <b>` | 0 | `downgrade` ran the down steps, or `no state file` |
| `SET_ASIDE <path>` | 0 | `set-aside` moved the file to that kept name, or `no state file` |
| `REFUSED_KIND <detail>` | 10 | the kind is not on the list, or a withdraw names a fact stored at a newer kind version than this copy knows |
| `REFUSED_VALUE <detail>` | 11 | the value, plan, repo scope, key count, reason or stdin line does not match, and the detail names the expected form, or `--repo` is not inside a git checkout, or `prune --plan` is not a plan slug, or a session id is not a token, or not a full lowercase uuid for a worker kind, or `withdraw` names a key with no latest fact, or an argument of `prune`, `downgrade`, `set-aside` or a `--by-user` write holds a toolkit script path |
| `REFUSED_WRITER <detail>` | 12 | the kind does not take that writer, or `--by-user` has no `CLAUDE_CODE_SESSION_ID` or a session that differs from it, or withdraw names a worker kind, which no writer withdraws, or put names `seat-worktree` or `module-checkout`, which only `worktree-fact.py record` writes |
| `BUSY <detail>` | 13 | another writer held the file past the busy bound, `--busy-ms` or 10,000 ms, or another state command held the lock past it, and nothing was written or read |
| `SCHEMA_NEWER file <n> this copy <m>` | 14 | a newer plugin copy wrote the file, so this copy reads it and refuses to write |
| `REFUSED_LOCATION <detail>` | 15 | the state folder sits inside the vault |
| `REFUSED_TARGET <detail>` | 16 | a backup target inside the state folder, not a folder or whose file name exists, a downgrade target not below the file's layout, or a set-aside name that exists |
| `REFUSED_OPEN <detail>` | 17 | `prune` found no latest `plan-closed` fact for the plan |
| `ENV_OLD <detail>` | 18 | Python is below 3.9 or SQLite below 3.35.0, and the detail names the floor and, for SQLite, says to install a Python linked against a newer SQLite |
| `NEEDS_SETUP <detail>` | 19 | a layout step or the pre-upgrade snapshot failed, and the detail names the failing step and its error. The file stays as it was, at its old layout, and the user runs `/toolkit:setup`. `where`, `get`, `backup`, `upgrade` and every writing subcommand also print it when the file is not a database SQLite can read, and `where`, `backup`, `upgrade` and the automatic upgrade when SQLite's quick check finds a page it cannot read, and setup then offers `set-aside` |
| `READ_FAILED <detail>` | 20 | `put`, `withdraw` or `get`: a git read that resolves `--repo` passed its 20 second bound, and nothing was written or read |
| `USAGE <detail>` | 2 | a bad subcommand, option or option value |
| `ENV <detail>` | 3 | a Python with no `sqlite3` module, an unreadable vault config, a file system error, a journal mode that is not WAL, or an unreadable test kinds file |

Guardrails:

- The state folder is created with mode 0700 and the file with mode 0600. A read on a machine with no file creates nothing.
- Every connection holds a shared lock on `state.lock` beside the file while it is open, and `set-aside` holds it exclusively, so a move never runs beside an open command. A read that can neither create nor open the lock file, as in a read-only state folder that holds none, takes no lock.
- Every writer opens the file in WAL mode with a busy timeout and writes inside `BEGIN IMMEDIATE`. The switch of a new file to WAL retries on the busy bound, because SQLite skips its busy wait in that case, and a writer that runs out of time prints `BUSY` and drops no fact silently.
- Two triggers refuse every update and delete of a fact. `prune` is the one delete, and only for a plan whose latest `plan-closed` fact stands.
- A recorded merge permission or a person kind is never a permission source. No subcommand answers whether a merge or anything else is allowed. `hooks/lib/merge-grant.sh` never names the state file, and `hooks/merge-guard.sh` reaches it only through its one `worktree-fact.py of --exact` read, a read that names a checkout and grants nothing. `verify.sh` checks both.
- A copy that finds a newer layout reads it and refuses to write. A failed upgrade leaves the file at its old layout.
- `TOOLKIT_STATE_DIR` overrides the state folder for tests only.

Tests: `bash plugins/toolkit/scripts/tests/state/run-tests.sh` (388 behavior cases that run the script for real against state folders under a temporary HOME, with test-only kinds, a lock helper, a helper that holds a state connection open across a set-aside or moves the state file aside while a read waits on the lock, and the several-repos fixture. Its `system-interpreter` case runs the script under a Python 3.9 interpreter and skips with its reason when none is installed. `verify.sh` also runs the suite and holds a floor on its pass count).

## note-record.py

Records a flow outcome on a plan note, prints the note's Run status block from the state file, reads where a plan's run stands, and adds or removes a worker's spawn placeholder entry. A flow runs `record` by the plan-guide outcome record rule each time it writes a summary that begins with a flow outcome prefix, and execute-flow section 1 runs `outcome` to pick the run. It loads `state.py` and `validate-plan.py` beside it through `importlib`. [context-state-file.md](context/context-state-file.md) holds the `flow-outcome` kind, [context-note-line-kinds.md](context/context-note-line-kinds.md) the note lines it appends, and [ADR 0044](decisions/0044-the-plan-note-shows-a-status-block-printed-from-the-state-file.md) and [ADR 0045](decisions/0045-flows-route-on-the-flow-outcome-fact.md) record the decisions.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/note-record.py" record --note '<plan note path>' --plan <planName> --summary '<summary>' [--lines-file <file>] [--scratchpad <dir>] [--name '<session name>'] [--session <id>]
python3 -I "$PLUGIN_ROOT/scripts/note-record.py" print --note '<plan note path>' --plan <planName>
python3 -I "$PLUGIN_ROOT/scripts/note-record.py" outcome --note '<plan note path>' --plan <planName>
python3 -I "$PLUGIN_ROOT/scripts/note-record.py" placeholder --op <add|remove> --note '<plan note path>' --plan <planName> --name <worker name> --date <YYYY-MM-DD>
python3 -I "$PLUGIN_ROOT/scripts/note-record.py" --outcomes [<subcommand>]
```

The note. The notes root is the realpath of the vault config's `vault_path` joined with its `root_folder`, from the config file that `hooks/lib/vault-config.sh` finds through `state.py`'s `vault_config()`. This is the root `vault-fs.sh` resolves relative paths against. The note's realpath must be a file named `plan - <planName>.md` under that root, and its `plan` key must equal `--plan`, except for `placeholder`, which checks only the file name. A missing config or one without both keys prints `ENV`.

Create mode. The note write is also the one atomic writer that `plan-note.py` and `run-options.py` load in process. Called with no read sha, it creates the note instead of replacing it: the destination must be absent before the temporary file is written and again right before `vault-fs.sh mv`, else it raises `NOTE_EXISTS` and writes nothing. `plan-note.py new` reports that code. `vault-fs.sh mv` replaces by design, so a file created between the last check and the move is replaced, the same window the sha check has for `NOTE_CHANGED`.

Note lock. These writers take the note's lock before they read the note and hold it until their process exits: `note-record.py record`, `print` and `placeholder`, which `worker-spawn.sh` runs, `run-options.py write` without `--cache-only`, `plan-note.py new`, `fill` and `gate`, and `direct-steps.py put`. `run-options.py write --cache-only` writes no note and takes no lock. The lock is an exclusive `flock` on one file under `<state dir>/note-locks/`, outside the vault. The lock makes the state folder and its `note-locks/` folder when they are missing, so each of these writers can create both folders. The file is named from the device and inode of the note's folder and the note's file name in NFC form and case-folded, so every spelling of one note shares one lock. The lock files are never removed. `plan-note.py new` also locks the plan name before it checks that no note holds the name. A writer that cannot take the lock within 10 seconds writes nothing and stops with `NOTE_CHANGED another writer holds the note, nothing was written, run the same call again`, `placeholder` stops with its own `NOTE_CHANGED` detail, and `plan-note.py new`, which has no `NOTE_CHANGED`, stops with `ENV another call holds this plan name or its note, nothing was written, run the same call again`. The note write refuses with `ENV` a process that holds no lock on the note. A state folder inside the vault stops `record` and `put` with `STATE_REFUSED REFUSED_LOCATION`, as their fact put does, and every other writer with `ENV`, before any write. A symlink at the lock folder or the lock file, and a lock folder this user does not own, each stop the call with `ENV` before any write. The guarantee holds between sessions on one machine that share one toolkit state folder. A vault that a sync service shares between devices gets no cross-device guarantee from a local lock, and a write that does not go through these scripts, such as a hand edit, a `vault-fs.sh` call or an editor, is caught only by the sha256 check.

- `record` takes the session from `--session` or `CLAUDE_CODE_SESSION_ID`, refuses a `--session` that differs from that variable, and maps the summary to a flow outcome code by `FLOW_OUTCOMES` in `state.py`, longest prefix first. It refuses a summary or name that is empty or holds a double quote, a single quote, a backslash or a control character, and a summary with no flow outcome prefix. `--lines-file` names a regular UTF-8 file of Plan Changes During Execution lines, with no heading, fence, `---` line or status block marker, and it must be the file `record-lines-<planName>.md` in the `--scratchpad` folder, so the script reads no other file into the note. On an `execute-` code it takes the run id from the latest `workflow-run` fact of family `execute`, and on a `seat-` code from the latest of family `seat`, that `run-files.py record` wrote, and attaches none when a finished outcome of that family has a state row `id` above the fact's. It compares row ids, not `at` stamps, because `state.py` stamps `at` to the second and two rows can tie. It checks the note and the block it is about to print, with the new outcome, against every refusal of the note write first, then puts the fact through a `state.py put --writer script` child process, so the put keeps every gate of the command line. It then sets the summary of the `sessions` entry whose `id` is the session, else of the one blank-id entry with `--name`, else appends an entry, sets `updated` to today, prints the block, and appends the lines at the end of Plan Changes During Execution unless the section already ends with them. It writes the note once, to `plan - <planName>.record.tmp.md` beside it and then through `vault-fs.sh mv`, only after the note's sha256 still equals the one it read.
- `print` prints the block from this machine's facts and changes nothing else in the note. With no fact for the plan it prints `NO_FACTS` and leaves the note untouched.
- `outcome` reads the latest `flow-outcome` fact and the note's last `sessions` entry, skipping spawn placeholders by `validate-plan.py`'s `last_flow_entry`, and writes nothing. It prints `START_WORK` while that entry's summary begins `start-work:` and no fact exists or the latest fact's local date is before the entry's date, `SUMMARY_DIFFERS` when the entry's summary begins with a table prefix whose code differs from the fact's, `OUTCOME` with the fact otherwise, and `NONE` with no fact and no start-work entry.
- `placeholder` adds or removes the spawn placeholder entry of `--name` dated `--date` in the note's `sessions` list. `worker-spawn.sh` runs `add` before a worker start and `remove` only after a start that failed. It refuses with `REFUSED_VALUE`, before it takes the lock, a name that is not `worker-<type>-<key>` as `worker-spawn.sh` builds it and a date that is not a calendar date written `YYYY-MM-DD`. It parses no frontmatter and reads no `plan` key: `add` puts the four entry lines after the last entry of the block-list `sessions` key, with the entries' item indent and the note's line ending, unless a blank-id entry of that name is there, and `remove` drops the last such four-line entry inside the frontmatter. A note that is not UTF-8 prints `NOTE_UNREADABLE`. `add` on a note with no block-list `sessions` key prints `REFUSED_NOTE`. `remove` checks no `sessions` key. It scans every frontmatter line above the closing fence and drops the last matching four-line placeholder block under any key, also on a note with no `sessions` key. It prints `PLACED` when it wrote the note and `UNCHANGED` when the note's bytes would stay as they were. `remove` writes every line with a final newline, so a `remove` that finds no placeholder on a note lacking its final newline adds that newline and prints `PLACED the note was rewritten with its final newline and no entry of <name> was there`. Its `NOTE_CHANGED` carries a fixed detail of its own, `another writer held the note past the lock wait, no entry was written` or `the note changed while the entry was being written, no entry was written`, and never asks for the same call again, because a spawn prints it in a warning and a second call would start a second worker.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

State reads. The script reads facts in-process through `state.py`'s `get`, as `run-rulings.py` does, after `state.py`'s Python and SQLite gate. A read on a machine with no state file creates nothing. A state file at a newer layout or one that does not parse maps to `STATE_UNREADABLE` with the error named. The one write, the put, stays a child process.

The block format. The block sits under a `## Run status` heading directly before `## Plan Changes During Execution`, or in place of the note's first Run status section. Its lines are:

1. The opening marker `<!-- toolkit:status-block printed from this machine's state file by note-record.py, a hand edit is replaced on the next print -->`.
2. One first line in plain words, from the latest flow-outcome fact and its date, such as `The execute run finished on <date>.`, with the fact's date in local time, or `No flow outcome is recorded for this plan on this machine.`
3. One line per latest plan-scoped fact, `- <label>: <field> <value>, ...`, with the label from the kind's `label` in `KINDS`, else the kind name. The `flow-outcome`, `merge-permission-recorded` and `workflow-run` kinds print no fact line, the last because its script path can sit under a session uuid folder. No field of type uuid and no session field prints, a uuid inside any other printed text prints as `(a uuid)`, `<` prints as `&lt;`, and a sha prints its first 12 characters. A kind with `history: "union"`, which is `reviewed-by-user`, prints the union of its values since the newest withdrawn row. On a note with two or more repos and modules, the lines with no repo come first, then a `- <repo name>:` line per repo with its facts as `  - ` lines.
4. The hash marker `<!-- toolkit:status-block sha256:<hex> -->`, the sha256 of the lines between the two markers joined by newlines, which `validate-plan.py` compares.

Every line between the markers starts with `- `, `  - ` or the first-line words. A line that breaks that shape, or that holds a uuid, prints `ENV` and nothing is written. A second Run status section that holds only a printed block or nothing is removed, and the status line names its line. A Run status section, the first one included, that holds text outside its printed block refuses the call with `REFUSED_NOTE`.

Output: one status line, an outcome code then detail.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `RECORDED <code> block printed` | 0 | `record` put the fact and wrote the note |
| `PRINTED <n>` | 0 | `print` wrote the block from `n` latest facts |
| `NO_FACTS <detail>` | 0 | `print`: this machine's state file holds no fact for the plan, and the note is untouched |
| `OUTCOME <code> <at> <session>` | 0 | `outcome`: the latest flow-outcome fact, its time and the session that recorded it |
| `START_WORK <date>` | 0 | `outcome`: the last entry is an outside launcher's start-work entry that no fact on or after its date follows |
| `NONE <detail>` | 0 | `outcome`: no flow-outcome fact on this machine and no start-work entry, and the detail quotes `NO_FACT_CAUSES` from `state.py` |
| `PLACED <detail>` | 0 | `placeholder` wrote the note |
| `UNCHANGED <detail>` | 0 | `placeholder`: the entry is already there on `add`, or the note's bytes would stay as they were, as on a `remove` that finds no placeholder of that name on a note that ends with a newline. A `remove` that finds no placeholder on a note lacking its final newline prints `PLACED` with a detail that names the rewrite |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, or `record` with no session |
| `ENV <detail>` | 3 | a file beside the script could not load, no vault config or one without `vault_path` and `root_folder`, a block line that breaks the block's shape, a note lock that cannot be taken safely, a refused `vault-fs.sh mv`, or an unexpected error |
| `NOTE_UNREADABLE <detail>` | 10 | the note is missing, is not UTF-8, or has no frontmatter the validator parses. `placeholder` parses no frontmatter, so it prints it only for a missing or non-UTF-8 note |
| `REFUSED_VALUE <detail>` | 11 | a plan that fails the slug rule, a note path outside the notes root or with another file name, a session that is no token or differs from `CLAUDE_CODE_SESSION_ID`, a refused character in the summary or name, a `placeholder` name or date that fails its check, a summary with no flow outcome prefix, or a lines file that is not `record-lines-<planName>.md` in the `--scratchpad` folder or not plain lines. `outcome` also prints it for a note whose `plan` key differs |
| `REFUSED_NOTE <detail>` | 12 | the note's `plan` key, its `sessions` list, its `updated` key, its Plan Changes During Execution heading or a Run status section that holds other text does not take the write. `placeholder` prints it only on `add` to a note with no block-list `sessions` key |
| `STATE_UNREADABLE <detail>` | 13 | the in-process state read failed |
| `STATE_REFUSED <code> <detail>` | 14 | the put printed a code other than `WROTE`, which the line carries, or the note lock's location check found the state folder inside the vault, which stops `record` with `STATE_REFUSED REFUSED_LOCATION` before it reads the note or puts a fact |
| `NOTE_CHANGED <detail>` | 15 | the note changed between the read and the write, or another writer held the note's lock past the wait, so nothing was written to it |
| `SUMMARY_DIFFERS <summary code> <fact code> <detail>` | 16 | `outcome`: the last entry's summary maps to another code than the latest fact |
| `ENV_OLD <detail>` | 18 | Python below 3.9 or SQLite below 3.35.0 |

A note write that fails after the put keeps the fact, and its detail says the fact is written and the note is not, so the same call runs again. The second put writes an identical fact, which changes no route.

Guardrails:

- The script writes only the plan note under the notes root, from `record`, `print` and `placeholder` the note's lock file under `<state dir>/note-locks/`, and the state folder and its `note-locks/` folder when they are missing, and only the `flow-outcome` kind with writer `script`. No guard, grant or permission reads that kind.
- No script, hook or prompt reads the block back as a record. `verify.sh` keeps the status block marker in `validate-plan.py` and the tests, and fails when `note-record.py` holds the Plan Changes During Execution heading as a literal of its own.
- `TOOLKIT_NOTE_RECORD_TEST_BETWEEN` runs one command after the temporary note file is written and before the sha check, for the suite's NOTE_CHANGED case, and works only when `state.py`'s `test_seams_on()` holds, which needs `TOOLKIT_STATE_DIR` set. `verify.sh` fails when another shipped file names it.
- `TOOLKIT_NOTE_RECORD_TEST_HELD` runs one command when a writer first finds the note's lock held, before its wait starts, for the suite's lock cases, and works only when `state.py`'s `test_seams_on()` holds, which needs `TOOLKIT_STATE_DIR` set. `verify.sh` fails when another shipped file names it.
- `TOOLKIT_NOTE_RECORD_TEST_WAIT` replaces the lock wait with its value in milliseconds when that value is a positive whole number, for the suites' lock stop cases, and works only when `state.py`'s `test_seams_on()` holds, which needs `TOOLKIT_STATE_DIR` set. `verify.sh` fails when another shipped file names it.

Tests: `bash plugins/toolkit/scripts/tests/note-record/run-tests.sh` (289 behavior cases, among them the create mode cases and the placeholder cases, that run the script for real against fixture notes under a scratch vault, a temporary HOME and a temporary state folder, with the test-only kinds file for the unlabeled kind case. `verify.sh` also runs it under both bashes, and its floor on the pass count leaves out the letter-case lock key case, which skips on a case-sensitive volume).

## run-options.py

Works out which run option questions a plan owes and writes the answers it is given. It never answers a question: the flow asks the printed questions with plan-guide's wording and passes the answers back. A flow runs `owed` at its opening, `write --cache-only` right after, and a plain `write` at the note write it already makes. testing-gate and wayfinder's parent scaffold run `write --partial`, and a session with no plan note runs `blank`. It loads `state.py`, `validate-plan.py` and `note-record.py` beside it through `importlib`. [ADR 0003](decisions/0003-run-options-on-the-plan-note.md) records that the run options stay note keys.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/run-options.py" owed [--plan <planName> --note '<plan note path>'] [--scratchpad <dir>] [--session]
python3 -I "$PLUGIN_ROOT/scripts/run-options.py" write --note '<plan note path>' --plan <planName> --scratchpad <dir> [--cache-only | --partial] [--session] [--answer <question id>=<option id> ...] [--set <key>=<value> ...]
python3 -I "$PLUGIN_ROOT/scripts/run-options.py" blank --scratchpad <dir> --set <key>=<value> [--set <key>=<value> ...]
python3 -I "$PLUGIN_ROOT/scripts/run-options.py" --outcomes [<subcommand>]
```

`--scratchpad` must name a folder named `scratchpad` inside a folder named for `CLAUDE_CODE_SESSION_ID`, both as given and once its links are resolved. The check reads folder names only, so it does not prove that the folder is the session's real scratchpad. The cache file name comes from the `RUN_OPTIONS_FILE=` line of `hooks/lib/session-scratchpad.sh`, so the name keeps one definition, and the file keeps its `plan: <slug>` first line and its `key: value` lines, which the hooks and `resolve-models.sh` read with `sed`.

Held keys. The script reads the twelve run option keys from the note, then fills each key the note lacks from the cache, only when the cache's first line is `plan: <planName>`. A bare key counts as absent, except `worker_model`, `verifier_model` and `verifier_effort`, whose blank value means the models file decides. A held value outside the plan-guide vocabulary, as `validate-plan.py` checks it, prints `REFUSED_VALUE`.

- `owed` owes the questions by plan-guide's Reading rule: `stop` while `ceiling` or `tag_merge` is missing, `testing` while `tests` and `e2e` are both missing, else `tests` or `e2e` alone, and `nits`. Only when one of those is owed does it also owe `worker`, `verifier`, and `threads`, else `thread-mode` or `draft-mr` alone. It owes `session` while `session_model` or `session_effort` is missing and an enum question is owed, or under `--session` alone, which only crawl and the lead's worker start pass. Each option writes only the keys still missing, so a held key keeps its value. With no `--plan` it owes the full set, and with no `--scratchpad` it reads no cache. `OWED` prints one item line per question after the status line, `<call> <question id> <option ids>`. Call 1 holds `stop`, `testing`, `tests`, `e2e`, `nits` and `worker`, the second-call questions fill call 1 up to four questions, and the rest go to call 2.
- `write` maps each `--answer <question id>=<option id>` to its key writes and takes each `--set <key>=<value>` as one key write checked against the vocabulary. Without `--partial`, each answer must name an owed question and each `--set` a key an owed question writes, else `NOT_OWED`, and every owed question needs an answer, else `STILL_OWED`, where a question answered through `--set` needs a `--set` for each of its keys still missing. A write to a held key, one that the note or this plan's cache holds with a value or a `worker_model`, `verifier_model` or `verifier_effort` held blank, prints `NOT_OWED`, whatever the form. The plain form writes every key the note lacks, the answers and the keys the cache filled, into the note frontmatter after its last run option key, else before `tags:`, else at the end, in one note write through `note-record.py`'s reader and writer. That reader takes only a note named `plan - <planName>.md` under the notes root whose `plan` key equals `--plan`, and the writer writes nothing when the note changed since the read. It then rewrites the whole cache for the plan, `plan: <planName>` and one line per held key in the twelve keys' order, and prints those lines after the status line. `owed` and `--cache-only` read the note through the same reader. `--cache-only` writes only the cache, for a flow opening, which never writes the note, and its status line names no note key. `--partial` takes any question or key, writes only the note keys and never the cache, for a caller that answers one question alone or hands over a partial set.
- `blank` writes the blank `plan:` cache form for work with no plan note, from the keys `tests`, `ticket`, `ticket_work`, `session_model` and `session_effort`. `ticket` takes a tracker key such as `ABC-123`, `issue-<n>` or `none`, `ticket_work` a lowercase slug, and the other keys the plan-guide vocabulary. A missing or empty cache starts as `plan:`, a given key replaces its line or is appended, and every other line stays. A cache whose first line names a plan prints `PLAN_CACHE` and stays as it is, except for a side fix found during planned work: a call that sets exactly `ticket` and `ticket_work` then leaves the cache as it is, writes those two lines to `<scratchpad>/side-fix-ticket` through a temporary file and a rename, replacing any earlier pair, and prints `SIDE_FIX`. It is the one writer of that file, which the git-safety branch check reads.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

Output: one status line, an outcome code then detail, then any item or cache lines.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `OWED <n> in <calls> calls, the cache filled <keys or no key>` | 0 | `owed`: the item lines follow |
| `NOTHING_OWED the cache filled <keys or no key>` | 0 | `owed`: the flow asks nothing |
| `SIDE_FIX <path>` | 0 | `blank`: the cache names a plan, so the `ticket` and `ticket_work` lines went to the `side-fix-ticket` file at that path |
| `WRITTEN <n> note keys, cache <path>: <keys>` | 0 | `write`: the note keys it names and the cache are written, and the cache lines follow. The partial form prints `cache untouched`, and `blank` prints `WRITTEN cache <path>: <keys>` |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, `--plan` without `--note` or the reverse, or `--cache-only` with `--partial` |
| `ENV <detail>` | 3 | a file beside the script could not load, `session-scratchpad.sh` holds no `RUN_OPTIONS_FILE` line, no vault config, a cache that cannot be read or written, a note lock that cannot be taken safely, a refused note write, or an unexpected error |
| `NOTE_UNREADABLE <detail>` | 10 | the note is missing, is not UTF-8, or has no frontmatter the validator parses |
| `REFUSED_VALUE <detail>` | 11 | a plan that fails the slug rule, a note path outside the notes root, with another file name or whose `plan` key differs, a held or given value outside the plan-guide vocabulary, an empty `--set` value for a key other than `worker_model`, `verifier_model` and `verifier_effort`, an unknown question, option or key, an answer given twice, or an `--answer` or `--set` that is not one `<name>=<value>` line |
| `REFUSED_SCRATCHPAD <detail>` | 12 | `--scratchpad` is not a `scratchpad` folder inside a folder named for the calling session, as given or once its links are resolved |
| `NOT_OWED <detail>` | 13 | `write`: an answer names a question that is not owed, a `--set` key no owed question writes or another write already writes, or a write would change a key the note or this plan's cache holds |
| `STILL_OWED <detail>` | 14 | `write` without `--partial`: an owed question has no answer, and nothing is written |
| `PLAN_CACHE <detail>` | 15 | `blank`: the cache names a plan and the call sets more than the two ticket lines, so it stays as it is |
| `NOTE_CHANGED <detail>` | 16 | `write`: the note changed between the read and the write, or another writer held the note's lock past the wait, so nothing was written to it |
| `ENV_OLD <detail>` | 18 | Python below 3.9 |

Guardrails:

- The script writes only the cache in the scratchpad folder named for the caller's session, only run option keys the note lacks, and the note's lock file that `write` without `--cache-only` takes before its read, and the state folder and its `note-locks/` folder when they are missing, as [note-record.py](#note-recordpy) Note lock says. It never changes a key the note holds, `ceiling` and `tag_merge` included, and never writes a key outside the twelve.
- `QUESTIONS` in the script holds every question id and option id, and plan-guide's Question set table holds the same ids in the same order, which `verify.sh` checks. plan-guide keeps the question wording.
- The worker session question is asked of the user only, a plan-guide rule the script cannot enforce, because it cannot know who answered.

Tests: `bash plugins/toolkit/scripts/tests/run-options/run-tests.sh` (146 behavior cases, among them the side fix cases, that run the script for real on a fixture plan note under a scratch vault root folder, with a temporary HOME, Claude config folder and state folder, per-case scratchpads named for a session id, `resolve-models.sh` and session-start's `sed` reading the written cache, and a hand-built two-repo note run from a folder outside any checkout. `verify.sh` also runs it under both bashes).

## run-files.py

Names and checks the plan flow's args and result files and the seat run's return file, and records each execute, seat and plan flow workflow run as a `workflow-run` fact in the state file. Flows read the run through `show`, and `note-record.py record` reads the fact in process to attach a run id, so a fresh session in the same worktree finds a run that a removed session launched. It loads `state.py` and `worktree-fact.py` beside it through `importlib`. [context-state-file.md](context/context-state-file.md) holds the kind, and [ADR 0046](decisions/0046-workflow-run-ids-are-state-facts.md) records the decision.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/run-files.py" path --family <plan-flow|seat> --plan <planName> --scratchpad <dir> --file <args|result|return>
python3 -I "$PLUGIN_ROOT/scripts/run-files.py" check --family <plan-flow|seat> --plan <planName> --scratchpad <dir> --file <args|result|return>
python3 -I "$PLUGIN_ROOT/scripts/run-files.py" record --family <execute|seat|plan-flow> --plan <planName> --scratchpad <dir> --run-id <runId> --script <toolkit:<runner stem>|replay|absolute runner path> [--note-sha <sha256>]
python3 -I "$PLUGIN_ROOT/scripts/run-files.py" clear --family <execute|seat|plan-flow> --plan <planName> --scratchpad <dir>
python3 -I "$PLUGIN_ROOT/scripts/run-files.py" show --family <execute|seat|plan-flow> --plan <planName> [--format json]
python3 -I "$PLUGIN_ROOT/scripts/run-files.py" --outcomes [<subcommand>]
```

`--scratchpad` must name a folder named `scratchpad` inside a folder named for `CLAUDE_CODE_SESSION_ID`, as given and once its links are resolved, as for `run-options.py`. `show` takes no scratchpad, so it reads a run from any session and any folder.

- `path` prints the canonical path of a file in the scratchpad: the `args` or `result` file of family `plan-flow`, or the `return` file of family `seat`. Any other pair prints `REFUSED_VALUE`. The flow writes the content with the Write tool, except the args file, which `plan-note.py args` writes. The `result` file is the fallback path of `plan-note.py fill` and `gate`: the session writes it only when the run summary is missing, lacks a field or belongs to an earlier launch of the same run id.
- `check` reads that file and prints its sha256. An args file must hold one JSON object with every key of `ARGS_REQUIRED` and no key outside `ARGS_REQUIRED` and `ARGS_OPTIONAL`, with each required key a non-empty string and `models` a non-empty object. The two lists hold the keys of `plan-builder.js`'s args message, which `verify.sh` holds equal. A result file must hold one JSON object with a string `planName` and an object `result`. A return file must hold one line that is an absolute path to an existing directory.
- `record` puts one `workflow-run` fact keyed by the family, with the run id, the script and the optional note sha256, and the session from `CLAUDE_CODE_SESSION_ID`. The family's runner is `execute-runner.js` for `execute` and `seat` and `plan-builder.js` for `plan-flow`. The script must be one of three forms. The first is the name form `toolkit:<stem>`, where `<stem>` is the runner name without `.js`. The second is the word `replay`, for an `execute` continuation only. The third is an absolute path on one line, in normal form with no `.` or `..` segment, to a regular file named for the runner, whose real folder is the `workflows` folder of the plugin root the script sits in, the `plugins/toolkit/workflows` folder of the checkout that holds the working directory, or the caller's own scratchpad. A scratchpad copy must hold the bytes of the plugin-root runner. For the third form the fact also stores the file's sha256 as `script_sha`. Any other script prints `REFUSED_SCRIPT` and writes nothing, and a script with a line break prints `REFUSED_VALUE`.
- `clear` withdraws the family's latest fact before a fresh launch, so a later resume can only pick up the newest run. With no fact it prints `NO_RUN`.
- `show` prints the family's latest fact: the run id, the session that recorded it, the note sha256 or `-`, and the script, last because a path can hold spaces. Before it prints the script, it checks the script against the same three forms from its own working directory, with the scratchpad of the session that recorded the fact, and checks that a file still holds the stored `script_sha`. When either check fails, it prints `STALE_SCRIPT` with the run id, the session and the note sha256 and no script. `--format json` prints one object with a `records` list that also holds the state row `id` and `at`, and carries no `script` key on `STALE_SCRIPT`. A flow passes `resumeFromRunId` only for a run whose session is its own, and launches `{name: ...}` for a recorded workflow name.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

Output: one status line, an outcome code then detail, or one JSON object with `--format json` on `show`.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `PATH <path>` | 0 | `path`: the file's canonical path |
| `CHECKED <sha256>` | 0 | `check`: the file passed, with the sha256 of its bytes |
| `RECORDED <family> <runId>` | 0 | `record` wrote the fact |
| `CLEARED <family> <runId>` | 0 | `clear` withdrew the fact of that run |
| `RUN <runId> <session or -> <note sha256 or -> <script>` | 0 | `show`: the family's latest run on this machine |
| `NO_RUN <detail>` | 0 | `show` or `clear`: the plan has no run of that family on this machine |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, or a flag given twice |
| `ENV <detail>` | 3 | a file beside the script could not load, or a file system error in `path` or `check` |
| `REFUSED_VALUE <detail>` | 10 | a family outside its list, a plan that fails the plan name rule, a file the family has none of, a run id that is no token, a note sha that is not 64 lowercase hex characters, or a script with a line break |
| `REFUSED_SCRATCHPAD <detail>` | 11 | `--scratchpad` is not a `scratchpad` folder inside a folder named for the calling session, as given or once its links are resolved |
| `BAD_FILE <detail>` | 12 | `check`: the file does not hold what its kind needs, and the detail names the first fault |
| `NO_FILE <path>` | 13 | `check`: the file does not exist |
| `BUSY <detail>` | 14 | another writer held the state file past the busy bound |
| `STATE_UNREADABLE <detail>` | 15 | a state read or write failed for a reason other than a refusal |
| `STATE_REFUSED <detail>` | 16 | `state.py` refused the write, and the detail carries its code |
| `ENV_OLD <detail>` | 18 | Python below 3.9 or SQLite below 3.35.0, as `state.py` reports it |
| `REFUSED_SCRIPT <detail>` | 19 | `record`: the script is none of the three forms for the family, and nothing was written |
| `STALE_SCRIPT <runId> <session or -> <note sha256 or -> <reason>` | 20 | `show`: the recorded script no longer passes the three forms, or its file changed since the record, so the flow works out the launch afresh |

Guardrails:

- The script writes only `workflow-run` facts, and only from `record` and `clear`. `state.py put` refuses the kind from the command line, so `run-files.py record` is its one writer.
- No guard, grant or permission reads the kind. `verify.sh` keeps `run-files.py` and `workflow-run` out of the merge guard, the grant library and the session scratchpad library, so a prompt-free `record` grants nothing.
- The red-team slice marker and gitlab-mr-review's run file have no plan, so they stay files that their skills name.

Tests: `bash plugins/toolkit/scripts/tests/run-files/run-tests.sh` (67 behavior cases that run the script for real against a temporary state folder, a temporary HOME and scratchpads named for two session ids, among them each accepted script form, a runner outside the three folders, a scratchpad copy changed after its record, real plan flow args files, a fresh session that reads another session's run, and a record and show from the projects root of the several-repos fixture, which takes no repo runner. `verify.sh` also runs it under both bashes).

## plan-naming.py

Holds the ticket and naming rules of `plan-guide` § Run options and § Plan name derivation, so a flow runs them instead of deriving them from prose. plan-flow, plan-guide, crawl's brief name and the git-safety branch check call it, and `plan-note.py` loads it in process. Every subcommand works from flags alone, with no plan note. It loads `state.py`, `validate-plan.py`, `lib/observe.py`, `ship-opening.py` and `worktree-fact.py` beside it through `importlib`. [context-planning-scripts.md](context/context-planning-scripts.md) holds the split between script and judgement.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/plan-naming.py" tracker --repo-root <dir> [--rules-name-prefixes]
python3 -I "$PLUGIN_ROOT/scripts/plan-naming.py" ticket --value '<answer>'
python3 -I "$PLUGIN_ROOT/scripts/plan-naming.py" name --words '<words>' [--ticket '<value>'] [--check-vault --kind plan|brief]
python3 -I "$PLUGIN_ROOT/scripts/plan-naming.py" branch --plan <planName> --type <type> [--ticket '<value>'] [--no-ticket-token <token>] [--given <branch> [--keep-existing --repo-root <dir>]]
python3 -I "$PLUGIN_ROOT/scripts/plan-naming.py" --outcomes [<subcommand>]
```

- `tracker` reads the origin URL of `--repo-root` and `~/.claude/toolkit-trackers.json`, whose keys are `<host>/<path>` or `<host>` and whose values are `github`, `jira` or `none`, a `<host>/<path>` entry winning over a `<host>` entry. With no entry the tracker is `github` for `github.com`, `jira` for another host when `--rules-name-prefixes` is passed and the jira-cli config at `JIRA_CONFIG_FILE`, else its default path, exists, and `none` otherwise. A repo with no origin, or an origin that names no host, reads `none`. A `github` origin whose host or path fails the name rule reads `none` too. The option order is `create,existing,none` on `jira`, `none,existing,create` on `github` and on `jira` without `--rules-name-prefixes`, and `none,existing` on `none`.
- `ticket` normalises an answer: `none` and a Jira key stay as given, an issue number, `#<n>`, `issue <n>` or an issue URL becomes `issue-<n>`, and a Jira browse URL becomes its key.
- `name` lowercases the words, turns spaces, underscores and slashes into hyphens, drops every other character outside `a-z`, `0-9` and `-`, and puts the lowercased ticket in front unless the name already starts with it. With `--check-vault --kind plan` it refuses a name that any `plan - <name>.md` under the notes root already holds, on any date, an evicted cloud copy included. `--kind brief` also counts `brief - <name>.md`. The plan flow checks plans only, because the crawl brief of the same name is expected.
- `branch` applies the one branch rule. With no `--given` it derives `<type>/<ticket>-<slug>`, or `<type>/<slug>` for `none`, with `--no-ticket-token` in the ticket's place when given, where `<slug>` is the plan name without its ticket prefix. A given branch that fails the ref rule becomes `feat/<planName>`. With `--keep-existing`, a branch that exists locally or on origin stays as it is, a repo with no origin remote reads the branch as absent, and an origin that does not answer within 20 seconds or refuses the read gives `ORIGIN_UNREACHABLE` with the branch kept as given, no ticket inserted and git's reason on the `note:` line. Without `--keep-existing`, a given branch that fails the git-safety branch shape becomes `feat/<planName>`. Any other given branch takes the ticket after the type prefix, or has the ticket's case fixed when it already holds it. A derived branch that fails the ref rule also becomes `feat/<planName>`. Every `feat/<planName>` replacement takes the ticket after the type prefix as any other given branch does. Each change prints a `note:` line.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

Reads and writes. The script writes nothing. It runs only `git remote get-url`, `git rev-parse --verify` and `git check-ref-format --branch`, through the read lists in `lib/observe.py`, and `git ls-remote` on the URL `git remote get-url origin` prints, from outside the repo with the same environment as those reads, so the repo's own git config runs no command during the origin read. It strips any user or token part of the origin URL before it parses it or prints git's reason. The ref rule is `worktree-fact.py`'s own `ref_ok`, so the branch the script prints passes the check that the worktree readying applies. `name --check-vault` walks the whole notes root once.

Output: one status line, an outcome code then detail, then any `note:` lines.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `TRACKER <tracker> <host/path or -> options <ids>` | 0 | `tracker`: the tracker, the GitHub `<host>/<path>` or `-`, and the option ids in the order to ask them |
| `TICKET <value>` | 0 | `ticket`: the value to record |
| `NAME <name>` | 0 | `name`: the plan or brief name, free in the vault when `--check-vault` was given |
| `BRANCH <branch>` | 0 | `branch`: the derived branch, or the given branch with the ticket in place |
| `BRANCH_KEPT <branch>` | 0 | `branch --keep-existing`: the given branch exists locally or on origin, so it stays as it is |
| `BRANCH_REPLACED <branch>` | 0 | `branch`: the given or derived branch failed the ref rule or the branch shape, so it is `feat/<planName>` with the ticket after the type prefix |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, `--check-vault` without `--kind` or the reverse, or `--keep-existing` without `--repo-root` and `--given` |
| `ENV <detail>` | 3 | a file beside the script could not load, or a file system error |
| `ORIGIN_UNREACHABLE <branch>` | 10 | `branch --keep-existing`: origin did not answer or refused the read, so the branch is kept as given with no ticket inserted, which never reads as a missing branch |
| `GIT_FAILED <detail>` | 11 | a git read failed with an exit code its outcome cannot judge |
| `REFUSED_VALUE <detail>` | 12 | a ticket answer that is none of the read forms, words that give no plan name, a plan that fails the slug rule, a type that is not lowercase letters, a no-ticket token that is not letters and digits joined by single hyphens, or a plan, type and ticket that give no branch passing the ref rule |
| `TAKEN <name> <path>` | 13 | `name --check-vault`: the note at that path under the notes root already holds the name |
| `VAULT_UNREADABLE <detail>` | 14 | `name --check-vault`: no vault config, no `vault_path` and `root_folder`, a notes root that is no folder, or a folder the walk cannot read |
| `ENV_OLD <detail>` | 18 | Python below 3.9 |

Tests: `bash plugins/toolkit/scripts/tests/plan-naming/run-tests.sh` (73 behavior cases that run the script for real under a temporary HOME, against a scratch vault, temporary work repos and a local bare repository as origin, so no case needs the network, among them the vault-wide TAKEN check across dates, an unreachable origin that makes no insertion, a repo-local upload-pack command the origin read never runs, a plan, type or no-ticket token that ends in a line break, the full `--outcomes` list with each code's exit, and every printed branch passing `git check-ref-format --branch`. `verify.sh` also runs it under both bashes and holds a floor of 73 on its pass count).

## plan-note.py

Builds the plan flow's args file, creates plan notes and wayfinder child stubs, fills a plan note from a plan-builder result, and prints the gate verdict. plan-flow sections 4, 5 and 6 and wayfinder section 5 call it. It loads `state.py`, `validate-plan.py`, `validate-brief.py`, `lib/observe.py`, `ship-opening.py`, `worktree-fact.py`, `note-record.py`, `run-files.py`, `run-options.py`, `run-checkpoint.py` and `plan-naming.py` beside it through `importlib`. [context-planning-scripts.md](context/context-planning-scripts.md) holds the design.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/plan-note.py" args --scratchpad <dir> --plan <planName> --repo-root <dir> --repo-name <name> (--brief-note '<brief note path>' | --brief-file <file>) --recall-file <file> --ticket '<value>' --type <type> --worker-model <model> --verifier-model <model> --verifier-effort <level> [--note '<plan note path>' [--crawl-sections]] [--evidence-file <file>] [--no-ticket-token <token>] [--approve-if '<goal>'] [--max-rounds <n>] [--e2e-required] [--skip-discovery]
python3 -I "$PLUGIN_ROOT/scripts/plan-note.py" args --scratchpad <dir> --plan <planName> --add-grill --grill-file <file>
python3 -I "$PLUGIN_ROOT/scripts/plan-note.py" new --repo <name> --plan <planName> [--date <YYYY-MM-DD>] [--ticket '<value>'] [--parent-note '<parent note path>' [--first-child]] [--scratchpad <dir> [--objective-file <file>] [--context-file <file>] [--assumptions-file <file>]]
python3 -I "$PLUGIN_ROOT/scripts/plan-note.py" fill --note '<plan note path>' --scratchpad <dir> --args <args file> (--run <runId> | --result <result file>) --repo-root <dir> [--ticket '<value>'] [--no-ticket-token <token>]
python3 -I "$PLUGIN_ROOT/scripts/plan-note.py" gate --note '<plan note path>' --scratchpad <dir> --args <args file> (--run <runId> | --result <result file>)
python3 -I "$PLUGIN_ROOT/scripts/plan-note.py" --outcomes [<subcommand>]
```

`--scratchpad` must name a folder named `scratchpad` inside a folder named for `CLAUDE_CODE_SESSION_ID`, as given and once its links are resolved, as for `run-files.py`.

- `args` writes the plan flow's args file at the path `run-files.py path --family plan-flow --file args` names. The `brief` is the brief note's text above the lead's notes, or the brief file, followed by the ticket and branch line from `plan-naming.py`'s branch rule and, with `--e2e-required`, the end-to-end line. `knownEvidence` joins the evidence file, with `--crawl-sections` the crawl line and the note's Current Context, Assumptions and Open Questions, the parent note's `Agreed in the grill check:` block, and the block of the one expedition work note beside the note. `models` comes from the plugin's own `resolve-models.sh` run as a child process, never a copy inside `--repo-root`. The status line names the launch path: the repo's own `plugins/toolkit/workflows/plan-builder.js` when present, else the `toolkit:plan-builder` name with the plugin-root path as fallback. `--add-grill` reads the args file back and sets `grill` to the grill file's block, which must open with `Agreed in the grill:`, followed by the three fixed lines the script holds.
- `new` creates a note with the full plan frontmatter, `status: planning`, the given ticket or a blank one, and every required heading. With no `--parent-note` it creates the plan folder from the vault config's `plan_folder_template`. With `--parent-note` it writes the stub in the parent's folder with `parent: <parent plan>` and a copy of each run option key the parent holds with a value, refuses a ticket equal to the parent's, and with `--first-child` opens Current Context with the fixed first-child line only when the parent holds the grill check block. Section text from the `--*-file` flags is rendered as `fill` renders it, and each rendering notice prints as a `note:` line after `CREATED`. It refuses a plan name that any `plan - <planName>.md` under the notes root holds, on any date, and a file at the destination.
- `fill` maps each result section to its heading by `SECTIONS`, the table `plan-builder.js` holds, and adds the args file's grill block to Current Context when the planner's text lacks it. It writes the ticket to a blank `ticket`, refuses a ticket that differs from the one the note holds, derives `branch` by `plan-naming.py`'s branch rule, where a `branch` the note holds wins over the result's and takes the existing-branch skip, and fills a blank `related_topics` with the cleaned topics. It appends the tripwire lines to Validation Steps and the walk-away, open objection and non-material cold objection lines to Risks, each marked when the critique is stale. It sets `status: planning` and `updated`, and writes the note in one atomic write. It refuses a note that lacks a required heading, holds one twice or already holds Implementation Steps text other than template lines, which are blank, `TBD`, `TODO` or `...` lines, each with an optional list marker, and HTML comments.
- `gate` passes only when `approveIf.meets` is true and `blocked`, `incomplete` and `discovery.uncovered` are empty, prints `GATE_APPROVE` and writes nothing. In every other case, `approveIf: null` included, it prints `GATE_REVIEW` with the failed conditions and sets a `planning` note to `status: review`. Both print a report block of the final and cold verdicts, the blocked, incomplete and uncovered items and, when the goal was not met, the judge's reasons and unmet goals.
- `--outcomes` prints one `<subcommand> <CODE> <exit>` line per code each subcommand can print.

Reads and writes. `fill` and `gate` read the plan-builder result from the run summary the workflow runtime writes when a run ends, under the projects root that `state.py` `projects_dir()` resolves, with `--run` set to the run id `run-files.py show --family plan-flow` prints. The run id must be the latest plan flow run recorded for the plan. A path-shape check takes only `<slug>/<session>/workflows/<runId>.json` under that root, and a freshness check refuses a summary from another launch of the same run id. With `--result` they read the fallback file instead, which the session writes to the path `run-files.py path --family plan-flow --file result` names. On both paths the result must belong to the note's plan: the args file must name the plan, the summary's recorded args must equal the args file, and the fallback file's `planName` must equal the note's plan. Each reason a summary was not used has its own code. The script writes the args file only in the caller's scratchpad, through a temporary file and `os.replace`, and writes notes only through `note-record.py`'s note write and `vault-fs.sh mv`, `new` in create mode. `new`, `fill` and `gate` take the note's lock first, as [note-record.py](#note-recordpy) Note lock says. `fill` can hold the note's lock for the length of its remote branch query, so a writer that waits past the bound meanwhile stops with the retryable `NOTE_CHANGED`. It takes note paths only under the notes root's `Projects` folder and file paths only in the caller's scratchpad. `fill` and `gate` refuse a note whose status is not `planning` or `review`, and `gate` writes only `status: review` and `updated`. No subcommand writes `status: approved`, an approved date or `approved_by`. Every frontmatter value `new` and `fill` write passes the frontmatter value check: one line of plain text with no control character that does not start with a YAML indicator and holds no `: ` or ` #` and does not end with `:`. A related topic that fails it is dropped with a notice, and any other value that fails it refuses the call. `fill` checks the rendered note against `validate-plan.py`'s frontmatter, heading, run option and Covers checks before it writes. Rendering keeps every fenced line and every `# ` line verbatim, demotes an unfenced `## ` line to `### ` and closes a fence left open, each with a notice, because a `## ` line would end the section early. `fill` builds no command line from result text.

Output: one status line, an outcome code then detail, then any `note:` lines or report lines.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `WRITTEN <path> sha256 <hex> launch <launch path>` | 0 | `args`: the args file is written, with the sha256 of its bytes and the launch path |
| `CREATED <path>` | 0 | `new`: the note is created |
| `FILLED <path> branch <branch> notices <notices or none>` | 0 | `fill`: the note is written, with the branch and each notice, such as `ticket written`, `ticket inserted`, `branch replaced`, `origin unreachable, branch kept without ticket`, `topics cleaned`, `topic dropped`, `grill block appended`, `heading demoted` and `fence closed` |
| `GATE_APPROVE` | 0 | `gate`: every gate condition holds and the note is unchanged |
| `GATE_REVIEW <failed conditions>` | 0 | `gate`: a condition failed, and the note is at `status: review` |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, or a flag combination the subcommand does not take |
| `ENV <detail>` | 3 | a file beside the script could not load, a git error during `fill`'s branch rule, a note lock that cannot be taken safely, `new` waiting past the bound on the plan name's or the note's lock, a refused `vault-fs.sh mv`, or a file system error |
| `ARGS_MISSING <detail>` | 10 | `args`: a required flag is missing, or `--add-grill` finds no args file |
| `NOTE_UNREADABLE <detail>` | 11 | the note, a brief, an input file, the args file that `--add-grill` reads back or a work note beside the note cannot be read, or two work notes sit beside it |
| `MODELS_FAILED <detail>` | 12 | `args`: `resolve-models.sh` failed or printed no agents object |
| `REFUSED_VALUE <detail>` | 13 | a value that fails its rule or the frontmatter value check, a `--run` that is no run id or not the latest recorded plan flow run, or a child ticket equal to the parent's |
| `REFUSED_SCRATCHPAD <detail>` | 14 | `--scratchpad` is not a `scratchpad` folder inside a folder named for the calling session |
| `REFUSED_PATH <detail>` | 15 | a note path outside the notes root's `Projects` folder or a file path outside the scratchpad |
| `TAKEN <planName> <path>` | 16 | `new`: a note under the notes root already holds the plan name |
| `NOTE_EXISTS <detail>` | 17 | `new`: a file sits at the destination |
| `ENV_OLD <detail>` | 18 | Python below 3.9 or SQLite below 3.35.0 |
| `PARENT_UNREADABLE <detail>` | 19 | `new`: the parent note cannot be read |
| `VAULT_UNREADABLE <detail>` | 20 | `new`: the vault config, its plan folder template or the notes root cannot be read |
| `SUMMARY_REFUSED <detail>` | 21 | `fill`, `gate`: the summary names another run: a script other than `plan-builder.js`, two summaries with the id, a path outside the layout, a file over 16 MiB, or a status other than `completed` on a summary of this launch |
| `RESULT_UNREADABLE <detail>` | 22 | `fill`, `gate`: the args file or the fallback file does not parse or lacks a field |
| `PLAN_MISMATCH <detail>` | 23 | `fill`, `gate`: the args file or the fallback file names another plan |
| `TICKET_DIFFERS <detail>` | 24 | `fill`: the note holds another ticket |
| `REFUSED_STATUS <detail>` | 25 | `fill`, `gate`: the note's status is not `planning` or `review` |
| `REFUSED_NOTE <detail>` | 26 | `fill`: the note lacks a required heading, holds one twice or already holds Implementation Steps text other than template lines |
| `RENDER_INVALID <detail>` | 27 | `fill`: the rendered note fails a plan check, or a section still ends inside a fence |
| `NOTE_CHANGED <detail>` | 28 | `fill`, `gate`: the note changed between the read and the write, or another writer held the note's lock past the wait, so nothing was written to it |
| `SUMMARY_MISSING <detail>` | 29 | `fill`, `gate`: no run summary of the run id exists yet, or no launch is recorded for the plan |
| `SUMMARY_SHAPE <detail>` | 30 | `fill`, `gate`: the summary is not a JSON object, or lacks `scriptPath`, `args`, `timestamp`, `result` or a result field the subcommand reads |
| `SUMMARY_STALE <detail>` | 31 | `fill`, `gate`: the summary belongs to an earlier launch of the same run id, a discovery run included |

Each refusal writes nothing. On `SUMMARY_MISSING`, `SUMMARY_SHAPE` or `SUMMARY_STALE`, the plan flow runs the same call once more after a short wait, then writes the fallback file and runs the call with `--result`.

Tests: `bash plugins/toolkit/scripts/tests/plan-note/run-tests.sh` (288 behavior cases that run the script for real under a temporary HOME, against a scratch vault, a temporary state folder, fixture run summaries under a temporary projects root, temporary work repos and a local bare repository as origin, so no case needs the network. They cover an all-clean result that never yields an approved note, each summary refusal and fallback, the stale summary and resumed launch cases, plan name mismatches, status, path, frontmatter injection, fence, render, ticket, origin, projects root, grill and heading cases, an input file that cannot be read, the full `--outcomes` list with each code's exit, and a resolve-models.sh inside `--repo-root` that `args` never runs. `verify.sh` also runs it under both bashes and holds a floor of 288 on its pass count).

## worktree-fact.py

Readies a plan's worktree, records the worktree fact of the session that readied it, and prints the folder a re-entry or a ship worker starts in. `ready` runs the read-only checks for `plan-guide` § Readying the worktree, which crawl's straight to execute hand-off follows, and for execute-flow sections 1 and 2a. The `plan-guide` Closing step runs `ready --for close` in place of those checks. The session that readied the worktree runs `record`: the lead on the worker path, or a session that is not a worker on the run-here path. A worker reads its lead's fact through `of --lead`, a session reads its own through `of --scratchpad`, and `worker-spawn.sh` runs `of` before it starts a ship worker that takes no `--main`. On a several-repos note the lead readies and records each top-level repo and each external module with `--repo`, and records each nested module's checkout with `record --module` after the execute report. The merge guard reads the granting lead's fact for the folder of its `cd` form through `of --exact --path`. [ADR 0043](decisions/0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md) records the ship spawn decision, and [ADR 0050](decisions/0050-the-worktree-fact-is-the-one-source-of-the-plan-worktree.md) the facts as the one source of a plan's worktrees.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" ready --for lead --note <plan note> [--path <worktree>] [--vault-root <dir>] [--cwd <dir>] [--detached] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" ready --for lead --note <plan note> --cwd <projects root> --repo <name> [--vault-root <dir>] [--detached] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" ready --for close --note <plan note> [--path <worktree>] [--vault-root <dir>] [--cwd <dir>] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" ready --for run --run fresh|rerun [--self <session id>]... --note <plan note> [--path <worktree>] [--vault-root <dir>] [--cwd <dir>] [--detached] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" record --scratchpad <dir> --plan <planName> --path <worktree> --branch <branch> [--detached] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" record --scratchpad <dir> --plan <planName> --module <package> --within <project worktree> --path <module checkout> --branch <branch> [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" of --scratchpad <dir> --plan <planName> --note <plan note> [--cwd <dir>] [--repo <name>] [--exact] [--detached] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" of --lead <lead id> --plan <planName> --note <plan note> [--cwd <dir>] [--repo <name>] [--exact] [--detached] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" of --lead <lead id> --exact --plan <planName> --note <plan note> --path <checkout> [--format json]
python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" --outcomes [<subcommand>]
```

`record` and `of --scratchpad` run only in the session whose scratchpad `--scratchpad` names: a folder named `scratchpad` inside a folder named for that session's full id, which `CLAUDE_CODE_SESSION_ID` must equal. `of --lead` takes the full session id of the lead that a worker's first prompt carries. `ready` reads only and takes no session.

- `ready` reads the note. On a one-repo note it runs from the main checkout of the note's `repo`, the current folder or `--cwd`. On a several-repos note it needs `--repo <name>`, else `SEVERAL`, and takes it only under `--for lead`: `--cwd` or the current folder is the projects root, and `<name>` is a top-level repo of the note or the package of an external module, whose main checkout is the module's own checkout that the project's `Module checkout path:` line names. A nested module has no worktree of its own, so naming one gives `USAGE`. That repo's branch comes from the repo set, and the note's `base_branch` binds only the note's own `repo`, so every other repo takes its own `Base branch:` line, else its default branch. Before it prints any line it refuses, with `REFUSED_PATH`, a note `plan` that cannot name a worktree folder and a worktree path, `<main>/.claude/worktrees/<planName>` or `--path`, that is not one folder under that `.claude/worktrees` or that holds a quote, a backslash or a line break, and, with `BAD_REF`, a note branch or base branch that fails the ref-name rule. It prints `default:`, `base:` and `install:` records, and under `--for run` the `seat:`, `dirty:` and `holder:` records of `seat-check.sh` run with each `--self`. When that check fails or passes its time bound, it prints `seat: error`, `dirty: unknown` and an `error:` record with the cause, and the readying table keeps the run in the main checkout with `MAIN`. With no `--path`, when `<main>/.claude/worktrees/<planName>` is missing and a linked worktree under that `.claude/worktrees` holds the note's non-blank `branch`, that worktree is the folder, because execute-flow section 1 adopts a worktree on the plan's branch under another folder name. An existing folder that passes the ownership rule prints `REUSE <path>` and a `branch:` record. Under `--for run` with no folder, the readying table picks `MAIN`, a new worktree or `HELD_DIRTY` from the seat, the dirty count, `--run`, the main checkout's branch, the note's branch, the base branch and the default branch, by the default branch rule that [context-worktree-seat.md](context/context-worktree-seat.md) states. A new worktree prints `ADD <path>`, a `branch:` record and the `run:` lines that make it: a `git worktree add` of a local branch, else a fetch of a branch that only origin holds and `git worktree add --track -b '<branch>' '<worktree>' 'origin/<branch>'`, else a fetch of the base and a cut of the plan's branch from `origin/<base>` with `--no-track`, else, with no origin, a cut from a named base's local branch, or `BAD_REF` when it has none, and with no named base a cut from the main checkout's HEAD only when it sits on `main` or `master`. Before each fetch line it reads `git config --get-all remote.origin.fetch`, and when no line covers the fetched branch `<b>` it prints `git remote set-branches --add origin '<b>'` first, so a single-branch clone can resolve `origin/<b>`. That line adds one branch to that clone's fetch config and nothing else. A line covers `<b>` when, less a leading `+`, it reads `refs/heads/*:refs/remotes/origin/*` or `refs/heads/<b>:refs/remotes/origin/<b>`. A `refs/` line with no destination covers nothing, and a negative `^refs/` line that does not match `refs/heads/<b>` is skipped. A line that is none of these refspecs, or a negative line that matches `refs/heads/<b>`, stops with `FETCH_CONFIG` before any `run:` line, and the user fixes that clone's fetch config by hand. No printed line carries a force refspec. A cut from origin with no named base branch also prints a `warning:` record. Every value enters a `run:` line single-quoted. A git read that passes its time bound prints `READ_FAILED`. A git read that fails prints `READ_FAILED` and never reads as a missing branch, except three reads whose exit code cannot tell a failure from a real no: a failed `symbolic-ref` of `origin/HEAD` reads as unset, which gives `SET_HEAD` when origin exists and no base branch is named, a failed `rev-parse` of the current folder gives `WRONG_REPO`, and a failed `check-ref-format` of a note branch gives `BAD_REF`. `ready` runs none of its `run:` lines: a helper runs them under `mr` or `merge`, the user gets them paste-ready under `none`, and the session runs `record` once the folder exists, with the `branch:` record of the `ready` call right before it.
- The ownership rule takes an existing folder as this plan's when git lists it as a linked worktree of the main checkout on the note's non-blank `branch`, or, on a blank `branch`, when it is `.claude/worktrees/<planName>` on `worktree-<planName>` and the vault root, `--vault-root` or the root that the vault config `topic-recall.py` reads names, holds exactly one `plan - <planName>.md`. It never counts commits. A vault folder the search cannot read gives `NO_VAULT`, because a missed note would change the count.
- `--detached` is for the seat run and the Closing step, which find the plan's worktree with a detached HEAD after a seat run switched the main checkout to the plan's branch. Under it `record`, `of` and the ownership rule take a linked worktree with no branch as on the plan's branch while git shows that branch in the main checkout or in no worktree. The ownership rule also needs the folder to be `.claude/worktrees/<planName>`.
- `--for close` is the Closing step's read. It turns `--detached` on and prints no `run:` or `install:` line. An existing plan folder reads as a lead readying reads it, and a `checkout:` record follows the `branch:` record of its `REUSE` line when git lists the main checkout on the plan's branch. With no folder, a worktree list read and the read of the plan's local branch tip decide the line where a lead readying would add. That tip read is `git show-ref --verify --hash refs/heads/<branch>`, cross-checked with `git for-each-ref`, and followed by `git rev-parse --verify --quiet refs/heads/<branch>` only when show-ref answers that the ref is not valid, as [context-worktree-seat.md](context/context-worktree-seat.md) states. It prints `NO_LINKED_WORKTREE` when git lists no linked worktree on the plan's branch and none under `.claude/worktrees` detached at its tip, and a `checkout:` record follows the `branch:` record when the main checkout holds the branch, so `BRANCH_IN_MAIN` never prints under `--for close`. It refuses with `BRANCH_ELSEWHERE` a linked worktree on the plan's branch outside `.claude/worktrees`, or under another folder name there on a blank-branch note, and with `NOT_OWNED` a detached linked worktree under `.claude/worktrees` that sits at the tip of the plan's local branch. A worktree list read that prints no block for the main checkout gives `READ_FAILED`, as a broken ref of the plan's local branch does under every `--for` value. A detached worktree under another folder name off that tip, or one left after the local branch was deleted, still reads as `NO_LINKED_WORKTREE`. A plan branch with no commit of its own shares its tip with the base, so a worktree of another plan left detached at that commit stops the close with `NOT_OWNED` and is named. Every other code stays a stop for the Closing step.
- The branch inventory follows the lane's records on the `REUSE` and `NO_LINKED_WORKTREE` lanes of `--for close` when the note's `branch` is not blank. The script reads the plan's local branch tip on either lane, so a broken ref of that branch gives `READ_FAILED` on the `REUSE` lane too. It prints `local: <sha>` with the full tip, or `local: absent` when git holds no such local branch and nothing more. With a tip it resolves the base with `git show-ref --verify --hash refs/remotes/origin/<base>`, reads the true count with `git --no-replace-objects rev-list --count '<base sha>..<tip sha>' --` and the newest 50 commits with `git --no-replace-objects log -z --max-count=50 --no-decorate --no-show-signature '--format=%H %s' '<base sha>..<tip sha>' --`, so the log output never grows past 50 entries, and prints `commits: <n> on <branch> that origin/<base> lacks` with the true count, one `commit: <sha> <subject>` line for each of the newest 50, and past 50 `unlisted: 1 commit is not listed` or `unlisted: <k> commits are not listed`. It prints `commits: unread, <reason>` in place of the count and its lines when the base branch is unset, as `the base branch is unset`, when the base branch is the plan's branch, as `the base branch is the plan branch`, when the base read exits non-zero, with its exit and error, which covers a base that origin lacks, when the count read exits non-zero, with its exit and error, or prints no count, when the log read exits non-zero, with its exit and error, when a read passes its time bound, or when the log prints an entry that is no 40 or 64 character sha followed by a space. Both reads name full refs with `--verify`, so a tag or a branch named `refs/heads/<branch>` or `refs/remotes/origin/<base>` never stands in. A `show-ref` sha stands only when `git for-each-ref '--format=%(objectname) %(refname)' <full ref>` exits 0 and prints exactly that sha, one space and the full ref on one line, because on a case-insensitive filesystem a loose ref whose name differs only in case answers `show-ref`. A tip that fails that check gives `READ_FAILED`, and a base that fails it prints `commits: unread, git for-each-ref does not list refs/remotes/origin/<base> alone at the commit git show-ref printed`. In both reads, `--no-replace-objects` keeps a `git replace` ref from shortening the count or changing a subject. A subject is untrusted text: every control, format, bidi, surrogate, private use, unassigned, line separator and paragraph separator character, every variation selector, the two Khmer inherent vowel signs, the combining grapheme joiner and the Hangul filler characters become spaces, each run of whitespace becomes one space with none at either end, and a subject longer than 100 characters is cut to its first 97 characters followed by `...`. A subject left empty prints `commit: <sha>` alone.
- The detached records follow the branch inventory on the `REUSE` lane of `--for close` when git lists the plan worktree as detached, whatever the note's `branch` holds, blank included. The script reads `git rev-parse HEAD` in the worktree, then logs `<base sha>..<head sha>` with the same base read, log, cleaning and caps, and prints `detached: <sha>` with the full HEAD, `detached-commits: <n> at the detached HEAD that origin/<base> lacks` with the true count, one `detached-commit: <sha> <subject>` line for each of the newest 50, and past 50 `detached-unlisted: 1 commit is not listed` or `detached-unlisted: <k> commits are not listed`. Only a HEAD read that fails drops the `detached:` record: it prints `detached-commits: unread, <reason>` alone, where the reason is the exit and error, the time bound, or `git rev-parse HEAD printed no sha`. Every other unread reason prints `detached: <sha>` and then `detached-commits: unread, <reason>`, with the reasons of the branch inventory. No other lane and no other `--for` value prints these records.
- `record` checks the folder with read-only git and records nothing when a check fails. It refuses a worker session, one with a worker entry or a worker transcript, with `WORKER_SESSION`. That refusal is a routing check that stops a misrouted call and no security boundary. The permission prompt on `record` is the boundary. The path must be absolute, normalised, a directory and no symlink, a linked worktree and not a main checkout, a folder under its main checkout's `.claude/worktrees`, and the one worktree where git shows `--branch`. It then writes one `seat-worktree` fact with the plan, the main checkout as the repo and the path as the value's `worktree`, stamped with the session from `CLAUDE_CODE_SESSION_ID`. No setup rule covers `record`, so each call asks the user, and it refuses with `USAGE` an argument that holds a toolkit script path, which a narrower rule's tail could match.
- `record --module <package> --within <project worktree>` records a nested module's checkout, which the lead runs after the execute report names it, and the two options go together. The path must be absolute, normalised, equal to its real path, so it never leaves the project worktree through a link, and under `--within`, else `REFUSED_PATH`. `--within` must be a checkout whose plan worktree fact is the current one for its main checkout, else `NO_FACT`, and that fact must be this session's, else `OTHER_SESSION`. The path must then be the top of its own repo, else `REFUSED_PATH`, on `--branch`, else `WRONG_BRANCH`. It writes one `module-checkout` fact with the project's main checkout as the repo and `package`, `path`, `branch` and `within` as the value. An external module records its own worktree with the plain `record`, after `ready --repo '<package>'`.
- `of` counts the note's `repos` and `modules` entries with no git call, as `ship-opening.py` counts them. On a several-repos note with no `--repo` it prints `ROOT` with `--cwd`, or the current folder, once `ship-opening.py`'s repo check finds that folder is a projects root outside any checkout that holds every repo. Under `--exact` it prints `ROOT` only after every top-level repo and external module holds a current worktree fact, and every nested module a current module checkout fact that names the derived checkout on its branch, each of the exact session and each passing its checks. With `--repo <name>`, a top-level repo or an external module package, it reads that repo's facts as the one-repo read below does and prints `WORKTREE <path>`, `--detached` included. On a one-repo note it reads the plan's `seat-worktree` facts and withdrawals that the lead chain of the `--scratchpad` session or the `--lead` id wrote, with every session that has a worker entry or a worker transcript dropped from that chain, and takes the newest fact. A plain session's chain is itself alone, so a later run-here session that did not ready the worktree reads `NO_FACT`, runs `ready` again and records the reused folder as its own fact. A withdrawal counts only from the session that wrote the fact it withdraws. It accepts that fact only for the repo the note's `repo` key names, by the merge guard's comparison of the main checkout's folder name, and only while its folder is still a linked worktree of that checkout under its `.claude/worktrees` folder, whose git common dir is that checkout's `.git`, and the only worktree that holds the note's `branch`, or `worktree-<planName>` when that key is blank. It then prints `WORKTREE <path>`. With `--exact` the read takes every session's facts and their newest, and prints `OTHER_SESSION` when a session other than the `--lead` or `--scratchpad` session recorded it, so a fact of an earlier session of the same lead chain does not count.
- `of --exact --path <checkout>` is the merge guard's read. It takes no `--repo` and reads no repo set. It looks for a current `seat-worktree` or `module-checkout` fact of the plan, over every main checkout, whose path is `<checkout>`, and prints `OTHER_SESSION` when only another session's fact names it and `NO_FACT` when none does. A worktree fact prints `WORKTREE <checkout>` while git lists that folder as a worktree of its main checkout on a branch. A module checkout fact prints `MODULE <checkout>` while its `within` folder is still that session's current listed worktree fact and the checkout still passes the `record --module` checks. Any other answer prints `STALE`.
- `record` and `of` print `READ_FAILED` when a git read fails or passes its time bound, the 20 second bound of `state.py`'s reads or the script's own 60 second bound.
- A fact is a place name. `record` stamps the session from `CLAUDE_CODE_SESSION_ID`, so the session of a fact is attributed and not proven, and anything that runs under the user's account can write a fact, as it can write the note line a fact replaced. A fact therefore says only where to read. The merge guard's folder bound, the grant, the base rule and the review proof decide a merge.

Output: one status line, an outcome code then detail, then one `<name>: <value>` line per record. With `--format json` the output is one JSON object on one line with `outcome`, `exit` and `detail`, plus `records`, a list of `name` and `value` objects, when the outcome has records.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `RECORDED <path>` | 0 | `record` wrote the fact for that worktree |
| `WORKTREE <path>` | 0 | `of`: the worktree of the chain's fact, or under `--exact` of the session's fact, passed every check, for a one-repo note, one `--repo`, or the `--path` read of a worktree fact |
| `MODULE <path>` | 0 | `of --exact --path`: a current module checkout fact of the session names the path and passes its checks |
| `ROOT <path>` | 0 | `of`: a several-repos note read with no `--repo`, so the ship worker starts in that projects root, after every fact check under `--exact` |
| `REUSE <path>` | 0 | `ready`: the plan's worktree exists and passes the ownership rule, and under `--for close` a `checkout:` record follows when the main checkout holds the plan's branch, then the `local:`, `commits:`, `commit:` and `unlisted:` records of the branch inventory when the note's `branch` is not blank, then the `detached:`, `detached-commits:`, `detached-commit:` and `detached-unlisted:` records when git lists the worktree as detached |
| `ADD <path>` | 0 | `ready`: no folder exists, and the `run:` records make it |
| `NO_LINKED_WORKTREE <path>` | 0 | `ready --for close`: `<path>` is the plan folder or the `--path` folder, which does not exist, git lists no linked worktree on the plan's branch and none under `.claude/worktrees` detached at its tip, a `checkout:` record follows when the main checkout holds the branch, then the `local:`, `commits:`, `commit:` and `unlisted:` records of the branch inventory when the note's `branch` is not blank, and no `run:` line follows |
| `MAIN <path>` | 0 | `ready --for run`: the readying table keeps the run in the main checkout |
| `USAGE <detail>` | 2 | a bad option or value, a plan name or branch that fails its rule, an unreadable note, a `record` argument that holds a toolkit script path, a `--run` or `--self` without `--for run`, a main checkout path that cannot enter a command line, `--repo` on a one-repo note, under a `--for` other than `lead`, or naming a nested module or no repo of the note, `--module` without `--within` or with a value that is no package name, or `--path` without `--exact` or with `--repo` |
| `ENV <detail>` | 3 | a file beside the script could not load, or a file system or git error |
| `REFUSED_PATH <detail>` | 10 | `record`: the path failed the folder check that the first word names, and under `--module` the checkout lies outside `--within` by its real path or is not the top of its own repo. `ready`: the plan name or the worktree path cannot name a worktree folder |
| `WRONG_BRANCH <branch>: <detail>` | 11 | `record`: git shows the branch in another worktree, in none, or in more than one, or under `--module` the checkout sits on another branch |
| `NOTLEAD <detail>` | 12 | `CLAUDE_CODE_SESSION_ID` is unset or is not the session that `--scratchpad` names |
| `BUSY <detail>` | 13 | another writer held the state file past the busy bound |
| `NO_FACT <plan>: <detail>` | 14 | `of`: no fact of the chain, or under `--exact` of the session, stands for the plan, for a repo or for a nested module, its main checkout is not the note's repo, or no fact names the `--path` checkout. `record --module`: `--within` is no checkout or not the plan's current worktree fact |
| `STALE <detail>` | 15 | `of`: the fact's worktree no longer passes a check, a module checkout fact no longer names the derived checkout or its project worktree, the note lacks its `repo` key, or the chain's facts name more than one main checkout |
| `WRONG_PLACE <detail>` | 16 | `of` on a several-repos note: the folder is no projects root that holds every repo |
| `ENV_OLD <detail>` | 18 | Python below 3.9 or SQLite below 3.35.0 |
| `NEEDS_SETUP <detail>` | 19 | the state file needs `/toolkit:setup`, as `state.py` reports it |
| `CHAIN_BROKEN <detail>` | 20 | `of`: the lead chain loops or runs past 32 links |
| `WORKER_SESSION <detail>` | 21 | `record`: a worker session ran it, and nothing was recorded |
| `IN_WORKTREE <main>` | 22 | `ready`: the call ran in a linked worktree, and the detail names its main checkout |
| `NOT_OWNED <detail>` | 23 | `ready`: the folder is no linked worktree of the main checkout, holds another branch or none, holds none under `--detached` while git shows the note's branch in more than one worktree, or no plan note under the vault root is named for the plan |
| `BRANCH_IN_MAIN <detail>` | 24 | `ready`: the main checkout sits on the note's branch, with a `run:` line that switches it to the base branch, else to a local `main` or `master`, and no `run:` line when none is known |
| `BRANCH_ELSEWHERE <detail>` | 25 | `ready`: a worktree outside the main checkout's `.claude/worktrees` holds the note's branch, or under `--for close` on a blank-branch note a worktree under another folder name there holds the plan's branch, and a `worktree:` record names that worktree |
| `BAD_REF <detail>` | 26 | `ready`: the note's branch or the base branch is no safe branch name |
| `SET_HEAD <detail>` | 27 | `ready`: origin exists, `origin/HEAD` is not set and no base branch is named, with the `run:` line `git remote set-head origin --auto` |
| `NO_START <detail>` | 28 | `ready`: the repo has no origin and its main checkout sits on a branch other than `main` or `master` |
| `MANY_PLANS <detail>` | 29 | `ready`: more than one plan note under the vault root is named for the plan |
| `HELD_DIRTY <detail>` | 30 | `ready --for run --run rerun`: another session holds the seat and the main checkout is dirty |
| `SEVERAL <detail>` | 31 | `ready`: a several-repos note with no `--repo` |
| `WRONG_REPO <detail>` | 32 | `ready`: the folder is no checkout, its main checkout is not the note's repo, the `--repo` checkout is no main checkout, or the folder is no projects root of the note |
| `NO_VAULT <detail>` | 33 | `ready`: the ownership check of a blank-branch folder cannot read the vault config, its root is no folder, or a folder under the root cannot be read |
| `READ_FAILED <detail>` | 34 | `record` and `of`: a git read, its own or the one `state.py` makes to resolve a main checkout, failed or passed its time bound, and nothing was recorded. `ready`: a git read exited with a code its outcome cannot judge, passed its time bound, or fell outside the read list, a `remote get-url` exit other than 0 or 2 included, under every `--for` value a broken or unreadable ref of a local branch the script reads, the plan's branch or the local `main` or `master` it checks for the `BRANCH_IN_MAIN` switch line, a local branch whose `show-ref` sha `git for-each-ref` does not list alone, and under `--for close` a worktree list that prints no block for the main checkout |
| `FETCH_CONFIG <detail>` | 35 | `ready`: a `remote.origin.fetch` line of the clone is no refspec that `ready` reads, or a negative refspec excludes the fetched branch |
| `OTHER_SESSION <detail>` | 36 | `of --exact`: a session other than the caller's recorded the current fact. `record --module`: another session recorded the `--within` worktree fact |

`worker-spawn.sh` prints `NOWORKTREE` for `NO_FACT`, `STALEWORKTREE` for `STALE`, `CWDDIFFERS` for a passed `--cwd` that differs from `WORKTREE`, `NOTROOT` for `WRONG_PLACE`, `REREADY` for `OTHER_SESSION` and `READFAILED` for `READ_FAILED`, each with exit 19.

Tests: `bash plugins/toolkit/scripts/tests/worktree-fact/run-tests.sh` (246 behavior cases that run the script for real against temporary git repos with linked worktrees and a bare origin, a temporary state folder and vault, worker entries and succession links written through `state.py`, and the several-repos fixture, among them every `ready` outcome, the refusal of unsafe plan names, branches and paths before any `run:` line, the `--detached` reads, the `--for close` reads with their branch inventory and detached records, the `--repo`, `--exact` and `--path` reads, `record --module`, the fetch rule, and the `WORKER_SESSION` refusal. `verify.sh` also runs it under both bashes).

## direct-steps.py

Records the steps and changed files of a straight to execute plan note as state file facts, and prints where the steps stand from those facts alone. `execution-guide` § Straight to execute runs it for each step, and execute-flow section 11c runs `put` for each step deferred to the seat that passed, and `put --reopen` when a deferred step came back fail. It loads `state.py`, `validate-plan.py`, `note-record.py` and `worktree-fact.py` beside it through `importlib`. [context-state-file.md](context/context-state-file.md) holds the two kinds and the dual-write row, and [context-note-line-kinds.md](context/context-note-line-kinds.md) the note lines it writes.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/direct-steps.py" put --note '<plan note path>' --plan <planName> --scratchpad <scratchpad> --step <step> --state done|skipped|later|deferred [--e2e-skip]
python3 -I "$PLUGIN_ROOT/scripts/direct-steps.py" put --note '<plan note path>' --plan <planName> --scratchpad <scratchpad> --paths
python3 -I "$PLUGIN_ROOT/scripts/direct-steps.py" put --note '<plan note path>' --plan <planName> --scratchpad <scratchpad> --reopen
python3 -I "$PLUGIN_ROOT/scripts/direct-steps.py" read --note '<plan note path>' --plan <planName> [--scratchpad <scratchpad> --capture [--since-reopen]]
python3 -I "$PLUGIN_ROOT/scripts/direct-steps.py" ship-question --note '<plan note path>' --plan <planName>
python3 -I "$PLUGIN_ROOT/scripts/direct-steps.py" --outcomes [<subcommand>]
```

The steps are `build`, `tests`, `red team`, `check`, `docs` and `remember`, in that order, from `DIRECT_STEPS` in `state.py`.

The note. Every subcommand reads the note through `note-record.py`'s reader, so the note must be a file named `plan - <planName>.md` under the notes root whose `plan` key equals `--plan`. Each then refuses with `REFUSED_NOTE` a note whose `route` is not `execute`, because the older `direct-drive` and `direct-chain` values finish on the older version, a note whose `status` is not `in-progress`, a several-repos note, because the route builds one repo, and a note started on an older toolkit version, whose detail says to finish it on that version or start the work again through crawl as a new plan note. `put` takes the note's lock before its first read, as [note-record.py](#note-recordpy) Note lock says.

- `put --step <step> --state <state>` records one step. `done`, `skipped` and `later` take the evidence or the user's words from `<scratchpad>/direct-step-text-<planName>.md`, which must hold one non-empty line with no control character and no status block marker. `deferred` takes only `tests` or `check` and no text. `--e2e-skip` goes only with `--step check --state skipped` and records `e2e: skip` as the text. A skipped step writes a `Step skipped:` line, a skipped `remember` also writes a `Remember: skipped by the user:` line with the words, and a deferred step writes `Validation deferred: <step> (needs the seat)`. `done` and `later` write no note line.
- `put --paths` records one `direct-changed-path` fact per line of `<scratchpad>/direct-step-paths-<planName>.md`. Each line must be a repo-relative path with no empty or `..` part, outside `.claude/worktrees/`.
- `put --reopen` writes a `reopened` fact for `build` whatever its state, and for each of `tests`, `red team` and `docs` whose latest state is `done` or already `reopened`, so the same call run again names the same steps, and writes no note line. A skipped or later step other than `build` keeps its state, and so does a deferred `tests`. Its status line is `WROTE reopened <steps>`, with `build (was skipped)` when the latest state of `build` before any reopen of it was skipped, and ends with `(kept skipped: <steps>)` when any of `tests`, `red team` and `docs` was skipped. It keeps every refusal of `put`.
- `read` prints the step states from facts only: the latest `direct-step` fact per step is its state, `reopened` reads as owed, and a step with no fact is owed. With `--capture` it reads `<scratchpad>/direct-step-capture-<planName>.md`, the capture's paths, and prints `UNRECORDED` with one `unrecorded: <path>` line per path that no `direct-changed-path` fact names. `--since-reopen` counts only the changed-path facts written after the latest `reopened` fact.
- `ship-question` prints the fixed ship question with the note's `ceiling` once every step is done, skipped or deferred to the seat.

Write order. `put` first runs its note writes as a dry run, so a note the writer cannot take writes no line and no fact. For a state with a note line, `put` writes the line with a refreshed Run status block in one note write, then the fact, then refreshes the block in a second note write. A failure between the writes leaves the line and the step owed, so the seat cap holds and no ship question is asked, and its detail says to run the same call again. A rerun appends no second line, because the note writer skips lines already at the end of Plan Changes During Execution. A state with no note line writes the fact, then refreshes the block. A failure after the fact leaves only a stale block.

Scratchpad and session. `--scratchpad` must be a folder named `scratchpad`, not a symlink, inside a folder named for a full session id, which `CLAUDE_CODE_SESSION_ID` must equal when it is set, and each file it reads must be a regular file there and not a symlink. `put` needs `CLAUDE_CODE_SESSION_ID`, because both kinds carry `session: env`, and refuses with `USAGE` an argument that holds a toolkit script path.

Output: one status line, an outcome code then detail, then lines. `read` prints `OWED next <step>`, `LATER next none` or `SETTLED next none`, then `Done: <steps>`, with each skipped step marked `(skipped)`, or `(skipped before the seat fix)` when it is `tests`, `red team` or `docs` and its skip was recorded before the newest `reopened` fact, `Owed: <steps>`, with each later step marked `(later)`, and `Deferred to the seat: <steps>`, each `none` when empty. `ship-question` prints `QUESTION`, the `Done:` line, `Owed: none`, the question and its two reply lines.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `WROTE <what>` | 0 | `put` wrote the facts and the note |
| `OWED next <step>` | 0 | `read`: at least one step is owed, and the detail names the first |
| `LATER next none` | 0 | `read`: no step is owed and at least one is left for later |
| `SETTLED next none` | 0 | `read`: every step is done, skipped or deferred to the seat |
| `QUESTION` | 0 | `ship-question`: the question lines follow |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, or a `put` argument that holds a toolkit script path |
| `ENV <detail>` | 3 | a file beside the script could not load, no vault config, a note lock that cannot be taken safely, a refused `vault-fs.sh mv`, or an unexpected error |
| `NOTE_UNREADABLE <detail>` | 10 | the note is missing, is not UTF-8, or has no frontmatter the validator parses |
| `REFUSED_VALUE <detail>` | 11 | a plan that fails the slug rule, a note path outside the notes root or with another file name, a scratchpad or scratchpad file that breaks its rule, a text file that is not one plain line, a path that breaks the path rule, or a step and state pair the forms above do not take |
| `REFUSED_NOTE <detail>` | 12 | the route, status, several-repos or older version refusal above, a `plan` key that differs from `--plan`, or a note the writer cannot take |
| `STATE_UNREADABLE <detail>` | 13 | the in-process state read failed |
| `STATE_REFUSED <detail>` | 14 | the state location refused the write, also at the note lock's location check, which stops `put` with `STATE_REFUSED REFUSED_LOCATION` before it reads the note or puts a fact, `CLAUDE_CODE_SESSION_ID` is unset, or the put refused the fact, and the detail says when the note line is already written |
| `NOTE_CHANGED <detail>` | 15 | the note changed between the read and the write, or another writer held the note's lock past the wait |
| `STEPS_OWED <detail>` | 16 | `ship-question`: a step is owed or left for later, and the detail is the `Owed:` line |
| `NO_CEILING <detail>` | 17 | `ship-question`: the note's `ceiling` key holds none of `none`, `mr` and `merge` |
| `ENV_OLD <detail>` | 18 | Python below 3.9 or SQLite below 3.35.0 |
| `UNRECORDED <detail>` | 19 | `read --capture`: a captured path has no changed-path fact, and one `unrecorded:` line names each |

Tests: `bash plugins/toolkit/scripts/tests/direct-steps/run-tests.sh` (197 behavior cases that run the script for real on a fixture plan note under a scratch vault, with a temporary HOME, config folder and state folder, among them every `put` refusal, the write order cases, the older version refusal, the reopen rule and a real use chain that ends in `SETTLED` with the note still passing `validate-plan.py`. `verify.sh` also runs it under both bashes and holds a floor on its pass count).

## compact-state.py

Prints the state header of a compact handoff, which `pre-compact` copies to the top of the handoff file. It reads only and writes no file, so the session still writes the handoff itself. It loads `state.py`, `validate-plan.py`, `run-options.py` and `lib/observe.py` beside it through `importlib`.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/compact-state.py" header --scratchpad <scratchpad> --repo <repo root> [--repo <repo root>]... [--note '<plan note path>']
python3 -I "$PLUGIN_ROOT/scripts/compact-state.py" --outcomes [header]
```

Lines: `# Compact handoff`, then for each `--repo` `repo: <name> (<root>)` and `branch: <branch or none>`, or `repo: none` and `branch: none` for a folder with no `.git` entry in it or above it, then `plan note: <path or none>`, with `none` also for `--note -`, the ceiling line, `open:`, and one `- uncommitted: <path>` line per path that git status lists outside `.claude/worktrees/`. The repo name is the main checkout's folder name, and with two or more `--repo` each path starts with its repo name.

Ceiling line: read from the session's run options cache through `run-options.py`. It is `git ceiling: unasked` when the session has no cache, `git ceiling: <ceiling> for plan <planName>` when the cache names a plan, with `<unset>` for a ceiling outside `none`, `mr` and `merge`, and `git ceiling: <unset> for plan <unset>` when it names none.

Cap: the handoff stays under 3,000 bytes, and the header leaves 1,000 bytes for the session's own lines. When one line per path passes the bytes left, the paths group by folder, then by top folder, then into one count line. The `STATE` detail says how many bytes the header used and how many are left.

Git reads: `rev-parse --show-toplevel`, `rev-parse --path-format=absolute --git-common-dir`, `branch --show-current` and `status --porcelain -uall -z`, each through the read list of `lib/observe.py`.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `STATE <detail>` | 0 | the header lines follow |
| `USAGE <detail>` | 2 | a bad option, a scratchpad that is a link or is not the caller's own, a `--repo` that is not a folder, or a `--note` that is not one line |
| `ENV <detail>` | 3 | a file beside the script could not load, a git read failed, also in a folder that holds a `.git` entry in it or above it, or fell outside the read list, or the run options cache could not be read |
| `OVER_CAP <detail>` | 10 | the lines before the path list, or the smallest grouping of the paths, pass the cap |
| `ENV_OLD <detail>` | 18 | Python below 3.9 |

Tests: `bash plugins/toolkit/scripts/tests/compact-state/run-tests.sh` (39 behavior cases that run the script for real against fixture git repos and a scratchpad named for a session, with a temporary HOME and state folder, among them the three ceiling forms, the excluded worktree folder, the grouping under the cap, a several-repos header and a check that nothing is written. `verify.sh` also runs it under both bashes and holds a floor on its pass count).

## read-back.py

Prints the user's own typed turns and answered question forms from the calling session's own transcript, from before its newest compaction, verbatim with their times. A lead runs it after a compaction, when the session-start hook's line names it, so it does not ask the user again for what those words plainly cover. It grants nothing, writes nothing, and no guard reads it. The orchestration Grant bullet says when its output counts, and [ADR 0042](decisions/0042-the-lead-reads-back-the-users-typed-words.md) records the decision.

Invoke, as one plain call with the literal plugin root, because `block-dangerous-commands.sh` denies every other shape:

```bash
python3 -I <plugin root>/scripts/read-back.py --scratchpad '<scratchpad>' [--all] [--limit <n>]
python3 -I <plugin root>/scripts/read-back.py --outcomes
```

The `$PLUGIN_ROOT` form of the other Invoke lines is not that shape. The hook refuses a read-back call with anything set before it or chained, piped or redirected after it, so a lead trims the output with `--limit`, never with `head`.

- `--scratchpad` must name a folder named `scratchpad` inside a folder named for `CLAUDE_CODE_SESSION_ID`, so the script reads only the calling session's own transcript. The plugin root and the scratchpad may each sit inside single quotes.
- It reads only `<Claude config dir>/projects/*/<session id>.jsonl`, where the Claude config dir is `CLAUDE_CONFIG_DIR`, else `~/.claude`, and never `TOOLKIT_PROJECTS_DIR`. It refuses a transcript that reads as a worker's.
- It keeps only main-thread user records of this session that are neither a sidechain nor meta, up to the newest `compact_boundary` record, or every such record with `--all`. `--limit <n>`, default 60, keeps the newest `n` items.
- Only a `typed` item and a `form` item carry the user's word. A `typed` item is a record with `origin.kind` `human` and `promptSource` `typed` or `queued`, with its pasted span replaced by a `[pasted text, <n> lines, not typed by the user]` marker. A pasted span runs from `<pasted_content id="<id>">` to the first `</pasted_content id="<id>">` with the same id, in that exact letter case and spacing. A `form` item is an AskUserQuestion answer, paired by tool use id with the call, whose result holds exactly `questions`, `answers` and `annotations`, and whose call input carried no `answers` of its own. It prints a `question:` and an `answer:` line per answer, verbatim.
- A `slash` item and a `bang` item print a slash command or a `!` input marked with their kind as not counted, and never a slash command's expanded body. A typed-shape record that carries `sessionKind` `bg`, which a prompt that started or resumed the session also carries, prints only as a `prompt` item with the line `[a prompt that started or resumed this session, not counted]` and none of its text.
- A typed-shape record that holds any paste tag, in any letter case, with any spacing, an underscore, a hyphen or nothing between its two words, complete or not, is a `typed` item only if it holds exactly one pasted span and no paste tag is left once that span is masked. Any other such record prints only as a `pasted` item with the line `[a turn whose pasted text cannot be set apart from typed words, not counted]` and none of its text. A turn holding two real pastes is a `pasted` item and never counts.

Output: `READBACK <n> items from <path>`, where the path is the real path of the transcript read, then per item one `item <time> <kind>` line and its text lines, each after `> `, oldest first, and a last `more: <n> older items not printed` line when `--limit` left items out.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `READBACK <n> items from <path>` | 0 | the items follow |
| `NONE no compaction in <path>` | 0 | the transcript holds no compaction, and `--all` was not passed |
| `USAGE <detail>` | 2 | a bad option or value |
| `ENV <detail>` | 3 | a file beside the script could not load, or a file system error |
| `NOTSELF <detail>` | 10 | `CLAUDE_CODE_SESSION_ID` is unset or is not the session that `--scratchpad` names |
| `NOTRANSCRIPT <detail>` | 11 | no transcript of this session under the Claude config dir's projects folder |
| `AMBIGUOUS <detail>` | 12 | two transcripts hold this session id |
| `WORKER <detail>` | 13 | the transcript reads as a worker's |
| `ENV_OLD <detail>` | 18 | Python below 3.9 |

Tests: `bash plugins/toolkit/scripts/tests/read-back/run-tests.sh` (74 behavior cases that run the script for real on the fixture transcripts under `fixtures/`, copied into a temporary Claude config folder per case, on two 600 KB crafted turns that the suite writes at run time and reads under a 5 second CPU time limit, and with the several-repos fixture. `verify.sh` also runs it under both bashes).

## ship-opening.py

The ship flow's opening, which `ship-flow` section 3 runs with the Bash tool in place of reading the host and the tree itself. It reads plan keys from the note frontmatter through `validate-plan.py`'s `parse_frontmatter`, run facts only from the state file through `state.py get`, each top-level repo's root, checked against git, from the newest `seat-worktree` fact of the plan for that main checkout, where a withdrawal counts only from the session that wrote that fact, as `worktree-fact.py of` reads it, on a single-repo note and on a several-repos note alike, module roots by execute-flow section 2b's derivation, checked on a ship ask against the lead's worktree fact of an external module and the module checkout fact of a nested one, and the host per repo. It decides where each repo's ship resumes and prints that with every value later sections of the flow use. [context-ship-flow-constraints.md](context/context-ship-flow-constraints.md) holds the invariants it keeps, and [context-state-file.md](context/context-state-file.md) the fact kinds it reads.

Invoke from the session's working directory, the repo for a one-repo note and the projects root for a several-repos note:

```bash
python3 -I "$PLUGIN_ROOT/scripts/ship-opening.py" open --note '<plan note path>' --ask ship|cleanup [--paths-file '<file>'] [--format json]
python3 -I "$PLUGIN_ROOT/scripts/ship-opening.py" --outcomes [open]
```

- `open` reads one plan note. `--ask ship` is a ship ask and `--ask cleanup` the closing cleanup. `--paths-file` names a file with the staging list, one path per line, which the script splits per repo root by the longest prefix. A named file that does not exist prints `USAGE`, because ship-flow section 3 always writes it, empty when no staging list exists.
- `--outcomes` prints one `open <CODE> <exit>` line per code. The one subcommand keeps a file that names only the script's path, such as the setup allow rule, out of the call-site check.

Order of the checks. The note must parse, its `plan` must pass the slug rule, its `status` must be `in-progress` or `completed`, and its `public_text` must be blank or `strict` written as one text value, never a list, else the script prints `BAD_VALUE`. On a ship ask the gate reads the latest `flow-outcome` fact and checks the route first: an `execute`, `direct-drive` or `direct-chain` note whose fact is not an accepted code prints `CLOSING_OWED`. The gate then routes on the fact alone. No fact prints `FACT_MISSING`. It reads the last `sessions` entry, skipping spawn placeholder entries, only to stop with `SUMMARY_DIFFERS` when that summary begins with a table prefix whose code differs from the fact's, and never routes on the summary. An execute code prints `EXECUTE_OWNS`, and any other code outside the accepted codes, `execute-finished`, `execute-finished-seat-fix`, `direct-finished`, `direct-finished-seat-fix`, `seat-finished`, `ship-stopped-at-commit`, `ship-stopped`, `ship-finished` and `ship-finished-cleanup`, prints `NOT_READY`. The closing cleanup skips the gate. Then, per repo in ship order, the script finds the root and the HEAD, reads the latest `ship-commit` fact as `recordedSha` and that fact's history as `recordCommits`, reads the host and the tree, and derives `startAt` by rules 1 to 5. A merged slice that rule 5 does not reopen prints `ALREADY_MERGED` before the status, worktree and branch checks run. One merged slice never reaches rule 5 on a ship ask: rule 2 compares the remote branch with the root's `HEAD`, so when the recorded worktree is gone, the root falls back to `<main>` and the host kept the remote branch at a sha other than the PR or MR head, or returned no head, the start point is `push`. With the local branch present the worktree check then prints `NO_WORKTREE`. With the local branch also deleted, which is what a normal ship's cleanup leaves, the branch check prints `NO_BRANCH` first. Under `ceiling: merge` the closing cleanup on that note starts at `release` in both cases. On a one-repo `status: completed` note a ship ask on that merged slice stops at `REFUSED_STATUS` before `NO_WORKTREE` or `NO_BRANCH` is reached. A start point other than `release` then takes the branch check, the worktree check and the protected branch check. On a top-level repo with no recorded worktree, no fact on a single-repo note or no line for the repo on a several-repos note, the worktree check runs first, so a plan branch that exists nowhere prints `NO_BRANCH` with a recorded worktree and `NO_WORKTREE` without one.

The start point rules, in the order the opening applies them, of which the closing cleanup applies only rule 5 and prints `NOT_MERGED` when the PR or MR is not merged:

1. When a path of the repo's staging list is dirty, the start point is `commit`.
2. Else, when the remote branch is absent or its sha differs from `HEAD`, the start point is `push`, unless the PR or MR is merged and the remote branch is absent, or sits at the PR or MR head (`headRefOid` on GitHub, the MR's `sha` on GitLab) while the local branch is absent or sits there too, so a commit made after the merge still starts at `push`.
3. Else, when the branch has no open or merged PR or MR, the start point is `mr`.
4. Else, when the PR or MR is open, the start point is `merge`.
5. Else the PR or MR is merged, and the start point is `release` only under `ceiling: merge`, there when the ask is the closing cleanup, when the merge commit lacks its tag or the tag's release entry under `tag_merge: true`, or when its latest post-merge state is `red`, `pending` or `unread`. Otherwise the script prints `ALREADY_MERGED`, which on a several-repos note is that repo's `merged` result, or `NOT_MERGED` on the closing cleanup.

Output: one status line, an outcome code then detail. With `--format json` the output is one JSON object on one line with `outcome`, `exit`, `detail`, `planName`, `several`, `repoName`, `repoRoot`, `flowOutcome` and `records`, plus `handoff` on `HANDOFF_SET_HEAD`. Each record holds `name`, `result`, `root`, `main`, `worktree`, `branch`, `head`, `host`, `repoHeader`, `remotePath`, `defaultBranch`, `baseBranch`, `reviewer`, `reviewComment`, `reviewBot`, `reviewStatuses`, `noCiConfig`, `noPostMergeCi`, `ciScripts`, `template`, `templateText`, `tagTrigger`, `startAt`, `mr`, `mergedSha`, `tagName`, `recordedSha`, `merged`, `stopsAtMr`, `paths`, `dropped`, `stopsAtMrReasons`, `carriedCheck`, `recordCommits` and `publicText`, in that order. `result` is `opened`, `merged` on a several-repos note, or the refusal code of that repo. `stopsAtMrReasons` lists why the record stops at mr: `modules` on the project repo of a note with modules, and `carried-validation` on every record of a ship ask while `validate-plan.py`'s `carried_pending` finds, for any record's name, a `Finding for the PR:` line with no later `Carried fix:` line for its key or a `Carried fix:` line that no carried validation settled. `stopsAtMr` is true when the list is not empty. A `Carried validation: <sha> passed` line settles its own fix and every earlier one, and a failed line settles them only when the user's own `Validation step accepted: <n> (` line follows it for each step it names, so a ruling or any other settle line lifts no cap. On a several-repos note `carried_pending` rebuilds the key of a `<name>: Carried fix:` line with that repo's root prefix, the one the paths split uses, and a name with no root matches no key, so the cap stays on. `carriedCheck` is `{sha, since, status, fixOwed}` from the lines of the record's own name while its latest carried fix is unsettled, else null: `sha` is that fix, `since` the earliest unsettled fix, `status` `failed` when the latest carried validation line for `sha` reads failed and `none` otherwise, and `fixOwed` true while the note holds no `Finding for the PR:` line whose title begins `Carried validation failed on `. The closing cleanup sets no `carried-validation` reason and a null `carriedCheck`. `recordCommits` lists every live `ship-commit` sha for the repo from the fact history, oldest first, less each withdrawn one: a withdrawal row drops the sha of the live row just before it and every earlier row of that sha. The list keeps the newest 50 shas, because the ship runner takes no more, so an older record commit widens no plan path. `publicText` is `strict` on every record when the note's `public_text` key is `strict`, else null. `reviewComment` takes the note's `review_comment` key in place of the `MR review comment:` line for the note's own repo, with the same pattern and GitHub only. A note value that fails the pattern or holds `..`, as the validator's rule says, lands in `dropped`, and the repo's `MR review comment:` line is read in its place. In the text form each record follows the status line as one tab-separated line in that order. On a several-repos note a repo whose `result` is `merged` never blocks another repo, and the top-level code is the first refusal in ship order.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `OPENED <detail>` | 0 | every repo opened or counts as merged, and the detail counts the repos |
| `NOTE_UNREADABLE <detail>` | 10 | the note cannot be read or its frontmatter does not parse |
| `BAD_VALUE <detail>` | 11 | a value from the note, the remote, a `CLAUDE.md` line or git fails its check before any command names it, such as a seat path outside `<main>/.claude/worktrees/`, or git shows the plan branch in more than one worktree |
| `WRONG_PLACE <detail>` | 12 | the working directory is not inside a checkout on a one-repo note, or sits inside a checkout or lacks a repo on a several-repos note |
| `REFUSED_STATUS <detail>` | 13 | the status is not `in-progress` or `completed`, or a `completed` note does not start at `release` |
| `FACT_MISSING <detail>` | 15 | no `flow-outcome` fact for the plan on this machine, and the detail quotes the no-fact sentence `NO_FACT_CAUSES` from `state.py` |
| `EXECUTE_OWNS <detail>` | 17 | the flow outcome belongs to the execute flow |
| `ENV_OLD <detail>` | 18 | Python is below 3.9 |
| `NOT_READY <detail>` | 19 | the flow outcome means the slice is not ready to ship |
| `CLOSING_OWED <detail>` | 20 | an `execute`, `direct-drive` or `direct-chain` note whose latest flow-outcome fact is none of the accepted codes, or which has no fact, so the closing record of `execution-guide` § Straight to execute is owed first. It is never a pass |
| `HANDOFF_SET_HEAD <detail>` | 21 | origin names no default branch, and `handoff` holds the command that sets it |
| `NO_BRANCH <detail>` | 22 | the branch is blank or does not exist |
| `NO_WORKTREE <detail>` | 23 | git shows the plan branch in no worktree, or, on an ask other than the closing cleanup, a single-repo note has no `seat-worktree` fact or a several-repos note has none for the repo |
| `REFUSED_BRANCH <detail>` | 24 | the branch is `main`, `master`, the default branch or the base branch |
| `REFUSED_MODULE <detail>` | 25 | a module checkout is missing, sits on another branch, leaves the project worktree or has an origin that differs from its lock url, or on a ship ask whose start point is not `release` the worktree fact of an external module or the module checkout fact of a nested one is missing or names another folder than the derived checkout |
| `LOCK_UNREADABLE <detail>` | 26 | the project's `composer.lock` is missing or malformed, or names no source url for a module |
| `ALREADY_MERGED <detail>` | 27 | the slice is merged and rule 5 does not reopen it |
| `NOT_MERGED <detail>` | 28 | on the closing cleanup, the PR or MR is not merged or the ceiling is below merge |
| `HOST_READ_FAILED <detail>` | 29 | a remote or host read failed or ran past its 60 second timeout |
| `STATE_UNREADABLE <detail>` | 30 | `state.py get` printed no status line or a code other than `READ` |
| `CALL_REFUSED <detail>` | 31 | a call matched no shape of the read lists |
| `SEAT_DIFFERS <detail>` | 32 | the root is not the worktree git shows on the plan branch, and the detail names both |
| `HELD_OPEN <detail>` | 33 | the note holds a `Finding held:` line that no later settle line closes, and the detail names the held keys |
| `SUMMARY_DIFFERS <detail>` | 34 | the last sessions entry's summary maps to another flow outcome code than the latest fact, and the detail names both codes and the recovery by `note-record.py record` on typed words |
| `USAGE <detail>` | 2 | a bad subcommand, option or option value |
| `ENV <detail>` | 3 | a file beside the script cannot load, a git read the script needs failed, or an unexpected error |

The read lists. `lib/observe.py` holds `READS`, one tuple of argument shapes per tool (`git`, `gh`, `glab` and `state`), and `read()`, the one function that starts a process. A call runs only when its arguments match a shape, with each placeholder slot such as `<branch>`, `<sha>` or `<abs>` checked against its pattern, and no slot admits a leading `-`. Every other call raises `CALL_REFUSED` before it starts. The `gh pr view` shape reads `number,url,state,mergeCommit,headRefOid`, and the `state` list holds the keyed `ship-commit` get both without and with `--history`. git runs as `git -C <dir>` with `--no-pager`, `core.quotePath=false`, `core.fsmonitor=false` and an empty `diff.external`, with every inherited variable that points git at another repository or index dropped (`LOCATION_VARS`, such as `GIT_DIR`, `GIT_WORK_TREE` and `GIT_INDEX_FILE`) and `GIT_OPTIONAL_LOCKS=0` set, and every call has a 60 second timeout. Transport and sign-in variables such as `GIT_SSH_COMMAND` and `GIT_ASKPASS` stay, so git reaches origin as it does in the user's shell. `STATE_GIT_READS` is the second list: the three git calls `state.py` makes on its own to resolve `--repo`. `read()` does not check them at run time, and a suite case holds the child's logged git calls to that list. `read()` marks the opening's own git, `gh` and `glab` calls with `TOOLKIT_READ_CALLER=opening` and clears it for the `state.py` child, so the suite holds each caller to its own list. The marker grants nothing.

`lib/observe.py` also holds `CI_PATHS`, the seat path rule, the worktree observation from `git worktree list --porcelain` and execute-flow section 2b's module derivation, so the execute side can call the same functions.

`COPY_SET` in the script names the nine files that must work after the ship runner's cleanup removes the plan's worktree: `scripts/state.py`, `scripts/validate-plan.py`, `scripts/ship-opening.py`, `scripts/lib/observe.py`, `hooks/lib/vault-config.sh`, `skills/plan-guide/SKILL.md`, `scripts/vault-fs.sh`, `scripts/note-record.py` and `scripts/ship-wait.py`. When the conductor follows a ship-flow skill file read by path from inside the plan's worktree, section 1 copies them under their relative paths to `<scratchpad>/toolkit-copy-<planName>/`. From that copy the conductor calls `ship-opening.py`, `ship-wait.py`, `state.py`, `validate-plan.py`, `note-record.py` and `vault-fs.sh`, which load `lib/observe.py` and run `hooks/lib/vault-config.sh`, and section 8 follows the copied plan-guide. Every other script runs from the plugin root. From the copy every `vault-fs.sh` subcommand works except `index` and `topic-index`, which run `plan-index.py` and `vault-index.py`, scripts the copy does not hold. `verify.sh` fails when `ship-opening.py`, `lib/observe.py`, `state.py`, `validate-plan.py`, `note-record.py` or `vault-fs.sh` names a `.py`, `.sh` or `SKILL.md` file that `COPY_SET` lacks, apart from the `plan-index.py` and `vault-index.py` that `vault-fs.sh` runs for `index` and `topic-index`.

Guardrails:

- No git, host or note write. The state file read can checkpoint its write-ahead log, which changes no fact.
- A missing `ship-commit` fact reads as an empty `recordedSha` and an empty `recordCommits`, and a missing `ship-post-merge-state` fact as no re-read. Only a missing `flow-outcome` fact refuses.
- The gate loads no writer. Its `SUMMARY_DIFFERS` detail is the one `note-record.py outcome` prints, both quoting `SUMMARY_DIFFERS_DETAIL` from `state.py`.
- The script hands over and never runs the command that sets origin's default branch.
- `TOOLKIT_OPENING_TEST_CALL` makes one extra call through `read()` for the suite's refusal case, and works only when `state.py`'s `test_seams_on()` holds, which needs `TOOLKIT_STATE_DIR` set. `verify.sh` fails when another shipped file names it or a line of `ship-opening.py` names it without that gate.

Tests: `bash plugins/toolkit/scripts/tests/ship-opening/run-tests.sh` (392 behavior cases that run the script for real on fixture repos under a temporary HOME, with recording `git`, `gh` and `glab` stubs first on `PATH` and the several-repos fixture. Its two Python 3.8 cases skip with their reason when no Python 3.8 is installed, and the `verify.sh` floor leaves them out).

## ship-wait.py

Decides ship-flow section 7b's waits, relaunches and round budgets, which section 7b runs with the Bash tool in place of matching runner sentences. It reads only the result and launch files the conductor wrote, keys every decision on the result's result codes and on the `watch-mr.sh` exit code, and prints one status line. [context-ship-flow-constraints.md](context/context-ship-flow-constraints.md) holds the invariants it keeps.

Invoke:

```bash
python3 -I "$PLUGIN_ROOT/scripts/ship-wait.py" decide --result <result file> --launch <launch file> --count <n> --plugin-root <pluginRoot> [--format text|json]
python3 -I "$PLUGIN_ROOT/scripts/ship-wait.py" after --mode pipeline|threads|review|requested|post-merge --exit <exit code> --status '<status line>' --launch <launch file> [--format text|json]
python3 -I "$PLUGIN_ROOT/scripts/ship-wait.py" budgets --first-launch <launch file> --result <result file>... [--format text|json]
python3 -I "$PLUGIN_ROOT/scripts/ship-wait.py" --outcomes [decide|after|budgets]
```

- `decide` reads one runner result and the launch args that produced it. `--plugin-root` is required, and a missing one or one that holds no `scripts/watch-mr.sh` prints `USAGE`, because the first launch's cleanup may have removed the worktree, so the script never takes a plugin root from the launch file. `--count` is the watchers and read relaunches the ask has started.
- `after` reads the exit code and status line of the watcher that `decide` started, with the `mode` that `decide` printed. It reads the status line only on exit 11 for the `STUCK` minutes and on exit 17 for the `MISMATCH` login and type, so section 7b passes `--status ''` on every other exit and never puts host or bot text in a shell word.
- `budgets` takes `--first-launch`, the launch file of the ask's first launch, and one `--result` per result of the ask. It prints `maxFixRounds` as the first launch's value less the pipeline fix rounds every result spent, and `maxThreadRounds` as 3 less the thread rounds every result spent, each at least 0, because a later launch already carries a reduced value.

The fail-closed rule. `decide` and `budgets` first check every result they read and stop with their own code, never with a wait or a relaunch: `CODES_MISSING` for a result that lacks `blocked`, `incomplete` or `handoff`, holds a list field that is not a list, or holds `blocked` entries and no `blockedCodes`, `LISTS_DIFFER` when `blocked` and `blockedCodes` differ in length, `UNKNOWN_CODE` for a `blockedCodes`, `mergeReasonCodes` or `rulingsSkipped` code that `CODES` lacks or that is the result code `unknown-code`, and `UNKNOWN_LABEL` for an `incomplete` label whose stem, the label less a trailing `:<n>`, `STAGE_LABELS` lacks. The result code `unknown-code`, which the runner writes for a code its own table lacks, is in `CODES` and still gives `UNKNOWN_CODE`.

The decision. A result whose `threads.fixed` holds an entry with `ruled` true gives `REPORT`, because a same-ask relaunch keeps the ceiling and rebuilds no ruled shas, so a ruled fix merges only on a later ask. A result with no `handoff`, no `incomplete` label and exactly one result code waits when that code is `pipeline-pending`, `bot-review-missing`, `bot-review-in-progress`, `requested-review-pending` or `post-merge-pending`, and gives `READ_HOLD` for `carried-read-pending`, unless `--count` is already 3, which gives `CAP`. Every other result gives `REPORT` with its result codes and merge reason codes in the detail. `WAIT` prints the watch mode, `pipeline`, `threads`, `review`, `requested` or `post-merge` in that order of codes, and the `watch-mr.sh` command under `--plugin-root` with `--bound 180`: the pipeline watch on `pipeline.sha` with `--none 2` under `noCiConfig`, the pipeline id and each `reviewStatuses` name, the threads watch with each `botAuthors` login, the review watch with each `botAuthors` and `botLogins` login, the requested watch with `reviewBot`, else `reviewer`, as its one `--bot`, `--requested` and one `--also-sha` per `reviewShas` entry other than the head, and the post-merge watch on `merged.sha` with `baseBranch`, else `defaultBranch`, and `--none 2`. A value the command needs and neither file holds gives `REPORT`.

The watch exit. In post-merge mode exits 0, 10 and 13 give `RELAUNCH_RELEASE`. In every other mode exits 0, 10, 15 and 16, and exit 13 under `noCiConfig`, give `RELAUNCH_MERGE`, exit 11 gives `STOP_STUCK` with the minutes of its `STUCK` line, and exit 17 gives `STOP_MISMATCH` with the login and account type of its `MISMATCH` line. Every other exit gives `STOP_WAIT`.

Output: one status line, an outcome code then detail, and after `WAIT` in the text form the command on a second line. With `--format json` the output is one JSON object on one line with `outcome`, `exit` and `detail`, plus `codes` from `decide`, `mode` and `command` on `WAIT`, `minutes` on `STOP_STUCK`, `login` and `type` on `STOP_MISMATCH`, and `maxFixRounds` and `maxThreadRounds` on `BUDGETS`.

Status lines and exit codes:

| Line | Exit | Meaning |
|---|---|---|
| `WAIT <detail>` | 0 | `decide`: start the printed watcher |
| `RELAUNCH_MERGE <detail>` | 0 | `after`: relaunch at merge per section 7b |
| `BUDGETS <detail>` | 0 | `budgets`: the round budgets of the relaunch |
| `READ_HOLD <detail>` | 10 | `decide`: a strict carried commit waits for a read |
| `RELAUNCH_RELEASE <detail>` | 10 | `after`: relaunch at release after the post-merge watch |
| `REPORT <detail>` | 11 | `decide`: no wait applies, so the conductor records and reports |
| `STOP_STUCK <detail>` | 11 | `after`: the pipeline is stuck |
| `CAP <detail>` | 12 | `decide`: the ask already started three watchers or read relaunches |
| `STOP_WAIT <detail>` | 12 | `after`: the watch ended in a way no relaunch follows |
| `LISTS_DIFFER <detail>` | 13 | a result's `blocked` and `blockedCodes` differ in length |
| `STOP_MISMATCH <detail>` | 13 | `after`: the review came from an account of the other type |
| `CODES_MISSING <detail>` | 14 | a result lacks a field the rule needs, or `blockedCodes` beside its `blocked` entries |
| `UNKNOWN_CODE <detail>` | 15 | a result holds a code that `CODES` lacks, or the result code `unknown-code` |
| `UNKNOWN_LABEL <detail>` | 16 | a result holds a stage label whose stem `STAGE_LABELS` lacks |
| `ENV_OLD <detail>` | 17 | Python is below 3.9 |
| `USAGE <detail>` | 2 | a bad subcommand, option or value, a missing `--plugin-root`, or a file that is not a JSON object |
| `ENV <detail>` | 3 | a file cannot be read, or an unexpected error |

`CODES`, `STAGE_LABELS` and `NONE_MINUTES` in the script hold the same values as in `ship-runner.js`, and `verify.sh` holds them equal. The script is in `COPY_SET`, because section 7b runs it from the copy root after the cleanup removed the worktree.

Guardrails:

- No file write, no state put, no host or git command, and no subprocess, which a `verify.sh` check holds, so the setup allow rule names the script whole.
- The script never relaunches or starts a watcher itself. It prints the decision and the command, and the conductor runs it.

Tests: `bash plugins/toolkit/scripts/tests/ship-wait/run-tests.sh` (66 behavior cases that run the script for real on result and launch fixtures: each wait code and its watcher command, each fail-closed code, the cap, the ruled fix report, the required `--plugin-root`, the watch exits of each mode, the `--first-launch` budgets and the results of a several-repos ask. `verify.sh` also runs it under both bashes).

## vault-index.py

Writes `<vault_path>/<root_folder>/INDEX.md`, the topic index that `topic-recall.py` reads. The `/toolkit:topic` command and the remember pass run it after they create, update, move or remove a topic note.

Invoke:

```bash
bash "$PLUGIN_ROOT/scripts/vault-fs.sh" topic-index
```

The script scans the `type: topic` notes under the root folder with the scan `topic-recall.py` uses, and writes one row per note under `## Topics by domain`, sorted by title, after a `# Vault index` heading and the marker line `Generated by the toolkit (vault-fs.sh topic-index). Do not edit.` It writes through a temporary file and a rename, then sets the file's modification time, so the index reads as current until a folder or `.md` file under the root folder changes.

It writes nothing, and recall stays on the frontmatter scan, when a note's title or repo list cannot be written as a row that parses back to the same values, or when two topic notes share a title, because an index row carries a title and no path. It names each such note on stderr. It reads `INDEX.md` before it scans any note, so it leaves an `INDEX.md` that lacks the marker line untouched, because another tool writes that file, and refuses one that is not a regular file, with no scan.

Exit codes: `0` when it wrote or refreshed the file, or wrote nothing for one of the reasons above. `1` when `INDEX.md` is not a regular file or the write failed.

Tests: the topic-recall suite and the vault-fs suite cover it.

## toolkit-vault.json.template

The source template `setup` copies to `~/.claude/toolkit-vault.json` on first setup. Every reader takes the legacy `~/.claude/obsidian-sync.json` when `~/.claude/toolkit-vault.json` is absent. It is config, not an executable — this is what `vault-fs.sh` (and the vault-writing skills) read `vault_path` and `root_folder` from to resolve the vault root.

Fields, by what each observably does: `vault_path` (per-machine, set during setup — the physical vault root), `root_folder` (the toolkit-owned subtree inside the vault; everything the toolkit writes lives under it), `plan_folder_template` (the canonical plan-directory layout the planning workflow creates and other tools can enumerate), and `_readme` (human guidance only, read by nothing). A live config may carry additional legacy or external-consumer fields; the toolkit ignores them and never rewrites the file.

## toolkit-models.json.template

The default layer of per-agent model and effort routing. It is config, not an executable. `resolve-models.sh` reads it first, then the user file `~/.claude/toolkit-models.json`, then the plan note's run options. The result routes Agent-tool spawns through the `agent-model.sh` PreToolUse hook (see `docs/hooks.md`) and Workflow `agent()` calls through the runner scripts, without shadowing the agent files. The user file lists only the agents it re-routes, in the same shape, so later template defaults still reach every other agent.

Fields: `agents` (one key per shipped agent name, each value a `{"model": ..., "effort": ...}` object; model is any Claude Code model alias or full model ID, and the Agent-tool path sends a full ID as the one family alias it names, effort is `low`, `medium`, `high`, `xhigh` or `max`; an empty string leaves the layers below in place; `haiku` is refused) and `_readme` (human guidance only, read by nothing). Every shipped entry names Opus or Sonnet, so no shipped agent inherits the session model, and only the user file or the plan note names another model. A user file value can also be a bare string, which sets the model only. An explicit per-call model or effort, or `CLAUDE_CODE_SUBAGENT_MODEL_FORCE`, wins over every layer.

## design-detector/

A deterministic, no-LLM detector for AI-generated frontend anti-patterns — most of Impeccable's 46 rules, covering AI-slop tells, accessibility, and quality. It complements the `frontend-designer` agent: build with the agent, then run the detector over the output to catch what slipped through, no API call required.

Invoke it with `node` (not `bash`):

```bash
node "$PLUGIN_ROOT/scripts/design-detector/detect.mjs" <file ...>
```

- **Zero-dependency by default.** Source files (CSS / JS / TSX / Vue / Svelte / HTML-as-text) are scanned in regex mode with nothing to install.
- **Optional HTML-aware mode.** Passing `.html` files uses a fuller CSS-cascade tier if four optional packages (`htmlparser2`, `css-select`, `css-tree`, `domutils`) are installed in `scripts/design-detector/`; without them it falls back to regex mode. Audit those before installing, per the dependency rule.
- **Third-party.** This engine is vendored from Impeccable (Paul Bakaus, Apache-2.0) and attributed — see `scripts/design-detector/LICENSE`, its `NOTICE`, and the repo-root `THIRD-PARTY-NOTICES.md`. It is the one script here that is not first-party toolkit code.
- **Static limits.** It reads authored HTML/CSS, not a rendered page, so it cannot see JS/SPA-injected content, and a few layout rules (`text-overflow`, `line-length`, `body-text-viewport-edge`) need a real browser and do not fire in this static engine.
