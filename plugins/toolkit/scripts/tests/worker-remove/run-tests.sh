#!/usr/bin/env bash
# Hermetic behavior suite for worker-remove.sh over worker entries in a temporary state file, one state folder per case.
# A stub claude first on PATH logs each call's argv and answers agents --json --all from $CASE/agents (or $CASE/agents.<n>
# on the nth agents call), stop with $CASE/stop.out and $CASE/stop.rc, and rm with $CASE/rm.out and $CASE/rm.rc. It saves
# the stdin each stop and rm call gets in $CASE/stdin.<command>, and rm takes the state file's write lock when $CASE/lock.on
# exists. A stub git logs and exits 99, and the suite asserts that its log stays empty.
set -uo pipefail
unset CLAUDE_CODE_SESSION_ID TOOLKIT_AGENTS_FILE

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
REMOVE="$TOOLKIT/scripts/worker-remove.sh"
WATCH="$TOOLKIT/scripts/worker-watch.sh"
STATE="$TOOLKIT/scripts/state.py"
WR="$TOOLKIT/scripts/worker-records.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
suite_args "$@"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
# no <label> or no <case name> <detail>: the two-argument form prints the case name as FAIL <name>: <detail>.
no() { if [ $# -gt 1 ]; then printf 'FAIL %s: %s\n' "$1" "$2"; else printf '  FAIL  %s\n' "$1"; fi; FAIL=$((FAIL+1)); }

T="$(cd "$(mktemp -d -t wremove.XXXXXX)" && pwd -P)"
unset CLAUDE_CONFIG_DIR
export TOOLKIT_STATE_DIR="$T/state"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
SELF=1a1a1a1a-1111-4111-8111-111111111111
export CLAUDE_CODE_SESSION_ID=$SELF
OTHER=2b2b2b2b-2222-4222-8222-222222222222
PREV=3c3c3c3c-3333-4333-8333-333333333333
SP="$T/$SELF/scratchpad"; mkdir -p "$SP"
export TOOLKIT_PROJECTS_DIR="$T/projects"
GITLOG="$T/git.log"; : > "$GITLOG"

cat > "$T/hold.py" <<'HOLD'
import os, sqlite3, sys, time
db, ready, release, done = sys.argv[1:5]
conn = sqlite3.connect(db, isolation_level=None, timeout=0)
conn.execute("BEGIN IMMEDIATE")
open(ready, "w").close()
deadline = time.monotonic() + 30
while not os.path.exists(release) and time.monotonic() < deadline:
    time.sleep(0.05)
conn.execute("ROLLBACK")
conn.close()
open(done, "w").close()
HOLD
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CASE/log"
case $1 in
  agents) n=$(grep -c '^agents ' "$CASE/log"); if [ -f "$CASE/agents.$n" ]; then cat "$CASE/agents.$n"; else cat "$CASE/agents"; fi ;;
  stop) cat > "$CASE/stdin.stop"; { [ ! -f "$CASE/stop.out" ] || cat "$CASE/stop.out" >&2; }; exit "$(cat "$CASE/stop.rc" 2>/dev/null || echo 0)" ;;
  rm)
    cat > "$CASE/stdin.rm"
    if [ -f "$CASE/lock.on" ]; then
      python3 -I "$HOLD_PY" "$TOOLKIT_STATE_DIR/state.db" "$CASE/ready" "$CASE/release" "$CASE/done" </dev/null >/dev/null 2>&1 &
      i=0; while [ ! -e "$CASE/ready" ] && [ "$i" -lt 50 ]; do sleep 0.1; i=$((i + 1)); done
    fi
    cat "$CASE/rm.out" 2>/dev/null; exit "$(cat "$CASE/rm.rc" 2>/dev/null || echo 0)" ;;
  *) exit 1 ;;
esac
STUB
export HOLD_PY="$T/hold.py"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 99\n' "$GITLOG" > "$T/bin/git"
chmod +x "$T/bin/claude" "$T/bin/git"
REAL_PATH=$PATH
export PATH="$T/bin:$PATH"

A=a1a1a1a1-0000-4000-8000-00000000000a B=b2b2b2b2-0000-4000-8000-00000000000b A2=a1a1a1a1-0000-4000-8000-0000000000a2
ONE=00000001-0000-4000-8000-000000000001
a=${A:0:8} b=${B:0:8}
N=0
# Starts a case: its own state folder and an empty agents list.
case_() {
  N=$((N + 1)); export CASE="$T/case.$N"; mkdir -p "$CASE"
  TOOLKIT_STATE_DIR="$T/state.$N"
  echo '[]' > "$CASE/agents"
}
put_fact() { python3 -I "$STATE" put --plan - --kind "$1" --value "$2" --writer script --session "$3" >/dev/null || no "seed $1: state.py put failed"; }
# $1 worker, $2 lead
worker() {
  put_fact worker-entry "$(jq -cn --arg w "$1" --arg l "${2:-$SELF}" --arg c "$T/repo" \
    '{worker_session: $w, name: ("worker-execute-" + $w[0:8]), type: "execute", plan: "-", lead_session: $l, spawned_by: $l, event: "spawned", cwd: $c}')" "${2:-$SELF}"
}
succ() { put_fact lead-succession "{\"session\":\"$1\",\"previous\":\"$2\"}" "$1"; }
stored() { put_fact worker-watch-state "$(jq -cn --arg l "$SELF" --arg w "$1" --arg t "$(date -u +%Y-%m-%dT%H:%M:%SZ)" '{lead_session: $l, worker_session: $w, sig: "busy", since: $t}')" "$SELF"; }
# $1 sessionId, $2 state, $3 pid or null
row() {
  jq -cn --arg sid "$1" --arg s "${2:-idle}" --arg p "${3:-null}" \
    '{id: $sid[0:8], name: ("worker-execute-" + $sid[0:8]), sessionId: $sid, kind: "background", state: $s, status: $s, pid: (if $p == "null" then null else ($p | tonumber) end)}'
}
agents() { local IFS=,; printf '[%s]\n' "$*" > "${AGF:-$CASE/agents}"; }
live() { agents "$(row "$1")"; }
running() { agents "$(row "$1" working 4242)"; }
remove() { OUT="$(bash "$REMOVE" "$@" 2>"$CASE/err" </dev/null)"; RC=$?; ERR="$(cat "$CASE/err")"; }
unset_remove() { OUT="$(env -u CLAUDE_CODE_SESSION_ID bash "$REMOVE" "$@" 2>"$CASE/err" </dev/null)"; RC=$?; ERR="$(cat "$CASE/err")"; }
# Succeeds when the last call exited 2 with empty stdout, one stderr line, no claude call, and worker $1 still spawned.
refused() { [ "$RC" -eq 2 ] && [ -z "$OUT" ] && [ -n "$ERR" ] && [ "$(wc -l <<<"$ERR" | tr -d ' ')" -eq 1 ] && [ ! -e "$CASE/log" ] && [ "$(ev "$1")" = spawned ]; }
calls() { grep -v '^agents ' "$CASE/log" 2>/dev/null; }
agentcalls() { grep '^agents ' "$CASE/log" 2>/dev/null; }
# Prints the latest worker-entry event of worker $1, or nothing.
ev() {
  [ -f "$TOOLKIT_STATE_DIR/state.db" ] || return 0
  python3 -I -c 'import json,sqlite3,sys
v = ""
for (x,) in sqlite3.connect(sys.argv[1]).execute("SELECT value FROM facts WHERE kind = ? ORDER BY id", ("worker-entry",)):
    d = json.loads(x)
    if d["worker_session"] == sys.argv[2]:
        v = d["event"]
print(v)' "$TOOLKIT_STATE_DIR/state.db" "$1"
}
watch() { OUT="$(TOOLKIT_AGENTS_FILE="$CASE/agents" bash "$WATCH" wait --scratchpad "$SP" --interval 1 --bound 3s 2>&1)"; }

if suite_case main; then

case_; worker "$A"; worker "$B"; live "$A"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ]; } && ok "a worker entry named by its short id prints REMOVED and exits 0" || no "removed (rc=$RC): $OUT $ERR"
[ "$(calls)" = "stop $a"$'\n'"rm $a" ] && ok "it runs claude stop then claude rm with the agents row's id and no other argument" || no "calls: $(calls)"
[ "$(ev "$A") $(ev "$B")" = "removed spawned" ] && ok "it records the removed event on that entry only" || no "events: $(ev "$A") $(ev "$B")"

case_; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ] && [ "$(ev "$A")" = removed ]; } && ok "a worker entry named by its full id is removed" || no "full id (rc=$RC): $OUT $ERR"

case_; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$b"
{ [ "$RC" -eq 12 ] && [ "$OUT" = "UNKNOWN $b" ]; } && ok "an id no worker entry records prints UNKNOWN and exits 12" || no "unknown (rc=$RC): $OUT $ERR"
[ ! -e "$CASE/log" ] && ok "an unknown id runs no claude command at all" || no "log: $(cat "$CASE/log")"

case_; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 12 ] && [ ! -e "$CASE/log" ] && [ ! -e "$TOOLKIT_STATE_DIR/state.db" ]; } && ok "a config folder with no state file records nothing, so no claude command runs and no state file is made" || no "no state file (rc=$RC): $OUT"

case_; worker "$A" "$OTHER"; live "$A"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 13 ] && [ "$OUT" = "NOTOWNED $a ${OTHER:0:8}" ] && [ ! -e "$CASE/log" ] && [ "$(ev "$A")" = spawned ]; } && ok "another lead's entry prints NOTOWNED with that lead's short id, exits 13 and runs no claude command" || no "not owned (rc=$RC): $OUT $ERR"

case_; worker "$A" "$PREV"; succ "$SELF" "$PREV"; live "$A"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ] && [ "$(ev "$A")" = removed ]; } && ok "an entry of this lead's predecessor is removed" || no "predecessor (rc=$RC): $OUT $ERR"

case_; worker "$A"; worker "$A2"; live "$A"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 2 ] && [ -z "$OUT" ] && [[ $ERR == *"$A"* ]] && [[ $ERR == *"$A2"* ]] && [ ! -e "$CASE/log" ]; } && ok "a short id that matches two entries exits 2 naming both full ids and runs no claude command" || no "ambiguous (rc=$RC): $OUT $ERR"

case_; worker "$A"; worker "$B"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ]; } && ok "a worker with no row in the agents list counts as removed" || no "gone (rc=$RC): $OUT $ERR"
[ -z "$(calls)" ] && ok "a worker that is already gone gets no stop and no rm" || no "calls: $(calls)"
[ "$(ev "$A") $(ev "$B")" = "removed spawned" ] && ok "a worker that is already gone has the removed event recorded" || no "events: $(ev "$A") $(ev "$B")"

case_; worker "$A"; live "$A"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$(calls)" = "stop $a"$'\n'"rm $a" ]; } && ok "a failed stop on a row with no pid does not block the rm" || no "stop failed (rc=$RC): $OUT $(calls)"

case_; worker "$A"; live "$A"; printf 'cannot remove: unpushed commits\nsecond line\n' > "$CASE/rm.out"; echo 1 > "$CASE/rm.rc"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$a $a cannot remove: unpushed commits" ]; } && ok "a refused rm prints REFUSED with rm's first line and exits 11" || no "refused (rc=$RC): $OUT"
[ "$(ev "$A")" = spawned ] && ok "a refused rm records no removal" || no "event: $(ev "$A")"

case_; worker "$A"; rm -f "$CASE/agents"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 3 ] && [ -z "$OUT" ] && [ -z "$(calls)" ] && [ "$(ev "$A")" = spawned ]; } && ok "a failed agents read exits 3 with no stop, no rm and no removal recorded" || no "read failure (rc=$RC): $OUT $(calls)"

case_; worker "$A"; live "$A"
for bad in xyz A1A1A1A1 a1a1a1a10 a1a1a1a A1A1A1A1-0000-4000-8000-00000000000A "{$A}"; do
  remove --scratchpad "$SP" --id "$bad"
  { [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a bad id $bad exits 2 with no claude command" || no "bad id $bad (rc=$RC)"
done
remove --scratchpad "$SP"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a missing --id exits 2" || no "missing id (rc=$RC)"
remove --scratchpad "$T/nowhere/scratchpad" --id "$a"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a missing scratchpad exits 2" || no "missing scratchpad (rc=$RC)"
remove --scratchpad "$SP" --id "$a" --force-remove-worktree yes
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a force option is refused with exit 2" || no "force option (rc=$RC)"
remove --id "$a"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a missing --scratchpad exits 2" || no "no scratchpad option (rc=$RC)"

case_; worker "$A"; running "$A"; printf 'cannot stop: busy\nsecond line\n' > "$CASE/stop.out"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$a $a cannot stop: busy" ]; } && ok "a failed stop on a running worker prints REFUSED with stop's first line and exits 11" || no "stop refused (rc=$RC): $OUT"
[ "$(calls)" = "stop $a" ] && ok "a failed stop on a running worker runs no rm" || no "calls: $(calls)"
[ "$(ev "$A")" = spawned ] && ok "a failed stop on a running worker records no removal" || no "event: $(ev "$A")"

case_; worker "$A"; agents "$(row "$A" idle 4242)"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$a $a no output" ] && [ "$(calls)" = "stop $a" ] && [ "$(ev "$A")" = spawned ]; } && ok "a failed stop on an idle row with a pid prints REFUSED and runs no rm" || no "idle pid (rc=$RC): $OUT $(calls)"

case_; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$a"
[ "$(agentcalls | head -n 1)" = "agents --json --all" ] && ok "the agents read passes --json --all" || no "agents argv: $(agentcalls)"

case_; worker "$A"; remove --scratchpad "$SP" --id "$a"
[ "$(agentcalls | wc -l | tr -d ' ')" -eq 2 ] && ok "a worker absent from the first read is read once more before it counts as gone" || no "agents calls: $(agentcalls)"

case_; worker "$A"; echo '[]' > "$CASE/agents.1"; live "$A"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$(calls)" = "stop $a"$'\n'"rm $a" ]; } && ok "a live row that the first read missed and the second shows is stopped and removed" || no "second read (rc=$RC): $OUT $(calls)"

case_; worker "$A"; echo '["x"]' > "$CASE/agents"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 3 ] && [ -z "$OUT" ] && [ -z "$(calls)" ] && [ "$(ev "$A")" = spawned ]; } && ok "an agents array with a non-object element exits 3 with no claude call and no removal recorded" || no "bad element (rc=$RC): $OUT $(calls)"

case_; worker "$ONE"; live "$ONE"; remove --scratchpad "$SP" --id 1e000000
{ [ "$RC" -eq 12 ] && [ "$OUT" = "UNKNOWN 1e000000" ] && [ ! -e "$CASE/log" ] && [ "$(ev "$ONE")" = spawned ]; } && ok "an exponent-shaped short id does not match a numerically equal recorded id" || no "numeric id (rc=$RC): $OUT"

case_; worker "$A"; live "$A"; printf 'leak' | bash "$REMOVE" --scratchpad "$SP" --id "$a" >/dev/null 2>&1
{ [ ! -s "$CASE/stdin.stop" ] && [ ! -s "$CASE/stdin.rm" ]; } && ok "claude stop and claude rm get no stdin from the caller" || no "stdin leaked: $(cat "$CASE/stdin.stop" "$CASE/stdin.rm" 2>/dev/null)"

case_; worker "$A"; live "$A"; CLAUDE_CODE_SESSION_ID=$SELF remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ]; } && ok "a scratchpad of the calling session is accepted" || no "own session (rc=$RC): $OUT $ERR"
case_; worker "$A"; live "$A"; CLAUDE_CODE_SESSION_ID=$OTHER remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 2 ] && [ -z "$OUT" ] && [ ! -e "$CASE/log" ] && [ "$(ev "$A")" = spawned ] && [ -n "$ERR" ] && [ "$(wc -l <<<"$ERR" | tr -d ' ')" -eq 1 ]; } && ok "a scratchpad of another session exits 2 with one line and no claude command" || no "other session (rc=$RC): $OUT $ERR"
case_; worker "$A"; live "$A"; CLAUDE_CODE_SESSION_ID= remove --scratchpad "$SP" --id "$a"
n="an empty session id exits 2 with one line and no claude command"; refused "$A" && ok "$n" || no "$n" "rc=$RC $OUT $ERR"
case_; worker "$A"; live "$A"; unset_remove --scratchpad "$SP" --id "$a"
n="an unset session id exits 2 with one line and no claude command"; refused "$A" && ok "$n" || no "$n" "rc=$RC $OUT $ERR"

case_; worker "$A"; live "$A"
mkdir -p "$T/$SELF/notpad" "$T/$a/scratchpad" "$T/ok_sid/scratchpad"
remove --scratchpad "$T/$SELF/notpad" --id "$a"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a directory not named scratchpad exits 2" || no "notpad (rc=$RC): $OUT"
remove --scratchpad "$T/$a/scratchpad" --id "$a"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a scratchpad whose parent is an 8-hex short id exits 2" || no "short parent (rc=$RC): $OUT"
remove --scratchpad "$T/ok_sid/scratchpad" --id "$a"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a scratchpad whose parent is no full uuid exits 2" || no "token parent (rc=$RC): $OUT"

case_; worker "$A"; live "$A"; printf 'bad \033[1mnews\rhere\n' > "$CASE/rm.out"; echo 1 > "$CASE/rm.rc"; remove --scratchpad "$SP" --id "$a"
[ "$OUT" = "REFUSED worker-execute-$a $a bad [1mnewshere" ] && ok "control characters are stripped from the first output line" || no "control chars: $(printf '%s' "$OUT" | od -c | head -3)"

case_; worker "$A"; AGF="$CASE/agents.1" agents "$(row "$A")"; touch "$CASE/lock.on"
remove --scratchpad "$SP" --id "$a"; touch "$CASE/release"; i=0; while [ ! -e "$CASE/done" ] && [ "$i" -lt 100 ]; do sleep 0.1; i=$((i + 1)); done
{ [ "$RC" -eq 14 ] && [ "$OUT" = "UNRECORDED worker-execute-$a $a" ] && [ "$(calls)" = "stop $a"$'\n'"rm $a" ] && [ "$(ev "$A")" = spawned ]; } && ok "a removal whose record write meets a held lock prints UNRECORDED, exits 14 and ran each claude call once" || no "held lock (rc=$RC): $OUT $(calls)"
rm -f "$CASE/lock.on"; remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ] && [ "$(calls | grep -c '^rm ')" -eq 1 ] && [ "$(ev "$A")" = removed ]; } && ok "a rerun after UNRECORDED finds the row gone, runs no second claude rm and prints REMOVED" || no "rerun (rc=$RC): $OUT $(calls)"

case_; worker "$A" "$PREV"; agents "$(row "$PREV")" "$(row "$A")"; printf 'session already ended\n' > "$CASE/stop.out"; echo 1 > "$CASE/stop.rc"
out=$(CLAUDE_CODE_SESSION_ID=$SELF python3 -I "$WR" adopt --by-user --scratchpad "$SP" --worker "$A" 2>&1)
[ "${out%% *}" = ADOPTED ] && ok "a gone lead's entry whose worker row has no pid is adopted by the user" || no "adopt no pid: $out"
remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ] && [ "$(calls)" = "stop $a"$'\n'"rm $a" ] && [ "$(ev "$A")" = removed ]; } && ok "then the worker row with no pid gets one stop that fails as already ended, one rm, and REMOVED" || no "remove no pid (rc=$RC): $OUT $(calls)"

case_; worker "$A" "$PREV"; agents "$(row "$PREV")"
out=$(CLAUDE_CODE_SESSION_ID=$SELF python3 -I "$WR" adopt --by-user --scratchpad "$SP" --worker "$A" 2>&1)
[ "${out%% *}" = ADOPTED ] && ok "a gone lead's entry with no worker row is adopted by the user" || no "adopt no row: $out"
remove --scratchpad "$SP" --id "$a"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ] && [ -z "$(calls)" ] && [ "$(ev "$A")" = removed ]; } && ok "then a worker with no row is removed with no claude stop and no claude rm" || no "remove no row (rc=$RC): $OUT $(calls)"

case_; worker "$A"; stored "$A"; watch
[ "$OUT" = "GONE worker-execute-$a $a" ] && ok "control: a recorded worker whose row vanished makes worker-watch print GONE" || no "control: $OUT"
case_; worker "$A"; stored "$A"; live "$A"; remove --scratchpad "$SP" --id "$a"; echo '[]' > "$CASE/agents"; watch
[ "$OUT" = NONE ] && ok "after worker-remove, worker-watch prints no GONE line for the removed worker" || no "after remove: $OUT"

if PATH="$REAL_PATH" several_repos_fixture "$T"; then
  case_; worker "$A"; live "$A"; cd "$SR_PROJECTS" || exit 3; unset_remove --scratchpad "$SP" --id "$a"; cd "$T" || exit 3
  n="several-repos: an unset session id from the projects root exits 2 with no claude command"; refused "$A" && ok "$n" || no "$n" "rc=$RC $OUT $ERR"
  case_; worker "$A"; live "$A"; cd "$SR_PROJECTS" || exit 3; remove --scratchpad "$SP" --id "$a"; cd "$T" || exit 3
  { [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$a $a" ] && [ "$(ev "$A")" = removed ]; } && ok "several-repos: the lead's session id from the projects root removes the worker" || no "several-repos lead (rc=$RC): $OUT $ERR"
else
  no "several-repos: the fixture could not be built"
fi

[ ! -s "$GITLOG" ] && ok "no case ran git" || no "git ran: $(head -3 "$GITLOG")"

fi

# Review cases

echo
suite_only_check || FAIL=$((FAIL+1))
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
