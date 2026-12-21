#!/usr/bin/env bash
# Exercises session-start.sh's worker records call against a temporary state folder, transcripts under a temporary HOME, scratchpads under /tmp/claude-<uid> and a fixture agents list.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters. Run directly, it supplies its own and prints a RESULT line.
# The directories it creates are removed inline at the end, because run-all.sh owns the EXIT trap. The real ~/.claude is never read.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  PASS=0; FAIL=0; FAILED_NAMES=()
  SSW_STANDALONE=1
fi

SSW_PA=88888888-8888-4888-8888-888888888888
SSW_SN=77777777-7777-4777-8777-777777777777
SSW_X=55555555-5555-4555-8555-555555555555
SSW_SB=66666666-6666-4666-8666-666666666666
SSW_W1=a1a1a1a1-0000-4000-8000-000000000001
SSW_LINE="Worker sessions this lead owns: worker-plan-a (a1a1a1a1, running)."
SSW_UNLISTED="Worker sessions this lead owns could not be listed."

# $1 source, $2 session id, $3 agents file, $4 cwd, also HOME unless $7 names one, $5 transcript path, $6 plugin root or empty, $7 HOME. Prints the hook's additionalContext.
_ssw_hook() {
  (cd "$4" && jq -nc --arg src "$1" --arg s "$2" --arg t "$5" '{source:$src,session_id:$s,transcript_path:$t}' \
    | env -u TOOLKIT_COMPACT_HANDOFF -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u CLAUDE_CODE_SESSION_ID -u TOOLKIT_PROJECTS_DIR \
      HOME="${7:-$4}" CLAUDE_PLUGIN_ROOT="${6:-$(cd "$ROOT/.." && pwd)}" TOOLKIT_AGENTS_FILE="$3" bash "$ROOT/session-start.sh" 2>/dev/null) \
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

# $1 number. Prints a message uuid.
_ssw_uu() { printf 'dddddddd-0000-4000-8000-%012d' "$1"; }
# $1 transcript file, then one argument per record: a number for a message uuid the transcripts may share, or an absolute path for a record that names a scratchpad.
_ssw_tr() {
  local f=$1 a n=1000; shift; mkdir -p "$(dirname "$f")"; : > "$f"
  for a in "$@"; do
    if [[ $a == /* ]]; then
      n=$((n+1))
      printf '{"type":"user","uuid":"%s","message":{"content":"scratchpad %s"}}\n' "$(_ssw_uu "$n")" "$a" >> "$f"
    else
      printf '{"type":"user","uuid":"%s","message":{"content":"hi"}}\n' "$(_ssw_uu "$a")" >> "$f"
    fi
  done
}
# Seeds a fact through state.py with no state folder prefix of its own: $1 kind, $2 value, $3 session.
_ssw_put() { python3 -I "$ROOT/../scripts/state.py" put --plan - --kind "$1" --value "$2" --writer script --session "$3" >/dev/null || _ssw_report "seed $1" 0; }
# $1 worker session, $2 lead session.
_ssw_entry() {
  _ssw_put worker-entry "{\"worker_session\":\"$1\",\"name\":\"worker-plan-a\",\"type\":\"plan\",\"plan\":\"-\",\"lead_session\":\"$2\",\"spawned_by\":\"$2\",\"event\":\"spawned\",\"cwd\":\"/tmp\"}" "$2"
}
# Prints the count of lead-succession facts, and with $1 those whose session is $1.
_ssw_succ() {
  python3 -I -c 'import json,os,sqlite3,sys
p = os.path.join(os.environ["TOOLKIT_STATE_DIR"], "state.db")
rows = sqlite3.connect(p).execute("select value from facts where kind = ?", ("lead-succession",)).fetchall() if os.path.exists(p) else []
print(sum(1 for (v,) in rows if len(sys.argv) < 2 or json.loads(v).get("session") == sys.argv[1]))' "$@"
}
# Prints time.monotonic in seconds, which every process reads from one system clock.
_ssw_now() { python3 -I -c 'import time; print("%.3f" % time.monotonic())'; }
# CPU seconds, user plus system, of one _ssw_hook call and every process it waited for. The call's context goes to $SSW_BASE/ctx.out. Bash 5 prints times with the locale's decimal mark.
_ssw_cpu() { ( _ssw_hook "$@" > "$SSW_BASE/ctx.out"; times ) | python3 -I -c 'import re,sys; print("%.3f" % sum(int(m) * 60 + float(s) for m, s in re.findall(r"(\d+)m([\d.]+)s", sys.stdin.read().replace(",", "."))))'; }

# $1 work dir, $2 agents file, $3 slug. A compact inside a repo whose seat-check, topic-recall and agents read exit at once, with no candidates and then with 4 of 4 MiB.
_ssw_budget_checks() {
  local work=$1 agents=$2 slug=$3 plugin="$SSW_BASE/plugin" repo="$SSW_BASE/repo" proj f i t0 t1 t2 c1 c2 s x ok ctx
  proj="$work/.claude/projects/$slug"
  mkdir -p "$plugin/scripts" "$repo" "$(scratchpad_root_ssw)/$slug/$SSW_SB/scratchpad"
  for f in "$ROOT"/../scripts/*; do ln -s "$f" "$plugin/scripts/$(basename "$f")"; done
  rm -f "$plugin/scripts/seat-check.sh" "$plugin/scripts/topic-recall.py"
  printf '#!/bin/sh\nexit 0\n' > "$plugin/scripts/seat-check.sh"
  printf 'import sys\nsys.exit(0)\n' > "$plugin/scripts/topic-recall.py"
  git -C "$repo" init -q 2>/dev/null || { _ssw_report "budget setup" 0; return; }
  _ssw_tr "$proj/$SSW_SB.jsonl" 1
  printf 'handoff text\n' > "$(scratchpad_root_ssw)/$slug/$SSW_SB/scratchpad/compact-handoff.md"
  t0=$(_ssw_now); c1=$(_ssw_cpu compact "$SSW_SB" "$agents" "$repo" "$proj/$SSW_SB.jsonl" "$plugin" "$work"); t1=$(_ssw_now)
  t1=$(python3 -I -c 'import sys; print("%.3f" % (float(sys.argv[2]) - float(sys.argv[1])))' "$t0" "$t1")
  i=1
  while [[ $i -le 4 ]]; do
    _ssw_entry "$(printf 'c1c1c1c1-0000-4000-8000-%012d' "$i")" "$(printf 'cacacaca-0000-4000-8000-%012d' "$i")"
    python3 -I -c 'import sys
path, first, n = sys.argv[1], int(sys.argv[2]), int(sys.argv[3])
with open(path, "w") as f:
    for i in range(first, first + n):
        f.write("{\"type\":\"user\",\"uuid\":\"eeeeeeee-0000-4000-8000-%012d\",\"message\":{\"role\":\"user\",\"content\":\"%s\"}}\n" % (i, "x" * 80))' \
      "$proj/$(printf 'cacacaca-0000-4000-8000-%012d' "$i").jsonl" $((i * 100000)) 26500
    i=$((i+1))
  done
  printf '{"type":"user","uuid":"eeeeeeee-0000-4000-8000-%012d","message":{"content":"hi"}}\n' 426497 426498 426499 >> "$proj/$SSW_SB.jsonl"
  printf 'handoff text\n' > "$(scratchpad_root_ssw)/$slug/$SSW_SB/scratchpad/compact-handoff.md"
  t0=$(_ssw_now); c2=$(_ssw_cpu compact "$SSW_SB" "$agents" "$repo" "$proj/$SSW_SB.jsonl" "$plugin" "$work"); t2=$(_ssw_now)
  t2=$(python3 -I -c 'import sys; print("%.3f" % (float(sys.argv[2]) - float(sys.argv[1])))' "$t0" "$t2")
  ctx=$(cat "$SSW_BASE/ctx.out")
  ok=0; [[ "$ctx" == *"Worker sessions this lead owns: worker-plan-a (c1c1c1c1, unlisted)"* && "$ctx" == *"Compact handoff written by this session before compaction:"* ]] && ok=1
  _ssw_report "a compact with 4 candidates of 4 MiB injects the worker line and the compaction handoff line" "$ok"
  if ! python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) >= 0.05 else 1)' "$c1"; then
    _ssw_report "the baseline compact read no CPU time" 0
    return
  fi
  s=$(python3 -I -c 'import sys
w1, c1, w2, c2 = map(float, sys.argv[1:])
print("%.3f" % (w2 - c2 * max(1.0, w1 / c1)))' "$t1" "$c1" "$t2" "$c2")
  x=$(python3 -I -c 'import sys; print("%.3f" % (float(sys.argv[2]) - float(sys.argv[1]) + float(sys.argv[3])))' "$c1" "$c2" "$s")
  ok=0; python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[2]) < float(sys.argv[1]) + 1.8 + 1.5 else 1)' "$c1" "$c2" && ok=1
  _ssw_report "the 4 MiB compact uses less CPU time than its baseline of ${c1} s plus 1.8 s plus 1.5 s (used ${c2} s)" "$ok"
  ok=0; python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) < 3.3 else 1)' "$x" && ok=1
  _ssw_report "the 4 MiB compact's extra work plus its load-adjusted stall stays under 3.3 s (read ${x} s)" "$ok"
}
scratchpad_root_ssw() { printf '/tmp/claude-%s\n' "$(id -u)"; }

run_session_start_workers_checks() {
  local tmp made_tmp="" slug work agents proj sp ctx ok n
  tmp="$(scratchpad_root_ssw)"
  if [[ ! -d "$tmp" ]]; then
    mkdir -p "$tmp" && made_tmp=1
  fi
  SSW_BASE="$tmp/session-start-workers-$$"
  mkdir -p "$SSW_BASE" || { _ssw_report "setup" 0; return; }
  unset CLAUDE_CONFIG_DIR
  local TOOLKIT_STATE_DIR="$SSW_BASE/state"
  export TOOLKIT_STATE_DIR
  slug="ssw-$$-$RANDOM"; work="$SSW_BASE/work"; proj="$work/.claude/projects/$slug"; sp="$tmp/$slug"
  agents="$SSW_BASE/agents.json"
  mkdir -p "$proj" || { _ssw_report "setup" 0; rm -rf "$SSW_BASE"; return; }
  printf '[{"id":"a1a1a1a1","pid":4242,"sessionId":"%s","name":"worker-plan-a","kind":"background","status":"busy","state":"working","waitingFor":null}]\n' "$SSW_W1" > "$agents"
  printf '[]\n' > "$SSW_BASE/empty-agents.json"

  ctx="$(_ssw_hook startup "$SSW_SN" "$agents" "$work" "$proj/$SSW_SN.jsonl")"
  ok=0; [[ ! -e "$TOOLKIT_STATE_DIR" && "$ctx" != *"Worker sessions"* && "$ctx" != *"Worker records:"* ]] && ok=1
  _ssw_report "with no state file and no transcript nothing is injected and no state folder is made" "$ok"

  _ssw_put lead-succession "{\"session\":\"$SSW_X\",\"previous\":\"$SSW_SB\"}" "$SSW_X"
  _ssw_tr "$proj/$SSW_X.jsonl" 9
  ctx="$(_ssw_hook compact "$SSW_X" "$SSW_BASE/empty-agents.json" "$work" "$proj/$SSW_X.jsonl")"
  ok=0; [[ -n "$ctx" && "$ctx" != *"Worker sessions"* && "$ctx" != *"Worker records:"* ]] && ok=1
  _ssw_report "a compact with no workers injects no worker line" "$ok"

  _ssw_entry "$SSW_W1" "$SSW_PA"
  _ssw_tr "$proj/$SSW_PA.jsonl" 1 2
  _ssw_tr "$proj/$SSW_SN.jsonl" 1 2 3
  ctx="$(_ssw_hook resume "$SSW_SN" "$agents" "$work" "$proj/$SSW_SN.jsonl")"
  ok=0; [[ "$(_ssw_succ "$SSW_SN")" -eq 1 ]] && ok=1
  _ssw_report "a resume with a predecessor writes the succession fact" "$ok"
  ok=0; [[ "$ctx" == *"$SSW_LINE Re-arm the worker watch unless one runs: start bash "*"/scripts/worker-watch.sh wait --scratchpad $sp/$SSW_SN/scratchpad --self $SSW_SN with run_in_background."* ]] && ok=1
  _ssw_report "the resume injects the line naming the worker and the re-arm command" "$ok"
  ok=0; [[ -d "$sp/$SSW_SN/scratchpad" ]] && ok=1
  _ssw_report "the worker line's scratchpad folder exists for the re-arm command" "$ok"

  n=$(_ssw_succ)
  ctx="$(_ssw_hook resume "$SSW_SN" "$agents" "$work" "$proj/$SSW_SN.jsonl")"
  ok=0; [[ "$(_ssw_succ)" -eq "$n" && "$ctx" == *"$SSW_LINE"* ]] && ok=1
  _ssw_report "a session whose own id already has a succession fact writes none and still lists its worker" "$ok"

  local SSW_WK=34343434-3434-4434-8434-343434343434
  n=$(_ssw_succ)
  printf '{"type":"user","uuid":"%s","message":{"content":"You are the worker session worker-plan-b. Your lead is the session \\"lead-x\\"."}}\n' "$(_ssw_uu 1)" > "$proj/$SSW_WK.jsonl"
  printf '{"type":"user","uuid":"%s","message":{"content":"hi"}}\n' "$(_ssw_uu 2)" >> "$proj/$SSW_WK.jsonl"
  ctx="$(_ssw_hook resume "$SSW_WK" "$agents" "$work" "$proj/$SSW_WK.jsonl")"
  ok=0; [[ "$(_ssw_succ)" -eq "$n" && "$(_ssw_succ "$SSW_WK")" -eq 0 && "$ctx" != *"Worker sessions"* ]] && ok=1
  _ssw_report "a worker transcript that holds the newest message of a predecessor owning a worker writes nothing and injects no worker line" "$ok"

  printf 'not json\n' > "$SSW_BASE/bad-agents.json"
  ctx="$(_ssw_hook resume "$SSW_SN" "$SSW_BASE/bad-agents.json" "$work" "$proj/$SSW_SN.jsonl")"
  ok=0; [[ "$ctx" == *"$SSW_UNLISTED List them with python3 -I "*"/scripts/worker-records.py status --lead $SSW_SN. Re-arm the worker watch unless one runs: "*"--self $SSW_SN with run_in_background."* ]] && ok=1
  _ssw_report "a failed agents read injects the could-not-list line with the status call and the re-arm command" "$ok"

  mkdir -p "$SSW_BASE/junk"; printf 'not a database\n' > "$SSW_BASE/junk/state.db"
  ctx="$(TOOLKIT_STATE_DIR="$SSW_BASE/junk" _ssw_hook resume "$SSW_SN" "$agents" "$work" "$proj/$SSW_SN.jsonl")"
  ok=0; [[ "$ctx" != *"Worker sessions"* ]] && ok=1
  _ssw_report "a session-start call that exits non-zero in a session that never ran worker-spawn.sh injects no worker line" "$ok"
  printf '{"type":"assistant","uuid":"%s","message":{"content":"bash worker-spawn.sh --type plan"}}\n' "$(_ssw_uu 4)" >> "$proj/$SSW_SN.jsonl"
  ctx="$(TOOLKIT_STATE_DIR="$SSW_BASE/junk" _ssw_hook resume "$SSW_SN" "$agents" "$work" "$proj/$SSW_SN.jsonl")"
  ok=0; [[ "$ctx" == *"$SSW_UNLISTED"* && "$ctx" != *"$SSW_LINE"* ]] && ok=1
  _ssw_report "a session-start call that exits non-zero in a lead that ran worker-spawn.sh injects the could-not-list line" "$ok"

  mkdir -p "$SSW_BASE/fresh"
  ctx="$( (cd "$SSW_BASE/fresh" && jq -nc --arg s "$SSW_SN" --arg t "$proj/$SSW_SN.jsonl" '{source:"resume",session_id:$s,transcript_path:$t}' \
    | env -u TOOLKIT_STATE_DIR -u TOOLKIT_COMPACT_HANDOFF -u CLAUDE_CODE_SESSION_ID HOME="$SSW_BASE/fresh" CLAUDE_PLUGIN_ROOT="$(cd "$ROOT/.." && pwd)" TOOLKIT_AGENTS_FILE="$agents" bash "$ROOT/session-start.sh" 2>/dev/null) \
    | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
  ok=0; [[ -n "$ctx" && "$ctx" != *"Worker sessions"* && ! -e "$SSW_BASE/fresh/.claude/toolkit" ]] && ok=1
  _ssw_report "a fresh HOME with no state file injects nothing and creates no state folder" "$ok"

  mkdir -p "$sp/$SSW_PA/scratchpad"
  printf 'plan: x\nworker_model: sonnet\n' > "$sp/$SSW_PA/scratchpad/flow-run-options"
  _ssw_tr "$proj/$SSW_X.jsonl" 1 "$sp/$SSW_PA/scratchpad"
  ctx="$(_ssw_hook startup "$SSW_X" "$agents" "$work" "$proj/$SSW_X.jsonl")"
  ok=0; [[ -f "$sp/$SSW_X/scratchpad/flow-run-options" && "$ctx" == *"Scratchpad moved: this session id changed, so the toolkit copied flow-run-options from $sp/$SSW_PA/scratchpad into"* ]] && ok=1
  _ssw_report "a moved session gets flow-run-options copied from the earlier scratchpad and says so" "$ok"

  _ssw_budget_checks "$work" "$SSW_BASE/empty-agents.json" "$slug-budget" < /dev/null
  rm -rf "$tmp/$slug-budget"

# Review cases

  local SSW_ST=12121212-1212-4212-8212-121212121212
  _ssw_tr "$proj/$SSW_ST.jsonl" 1 2 5
  ctx="$(_ssw_hook startup "$SSW_ST" "$agents" "$work" "$proj/$SSW_ST.jsonl")"
  ok=0; [[ "$(_ssw_succ "$SSW_ST")" -eq 1 && "$ctx" == *"Worker sessions this lead owns: worker-plan-a (a1a1a1a1, running)"* ]] && ok=1
  _ssw_report "a startup whose transcript holds a predecessor's records writes the succession fact and lists the predecessor's worker" "$ok"

  rm -rf "$SSW_BASE" "$sp"
  [[ -n "$made_tmp" ]] && rmdir "$tmp" 2>/dev/null
}

if [[ -n "${SSW_STANDALONE:-}" ]]; then
  run_session_start_workers_checks
  echo
  echo "RESULT: $PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]] || exit 1
fi
