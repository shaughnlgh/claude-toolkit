---
title: Every worker question goes through the lead
summary: Every worker question goes to the lead, grill questions included, and the lead answers from standing decisions or asks the user with its pick, recording who answered, which supersedes the question rule of ADR 0015.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-06
---

# 0026. Every worker question goes through the lead

Date: 2026-12-06

Status: Accepted

Supersedes the Questions bullet of [0015](0015-lead-and-worker-sessions.md), and the question rules of the `grill`, `plan-guide` and `plan-flow` skills that followed it.

## Context

A grill question and the ticket create confirmation went from a worker straight to the user, and no session relayed a grill answer. The user wants one place to answer: the lead. It passes on what needs him and settles the rest from what he already decided.

## Decision

Every worker question goes to the lead by message, grill questions and the ticket create confirmation included. The lead answers what evidence, doctrine, earlier answers or a recorded standing grant settle, lists each such answer to the user for veto, and asks the rest in its own session as a question form with its pick. Every grill answer line records who answered it. The lead may send the user to a worker for a grill with many questions that are his.

The lead always forwards a ticket create, a release, anything destructive, an edit of the user's own files, the remember consent, the run option "Where does the ship flow stop?" and plan approval when no standing grant covers the plan. Plan approval stays the user's own word in the lead, recorded on the plan note as `approved_by`.

Alternatives weighed:

- Grill questions go straight to the user from the worker. This was the old rule.
- The lead relays every question without answering any. It costs the user time on points he settled.

## Consequences

- A worker puts a question to the user through AskUserQuestion only when the lead's message tells it to.
- Permission prompts stay in the worker session, because a message never grants consent.
- A plan note approved under a standing grant records `approved_by: lead-grant-<date>`, and one the user approved records `approved_by: user`.
