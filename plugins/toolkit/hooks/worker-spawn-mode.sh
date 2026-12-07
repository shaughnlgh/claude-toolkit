#!/bin/bash
# PreToolUse hook (Bash): records the session's permission mode for scripts/worker-spawn.sh, which starts a worker session in the lead's mode.
# Denies a worker-spawn.sh call with --merge in any shape but one plain call, because merge-guard.sh counts the merge grant only in that shape.
# It never changes a call, because a change after the auto mode check gets the call refused once.
INPUT=$(cat 2>/dev/null)
case "$INPUT" in *worker-spawn.sh*) ;; *) exit 0 ;; esac
command -v jq >/dev/null 2>&1 || exit 0
CMD=$(printf '%s' "$INPUT" | jq -r '.tool_input.command // empty' 2>/dev/null)
case "$CMD" in *scripts/worker-spawn.sh*) ;; *) exit 0 ;; esac
HOOKS=$(dirname "${BASH_SOURCE[0]}")
. "$HOOKS/lib/session-scratchpad.sh" 2>/dev/null || exit 0
. "$HOOKS/lib/merge-grant.sh" 2>/dev/null || exit 0

# True when segment $1 runs worker-spawn.sh, directly or through a shell or a wrapper such as env or timeout, and passes --merge outside quotes.
runs_merge_spawn() {
  local -a a; local i=0 w
  read -ra a <<<"$1"
  while :; do
    w=${a[i]:-}
    case $w in [A-Za-z_]*=* | env | exec | command | nohup | time | nice | timeout | sudo | -* | [0-9]*) i=$((i + 1)) ;; *) break ;; esac
  done
  w=${w//[\'\"]/}
  case ${w##*/} in
    bash | sh | zsh)
      [[ $1 == *' -c '* && $1 == *scripts/worker-spawn.sh*--merge* ]] && return 0
      i=$((i + 1)); while [[ ${a[i]:-} == -* ]]; do i=$((i + 1)); done
      w=${a[i]:-}; w=${w//[\'\"]/} ;;
  esac
  [[ $w == *scripts/worker-spawn.sh ]] && has_merge_flag "$1"
}

# Splits $1 at ; & | ( ) backticks and newlines outside quotes. Returns 0 when a segment runs a merge spawn.
# It walks by regex match, not by character, because a character walk takes quadratic time on a long command.
SPLIT_RE=$'^([^\'"`;&|()\n]*)(\'[^\']*\'|"[^"]*"|[\'"`;&|()\n])(.*)$'
any_merge_spawn() {
  local rest=${1//\\$'\n'/ } cur="" pre tok
  while [[ $rest =~ $SPLIT_RE ]]; do
    pre=${BASH_REMATCH[1]} tok=${BASH_REMATCH[2]} rest=${BASH_REMATCH[3]}
    case $tok in
      \'* | \"*) cur+=$pre$tok; [ ${#tok} -gt 1 ] || { cur+=$rest; rest=""; } ;;
      *) runs_merge_spawn "$cur$pre" && return 0; cur="" ;;
    esac
  done
  runs_merge_spawn "$cur$rest"
}

if [[ $CMD == *--merge* ]] && any_merge_spawn "$(strip_heredocs "$CMD")" && ! merge_spawn_call "$CMD"; then
  jq -n --arg r "Merge grant: a worker-spawn.sh call with --merge runs as one plain call, bash <plugin-root>/scripts/worker-spawn.sh <arguments> --merge, with literal values and no variable, heredoc, chain, subshell or redirect, because merge-guard.sh counts the grant only in that shape." \
    '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:"deny",permissionDecisionReason:$r}}'
  exit 0
fi
mode=$(printf '%s' "$INPUT" | jq -r '.permission_mode // empty' 2>/dev/null)
case $mode in default | plan | acceptEdits | auto | dontAsk | bypassPermissions) ;; *) exit 0 ;; esac
dir=$(printf '%s' "$INPUT" | jq -r '.scratchpad_dir // empty' 2>/dev/null)
if [ ! -d "$dir" ]; then  # Claude Code before 2.1.257 sends no scratchpad_dir
  dir=$(session_scratchpads "$(printf '%s' "$INPUT" | jq -r '.session_id // empty')" | head -1)
fi
[ -d "$dir" ] || exit 0
printf 'permission_mode: %s\n' "$mode" > "$dir/$WORKER_SPAWN_MODE_FILE.tmp" && mv "$dir/$WORKER_SPAWN_MODE_FILE.tmp" "$dir/$WORKER_SPAWN_MODE_FILE"
exit 0
