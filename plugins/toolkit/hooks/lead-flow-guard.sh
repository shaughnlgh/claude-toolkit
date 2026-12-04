#!/bin/bash
# PreToolUse hook (Workflow): lead flow guard. A lead session, one whose claude lists --bg and whose
# transcript does not open as a worker (transcript_is_worker in lib/session-scratchpad.sh), never runs the
# plan-builder or execute-runner workflow itself: the guard refuses the launch and the refusal reason names
# the worker spawn command. Subagents (agent_id or a */subagents/* transcript) and workers pass untouched.
# TOOLKIT_LEAD_FLOWS=1 is the override, set outside the conversation: by the user's shell, or by a launcher
# for the one session it starts to run one flow. Fails open without jq, because a session without jq cannot
# run worker-spawn.sh and so cannot be a lead.

[ "${TOOLKIT_LEAD_FLOWS:-0}" = "1" ] && { cat >/dev/null 2>&1; exit 0; }
command -v jq >/dev/null 2>&1 || exit 0
INPUT=$(cat 2>/dev/null); [ -n "$INPUT" ] || exit 0
[ -n "$(printf '%s' "$INPUT" | jq -r '.agent_id // empty' 2>/dev/null)" ] && exit 0
T=$(printf '%s' "$INPUT" | jq -r '.transcript_path // empty' 2>/dev/null)
case "$T" in */subagents/*) exit 0 ;; esac
# The flow is named by the script's meta name: inline tool_input.script, else the file at scriptPath, else a case-insensitive basename or name.
META_RE="meta[[:space:]]*=[[:space:]]*\{[[:space:]]*name:[[:space:]]*['\"]([^'\"]+)['\"]"
SRC=$(printf '%s' "$INPUT" | jq -r '.tool_input.script // empty' 2>/dev/null)
if [ -z "$SRC" ]; then
  SP=$(printf '%s' "$INPUT" | jq -r '.tool_input.scriptPath // empty' 2>/dev/null)
  [ -n "$SP" ] && [ -r "$SP" ] && SRC=$(head -c 4000 "$SP" 2>/dev/null)
fi
W=""
if [[ "$SRC" =~ $META_RE ]]; then
  CAND=$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:upper:]' '[:lower:]')
else
  CAND=$(printf '%s' "$INPUT" | jq -r '[.tool_input.scriptPath // "", .tool_input.name // ""] | map(split("/") | last // "" | ascii_downcase | rtrimstr(".js"))[]' 2>/dev/null)
fi
for c in $CAND; do
  case "${c#toolkit:}" in plan-builder|execute-runner) W="${c#toolkit:}"; break ;; esac
done
[ -n "$W" ] || exit 0
. "$(dirname "${BASH_SOURCE[0]}")/lib/session-scratchpad.sh"
transcript_is_worker "$T" && exit 0
claude --help 2>/dev/null | grep -e '--bg' >/dev/null || exit 0

case "$W" in plan-builder) TYPE=plan ;; *) TYPE=execute ;; esac
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
jq -n --arg w "$W" --arg type "$TYPE" --arg r "$R" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:("Lead flow guard: this lead session tried to launch " + $w + ". A lead never runs the plan flow or the execute flow itself, whatever the user typed, and after this refusal it neither plans nor builds by hand. Start the worker instead: offer it in the worker form of crawl'"'"'s plan flow offer or plan-guide § After approval, and on the user'"'"'s typed yes run bash '"'"'" + $r + "/scripts/worker-spawn.sh'"'"' --type " + $type + " with the other arguments that form gives. When a worker cannot start, say why in one line, ask the user to fix that cause, and offer start the worker again. Only the user can lift this guard, with TOOLKIT_LEAD_FLOWS=1 set outside the conversation (orchestration.md, Gate).")}}'
exit 0
