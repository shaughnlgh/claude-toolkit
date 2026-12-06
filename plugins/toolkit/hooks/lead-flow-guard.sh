#!/bin/bash
# PreToolUse hook (Workflow): lead flow guard. A lead session, one whose claude lists --bg and whose
# transcript does not open as a worker (transcript_is_worker in lib/session-scratchpad.sh), never runs the
# plan-builder, execute-runner or ship-runner workflow itself: the guard refuses the launch and the refusal reason names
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
# Prints the string value of the first top-level name key of the meta object, quoted or bare; depth and string state keep a nested or quoted name out.
META_AWK='
function str(q,   j, c, v) {
  v = ""
  for (j = i + 1; j <= n; j++) {
    c = substr(s, j, 1)
    if (c == "\\") { j++; v = v substr(s, j, 1); continue }
    if (c == q) break
    v = v c
  }
  i = j + 1
  return v
}
function ws() { while (i <= n && substr(s, i, 1) ~ /[ \t\r\n]/) i++ }
{ s = s $0 " " }
END {
  if (!match(s, /meta[ \t\r\n]*=[ \t\r\n]*\{/)) exit
  i = RSTART + RLENGTH; n = length(s); d = 1; key = 1
  while (i <= n && d > 0) {
    c = substr(s, i, 1)
    if (key && c ~ /[ \t\r\n]/) { i++; continue }
    if (key && d == 1 && (c ~ /[A-Za-z0-9_$]/ || c == "\047" || c == "\"")) {
      if (c ~ /[A-Za-z0-9_$]/) { k = ""; while (i <= n && substr(s, i, 1) ~ /[A-Za-z0-9_$]/) { k = k substr(s, i, 1); i++ } }
      else k = str(c)
      key = 0
      if (k == "name") {
        ws(); if (substr(s, i, 1) != ":") exit
        i++; ws(); c = substr(s, i, 1)
        if (c == "\047" || c == "\"") print str(c)
        exit
      }
      continue
    }
    key = 0
    if (c == "\047" || c == "\"" || c == "`") { str(c); continue }
    if (c ~ /[{[(]/) d++
    else if (c ~ /[})\]]/) d--
    else if (c == "," && d == 1) key = 1
    i++
  }
}'
SRC=$(printf '%s' "$INPUT" | jq -r '.tool_input.script // empty' 2>/dev/null)
if [ -z "$SRC" ]; then
  SP=$(printf '%s' "$INPUT" | jq -r '.tool_input.scriptPath // empty' 2>/dev/null)
  [ -n "$SP" ] && [ -r "$SP" ] && SRC=$(head -c 4000 "$SP" 2>/dev/null)
fi
W=""
MNAME=$(printf '%s' "$SRC" | awk "$META_AWK" 2>/dev/null)
if [ -n "$MNAME" ]; then
  CAND=$(printf '%s' "$MNAME" | tr '[:upper:]' '[:lower:]')
else
  CAND=$(printf '%s' "$INPUT" | jq -r '[.tool_input.scriptPath // "", .tool_input.name // ""] | map(split("/") | last // "" | ascii_downcase | rtrimstr(".js"))[]' 2>/dev/null)
fi
for c in $CAND; do
  case "${c#toolkit:}" in plan-builder|execute-runner|ship-runner) W="${c#toolkit:}"; break ;; esac
done
[ -n "$W" ] || exit 0
. "$(dirname "${BASH_SOURCE[0]}")/lib/session-scratchpad.sh"
transcript_is_worker "$T" && exit 0
claude --help 2>/dev/null | grep -e '--bg' >/dev/null || exit 0

case "$W" in plan-builder) TYPE=plan ;; ship-runner) TYPE=ship ;; *) TYPE=execute ;; esac
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
jq -n --arg w "$W" --arg type "$TYPE" --arg r "$R" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:("Lead flow guard: this lead session tried to launch " + $w + ". A lead never runs the plan flow, the execute flow or the ship flow itself, whatever the user typed, and after this refusal it neither plans, builds nor ships by hand. Start the worker instead: offer it in the worker form of crawl'"'"'s plan flow offer, plan-guide § After approval or ship-flow, and on the user'"'"'s typed yes run bash '"'"'" + $r + "/scripts/worker-spawn.sh'"'"' --type " + $type + " with the other arguments that form gives. When a worker cannot start, say why in one line, ask the user to fix that cause, and offer start the worker again. Only the user can lift this guard, with TOOLKIT_LEAD_FLOWS=1 set outside the conversation (orchestration.md, Gate).")}}'
exit 0
