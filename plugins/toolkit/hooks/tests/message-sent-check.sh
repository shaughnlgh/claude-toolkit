#!/usr/bin/env bash
# Exercises message-sent.sh with recorded SendMessage payloads against a temporary state folder, and with malformed stdin, which a JSON fixture cannot hold.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters. Run directly, it supplies its own and prints a RESULT line.
# The temp directory is removed inline at the end, because run-all.sh owns the EXIT trap.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  PASS=0; FAIL=0; FAILED_NAMES=()
  MS_STANDALONE=1
fi

MS_LEAD=11111111-1111-4111-8111-111111111111
MS_W1=a1a1a1a1-0000-4000-8000-000000000001
MS_MID=e1e1e1e1-0000-4000-8000-000000000001
MS_PAYLOADS="$ROOT/../scripts/tests/worker-records/fixtures/payloads"

# $1 label, $2 1 when the check held.
_ms_report() {
  if [[ $2 -eq 1 ]]; then
    printf '  PASS  message-sent :: %s\n' "$1"
    PASS=$((PASS+1))
  else
    printf '  FAIL  message-sent :: %s\n' "$1"
    FAIL=$((FAIL+1))
    FAILED_NAMES+=("message-sent::$1")
  fi
}

# Reads stdin as the payload and runs the hook. Sets MS_OUT to its stdout and MS_RC to its exit.
_ms_hook() {
  MS_OUT="$(env -u CLAUDE_CODE_SESSION_ID bash "$ROOT/message-sent.sh" 2>/dev/null)"; MS_RC=$?
}

# Prints the count of facts of kind $1, or of every kind with no argument, in the state file.
_ms_facts() {
  python3 -I -c 'import os,sqlite3,sys
p = os.path.join(os.environ["TOOLKIT_STATE_DIR"], "state.db")
if not os.path.exists(p): print(0); sys.exit()
q, a = ("select count(*) from facts where kind = ?", sys.argv[1:]) if len(sys.argv) > 1 else ("select count(*) from facts", [])
print(sqlite3.connect(p).execute(q, a).fetchone()[0])' "$@"
}

# Prints the values of every message-sent fact, one JSON object per line.
_ms_sent_values() {
  python3 -I -c 'import os,sqlite3
c = sqlite3.connect(os.path.join(os.environ["TOOLKIT_STATE_DIR"], "state.db"))
for (v,) in c.execute("select value from facts where kind = ? order by id", ("message-sent",)): print(v)'
}

run_message_sent_checks() {
  local ok n before
  MS_TMP="$(mktemp -d)" && MS_TMP="$(cd "$MS_TMP" && pwd -P)" || { echo "FATAL: mktemp failed for the message-sent checks" >&2; return 1; }
  unset CLAUDE_CONFIG_DIR
  local TOOLKIT_STATE_DIR="$MS_TMP/state"
  export TOOLKIT_STATE_DIR

  _ms_hook < "$MS_PAYLOADS/to-name.json"
  ok=0; [[ $MS_RC -eq 0 && -z "$MS_OUT" && ! -e "$TOOLKIT_STATE_DIR" ]] && ok=1
  _ms_report "with no state file a send exits 0, prints nothing and creates no state folder" "$ok"

  python3 -I "$ROOT/../scripts/state.py" put --plan - --kind worker-entry --writer script --session "$MS_LEAD" \
    --value "{\"worker_session\":\"$MS_W1\",\"name\":\"worker-plan-a\",\"type\":\"plan\",\"plan\":\"-\",\"lead_session\":\"$MS_LEAD\",\"spawned_by\":\"$MS_LEAD\",\"event\":\"spawned\",\"cwd\":\"$MS_TMP\"}" >/dev/null \
    || _ms_report "seed the worker entry" 0

  _ms_hook < "$MS_PAYLOADS/to-name.json"
  ok=0; [[ $MS_RC -eq 0 && -z "$MS_OUT" && "$(_ms_facts message-sent)" -eq 1 ]] && ok=1
  _ms_report "a send to a live worker of this lead exits 0 with no output and writes one message-sent fact" "$ok"
  ok=0; [[ "$(_ms_sent_values | jq -r '[.worker_session, .message_id, .lead_session, .result, .via] | join(" ")')" == "$MS_W1 $MS_MID $MS_LEAD sent send" ]] && ok=1
  _ms_report "the sent fact holds the worker's full id, the message id, the lead, result sent and via send" "$ok"
  ok=0; [[ "$(_ms_sent_values | grep -c -e 'Private note' -e '/notes/' -e 'alpha')" -eq 0 ]] && ok=1
  _ms_report "no message-sent fact holds message text or a path" "$ok"

  before=$(_ms_facts)
  _ms_hook < "$MS_PAYLOADS/to-lead.json"
  ok=0; [[ $MS_RC -eq 0 && -z "$MS_OUT" && "$(_ms_facts)" -eq "$before" ]] && ok=1
  _ms_report "a send to a recipient that is no worker entry of this lead is skipped with no fact and no output" "$ok"
  _ms_hook < "$MS_PAYLOADS/other-tool.json"
  ok=0; [[ $MS_RC -eq 0 && -z "$MS_OUT" && "$(_ms_facts)" -eq "$before" ]] && ok=1
  _ms_report "a payload of another tool is skipped with no fact and no output" "$ok"

  _ms_hook <<< '{"tool_name":"SendMessage",'
  n=$(printf '%s' "$MS_OUT" | grep -c .)
  ok=0; [[ $MS_RC -eq 0 && $n -eq 1 && "$MS_OUT" == *'not recorded (SHAPE)'* && "$(_ms_facts)" -eq "$before" ]] && ok=1
  _ms_report "malformed stdin exits 0 with one not-recorded line naming SHAPE and writes no fact" "$ok"
  ok=0; printf '%s\n' "$MS_OUT" | jq -e '.hookSpecificOutput.hookEventName == "PostToolUse" and (.hookSpecificOutput.additionalContext | test("went out"))' >/dev/null 2>&1 && ok=1
  _ms_report "the not-recorded line is one PostToolUse JSON object saying the message went out" "$ok"

  rm -f "$MS_TMP/ready" "$MS_TMP/release"
  python3 -I "$ROOT/../scripts/tests/state/hold-lock.py" "$TOOLKIT_STATE_DIR/state.db" "$MS_TMP/ready" "$MS_TMP/release" &
  local hold=$!
  # Waits for the holder's start with no wall cap, because a slow start must not fail the case, and stops waiting once the holder has exited.
  while [[ ! -e "$MS_TMP/ready" ]] && kill -0 "$hold" 2>/dev/null; do sleep 0.1; done
  _ms_hook < "$MS_PAYLOADS/to-name.json"
  touch "$MS_TMP/release"; wait "$hold" 2>/dev/null
  local label="a busy state file exits 0 with the not-recorded line naming BUSY and writes no fact"
  [[ -e "$MS_TMP/ready" ]] || label+=" (the lock holder never became ready)"
  ok=0; [[ -e "$MS_TMP/ready" && $MS_RC -eq 0 && "$MS_OUT" == *'not recorded (BUSY)'* && "$(_ms_facts message-sent)" -eq 1 ]] && ok=1
  _ms_report "$label" "$ok"

# Review cases

  local nopy="$MS_TMP/nopy" t
  mkdir -p "$nopy"; for t in cat head cut dirname; do ln -s "$(command -v "$t")" "$nopy/$t"; done
  MS_OUT="$(PATH="$nopy" "$BASH" "$ROOT/message-sent.sh" < "$MS_PAYLOADS/to-name.json" 2>/dev/null)"; MS_RC=$?
  ok=0; [[ $MS_RC -eq 0 && "$MS_OUT" == *'not recorded (no answer from worker-records.py)'* ]] && ok=1
  _ms_report "a send with no python3 on PATH exits 0 with the not-recorded line" "$ok"

  rm -rf "$MS_TMP"
}

if [[ -n "${MS_STANDALONE:-}" ]]; then
  run_message_sent_checks
  echo
  echo "RESULT: $PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]] || exit 1
fi
