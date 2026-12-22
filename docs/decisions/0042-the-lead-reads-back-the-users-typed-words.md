---
title: The lead reads back the user's typed words
summary: After a compaction a lead runs read-back.py on its own transcript and takes the user's own typed turns and answered question forms from it, so it asks again only for what those words do not plainly cover.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-22
---

# 0042. The lead reads back the user's typed words

Date: 2026-12-22

Status: Accepted

## Context

[0028](0028-merge-grant-comes-from-the-leads-spawn-call.md) has a lead pass `--merge` only on the user's own words in its own session, and a compaction summary, the compact handoff and a recorded ceiling never count. After a compaction a lead therefore asked the user again for a yes the user had already typed, although the lead's own transcript still held that typed turn.

## Decision

- After a compaction a lead takes the user's own earlier words from a read-back of its own transcript that it ran itself, and does not ask again for what they plainly cover.
- `scripts/read-back.py` prints the typed turns and answered question forms of the calling session's own transcript under the Claude config folder, verbatim with their times, from before the newest compaction. It prints a slash command, a `!` input and a prompt that started or resumed the session only as items marked as not counted, and marks pasted text as not typed by the user.
- `block-dangerous-commands.sh` lets the script run only as one plain call, and the session-start hook names that call and the transcript path to a lead after a compaction. The output counts only when the lead ran that call itself in its own session and the output's first line names that path.
- The lead reads the quoted words by the scope rules of the orchestration Grant bullet: a yes to one named merge is not a standing yes, a word that carries its own limit keeps it, and when the words do not plainly cover the action the lead asks. The read-back grants nothing, and no guard reads it.

## Rationale

The transcript keeps every typed turn across a compaction, so the user's own words stay readable, and asking again for a yes the user already gave stops the work. Evidence: asking again after a compaction stopped the flow work twice in one week before this change.

## Alternatives weighed

- A grant line typed in the lead session that a guard reads. It adds a new permission source for a guard to trust.
- A grant file written from the user's shell. It adds a new permission source outside the session where the user gave the word.
- Keeping the rule that a lead asks again after a compaction. It keeps stopping the work for words the user already typed.

## Consequences

- A new lead session still asks the user once, because the read-back reads only the current session's own transcript.
- A lead that itself runs as a background session may store the user's typed turns in the shape of a session prompt, so they print only as prompt markers and the lead asks as before.
- The read-back rests on Claude Code transcript fields that Claude Code does not promise. A changed field makes it print fewer items, and the lead then asks as before.
- In auto mode, Claude Code's permission classifier may still refuse a `--merge` spawn whose yes reaches it only through a read-back. The lead then asks the user one question and names the refusal in its report.
- It replaces the consequence of [0028](0028-merge-grant-comes-from-the-leads-spawn-call.md) that a lead asks again after a compaction.
