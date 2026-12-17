---
title: Lead never runs the plan or execute flow
summary: A hook refuses every plan-builder and execute-runner launch in a lead session, no typed words lift it, and only TOOLKIT_LEAD_FLOWS=1 set outside the conversation does, so the two flows run only in a worker session or in a session that is not a lead, and every run-here offer leaves a lead.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-04
---

# 0023. Lead never runs the plan or execute flow

Date: 2026-12-04

Status: Accepted

Amends [0005](0005-approval-offers-the-execute-flow.md) and [0015](0015-lead-and-worker-sessions.md), whose offers carry a run-here choice for a lead.

Amended by [0035](0035-worker-records-follow-the-lead-chain.md), which moves the lead's worker records into the state file and has the lead find its workers by its lead chain.

## Context

A lead is the session the user starts that can start worker sessions. The doctrine said a lead runs only `direct-drive` itself, but that rule was text, and the offers still gave a lead a run-here choice and a fallback to its own session after a failed spawn. A lead that met a spawn failure planned the note in its own session, which holds the lead's context for every later turn and leaves the user with no worker to watch or resume. A refused spawn is usually a cause the user can fix, such as an untrusted folder, and the fallback hid that cause.

## Decision

A `PreToolUse` hook, `lead-flow-guard.sh`, refuses every launch of the `plan-builder` and `execute-runner` workflows in a lead. No typed words lift it. Only `TOOLKIT_LEAD_FLOWS=1`, set outside the conversation, does, in the same shape as `TOOLKIT_CONDUCTOR_EDITS=1` for the edit guard. The refusal names the `worker-spawn.sh` command and keeps the user's typed yes, which starts a worker under the existing worker form.

The rule needs a hook because the user's words are the wrong signal to read. Planning and building in a lead is the failure itself, so no phrase can mark a run-here request as safe.

Alternatives weighed:

- Allow any message that names the flow, or a bare yes to a run-here question. It keeps today's offers, but the guard would read the user's intent from text.
- Allow only the full run-here words. It is stricter, but it keeps a typed path for a lead to do the work itself.
- Allow no words at all. Chosen, because it closes that path and the hook has nothing to interpret.

Evidence: a lead planned a note in its own session with no word from the user, after the text rule already forbade it.

## Consequences

- The run-here offers leave every lead. A session without `--bg` (its `claude --help` lists none), or one that holds `TOOLKIT_LEAD_FLOWS=1`, is not a lead, so it keeps the run-here forms and runs the flows itself.
- A worker is a session whose first user record starts `You are the worker session`, or whose newest title starts `worker-`. Any other session that can start workers is a lead.
- A launcher that starts a session to run one flow sets `TOOLKIT_LEAD_FLOWS=1` in that session's environment, because that session lists `--bg` and does not open as a worker, and the variable also makes `worker-spawn.sh --check` read it as no lead.
- After the guard refuses a launch, a lead neither plans nor builds by hand. It says why a worker cannot start in one line, asks the user to fix that cause, and offers `start the worker` again.
- Crawl runs the read-only trust check `worker-spawn.sh --check --cwd <dir>` before it proposes the first worker. When the folder is not trusted, it asks the user to open `claude` there once and accept Claude Code's trust prompt.
- Trust comes only from that prompt, which the user accepts once. No agent and no toolkit script ever writes `~/.claude.json`, and the check only reads it.
- A spawn that Claude Code refuses for trust prints `UNTRUSTED <path>` with exit 16 and no longer reads as a generic failure.
- A lead whose session id changed finds its `workers` and `flow-run-options` files again. The toolkit copies them from the latest earlier scratchpad that the lead's transcript names and that shares a message uuid with it, so a chain of id changes ends with the newest records and never an ambiguity.
- The direct routes stay as they are, because `direct-drive` and `direct-chain` launch neither runner. The guard covers only the two runner workflows, so a lead can still plan by hand under `plan-guide` and build under `execution-guide`.
