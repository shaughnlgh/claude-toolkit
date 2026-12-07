#!/usr/bin/env bash
# Exercises worker-spawn-mode.sh against real scratchpads under /tmp/claude-<uid>, which JSON fixtures cannot create or read back.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters. Run directly, it supplies its own and prints a RESULT line.
# The directories it creates are removed inline at the end, because run-all.sh owns the EXIT trap.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  PASS=0; FAIL=0; FAILED_NAMES=()
  WSM_STANDALONE=1
fi

# $1 session id, $2 permission mode, $3 command, $4 scratchpad_dir (empty for none). Prints the hook's stdout.
_wsm_hook() {
  jq -nc --arg s "$1" --arg m "$2" --arg c "$3" --arg d "$4" \
    '{session_id:$s,permission_mode:$m,tool_name:"Bash",tool_input:{command:$c}} + (if $d == "" then {} else {scratchpad_dir:$d} end)' \
    | bash "$ROOT/worker-spawn-mode.sh" 2>/dev/null
}

# $1 hook stdout. True when it is a PreToolUse deny whose reason starts "Merge grant:".
_wsm_is_merge_deny() {
  [[ "$(jq -r '.hookSpecificOutput | "\(.permissionDecision)|\(.permissionDecisionReason | .[0:12])"' <<<"$1" 2>/dev/null)" == 'deny|Merge grant:' ]]
}

# $1 label, $2 1 when the check held.
_wsm_report() {
  if [[ $2 -eq 1 ]]; then
    printf '  PASS  worker-spawn-mode :: %s\n' "$1"
    PASS=$((PASS+1))
  else
    printf '  FAIL  worker-spawn-mode :: %s\n' "$1"
    FAIL=$((FAIL+1))
    FAILED_NAMES+=("worker-spawn-mode::$1")
  fi
}

run_worker_spawn_mode_checks() {
  local tmp="/tmp/claude-$(id -u)" made_tmp="" sid="wsm-$$-$RANDOM$RANDOM" ok out pad
  local spawn="bash /opt/toolkit/scripts/worker-spawn.sh --type execute --key demo"
  if [[ ! -d "$tmp" ]]; then
    mkdir -p "$tmp" && made_tmp=1
  fi
  WSM_BASE="$tmp/worker-spawn-mode-$$"

  ok=1
  pad="$WSM_BASE/direct/scratchpad"
  if mkdir -p "$pad"; then
    out="$(_wsm_hook "$sid-a" auto "$spawn" "$pad")"
    [[ -z "$out" && "$(cat "$pad/worker-spawn-mode" 2>/dev/null)" == 'permission_mode: auto' && ! -e "$pad/worker-spawn-mode.tmp" ]] || ok=0
  else
    ok=0
  fi
  _wsm_report "a spawn command writes the one permission_mode line, no effort line, and prints nothing" "$ok"

  ok=1
  pad="$WSM_BASE/unrelated/scratchpad"
  if mkdir -p "$pad"; then
    out="$(_wsm_hook "$sid-b" auto "ls -la" "$pad")"
    [[ -z "$out" && -z "$(ls -A "$pad")" ]] || ok=0
  else
    ok=0
  fi
  _wsm_report "an unrelated command writes nothing and prints nothing" "$ok"

  ok=1
  pad="$WSM_BASE/unknown/scratchpad"
  if mkdir -p "$pad"; then
    out="$(_wsm_hook "$sid-c" someNewMode "$spawn" "$pad")"
    [[ -z "$out" && -z "$(ls -A "$pad")" ]] || ok=0
  else
    ok=0
  fi
  _wsm_report "an unknown permission mode writes nothing and prints nothing" "$ok"

  ok=1
  pad="$WSM_BASE/$sid-d/scratchpad"
  if mkdir -p "$pad"; then
    out="$(_wsm_hook "$sid-d" default "$spawn" "")"
    [[ -z "$out" && "$(cat "$pad/worker-spawn-mode" 2>/dev/null)" == 'permission_mode: default' ]] || ok=0
  else
    ok=0
  fi
  _wsm_report "a missing scratchpad_dir falls back to the scratchpad found by session_id and prints nothing" "$ok"

  local m="--type ship --key demo --plan p --lead-name lead"
  local plain="bash /x/scripts/worker-spawn.sh $m --merge"
  local nl=$'\n'

  out="$(_wsm_hook "$sid-e" auto "bash <<'EOS'${nl}${plain}${nl}EOS" "")"
  _wsm_is_merge_deny "$out" && ok=1 || ok=0
  _wsm_report "a heredoc body holding a --merge spawn is denied" "$ok"

  out="$(_wsm_hook "$sid-f" auto "SP=x; $plain" "")"
  _wsm_is_merge_deny "$out" && ok=1 || ok=0
  _wsm_report "a --merge spawn behind a variable assignment and a semicolon is denied" "$ok"

  ok=1
  pad="$WSM_BASE/merge-plain/scratchpad"
  if mkdir -p "$pad"; then
    out="$(_wsm_hook "$sid-g" auto "$plain" "$pad")"
    [[ -z "$out" && "$(cat "$pad/worker-spawn-mode" 2>/dev/null)" == 'permission_mode: auto' ]] || ok=0
  else
    ok=0
  fi
  _wsm_report "one plain --merge spawn prints nothing and records the mode" "$ok"

  out="$(_wsm_hook "$sid-h" auto "bash <<'EOS'${nl}bash /x/scripts/worker-spawn.sh $m${nl}EOS" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "a heredoc spawn with no --merge prints nothing" "$ok"

  out="$(_wsm_hook "$sid-i" auto "bash /x/scripts/worker-spawn.sh $m --lead-name 'a --merge b'" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "--merge inside a quoted --lead-name value prints nothing" "$ok"

  out="$(_wsm_hook "$sid-j" auto "grep -n -- --merge /x/scripts/worker-spawn.sh" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "a grep that only names the script and --merge prints nothing" "$ok"

  out="$(_wsm_hook "$sid-k" auto "bash '/x/scripts/worker-spawn.sh' $m --merge" "")"
  _wsm_is_merge_deny "$out" && ok=1 || ok=0
  _wsm_report "a --merge spawn with a single-quoted script path is denied" "$ok"

  out="$(_wsm_hook "$sid-l" auto "bash \"\$PL/scripts/worker-spawn.sh\" $m --merge" "")"
  _wsm_is_merge_deny "$out" && ok=1 || ok=0
  _wsm_report "a --merge spawn through a quoted variable path is denied" "$ok"

  out="$(_wsm_hook "$sid-m" auto "cat > f <<'EOF'${nl}${plain}${nl}EOF" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "a file-write heredoc body holding a --merge spawn line prints nothing" "$ok"

  out="$(_wsm_hook "$sid-n" auto "SP=x $plain" "")"
  _wsm_is_merge_deny "$out" && ok=1 || ok=0
  _wsm_report "a --merge spawn behind a variable assignment prefix is denied" "$ok"

  out="$(_wsm_hook "$sid-o" auto "bash /x/scripts/worker-spawn.sh $m --note \$N --merge" "")"
  _wsm_is_merge_deny "$out" && ok=1 || ok=0
  _wsm_report "a --merge spawn with a variable in an argument is denied" "$ok"

  local shape
  for shape in "/bin/bash /x/scripts/worker-spawn.sh $m --merge" "bash -e /x/scripts/worker-spawn.sh $m --merge" "env bash /x/scripts/worker-spawn.sh $m --merge" \
    "timeout 60 bash /x/scripts/worker-spawn.sh $m --merge" "/x/scripts/worker-spawn.sh $m --merge" "bash -c 'bash /x/scripts/worker-spawn.sh $m --merge'" \
    "bash /x/scripts/worker-spawn.sh $m \\${nl}--merge"; do
    out="$(_wsm_hook "$sid-p" auto "$shape" "")"
    _wsm_is_merge_deny "$out" && ok=1 || ok=0
    _wsm_report "a --merge spawn in the shape '${shape//$nl/<nl>}' is denied" "$ok"
  done

  out="$(_wsm_hook "$sid-q" auto "$plain$nl" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "one plain --merge spawn ending in a newline prints nothing" "$ok"

  out="$(_wsm_hook "$sid-r" auto "bash /x/scripts/worker-spawn.sh $m --note '/n/a (1) & b/plan.md' --merge" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "a --merge spawn whose quoted note path holds a parenthesis and an ampersand prints nothing" "$ok"

  out="$(_wsm_hook "$sid-s" auto "bash /x/scripts/worker-spawn.sh $m --seat # --merge" "")"
  [[ -z "$out" ]] && ok=1 || ok=0
  _wsm_report "--merge in a trailing comment prints nothing" "$ok"

  rm -rf "$WSM_BASE"
  [[ -n "$made_tmp" ]] && rmdir "$tmp" 2>/dev/null
}

if [[ -n "${WSM_STANDALONE:-}" ]]; then
  run_worker_spawn_mode_checks
  echo
  echo "RESULT: $PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]] || exit 1
fi
