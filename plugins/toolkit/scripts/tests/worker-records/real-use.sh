#!/usr/bin/env bash
# Bounded headless check of the worker records on this plugin copy: a print lead spawns a worker, a fork lists it, a fresh lead adopts and removes it.
# Starts no session unless TOOLKIT_REAL_USE=1. The --check-init, --check-transcript and --spawn-argv modes start none and the worker-records suite runs them.
# Exit 0 OK, 1 FAIL <assert>, 2 not enabled, 3 spawn argv, 4 NESTED, 5 DENIED, 6 BUDGET, 7 PLUGINS, 8 TIMEOUT, 9 NOSEND.
set -uo pipefail

init_ok() {  # $1 stream-json output of one print call, $2 the expected plugin root
  jq -e -s --arg p "$2" '[.[] | select(.type == "system" and .subtype == "init")][0].plugins
    | map(select(.name == "toolkit")) | length == 1 and .[0].path == $p and .[0].source == "toolkit@inline"' "$1" >/dev/null
}
transcript_ok() {  # $1 transcript of one background session, $2 the expected plugin root
  jq -e -s --arg d "Toolkit doctrine: read the index at " --arg p "$2" '[.[] | select(.type == "attachment"
      and .attachment.type == "hook_success" and .attachment.hookEvent == "SessionStart")
    | .attachment.stdout // "" | select(contains($d))] | length == 1 and (.[0] | contains($d + $p + "/CLAUDE.md"))' "$1" >/dev/null
}
spawn_argv() {  # $1 temporary root, $2 lead id, $3 plugin root, $4 the worker's cwd
  local sp="$1/$2/scratchpad"
  mkdir -p "$sp" && printf '%s\n' 'Wait for one message from the lead, then stop.' 'Skip any question form that the session start asks for, and show the user none.' > "$1/$2/task.md" || return 1
  printf 'permission_mode: default\n' > "$sp/worker-spawn-mode" || return 1  # after the task file, so worker-spawn.sh reads the record as fresh
  printf '%s\n' bash "$3/scripts/worker-spawn.sh" --scratchpad "$sp" --type investigate --key t3a-proof --plan - --note - \
    --lead-name t3a-proof-lead --model sonnet --effort low --task-file "$1/$2/task.md" --cwd "$4"
}
case "${1:-}" in
  --check-init) init_ok "$2" "$3" || { echo PLUGINS; exit 7; }; echo OK; exit 0 ;;
  --check-transcript) transcript_ok "$2" "$3" || { echo PLUGINS; exit 7; }; echo OK; exit 0 ;;
  --spawn-argv) spawn_argv "$2" "$3" "$4" "$5" || exit 3; exit 0 ;;
esac

if [ "${TOOLKIT_REAL_USE:-}" != 1 ]; then
  echo "usage: TOOLKIT_REAL_USE=1 bash real-use.sh | real-use.sh --check-init <file> <root> | --check-transcript <file> <root> | --spawn-argv <tmp> <lead id> <plugin root> <cwd>" >&2
  exit 2
fi
echo "Cost: about 0.48 to 0.63 USD on Sonnet in measured runs, for three print calls capped at 0.50, 2 and 1 USD, one background probe and one low-effort worker. The run stops at 540 s."
START=$(date +%s)
LIMIT=540
unset CLAUDE_CODE_SESSION_ID TOOLKIT_LEAD_FLOWS
for t in claude jq python3; do command -v "$t" >/dev/null 2>&1 || { echo "FAIL $t not found"; exit 1; }; done

WT=$(cd "$(dirname "$0")/../../../../.." && pwd -P)
P="$WT/plugins/toolkit"
TMP=$(mktemp -d)
newid() { python3 -I -c 'import uuid; print(uuid.uuid4())'; }
B=$(newid) C=$(newid) D=$(newid)
W="" WS="" PROBE="" PSID="" REMOVED=0 LEADSTATE=""
export TOOLKIT_STATE_DIR="$TMP/state"
. "$P/scripts/lib/agents-list.sh" || { echo "FAIL scripts/lib/agents-list.sh not found"; exit 1; }
. "$P/hooks/lib/session-scratchpad.sh" || { echo "FAIL hooks/lib/session-scratchpad.sh not found"; exit 1; }
PROJ=$(projects_root)
cd "$WT" || { echo "FAIL cannot enter $WT"; exit 1; }

end_row() { claude stop "$1" >/dev/null 2>&1 </dev/null; claude rm "$1" >/dev/null 2>&1 </dev/null; }
# Ends the probe and the worker by their own ids. The print sessions end with their processes, which bounded waits for or kills.
cleanup() {
  [ -z "$PROBE" ] || end_row "$PROBE"
  PROBE=""
  [ -n "$WS" ] || WS=$(grep -oE 'STARTED [0-9a-f]{8} worker-investigate-t3a-proof' "$TMP/b.out" 2>/dev/null | head -1 | cut -d' ' -f2)
  [ -z "$WS" ] || [ "$REMOVED" = 1 ] || end_row "$WS"
}
finish() {  # $1 exit, $2 line
  cleanup
  echo "$2"
  if [ "$1" = 0 ]; then rm -r "$TMP"; else echo "temporary state kept at $TMP" >&2; fi
  exit "$1"
}
fail() { finish 1 "FAIL $1"; }
tick() { [ $(( $(date +%s) - START )) -lt $LIMIT ] || finish 8 "TIMEOUT after $LIMIT s"; }
# $1 stdout file, $2 stderr file, then the command. Sets RC, and ends the run with TIMEOUT once the deadline passes.
bounded() {
  local out=$1 err=$2 pid
  shift 2
  "$@" >"$out" 2>"$err" </dev/null &
  pid=$!
  while kill -0 "$pid" 2>/dev/null; do
    if [ $(( $(date +%s) - START )) -ge $LIMIT ]; then
      kill "$pid" 2>/dev/null
      wait "$pid" 2>/dev/null
      finish 8 "TIMEOUT after $LIMIT s in $1"
    fi
    sleep 1
  done
  wait "$pid"
  RC=$?
}
first_error() { { grep -m1 -v '^[[:space:]]*$' "$2"; grep -m1 -v '^[[:space:]]*$' "$1"; echo "no output"; } 2>/dev/null | head -1; }
# $1 stream-json output, $2 its stderr, $3 label. Checks one print call as every headless call needs.
check_print() {
  local sub denied
  sub=$(jq -s -r '[.[] | select(.type == "result")][0].subtype // empty' "$1" 2>/dev/null)
  [ -n "$sub" ] || finish 4 "NESTED $3: $(first_error "$1" "$2")"
  case $sub in *budget*) finish 6 "BUDGET $3: $sub" ;; esac
  if ! init_ok "$1" "$P"; then
    jq -s -r '[.[] | select(.type == "system" and .subtype == "init")][0].plugins[]? | "plugin: \(.name) \(.path) \(.source)"' "$1" 2>/dev/null
    finish 7 "PLUGINS $3: the init event does not list exactly one toolkit at $P with source toolkit@inline"
  fi
  jq -e -s '[.[] | select(.type == "system" and .subtype == "init")][0].tools | index("SendMessage")' "$1" >/dev/null 2>&1 ||
    finish 9 "NOSEND $3: the init event's tools hold no SendMessage"
  denied=$(jq -s -r '[.[] | select(.type == "result")][0].permission_denials[]? | .tool_name // "unknown"' "$1" 2>/dev/null | tr '\n' ' ')
  [ -z "$denied" ] || finish 5 "DENIED $3: $denied"
  [ "$sub" = success ] && [ "$RC" = 0 ] || fail "$3 ended with $sub, exit $RC"
}
transcript_of() { ls -t "$PROJ"/*/"$1".jsonl 2>/dev/null | head -1; }
# $1 session id. Prints its transcript once it holds a SessionStart hook record, waiting at most 60 s.
hook_transcript() {
  local i=0 f
  while [ $i -lt 120 ]; do
    tick
    f=$(transcript_of "$1")
    if [ -n "$f" ] && jq -e -s 'any(.[]; .type == "attachment" and .attachment.type == "hook_success" and .attachment.hookEvent == "SessionStart")' "$f" >/dev/null 2>&1; then
      echo "$f"
      return 0
    fi
    sleep 0.5
    i=$((i + 1))
  done
  transcript_of "$1"
}
# $1 kind, $2 jq condition over each fact, with .v its parsed value. Succeeds when at least one fact of the run's state file matches.
has_fact() {
  local n
  n=$(python3 -I "$P/scripts/state.py" get --kind "$1" --history --format json 2>/dev/null |
    jq -r --arg b "$B" --arg c "$C" --arg d "$D" --arg w "$W" "[.records[]? | . + {v: (.value | fromjson)} | select($2)] | length" 2>/dev/null)
  [ "${n:-0}" -ge 1 ] 2>/dev/null
}
# Prints the highest fact id of the run's state file, or 0 when it holds none.
top_id() { python3 -I "$P/scripts/state.py" get --history --format json 2>/dev/null | jq -r '[.records[]?.id] | max // 0' 2>/dev/null; }
# Reads the real state file only, and prints how many of its facts name session B, C or D or worker W, or the read's outcome.
real_named() {
  env -u TOOLKIT_STATE_DIR python3 -I "$P/scripts/state.py" get --history --format json 2>/dev/null |
    jq -r --arg b "$B" --arg c "$C" --arg d "$D" --arg w "$W" 'if .records then [.records[] | [.key, .value, .session] | map(strings) | join(" ")
      | select(contains($b) or contains($c) or contains($d) or contains($w))] | length else .outcome end' 2>/dev/null
}

# Preflight
HELP=$(claude --help 2>&1)
FORK=1
for f in --plugin-dir --allowedTools --max-budget-usd; do
  grep -qe "$f" <<<"$HELP" || fail "claude --help lists no $f"
done
grep -qe --fork-session <<<"$HELP" || { FORK=0; echo "SKIP fork C: claude --help lists no --fork-session, so only the first half runs"; }
bounded "$TMP/pre.out" "$TMP/pre.err" claude -p --plugin-dir "$P" --model sonnet --max-budget-usd 0.50 --output-format stream-json --verbose 'Reply with the single word ok.'
check_print "$TMP/pre.out" "$TMP/pre.err" preflight
bounded "$TMP/probe.out" "$TMP/probe.err" claude --bg --plugin-dir "$P" --model sonnet 'Reply with the single word ok.'
PROBE=$(tr -s ' \t' '\n\n' < "$TMP/probe.out" | grep -m1 -xE '[0-9a-f]{8}')
[ -n "$PROBE" ] || finish 4 "NESTED background probe: $(first_error "$TMP/probe.out" "$TMP/probe.err")"
i=0
while [ -z "$PSID" ] && [ $i -lt 10 ]; do
  [ $i = 0 ] || sleep 0.5
  PSID=$(agents_json --all | jq -r --arg s "$PROBE" '.[]? | select(.id == $s) | .sessionId // empty' 2>/dev/null | head -1)
  i=$((i + 1))
done
[ -n "$PSID" ] || fail "background probe: no agents row has id $PROBE"
PT=$(hook_transcript "$PSID")
end_row "$PROBE"
PROBE=""
[ -n "$PT" ] && transcript_ok "$PT" "$P" || finish 7 "PLUGINS background probe: no single toolkit session-start hook names $P/CLAUDE.md in ${PT:-a missing transcript}"

# Setup
CPAD="$TMP/$C/scratchpad"
mkdir -p "$TMP/$B/scratchpad" "$CPAD" "$TMP/$D/scratchpad"
ALLOW=(--allowedTools "Bash(bash $P/scripts/worker-spawn.sh *)" "Bash(bash $P/scripts/worker-watch.sh *)" "Bash(bash $P/scripts/worker-remove.sh *)" "Bash(python3 -I $P/scripts/worker-records.py *)" "SendMessage")

# Lead B
ARGV=$(spawn_argv "$TMP" "$B" "$P" "$WT") || finish 3 "FAIL spawn argv"
CMD=$(printf '%s' "$ARGV" | tr '\n' ' ')
tick
bounded "$TMP/b.out" "$TMP/b.err" claude -p --session-id "$B" --plugin-dir "$P" --model sonnet --max-budget-usd 2 "${ALLOW[@]}" --output-format stream-json --verbose \
  "Run this one command line with the Bash tool, exactly as it is: $CMD
The task file it names already exists, so do not write it. Once the command prints a line that starts with STARTED, send the worker session named worker-investigate-t3a-proof one message with the SendMessage tool: Thank you, you can stop now. Then stop."
check_print "$TMP/b.out" "$TMP/b.err" "lead B"
ENTRIES=$(python3 -I "$P/scripts/state.py" get --kind worker-entry --format json 2>/dev/null | jq -r '.records[]? | .value | fromjson | .worker_session' 2>/dev/null)
[ -n "$ENTRIES" ] && [ "$(printf '%s\n' "$ENTRIES" | wc -l | tr -d ' ')" = 1 ] || fail "worker entry"
W=$ENTRIES
WS=${W:0:8}
WT_FILE=$(hook_transcript "$W")
[ -n "$WT_FILE" ] && transcript_ok "$WT_FILE" "$P" || finish 7 "PLUGINS worker: no single toolkit session-start hook names $P/CLAUDE.md in ${WT_FILE:-a missing transcript}"
has_fact message-sent '.v.worker_session == $w and .v.lead_session == $b and .v.via == "send" and .v.result == "sent"' || fail "message-sent fact with via send"

# Fork C
WATCH_PAD="$TMP/$B/scratchpad" WATCH_SELF=$B
if [ "$FORK" = 1 ]; then
  tick
  bounded "$TMP/c.out" "$TMP/c.err" claude -p --resume "$B" --fork-session --session-id "$C" --plugin-dir "$P" --model sonnet --max-budget-usd 1 "${ALLOW[@]}" --output-format stream-json --verbose \
    "Run this one command with the Bash tool, exactly as it is, then stop: python3 -I $P/scripts/worker-records.py status --scratchpad $CPAD"
  check_print "$TMP/c.out" "$TMP/c.err" "fork C"
  if [ -z "$(transcript_of "$C")" ]; then
    C=$(jq -s -r '[.[] | select(.type == "system" and .subtype == "init")][0].session_id // empty' "$TMP/c.out" 2>/dev/null)
    echo "fork C runs under the init event's session id $C"
  fi
  has_fact lead-succession '.v.session == $c and .v.previous == $b' || fail "lead-succession fact C to B"
  grep -qF "worker: worker-investigate-t3a-proof\\t$WS" "$TMP/c.out" || fail "fork C's status output lists the worker"
  python3 -I "$P/scripts/worker-records.py" status --lead "$C" --format json 2>/dev/null |
    jq -e --arg w "$W" 'any(.records[]?; .row == "worker" and .worker_session == $w)' >/dev/null 2>&1 || fail "a direct status of C lists the worker"
  WATCH_PAD=$CPAD WATCH_SELF=$C
fi
tick
WATCH0=$(top_id)
# A start grace of 0 makes the first round store the worker's state, so the watch leaves a fact that names the worker.
bounded "$TMP/watch.out" "$TMP/watch.err" bash "$P/scripts/worker-watch.sh" wait --scratchpad "$WATCH_PAD" --self "$WATCH_SELF" --bound 1 --interval 5 --start-grace 0
echo "watch exit $RC: $(grep -F "$WS" "$TMP/watch.out" | head -1)"
python3 -I "$P/scripts/state.py" get --kind worker-watch-state --history --format json 2>/dev/null |
  jq -e --arg w "$W" --arg l "$WATCH_SELF" --argjson n "${WATCH0:-0}" 'any(.records[]?; .id > $n and (.value | fromjson | .worker_session == $w and .lead_session == $l))' >/dev/null 2>&1 ||
  fail "the watch wrote a worker-watch-state fact for the worker under the watching lead"
has_fact message-receipt '.v.worker_session == $w' || fail "message-receipt fact"

# Fresh D
tick
DS=$(python3 -I "$P/scripts/worker-records.py" status --lead "$D" --outside --format json 2>/dev/null)
LEADSTATE=$(jq -r --arg w "$W" '[.records[]? | select(.row == "outside-entry" and .worker_session == $w)] | if length == 1 then .[0].lead_state else "count \(length)" end' <<<"$DS" 2>/dev/null)
case $LEADSTATE in gone | unproven) echo "the fresh lead sees the worker's lead as lead $LEADSTATE" ;; *) fail "D's status holds one outside entry with lead gone or unproven, got ${LEADSTATE:-no JSON}" ;; esac
jq -e '[.records[]? | select(.row == "outside")] | length == 1 and .[0].entries == 1' <<<"$DS" >/dev/null 2>&1 || fail "D's outside record counts entries 1"
AD=$(CLAUDE_CODE_SESSION_ID="$D" python3 -I "$P/scripts/worker-records.py" adopt --by-user --lead "$D" --worker "$W" 2>&1 | head -1)
case $AD in ADOPTED*) ;; *) fail "adopt --by-user ends in ADOPTED, got $AD" ;; esac
has_fact worker-entry '.v.worker_session == $w and .v.event == "adopted" and .writer == "person" and .session == $d' || fail "adopted event written by person with session D"
RM=$(CLAUDE_CODE_SESSION_ID="$D" bash "$P/scripts/worker-remove.sh" --scratchpad "$TMP/$D/scratchpad" --id "$WS" 2>&1 | head -1)
case $RM in REMOVED*) REMOVED=1 ;; *) fail "worker-remove.sh prints REMOVED, got $RM" ;; esac
has_fact worker-entry '.v.worker_session == $w and .v.event == "removed"' || fail "removed event"

# Nothing left running, and the real state file untouched
agents_json --all | jq -e --arg b "$B" --arg c "$C" --arg w "$W" --arg p "$PSID" \
  '[.[]? | select((.sessionId == $b or .sessionId == $c or .sessionId == $w or .sessionId == $p) and .pid != null)] | length == 0' >/dev/null 2>&1 ||
  fail "no session or worker this run started is still listed with a pid"
RN=$(real_named)
[ "$RN" = 0 ] || fail "the real state file holds no fact that names session B, C or D or worker W, got ${RN:-no reading}"
finish 0 "OK real use passed with the worker's lead read as lead $LEADSTATE"
