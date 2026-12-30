---
title: The merge grant is read in a window at the spawn offset
summary: The merge guard reads a worker's grant only in a fixed window of the lead transcript around the byte offset that worker-spawn.sh recorded in the worker's first prompt, takes the plan and the note from the granting spawn call, and denies by name with no fallback to a whole-file read.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-30
---

# 0052. The merge grant is read in a window at the spawn offset

Date: 2026-12-30

Status: Accepted

Amends [0028](0028-merge-grant-comes-from-the-leads-spawn-call.md) and keeps its grant source: the lead's own `worker-spawn.sh --merge` call in its transcript, paired with the start of that exact session.

## Context

The merge guard found the grant by reading the whole lead transcript several times, its worker-title check included, inside an 8 second read bound and a 30 second hook timeout. A long-running lead's transcript can pass 100 MB, so that read timed out under load and denied a valid merge. The guard also took the plan it checks from the worker's own prompt and note, which a worker can write.

## Decision

- `worker-spawn.sh` reads the byte size of the lead's transcript before it starts the worker and writes it into the first prompt as `Lead transcript offset: <n>`. A `--merge` spawn starts nothing when that size cannot be read, because the guard could then never match the grant, or when its `--note` is not already the note's absolute path, so the call's `--note` text is the worker's `Plan note:` line.
- The guard reads only a fixed window of 2 MiB on each side of that offset and the transcript's lines up to and including its first user record, which the worker check reads. That record must end inside the first 200 lines and a fixed read of the first 2 MiB, a cap of its own apart from the window, so large records after it never count against the read. The window covers both sides, because the spawn call can sit before the recorded size and its result after it.
- The worker-title check that tells a lead from a worker runs on those lines and the window, so no read of the grant grows with the transcript.
- The grant still needs this worker's full session id on the `STARTED` line, the merge flag and one plain call. The guard takes the plan and the note from that call's `--plan` and `--note` values, makes the `--note` value absolute as `worker-spawn.sh` does, a leading `~/` as the shell expands it, a relative path from the `cwd` of the lead's call record and the folder as its logical path, denies by name a relative value with no such `cwd` or a folder that cannot be entered, denies a first prompt whose note differs, and on the `cd` form denies a call that names no plan.
- A missing or malformed offset, a transcript shorter than the offset, no first user record that ends inside the first 200 lines and the fixed read, and a failed read each deny with their own reason. Nothing falls back to a whole-file read.

## Alternatives weighed

- A longer read bound. A transcript keeps growing, so any bound is passed later, and the hook timeout caps it.
- A grant record in the state file. Anything under the user's account can write it, while the lead's transcript is the record that 0028 chose.
- A fallback to the whole-file read when the window misses. It brings back the timeout and lets a missing offset pass.

## Consequences

- The offset only says where to look and grants nothing. A window that holds no matching call denies.
- A transcript shorter than the recorded offset denies, so a rewritten or truncated transcript never grants.
- A compaction or a resume of the lead appends to its transcript and keeps every earlier byte, so the offset stays valid. Two compacted transcripts kept every record before each compaction boundary.
- A ship worker started by an older plugin carries no offset line, so its merge denies and the lead starts a fresh ship worker.
