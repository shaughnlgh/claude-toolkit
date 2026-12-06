---
title: Brief note is the lead's desk
summary: The brief note is created first in a directory named for the brief, holds the lead's notes below the verbatim words, carries an open or closed status, and links each plan through a brief key.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-06
---

# 0027. Brief note is the lead's desk

Date: 2026-12-06

Status: Accepted

## Context

The lead had no notebook beyond its context and its scratchpad. The brief already sits where the work starts, so it is the natural place for the lead's own state.

## Decision

Crawl creates the brief note first, before any plan exists, in a directory named for the brief. A single plan from it takes the same name and sits beside it, so the old layout and old briefs stay valid. When a brief becomes several plans, each further plan gets its own directory and a `brief:` frontmatter key that names the brief. An investigate brief has a brief note and no plan note.

Below the user's verbatim words sits a `## Lead's notes` heading with three parts: the items (direction, worker, plan note and state, one line each), the decisions made on the user's behalf (each with the words it rests on), and what waits on the user. The lead never edits the user's sections. The brief note carries a small frontmatter whose `status` is `open` or `closed`, so the lead and any other tool can list the open brief notes of a project as the lead's desk. A brief with no frontmatter stays valid. `validate-brief.py` checks the shape, and `plan-flow` reads only the part above `## Lead's notes` as the brief.

A standing grant lives in the Decisions part: the user's own words for a named set of items, which let the lead approve their plans and merge their PRs. It ends when the items close or on his word, and it never covers a release, anything destructive, a ticket filing or an edit of his own files.

Alternatives weighed:

- A new note type or a project-level folder. It adds a fourth place for the same state.
- The brief beside the first plan only. An investigate brief and a brief with several plans get no home.

## Consequences

- A plan note's `brief:` key must name a brief note that sits beside the plan note or in a sibling directory, and `validate-plan.py` checks it.
- Without a recorded grant, the user approves every plan himself.
