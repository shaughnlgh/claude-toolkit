---
title: Receipts are observed, not reported
summary: A hook on the lead's SendMessage records the message id, and the worker watch records a receipt when the worker's transcript holds that id, so neither the lead nor the worker performs a step to report one.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-16
---

# 0036. Receipts are observed, not reported

Date: 2026-12-16

Status: Accepted

## Context

A lead message to a worker could sit unread, as when the worker held it for approval or had ended, and nothing told the lead. Asking the worker for a one-line receipt is a step a model must remember, and that is the gap itself.

## Decision

- A PostToolUse hook on SendMessage, `message-sent.sh`, records a `message-sent` fact with the worker's full session id, resolved from the recipient name through this lead's worker entries, the result's message id, the time and the result's success flag. It records nothing for a recipient that is no worker entry of this lead, and it never blocks or delays the send.
- The worker watch records a `message-receipt` fact when an owned worker's transcript holds that message id on one of two pinned record shapes, and reports `UNREAD` once per message after five minutes without one.
- A message the hook missed is recorded as observed when the lead's transcript holds its sender record.
- Facts hold ids and times only, never message text. No marker goes in the message text, and no template or doctrine line asks for a receipt.

## Rationale

The tool result and the receiver's transcript already carry the same message id, so a script can see the receipt without anyone reporting it. Any step a model must remember fails in exactly the cases the receipt exists for.

## Alternatives weighed

- A worker-run receipt command. It is a step the worker must remember, and a worker that never read the message never runs it.
- A lead-run note command with a marker in the message text. It is a step the lead must remember, and it puts text into every message.

## Consequences

- The match rests on transcript and payload shapes that the harness does not promise. Fixtures pin each shape, and a message id found on a record of neither shape gives one `SHAPE` event, so a changed shape shows itself in plain words and never as every message unread.
- A shape that dropped the message id entirely would read as `UNREAD` after five minutes, once per message.
- [context-worker-records.md](../context/context-worker-records.md) holds the pinned shapes and their fixtures.
