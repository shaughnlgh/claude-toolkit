#!/usr/bin/env bash
# Exercises session-start.sh's worker sessions line against a real scratchpad under /tmp/claude-<uid> and a fixture agents list.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters. Run directly, it supplies its own and prints a RESULT line.
# The directories it creates are removed inline at the end, because run-all.sh owns the EXIT trap. The real ~/.claude is never read.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  PASS=0; FAIL=0; FAILED_NAMES=()
  SSW_STANDALONE=1
fi

SSW_LINE="Worker sessions this session owns: worker-execute-demo (a1b2c3d4, working)."

# $1 source, $2 session id, $3 agents file, $4 work dir used as cwd and HOME, $5 optional transcript path. Prints the hook's additionalContext.
_ssw_hook() {
  (cd "$4" && jq -nc --arg src "$1" --arg s "$2" --arg t "${5:-}" '{source:$src,session_id:$s} + (if $t == "" then {} else {transcript_path:$t} end)' \
    | env -u TOOLKIT_COMPACT_HANDOFF -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR \
      HOME="$4" CLAUDE_PLUGIN_ROOT="$(cd "$ROOT/.." && pwd)" TOOLKIT_AGENTS_FILE="$3" bash "$ROOT/session-start.sh" 2>/dev/null) \
    | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null
}

# $1 label, $2 1 when the check held.
_ssw_report() {
  if [[ $2 -eq 1 ]]; then
    printf '  PASS  session-start-workers :: %s\n' "$1"
    PASS=$((PASS+1))
  else
    printf '  FAIL  session-start-workers :: %s\n' "$1"
    FAIL=$((FAIL+1))
    FAILED_NAMES+=("session-start-workers::$1")
  fi
}

_ssw_uc=1000
# $1 number. Prints a message uuid of 36 hex digits and dashes.
_ssw_uu() { printf '%08d-0000-0000-0000-%012d' "$1" "$1"; }
# $1 transcript file, then one argument per record: a number for a message uuid the transcripts may share, or an absolute path for a record that names a scratchpad.
_ssw_tr() {
  local f=$1 a; shift; : > "$f"
  for a in "$@"; do
    if [[ $a == /* ]]; then
      _ssw_uc=$((_ssw_uc+1))
      printf '{"type":"user","uuid":"%s","message":{"content":"scratchpad %s"}}\n' "$(_ssw_uu "$_ssw_uc")" "$a" >> "$f"
    else
      printf '{"type":"user","uuid":"%s","message":{"content":"hi"}}\n' "$(_ssw_uu "$a")" >> "$f"
    fi
  done
}

# $1 tmp, $2 work dir, $3 agents file. Each scenario builds a fake slug under /tmp/claude-<uid> and a projects folder of transcripts, and removes both.
_ssw_carry_checks() {
  local tmp=$1 work=$2 agents=$3 slug sp proj a b c n row row2 row3 ok ctx
  row=$'a1b2c3d4\tworker-execute-demo\texecute\tdemo\t1700000000'
  row2=$'deadbeef\tworker-plan-b\tplan\tb\t1700000000'
  row3=$'cafe0001\tworker-plan-c\tplan\tc\t1700000000'
  a="cx-a-$$"; b="cx-b-$$"; c="cx-c-$$"; n="cx-n-$$"

  slug="ssw-cx1-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  printf 'plan: x\nworker_model: sonnet\n' > "$sp/$a/scratchpad/flow-run-options"
  _ssw_tr "$proj/$a.jsonl" 1
  _ssw_tr "$proj/$n.jsonl" 1 "$sp/$a/scratchpad"
  ctx="$(_ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl")"
  ok=0; [[ -f "$sp/$n/scratchpad/workers" && -f "$sp/$n/scratchpad/flow-run-options" ]] && ok=1
  _ssw_report "a session id change copies workers and flow-run-options from the same-slug scratchpad" "$ok"
  ok=0; [[ "$ctx" == *"Scratchpad moved"* ]] && ok=1
  _ssw_report "the copy puts a Scratchpad moved line in the context" "$ok"
  ok=0; [[ "$ctx" == *"$SSW_LINE"* ]] && ok=1
  _ssw_report "on startup the copied workers appear in the owned workers line" "$ok"
  ok=0; [[ "$ctx" == *$'\ntoolkit:implementer: model sonnet, effort '* ]] && ok=1
  _ssw_report "the agent models read names the copied file's model" "$ok"
  rm -rf "$sp" "$proj"

  slug="ssw-cx5-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp-other/$a/scratchpad"
  printf '%s\n' "$row" > "$sp-other/$a/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 1
  _ssw_tr "$proj/$n.jsonl" 1 "$sp-other/$a/scratchpad"
  _ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl" >/dev/null
  ok=0; [[ ! -e "$sp/$n/scratchpad/workers" ]] && ok=1
  _ssw_report "a scratchpad under another slug is not copied" "$ok"
  rm -rf "$sp" "$sp-other" "$proj"

  slug="ssw-cx6-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 7
  _ssw_tr "$proj/$n.jsonl" 1 "$sp/$a/scratchpad"
  _ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl" >/dev/null
  ok=0; [[ ! -e "$sp/$n/scratchpad/workers" ]] && ok=1
  _ssw_report "a same-slug session that shares no message is not copied" "$ok"
  rm -rf "$sp" "$proj"

  slug="ssw-cx7-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad" "$sp/$b/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  printf '%s\n%s\n' "$row" "$row2" > "$sp/$b/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 1
  _ssw_tr "$proj/$b.jsonl" 1 2
  _ssw_tr "$proj/$n.jsonl" 1 2 "$sp/$a/scratchpad" "$sp/$b/scratchpad"
  _ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl" >/dev/null
  ok=0; grep -qF "$row2" "$sp/$n/scratchpad/workers" 2>/dev/null && ok=1
  _ssw_report "of two lineage candidates the one named last supplies the records" "$ok"
  rm -rf "$sp" "$proj"

  slug="ssw-cx8-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 1
  _ssw_tr "$proj/$b.jsonl" 1 "$sp/$a/scratchpad" 2
  _ssw_hook startup "$b" "$agents" "$work" "$proj/$b.jsonl" >/dev/null
  printf '%s\n' "$row3" >> "$sp/$b/scratchpad/workers"
  _ssw_tr "$proj/$c.jsonl" 1 "$sp/$a/scratchpad" 2 "$sp/$b/scratchpad" 3
  ctx="$(_ssw_hook startup "$c" "$agents" "$work" "$proj/$c.jsonl")"
  ok=0; grep -qF "$row3" "$sp/$c/scratchpad/workers" 2>/dev/null && ok=1
  _ssw_report "two session id changes in a row carry a line appended in between" "$ok"
  ok=0; [[ "$(printf '%s\n' "$ctx" | grep -c 'Scratchpad moved')" -eq 1 && "$ctx" == *"from $sp/$b/scratchpad into"* ]] && ok=1
  _ssw_report "the second change prints one Scratchpad moved line naming the previous scratchpad" "$ok"
  rm -rf "$sp" "$proj"

  slug="ssw-cx10-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 1
  printf '{"type":"user","uuid":"%s","message":{"content":"You are the worker session for a plan."}}\n' "$(_ssw_uu 1)" > "$proj/$n.jsonl"
  _ssw_tr "$proj/tail.tmp" "$sp/$a/scratchpad"
  cat "$proj/tail.tmp" >> "$proj/$n.jsonl"
  _ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl" >/dev/null
  ok=0; [[ ! -e "$sp/$n/scratchpad/workers" ]] && ok=1
  _ssw_report "a worker transcript copies nothing" "$ok"
  rm -rf "$sp" "$proj"

  slug="ssw-cx11-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 1
  _ssw_tr "$proj/$n.jsonl" 1 "$sp/$a/scratchpad"
  printf '{"type":"custom-title","customTitle":"worker-plan-x"}\n' >> "$proj/$n.jsonl"
  _ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl" >/dev/null
  ok=0; [[ ! -e "$sp/$n/scratchpad/workers" ]] && ok=1
  _ssw_report "a continued worker transcript copies nothing" "$ok"
  rm -rf "$sp" "$proj"

  slug="ssw-cx12-$$-$RANDOM"; sp="$tmp/$slug"; proj="$work/projects/$slug"
  mkdir -p "$proj" "$sp/$a/scratchpad" "$sp/$n/scratchpad"
  printf '%s\n' "$row" > "$sp/$a/scratchpad/workers"
  printf '%s\n' "$row2" > "$sp/$n/scratchpad/workers"
  _ssw_tr "$proj/$a.jsonl" 1
  _ssw_tr "$proj/$n.jsonl" 1 "$sp/$a/scratchpad"
  _ssw_hook startup "$n" "$agents" "$work" "$proj/$n.jsonl" >/dev/null
  ok=0; [[ "$(cat "$sp/$n/scratchpad/workers")" == "$row2" ]] && ok=1
  _ssw_report "a scratchpad that already holds workers is left alone" "$ok"
  rm -rf "$sp" "$proj"
}

run_session_start_workers_checks() {
  local tmp="/tmp/claude-$(id -u)" made_tmp="" sid="ssw-$$-$RANDOM$RANDOM" gone="ssw-gone-$$-$RANDOM$RANDOM" ok ctx work agents
  if [[ ! -d "$tmp" ]]; then
    mkdir -p "$tmp" && made_tmp=1
  fi
  SSW_BASE="$tmp/session-start-workers-$$"
  work="$SSW_BASE/work"
  agents="$SSW_BASE/agents.json"
  if ! mkdir -p "$work" "$SSW_BASE/$sid/scratchpad" "$SSW_BASE/$gone/scratchpad" \
    || ! printf 'a1b2c3d4\tworker-execute-demo\texecute\tdemo\t1700000000\n' > "$SSW_BASE/$sid/scratchpad/workers" \
    || ! printf 'deadbeef\tworker-plan-old\tplan\told\t1700000000\n' > "$SSW_BASE/$gone/scratchpad/workers" \
    || ! printf '[{"id":"a1b2c3d4","pid":4242,"sessionId":"w-1","name":"worker-execute-demo","kind":"background","status":"busy","state":"working","waitingFor":null}]\n' > "$agents"; then
    _ssw_report "setup" 0
    rm -rf "$SSW_BASE"
    return
  fi

  ctx="$(_ssw_hook resume "$sid" "$agents" "$work")"
  ok=0; [[ "$ctx" == *"$SSW_LINE"* && "$ctx" == *"worker-watch.sh wait --scratchpad $SSW_BASE/$sid/scratchpad "* ]] && ok=1
  _ssw_report "resume lists the owned live worker and the re-arm command" "$ok"
  ok=0; [[ "$ctx" == *"--scratchpad $SSW_BASE/$sid/scratchpad --self $sid with run_in_background."* ]] && ok=1
  _ssw_report "the re-arm command passes the session id as --self" "$ok"

  ctx="$(_ssw_hook compact "$sid" "$agents" "$work")"
  ok=0; [[ "$ctx" == *"$SSW_LINE"* && "$ctx" == *"worker-watch.sh wait --scratchpad $SSW_BASE/$sid/scratchpad --self $sid with run_in_background."* ]] && ok=1
  _ssw_report "compact lists the owned live worker and the full re-arm command" "$ok"

  ctx="$(_ssw_hook startup "$sid" "$agents" "$work")"
  ok=0; [[ -n "$ctx" && "$ctx" != *"Worker sessions this session owns"* ]] && ok=1
  _ssw_report "startup prints no worker sessions line" "$ok"

  ctx="$(_ssw_hook resume "$gone" "$agents" "$work")"
  ok=0; [[ -n "$ctx" && "$ctx" != *"Worker sessions this session owns"* ]] && ok=1
  _ssw_report "a workers file whose rows are all gone prints no line" "$ok"

  printf 'not json\n' > "$SSW_BASE/bad-agents.json"
  ctx="$(_ssw_hook resume "$sid" "$SSW_BASE/bad-agents.json" "$work")"
  ok=0; [[ "$ctx" == *"Worker sessions this session owns could not be listed"* && "$ctx" == *"worker-watch.sh wait --scratchpad $SSW_BASE/$sid/scratchpad --self $sid with run_in_background."* ]] && ok=1
  _ssw_report "a failed agents read still gives the full re-arm command" "$ok"

  _ssw_carry_checks "$tmp" "$work" "$agents"

  rm -rf "$SSW_BASE"
  [[ -n "$made_tmp" ]] && rmdir "$tmp" 2>/dev/null
}

if [[ -n "${SSW_STANDALONE:-}" ]]; then
  run_session_start_workers_checks
  echo
  echo "RESULT: $PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]] || exit 1
fi
