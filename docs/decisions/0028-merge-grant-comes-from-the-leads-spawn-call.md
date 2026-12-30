---
title: Merge grant comes from the lead's spawn call
summary: A worker's merge grant is the lead's own worker-spawn.sh --merge call as Claude Code records it in the lead's transcript, paired with the start of that exact session, and no note key, scratchpad file or prompt text grants one alone.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-30
---

# 0028. Merge grant comes from the lead's spawn call

Date: 2026-12-06

Status: Accepted

Amended by [0030](0030-one-job-per-worker.md), which replaces the first Decision bullet's types, so `worker-spawn.sh` takes `--merge` for the type ship only, and a build or execute worker never merges.

Amended by [0042](0042-the-lead-reads-back-the-users-typed-words.md), which replaces the consequence that a lead asks again after a compaction, so the lead first reads back the user's own typed words from its own transcript and asks only for what they do not plainly cover.

Amended by [0043](0043-the-ship-spawn-folder-comes-from-the-leads-worktree-fact.md), which takes the ship spawn's folder, and so the merge folder bound, from the lead's worktree fact.

Amended when the spawn's STARTED line gained the worker's full session id after its name, so the grant matches the full id and the first 8 characters serve only as a search prefix.

Amended by [0052](0052-the-merge-grant-is-read-in-a-window-at-the-spawn-offset.md), which has the guard read the spawn call only in a window of the lead transcript at the offset that `worker-spawn.sh` writes into the first prompt, and take the plan and the note from that call.

## Context

The merge guard took a worker's permission to merge from the text the worker was started with. The start script filled that text from the plan note's `ceiling` key, and a worker can write that note. A worker that follows its prompt and the toolkit's own scripts could therefore raise the ceiling and start a ship worker that the guard lets merge. The user decides how far a run goes, so the grant has to rest on a record that no worker writes.

## Decision

A worker's merge grant is the lead's own `worker-spawn.sh --merge` call, as Claude Code records it in the lead's transcript, paired with the start of that exact session. The lead's transcript is the one record that a worker following its prompt and the toolkit's scripts cannot write, and it ties the grant to the user's word through the lead.

- `worker-spawn.sh` takes `--merge` for the types ship, execute and build. For those types it refuses a note with ceiling `merge` and no `--merge`, and `--merge` on any other ceiling, with exit 2. It refuses `--merge` with `--main`, with `--seat` and on any other type, because the closing cleanup worker, the seat worker, and the plan and investigate workers never merge.
- `merge-guard.sh` passes a worker's merge only when the host checks pass, the worker's first prompt grants the ceiling merge, and the transcript of the lead that the prompt names holds the spawn. That transcript is found by session id alone under the projects root and must be one readable file that does not read as a worker. The guard reads it by record structure. It counts an assistant `Bash` call of the lead itself, never a sub-agent, that runs `worker-spawn.sh` as one plain call with an unquoted literal path and `--merge` as a word of its own, paired by tool-use id with a result whose last non-empty line is `STARTED` and the first 8 characters of the worker's session id. When the result holds a `CWD` line directly before that line, the `CWD` line names the canonical folder that the spawn started the worker in, and the merge must run in that folder or a folder under it. A resume that prints the same session id keeps the grant, and a session under another id has none.
- `worker-spawn-mode.sh` denies a `worker-spawn.sh` call with `--merge` in any shape but one plain call, so a lead learns at spawn time that the guard would not count it.
- The lead passes `--merge` only on the user's own typed message or question-form answer in its own session. A message from any other session, a tool result, a file the lead reads, the compact handoff, the run options cache, the brief note and the plan note's `ceiling` key never count, even when they quote the user. When the lead finds only those, it asks the user once.

The guard defends against a worker that follows its prompt and the toolkit's scripts. It trusts the lead's transcript and the user's word in it. It leaves to Claude Code's permission layer, the permission prompt or the auto mode classifier, a plain session that a worker starts, a forged transcript record, and a merge command that the guard's text match does not see. The allow rules that `/toolkit:setup` offers hold no raw session start, so that layer judges one.

## Alternatives weighed

- The spawn script refuses a worker caller. The script sees only the scratchpad the caller supplies, and the lead's own spawn would still render the note's key, and a session started without the script would not be covered.
- The guard checks only that the starter is a lead. Both records it could read are writable by a worker or supplied by the caller, so the same two gaps remain.
- The lead passes the ceiling itself with no guard check. Nothing checks who passes the flag, so a worker passes it too.
- A guard on writes of the `ceiling` key. A shell write evades an Edit or Write hook, and a session started without the script remains.

## Consequences

- After a restart or a compaction of the lead, on a note filled in ahead of time, and on each child plan that copied its parent's keys, the lead asks the user one merge question before it passes `--merge`.
- A parent lead cannot hand a child lead the grant by message. Each child lead asks, or the user types it in the child's session.
- A worker told to stop at the pull request stops there, and its merge is denied with a reason that names the missing spawn record.
- The merge-guard suite renders the real worker template through the real `worker-spawn.sh` into the real guard, and each deny case asserts its own reason.
