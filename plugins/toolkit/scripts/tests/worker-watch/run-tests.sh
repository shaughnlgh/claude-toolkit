#!/usr/bin/env bash
# Hermetic behavior suite for worker-watch.sh over worker entries in a temporary state file, one state folder per case.
# TOOLKIT_AGENTS_FILE answers the agents read, except in the read failure cases, where a stub claude first on PATH answers
# agents --json --all from a per-call output list. A stub git logs and exits 99, and the suite asserts that its log stays empty.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
WATCH="$TOOLKIT/scripts/worker-watch.sh"
STATE="$TOOLKIT/scripts/state.py"
RFIX="$TOOLKIT/scripts/tests/worker-records/fixtures/transcripts"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

T="$(cd "$(mktemp -d "${TMPDIR:-/tmp}/wwatch.XXXXXX")" && pwd -P)"
unset CLAUDE_CONFIG_DIR TOOLKIT_TEST_CLOCK
export TOOLKIT_STATE_DIR="$T/state"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
SELF=1a1a1a1a-1111-4111-8111-111111111111
LEAD=2b2b2b2b-2222-4222-8222-222222222222
OLD=3c3c3c3c-3333-4333-8333-333333333333
L2=4d4d4d4d-4444-4444-8444-444444444444
SP="$T/$SELF/scratchpad"; mkdir -p "$SP"
export TOOLKIT_PROJECTS_DIR="$T/projects"
FIX="$HERE/fixtures/limit-line.json"
GITLOG="$T/git.log"; : > "$GITLOG"

# The stub answers agents.<n> before agents for the n-th agents call.
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
[ "$1" = agents ] || exit 1
n=$(( $(cat "$CASE/.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CASE/.n"
if [ -e "$CASE/agents.$n" ]; then cat "$CASE/agents.$n"; else cat "$CASE/agents"; fi
STUB
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 99\n' "$GITLOG" > "$T/bin/git"
chmod +x "$T/bin/claude" "$T/bin/git"
export PATH="$T/bin:$PATH"

A=a1a1a1a1-0000-4000-8000-00000000000a B=b2b2b2b2-0000-4000-8000-00000000000b C=c3c3c3c3-0000-4000-8000-00000000000c
D=d4d4d4d4-0000-4000-8000-00000000000d E=e5e5e5e5-0000-4000-8000-00000000000e F=f6f6f6f6-0000-4000-8000-00000000000f
A2=a1a1a1a1-0000-4000-8000-0000000000a2 W5=a5a5a5a5-0000-4000-8000-000000000005
a=${A:0:8} b=${B:0:8} c=${C:0:8}
M1=e1e1e1e1-0000-4000-8000-000000000001 M2=e1e1e1e1-0000-4000-8000-000000000002 M4=e1e1e1e1-0000-4000-8000-000000000004
N=0
# Starts a case: its own state folder, no projects folder, an empty agents list, and the scratchpad's lead as the lead of every seed.
case_() {
  N=$((N + 1)); export CASE="$T/case.$N"; mkdir -p "$CASE"; echo 0 > "$CASE/test-clock"
  TOOLKIT_STATE_DIR="$T/state.$N"
  rm -f "$SP/worker-watch.cursor" "$SP/worker-watch.lock/pid"; rmdir "$SP/worker-watch.lock" 2>/dev/null
  rm -rf "$T/projects"
  export TOOLKIT_AGENTS_FILE="$CASE/agents"; echo '[]' > "$CASE/agents"
  LD=$SELF
}
# The case's test clock: the wall clock plus the skew the watch's skipped waits wrote.
tnow() { local s=0; read -r s 2>/dev/null < "$CASE/test-clock"; echo $(( $(date +%s) + ${s:-0} )); }
iso() { date -u -r "$1" +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || date -u -d "@$1" +%Y-%m-%dT%H:%M:%SZ; }
put_fact() { python3 -I "$STATE" put --plan - --kind "$1" --value "$2" --writer script --session "${3:-$LD}" >/dev/null || no "seed $1: state.py put failed"; }
# $1 worker, $2 event, $3 lead, $4 name, $5 cwd
worker() {
  put_fact worker-entry "$(jq -cn --arg w "$1" --arg e "${2:-spawned}" --arg l "${3:-$LD}" --arg n "${4:-worker-execute-${1:0:8}}" --arg c "${5:-$T/repo}" \
    '{worker_session: $w, name: $n, type: ($n | capture("^worker-(?<t>[a-z]+)-").t), plan: "-", lead_session: $l, spawned_by: $l, event: $e, cwd: $c}')" "${3:-$LD}"
}
# $1 worker, $2 sig, $3 since epoch, $4 pushed epoch or 0, $5 lead
stored() {
  put_fact worker-watch-state "$(jq -cn --arg l "${5:-$LD}" --arg w "$1" --arg s "$2" --arg t "$(iso "${3:-$(tnow)}")" --arg p "${4:-0}" \
    --arg pt "$(iso "${4:-0}")" '{lead_session: $l, worker_session: $w, sig: $s, since: $t} + (if $p == "0" then {} else {pushed_at: $pt} end)')" "${5:-$LD}"
}
# $1 worker, $2 message id, $3 seconds since it was sent
sent() {
  put_fact message-sent "$(jq -cn --arg w "$1" --arg m "$2" --arg l "$LD" --arg t "$(iso $(( $(tnow) - ${3:-0} )))" \
    '{worker_session: $w, message_id: $m, lead_session: $l, sent_at: $t, result: "sent", via: "send"}')"
}
succ() { put_fact lead-succession "{\"session\":\"$1\",\"previous\":\"$2\"}" "$1"; }
# $1 sessionId, $2 status, $3 state, $4 waitingFor or "", $5 pid or null, $6 kind, $7 cwd or "", $8 id, $9 name
row() {
  local id=${8:-${1:0:8}}
  jq -cn --arg id "$id" --arg st "$2" --arg s "$3" --arg w "${4:-}" --arg p "${5:-4242}" --arg k "${6:-background}" --arg sid "$1" --arg cwd "${7:-}" \
    --arg n "${9:-worker-execute-$id}" \
    '{id: $id, name: $n, sessionId: $sid, kind: $k, pid: (if $p == "null" then null else ($p | tonumber) end),
      status: $st, state: $s, waitingFor: (if $w == "" then null else $w end)} + (if $cwd == "" then {} else {cwd: $cwd} end)'
}
agents() { local IFS=,; printf '[%s]\n' "$*" > "${AGF:-$CASE/agents}"; }
# Checks that the first stderr line of a test-clock call is the announce line, then drops it.
announced() {
  local first=""; IFS= read -r first < "$1"
  case $first in "worker-watch: on the test clock "*) tail -n +2 "$1" > "$1.t" && mv "$1.t" "$1" ;; *) no "a test-clock call printed no announce line first: $first" ;; esac
}
# Runs the watch on the case's test clock, or with REAL=1 on the real clock through a clock path that does not exist.
run() {
  local clk=$CASE/test-clock; [ -z "${REAL:-}" ] || clk=$CASE/no-clock/test-clock
  OUT="$(TOOLKIT_TEST_CLOCK="$clk" bash "$WATCH" "$@" 2>"$CASE/err")"; RC=$?
  [ -n "${REAL:-}" ] || announced "$CASE/err"
  ERR="$(cat "$CASE/err")"
}
watch() { run wait --scratchpad "$SP" --interval 1 --bound "${BOUND:-3s}" "$@"; }
ago() { local e=$(( $(tnow) - $1 )); date -r "$e" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$e" +%Y%m%d%H%M.%S; }
ago_real() { local e=$(( $(date +%s) - $1 )); date -r "$e" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$e" +%Y%m%d%H%M.%S; }
# Prints field $2 (sig by default) of the latest worker-watch-state fact of worker $1, or nothing.
wst() {
  [ -f "$TOOLKIT_STATE_DIR/state.db" ] || return 0
  python3 -I -c 'import json,sqlite3,sys
v = None
for (x,) in sqlite3.connect(sys.argv[1]).execute("SELECT value FROM facts WHERE kind = ? ORDER BY id", ("worker-watch-state",)):
    d = json.loads(x)
    if d["worker_session"] == sys.argv[2]:
        v = d
print("" if v is None else v.get(sys.argv[3], ""))' "$TOOLKIT_STATE_DIR/state.db" "$1" "${2:-sig}"
}
sig_of() { wst "$1" sig; }
# Prints the count of facts of kind $1, or of every kind.
nf() {
  [ -f "$TOOLKIT_STATE_DIR/state.db" ] || { echo 0; return 0; }
  python3 -I -c 'import sqlite3,sys
q = "SELECT count(*) FROM facts" + (" WHERE kind = ?" if sys.argv[2] else "")
print(sqlite3.connect(sys.argv[1]).execute(q, (sys.argv[2],) if sys.argv[2] else ()).fetchone()[0])' "$TOOLKIT_STATE_DIR/state.db" "${1:-}"
}
unowned_of() {
  [ -f "$TOOLKIT_STATE_DIR/state.db" ] || return 0
  python3 -I -c 'import json,sqlite3,sys
r = sqlite3.connect(sys.argv[1]).execute("SELECT value FROM facts WHERE kind = ? ORDER BY id DESC LIMIT 1", ("lead-watch-state",)).fetchone()
print(",".join(json.loads(r[0]).get("unowned", [])) if r else "")' "$TOOLKIT_STATE_DIR/state.db"
}
# $1 sessionId, $2 seconds since the reset (negative for a future reset), $3 line uuid, $4 project folder, $5 rateLimitType. Sets LAT to the reset.
limit() {
  LAT=$(( $(tnow) - $2 )); mkdir -p "$T/projects/${4:--repo-a}"
  jq -c --argjson at "$LAT" --arg u "${3:-u-1}" --arg s "$1" --arg ty "${5:-five_hour}" \
    '.quotaLimits.resetsAt = $at | .apiErrorParams.rate_limit_info.resetsAt = $at | .uuid = $u | .sessionId = $s
     | .quotaLimits.rateLimitType = $ty | .apiErrorParams.rate_limit_info.rateLimitType = $ty' "$FIX" >> "$T/projects/${4:--repo-a}/$1.jsonl"
}
said() { printf '{"type":"assistant","uuid":"r-1","message":{"model":"claude-opus-5-5"}}\n' >> "$T/projects/-repo-a/$1.jsonl"; }
# $1 session, $2 uuid, $3 text: one user record in the shared project folder.
urec() {
  mkdir -p "$T/projects/-repo-a"
  jq -cn --arg u "$2" --arg t "${3:-hello}" '{type: "user", uuid: $u, timestamp: "2026-12-15T10:00:00.000Z", message: {role: "user", content: $t}}' >> "$T/projects/-repo-a/$1.jsonl"
}
ux() { printf 'dddddddd-0000-4000-8000-%012d' "$1"; }
transcript() { mkdir -p "$T/projects/-repo-a"; cp "$1" "$T/projects/-repo-a/$2.jsonl"; }
BUSY() { row "$1" busy working; }
IDLE_DONE() { row "$1" idle done; }
WAITING() { row "$1" waiting blocked 'input needed'; }

if suite_case main; then

case_; worker "$A"; worker "$B"; stored "$A" busy; stored "$B" busy
agents "$(row "$A" waiting blocked 'input needed')" "$(row "$B" waiting blocked 'permission prompt')"; watch
[ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-execute-$b $b permission"$'\n'"NEEDS worker-execute-$a $a input" ] \
  && ok "permission and input NEEDS in one round print permission first" || no "needs order (rc=$RC): $OUT $ERR"
[ "$(sig_of "$A")" = input ] && [ "$(sig_of "$B")" = permission ] && ok "the state file stores the new signatures" || no "state: $(sig_of "$A") $(sig_of "$B")"
[ ! -e "$SP/worker-watch.lock" ] && ok "the lock is removed at exit" || no "lock left behind"

case_; worker "$A"; stored "$A" busy; agents "$(row "$A" waiting blocked 'sandbox request')"; watch
[ "$OUT" = "NEEDS worker-execute-$a $a permission" ] && ok "a sandbox request reads permission" || no "sandbox (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a busy worker that stays busy reaches BOUND exit 10" || no "busy (rc=$RC): $OUT $ERR"

case_; worker "$A"; stored "$A" busy; agents "$(row "$A" idle working)"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "IDLE worker-execute-$a $a working" ]; } && ok "status idle with state working gives IDLE ... working" || no "idle mid-task (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; watch; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a second run on the same input row prints nothing and reaches BOUND" || no "re-arm repeat (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" idle:done; agents "$(IDLE_DONE "$A")"; watch
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "an unchanged idle:done worker gives NONE exit 11" || no "settled (rc=$RC): $OUT"
watch --hold "$a"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "the same run with --hold of an 8-hex short id gives BOUND exit 10" || no "hold (rc=$RC): $OUT"
watch --hold "$A"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "the same run with --hold of a full id gives BOUND exit 10" || no "hold full (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" idle:done; agents "$(BUSY "$A")"; watch --hold "$a"
{ [ "$RC" -eq 10 ] && [ "$(sig_of "$A")" = busy ]; } && ok "a held idle:done worker that reads busy is stored as busy" || no "held busy (rc=$RC): $OUT $(sig_of "$A")"
agents "$(IDLE_DONE "$A")"; watch
[ "$OUT" = "IDLE worker-execute-$a $a done" ] && ok "a next run without --hold on idle:done gives IDLE" || no "after hold (rc=$RC): $OUT"

case_; worker "$A"; worker "$B"; stored "$A" idle:done; stored "$B" idle:done; agents "$(IDLE_DONE "$B")"; watch --hold "$a"
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "a held worker whose row is gone drops its hold, and the settled rest end the watch" || no "one hold of two (rc=$RC): $OUT"
case_; worker "$A"; worker "$B"; stored "$A" idle:done; stored "$B" idle:done; agents "$(IDLE_DONE "$B")"; watch --hold "$a" --hold "$B"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "--hold given twice with two ids holds both" || no "two holds (rc=$RC): $OUT"

case_; worker "$A"; worker "$A2"; stored "$A" idle:done; stored "$A2" idle:done; agents "$(IDLE_DONE "$A")" "$(IDLE_DONE "$A2")"; watch --hold "$a"
{ [ "$RC" -eq 2 ] && [[ $ERR == *"$A"* ]] && [[ $ERR == *"$A2"* ]]; } && ok "an ambiguous short --hold id exits 2 naming both full ids" || no "ambiguous hold (rc=$RC): $ERR"
[ ! -e "$SP/worker-watch.lock" ] && ok "the ambiguous --hold exit removes the lock" || no "lock left after ambiguous hold"

case_; worker "$A"; stored "$A" permission "$(( $(date +%s) - 200 ))"; agents "$(row "$A" waiting blocked 'permission prompt')"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "PUSH worker-execute-$a $a permission 3m" ]; } && ok "a permission wait past --push-after gives PUSH" || no "push (rc=$RC): $OUT"
watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "the next run gives no second PUSH" || no "second push (rc=$RC): $OUT"

case_; worker "$A"; agents "$(IDLE_DONE "$A")"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ -z "$(sig_of "$A")" ]; } && ok "a new worker that reads idle stays pending and reaches BOUND" || no "pending idle (rc=$RC): $OUT"

case_; worker "$A"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a new worker with no row stays pending and reaches BOUND" || no "pending no row (rc=$RC): $OUT"

case_; worker "$A"; agents "$(WAITING "$A")"; watch
[ "$OUT" = "NEEDS worker-execute-$a $a input" ] && ok "a new worker that reads input gives NEEDS" || no "new input (rc=$RC): $OUT"

# The mutation half of the isolation proof rests on this case: a seeded entry whose row reads idle, and a first round that writes its state.
case_; worker "$A"; agents "$(IDLE_DONE "$A")"; watch --start-grace 0
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NOSTART worker-execute-$a $a" ] && [ "$(sig_of "$A")" = idle:done ]; } && ok "a new worker idle past the start grace gives NOSTART and stores its state" || no "nostart (rc=$RC): $OUT"
watch
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "a next run on the same row gives NONE" || no "after nostart (rc=$RC): $OUT"

case_; worker "$A" woken; stored "$A" busy; agents "$(BUSY "$A")"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a woken entry with a busy row gives no event" || no "woken busy (rc=$RC): $OUT"
agents "$(IDLE_DONE "$A")"; watch
[ "$OUT" = "IDLE worker-execute-$a $a done" ] && ok "a woken entry with an idle row gives IDLE" || no "woken idle (rc=$RC): $OUT"

case_; worker "$A" woken; watch --start-grace 0
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NOSTART worker-execute-$a $a" ]; } && ok "a woken entry with no stored signature and no row past the start grace gives NOSTART" || no "woken nostart (rc=$RC): $OUT"

case_; worker "$A"; worker "$A" removed; stored "$A" busy; watch
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "a removed entry is not watched" || no "removed (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; watch
[ "$OUT" = "GONE worker-execute-$a $a" ] && ok "a missing row after busy gives GONE" || no "gone (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" idle:done; watch
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ] && [ "$(sig_of "$A")" = gone ]; } && ok "a missing row after idle:done prints nothing and settles" || no "finished then gone (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(row "$A" idle done '' null)"; watch
[ "$OUT" = "IDLE worker-execute-$a $a done" ] && ok "a pid-null done row reads its state" || no "pid null done (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(row "$A" idle blocked '' null)"; watch
[ "$OUT" = "NEEDS worker-execute-$a $a input" ] && ok "a pid-null blocked row gives NEEDS input" || no "pid null blocked (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(row "$A" idle stopped '' null)"; watch
[ "$OUT" = "GONE worker-execute-$a $a" ] && ok "a stopped row after busy gives GONE" || no "stopped (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" gone; agents "$(row "$A" waiting blocked 'permission prompt')"; watch
[ "$OUT" = "NEEDS worker-execute-$a $a permission" ] && ok "a gone worker whose row returns waiting gives NEEDS" || no "gone returns (rc=$RC): $OUT"

case_; worker "$A"; worker "$B"; stored "$A" gone; stored "$B" idle:done; agents "$(IDLE_DONE "$B")"; watch
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "every worker gone or settled gives NONE exit 11" || no "all settled (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; worker "$D" spawned "$L2"
agents "$(BUSY "$A")" "$(BUSY "$C")" "$(row "$SELF" busy working '' 77 background)" "$(row "$L2" idle done '' 88 interactive)" \
  "$(BUSY "$D")" "$(row "$E" idle done '' 99 interactive)" "$(row "$F" idle done '' null background)"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "UNOWNED 1: worker-execute-$c ($c)" ]; } && ok "the unowned line names a background row no worker entry records" || no "unowned (rc=$RC): $OUT $ERR"
[[ $OUT != *"${SELF:0:8}"* ]] && ok "the unowned line leaves out self" || no "unowned self: $OUT"
[[ $OUT != *"${D:0:8}"* ]] && ok "the unowned line leaves out a row another lead's worker entry records" || no "unowned other lead: $OUT"
[[ $OUT != *"${E:0:8}"* ]] && ok "the unowned line leaves out interactive rows" || no "unowned interactive: $OUT"
[[ $OUT != *"${F:0:8}"* ]] && ok "the unowned line leaves out background rows with no pid" || no "unowned pid null: $OUT"
[ "$(unowned_of)" = "$C" ] && ok "the lead watch state stores the unowned full ids" || no "unowned state: $(unowned_of)"
watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "an unchanged unowned set does not repeat" || no "unowned repeat (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy
agents "$(BUSY "$A")" "$(row "$SELF" busy working '' 77 background /repo/lead)" "$(row "$C" busy working '' 4242 background /repo/other)" "$(row "$D" busy working '' 4242 background /repo/lead-sibling)"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "an unowned session whose cwd is outside the lead's repo gives no UNOWNED" || no "unowned outside (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy
agents "$(BUSY "$A")" "$(row "$SELF" busy working '' 77 background /repo/lead/)" "$(row "$C" busy working '' 4242 background /repo/lead/.claude/worktrees/x)" "$(row "$D" busy working '' 4242 background /repo/other)"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "UNOWNED 1: worker-execute-$c ($c)" ]; } && ok "an unowned session whose cwd is under the lead's repo still gives UNOWNED" || no "unowned inside (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; worker "$D" spawned "$L2"; stored "$D" busy "" 0 "$L2"
agents "$(BUSY "$A")" "$(row "$SELF" busy working '' 77 background /repo/root)" "$(row "$L2" busy working '' 78 interactive /repo/root)" \
  "$(row "$D" busy working '' 4242 background /repo/root/b)"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "two leads in one projects root: the other lead's recorded worker gives no UNOWNED" || no "two leads (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")" "$(row not-a-session-id busy working '' 4242 background '' 9e9e9e9e)"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "an unowned row whose sessionId is not a uuid gives no UNOWNED and no exit 3" || no "non-uuid unowned (rc=$RC): $OUT $ERR"

case_; mkdir "$SP/worker-watch.lock"; echo 1 > "$SP/worker-watch.lock/pid"; watch
{ [ "$RC" -eq 12 ] && [ "$OUT" = RUNNING ] && [ -e "$SP/worker-watch.lock/pid" ]; } && ok "a live lock gives RUNNING exit 12 and stays" || no "live lock (rc=$RC): $OUT"
touch -t "$(ago_real 60)" "$SP/worker-watch.lock/pid"; watch
{ [ "$RC" -eq 11 ] && [ ! -e "$SP/worker-watch.lock" ]; } && ok "a stale lock is taken over" || no "stale lock (rc=$RC): $OUT $ERR"
case_; echo 100 > "$CASE/test-clock"; mkdir "$SP/worker-watch.lock"; echo $$ > "$SP/worker-watch.lock/pid"; watch
{ [ "$RC" -eq 12 ] && [ "$OUT" = RUNNING ]; } && ok "a live lock with the test clock 100 s ahead still gives RUNNING" || no "a live lock with the test clock 100 s ahead still gives RUNNING (rc=$RC): $OUT $ERR"

case_; REAL=1 run list --scratchpad "$SP"
[ "$RC" -eq 2 ] && ok "list is no longer a subcommand and exits 2" || no "list (rc=$RC): $OUT $ERR"
case_; worker "$A"; stored "$A" busy; agents "$(IDLE_DONE "$A")"; watch
{ [ "$RC" -eq 0 ] && [ "$(ls -A "$SP")" = worker-watch.cursor ] && [ -f "$SP/worker-watch.cursor" ]; } \
  && ok "a round keeps only the cursor file in the scratchpad" || no "scratchpad files (rc=$RC): $(ls "$SP")"

case_; agents "$(row "$A" idle done '' 5 interactive '' '' worker-execute-lx | jq -c '.sessionId = "lead-x"')" "$(row "$B" idle done '' null background | jq -c '.sessionId = "lead-y"')"; run name lead-x
{ [ "$RC" -eq 0 ] && [ "$OUT" = "name: worker-execute-lx" ]; } && ok "name prints the live row's name" || no "name (rc=$RC): $OUT"
run name lead-y
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "name on a row with no pid or an unknown id gives NONE exit 11" || no "name none (rc=$RC): $OUT"

LONG="lead-$(printf 'x%.0s' {1..80})"
case_; agents "$(row lead-z idle done '' 5 interactive | jq -c --arg n "$LONG" '.name = $n')"; run name lead-z
{ [ "$RC" -eq 0 ] && [ "$OUT" = "name: $LONG" ]; } && ok "name prints a name longer than 64 characters in full" || no "long name (rc=$RC): $OUT"

case_; unset TOOLKIT_AGENTS_FILE; worker "$A"; stored "$A" busy; echo 'not json' > "$CASE/agents.1"
agents "$(WAITING "$A")"; BOUND=6s watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-execute-$a $a input" ]; } && ok "an event follows one failed agents read" || no "one bad read (rc=$RC): $OUT $ERR"

case_; unset TOOLKIT_AGENTS_FILE; worker "$A"; stored "$A" busy; echo 'not json' > "$CASE/agents.1"; : > "$CASE/agents.2"
agents "$(WAITING "$A")"; BOUND=6s watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-execute-$a $a input" ]; } && ok "an event follows two failed agents reads" || no "two bad reads (rc=$RC): $OUT $ERR"

case_; unset TOOLKIT_AGENTS_FILE; worker "$A"; stored "$A" busy
echo 'not json' > "$CASE/agents.1"; AGF="$CASE/agents.2" agents "$(BUSY "$A")"; echo 'not json' > "$CASE/agents.3"; echo 'not json' > "$CASE/agents.4"
agents "$(WAITING "$A")"; BOUND=8s watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-execute-$a $a input" ]; } && ok "a good read resets the failed read count" || no "bad read reset (rc=$RC): $OUT $ERR"

case_; unset TOOLKIT_AGENTS_FILE; worker "$A"; stored "$A" busy; before=$(nf)
for i in 1 2 3; do echo 'not json' > "$CASE/agents.$i"; done
agents "$(WAITING "$A")"; BOUND=6s watch
{ [ "$RC" -eq 3 ] && [[ $ERR == error:* ]]; } && ok "three failed reads in a row exit 3 with an error line" || no "three bad reads (rc=$RC): $OUT $ERR"
[ "$(nf)" = "$before" ] && ok "three failed reads leave the state file unchanged" || no "state changed: $(nf) facts, was $before"

case_; mkdir -p "$TOOLKIT_STATE_DIR"; printf 'not a database\n' > "$TOOLKIT_STATE_DIR/state.db"; agents "$(BUSY "$A")"; BOUND=8s watch
{ [ "$RC" -eq 3 ] && [[ $ERR == "error: worker records gave no reading: NEEDS_SETUP"*" in 3 rounds in a row" ]]; } \
  && ok "a failed watch-read is skipped as a bad round and exits 3 only after three in a row" || no "watch-read retry (rc=$RC): $ERR"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" -600; START=$SECONDS; REAL=1 watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(sig_of "$A")" = busy ] && [[ $ERR != *"on the test clock"* ]] && [ $((SECONDS - START)) -ge 3 ]; } \
  && ok "a future reset holds a waiting worker with no NEEDS and no state change until the bound on the real clock" || no "a future reset holds a waiting worker with no NEEDS and no state change until the bound on the real clock (rc=$RC, $((SECONDS - START))s): $OUT $ERR"

case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"; START=$SECONDS; run wait --scratchpad "$SP" --interval 600 --bound 60
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(cat "$CASE/test-clock")" -ge 3600 ] && [ $((SECONDS - START)) -lt 30 ]; } \
  && ok "a busy watch with --interval 600 --bound 60 on the test clock ends BOUND and never an event" || no "a busy watch with --interval 600 --bound 60 on the test clock ends BOUND and never an event (rc=$RC, clock $(cat "$CASE/test-clock"), $((SECONDS - START))s): $OUT $ERR"

case_; worker "$A"; worker "$B" spawned "$LD" "worker-execute-$b" "$T/repo-b"; stored "$A" busy; stored "$B" limit
mkdir -p "$T/projects/-repo-a"; said "$A"; limit "$B" -600 u-1 -repo-b seven_day; before=$(wst "$B" since)
agents "$(row "$A" waiting blocked 'input needed' 4242 background "$T/repo")" "$(row "$B" waiting blocked 'input needed' 4242 background "$T/repo-b")"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-execute-$a $a input" ] && [ "$(sig_of "$B")" = limit ] && [ "$(wst "$B" since)" = "$before" ]; } \
  && ok "two workers in two repos on the test clock: the first repo's waiting worker gets NEEDS and the second repo's held worker keeps its state" || no "two workers in two repos on the test clock (rc=$RC): $OUT $(sig_of "$B") $(wst "$B" since) was $before $ERR"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" 120; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "LIMIT worker-execute-$a $a $LAT $A" ]; } && ok "a reset more than 60 seconds past gives one LIMIT with the entry's full id" || no "limit (rc=$RC): $OUT $ERR"
watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a second watch on the same limit line and waiting row gives no LIMIT" || no "limit repeat (rc=$RC): $OUT"
agents "$(IDLE_DONE "$A")"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "IDLE worker-execute-$a $a done" ]; } && ok "a worker idle after LIMIT with the same stale line ends by the idle rules" || no "limit then idle (rc=$RC): $OUT"
agents "$(WAITING "$A")"; limit "$A" 120 u-2; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "LIMIT worker-execute-$a $a $LAT $A" ]; } && ok "a new limit line after an announced one gives one new LIMIT" || no "second limit (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" 30; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a reset 30 seconds past stays held inside the margin" || no "limit margin (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(row "$A" waiting blocked 'input needed' 4242 background /repo/a/.claude/worktrees/x)"; limit "$A" 120 u-1 -elsewhere; watch
[ "$OUT" = "LIMIT worker-execute-$a $a $LAT $A" ] && ok "a transcript in a project folder that differs from the row cwd is found" || no "limit moved (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" 120; said "$A"; watch
[ "$OUT" = "NEEDS worker-execute-$a $a input" ] && ok "a newest assistant line that is no error keeps the old events" || no "limit superseded (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" 120; echo '{"type":"assistant",' >> "$T/projects/-repo-a/$A.jsonl"; watch
[ "$OUT" = "LIMIT worker-execute-$a $a $LAT $A" ] && ok "a malformed transcript line is skipped" || no "limit malformed (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; mkdir -p "$T/projects/-repo-a"
jq -c --arg ts "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" 'del(.quotaLimits.resetsAt, .apiErrorParams.rate_limit_info.resetsAt) | .sessionId = "x" | .timestamp = $ts' "$FIX" > "$T/projects/-repo-a/$A.jsonl"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a limit line with no resetsAt and a current timestamp gives no event before the bound" || no "limit no reset (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; mkdir -p "$T/projects/-repo-a"
printf '{"type":"user","pad":"%s"}\n' "$(head -c 70000 /dev/zero | tr '\0' x)" > "$T/projects/-repo-a/$A.jsonl"; limit "$A" 120; watch
[ "$OUT" = "LIMIT worker-execute-$a $a $LAT $A" ] && ok "a tail that starts mid-line still finds the limit line" || no "limit partial tail (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" input; agents "$(WAITING "$A")"; before=$(nf); watch
{ [ "$RC" -eq 10 ] && [ "$(nf)" = "$before" ]; } && ok "a stored state that a round leaves unchanged writes no fact" || no "unchanged state (rc=$RC): $OUT $(nf) facts, was $before"

# A fake clock whose every date +%s reads one day later than the one before, so any default bound passes within one round.
mkdir -p "$T/clock"
cat > "$T/clock/date" <<'CLOCK'
#!/usr/bin/env bash
[ "$1" = +%s ] || exec /bin/date "$@"
n=$(( $(cat "$CASE/.clock" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CASE/.clock"
echo $(( $(/bin/date +%s) + n * 86400 ))
CLOCK
chmod +x "$T/clock/date"
case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"
OUT="$(PATH="$T/clock:$PATH" bash "$WATCH" wait --scratchpad "$SP" --interval 1 --bound 60 2>&1)"; RC=$?
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "under the fake clock a watch with --bound 60 ends BOUND" || no "fake clock bound (rc=$RC): $OUT"
case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"
PATH="$T/clock:$PATH" bash "$WATCH" wait --scratchpad "$SP" --interval 1 >/dev/null 2>&1 & WPID=$!
sleep 4; kill -0 "$WPID" 2>/dev/null && ok "under the fake clock a watch with no --bound over a busy row still runs after days" || no "no bound watch ended"
kill "$WPID" 2>/dev/null; wait "$WPID" 2>/dev/null

case_; LD=$LEAD; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" 120; limit "$LEAD" -600; watch --self "$LEAD"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a held lead limit keeps a passed worker LIMIT back" || no "lead held (rc=$RC): $OUT"

case_; LD=$LEAD; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$LEAD" 180; LLAT=$LAT; limit "$A" 120; watch --self "$LEAD"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "LIMIT self - $LLAT $LEAD"$'\n'"LIMIT worker-execute-$a $a $LAT $A" ]; } && ok "passed lead and worker limits give LIMIT self and then the worker LIMIT" || no "both limits (rc=$RC): $OUT"
watch --self "$LEAD"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a second watch after both limits were reported gives no LIMIT" || no "both limits repeat (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"; limit "$SELF" 120; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "LIMIT self - $LAT $SELF" ]; } && ok "with no --self the watch reads the lead's limit by the scratchpad's session id" || no "default self (rc=$RC): $OUT $ERR"

case_; LD=$LEAD; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"; limit "$LEAD" 120; watch --self "$LEAD"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "LIMIT self - $LAT $LEAD" ]; } && ok "a passed lead limit with no worker limit gives LIMIT self" || no "lead limit (rc=$RC): $OUT $ERR"
watch --self "$LEAD"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a second watch on the same lead limit line gives no LIMIT self" || no "lead repeat (rc=$RC): $OUT"

case_; LD=$LEAD; worker "$A"; stored "$A" busy; agents "$(IDLE_DONE "$A")"; limit "$LEAD" 50; watch --self "$LEAD"
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(sig_of "$A")" = busy ]; } && ok "a worker gone idle while the lead limit holds gives no IDLE and no state change" || no "lead hold idle (rc=$RC): $OUT"
BOUND=20s watch --self "$LEAD"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "IDLE worker-execute-$a $a done"$'\n'"LIMIT self - $LAT $LEAD" ]; } && ok "the held IDLE fires once the lead hold ends" || no "lead hold ends (rc=$RC): $OUT"

case_; worker "$A"; worker "$B"; stored "$A" busy; stored "$B" busy; agents "$(WAITING "$A")" "$(IDLE_DONE "$B")"; limit "$A" 50; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(sig_of "$B")" = busy ]; } && ok "a limited worker with a reset ahead holds another worker's IDLE" || no "account hold (rc=$RC): $OUT"
BOUND=20s watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "IDLE worker-execute-$b $b done"$'\n'"LIMIT worker-execute-$a $a $LAT $A" ]; } && ok "after the reset the held IDLE and the LIMIT come in one exit" || no "account hold ends (rc=$RC): $OUT"

case_; worker "$A" spawned "$SELF" "worker-plan-$a"; stored "$A" busy; agents "$(WAITING "$A")"; limit "$A" 120; watch
[ "$OUT" = "LIMIT worker-plan-$a $a $LAT $A" ] && ok "a plan worker that hits a limit gives LIMIT after the reset" || no "plan limit (rc=$RC): $OUT"

case_; worker "$A"; worker "$B"; stored "$A" busy; stored "$B" busy; agents "$(WAITING "$A")" "$(IDLE_DONE "$B")"; limit "$A" -600 u-1 -repo-a seven_day; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "IDLE worker-execute-$b $b done" ]; } && ok "a weekly limit with a reset ahead holds only its worker" || no "weekly limit (rc=$RC): $OUT"

for ts in '"2026-01-01T00:00:00.000+00:00"' null; do
  case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; mkdir -p "$T/projects/-repo-a"
  jq -c --argjson ts "$ts" 'del(.quotaLimits.resetsAt, .apiErrorParams.rate_limit_info.resetsAt) | .sessionId = "x" | .timestamp = $ts' "$FIX" > "$T/projects/-repo-a/$A.jsonl"; watch
  { [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a limit line with no resetsAt and an unreadable timestamp ($ts) holds for five hours" || no "limit unreadable timestamp $ts (rc=$RC): $OUT"
done

case_; worker "$A"; stored "$A" busy; agents "$(WAITING "$A")"; mkdir -p "$T/projects/-repo-a"
jq -c 'del(.quotaLimits.resetsAt, .apiErrorParams.rate_limit_info.resetsAt) | .sessionId = "x" | .timestamp = null' "$FIX" > "$T/projects/-repo-a/$A.jsonl"; touch -t "$(ago 21600)" "$T/projects/-repo-a/$A.jsonl"; watch
case $OUT in "LIMIT worker-execute-$a $a "*" $A") ok "a limit line with no resetsAt and an unreadable timestamp resets five hours after the transcript mtime" ;; *) no "limit mtime anchor (rc=$RC): $OUT" ;; esac

case_; worker "$A"; worker "$B"; stored "$A" busy; stored "$B" busy; agents "$(WAITING "$A")" "$(IDLE_DONE "$B")"; limit "$A" 50
jq -c 'del(.quotaLimits.rateLimitType, .apiErrorParams.rate_limit_info.rateLimitType)' "$T/projects/-repo-a/$A.jsonl" > "$T/typeless.jsonl" && mv "$T/typeless.jsonl" "$T/projects/-repo-a/$A.jsonl"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(sig_of "$B")" = busy ]; } && ok "a limit line with no rateLimitType holds another worker's IDLE" || no "typeless limit hold (rc=$RC): $OUT"

# Messages and receipts
case_; worker "$A"; worker "$B"; stored "$A" busy; stored "$B" busy; sent "$A" "$M1" 400; sent "$A" "$M2" 390; agents "$(BUSY "$A")" "$(BUSY "$B")"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "UNREAD worker-execute-$a $a 6m busy"$'\n'"UNREAD worker-execute-$a $a 6m busy" ]; } && ok "two messages past five minutes with no receipt give one UNREAD each" || no "unread two (rc=$RC): $OUT $ERR"
watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "the next run gives no second UNREAD for either message" || no "unread repeat (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; sent "$A" "$M1" 400; agents "$(BUSY "$A")"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "UNREAD worker-execute-$a $a 6m busy" ]; } && ok "a worker inside one long tool call gives UNREAD with sig busy" || no "long tool call (rc=$RC): $OUT"
transcript "$RFIX/receipt-shape-a.jsonl" "$A"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(nf message-receipt)" = 1 ]; } && ok "its receipt after the tool call is recorded and gives no second UNREAD" || no "long tool call receipt (rc=$RC): $OUT $(nf message-receipt)"

case_; worker "$A"; stored "$A" busy; sent "$A" "$M1" 100; agents "$(BUSY "$A")"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a message under five minutes old gives no UNREAD" || no "unread early (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" idle:done; sent "$A" "$M1" 100; agents "$(IDLE_DONE "$A")"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "a pending message keeps the watch open over a settled worker" || no "pending open (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" permission "$(( $(date +%s) - 400 ))" "$(( $(date +%s) - 200 ))"; sent "$A" "$M1" 400
agents "$(row "$A" waiting blocked 'permission prompt')"; urec "$A" "$(ux 1)" "working"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "UNREAD worker-execute-$a $a 6m permission" ]; } && ok "a message the worker holds for approval gives UNREAD with its sig" || no "held message (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; sent "$A" "$M1" 400; worker "$A" removed; agents "$(BUSY "$A")"; watch
{ [ "$RC" -eq 11 ] && [ "$OUT" = NONE ]; } && ok "a removed worker's message gives no event" || no "removed message (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; sent "$A" "$M1" 0; agents "$(BUSY "$A")"; mkdir -p "$T/projects/-repo-a"
printf '{"type":"system","uuid":"%s","origin":{"kind":"peer","msg_id":"%s"}}\n' "$(ux 1)" "$M1" > "$T/projects/-repo-a/$A.jsonl"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "SHAPE worker-execute-$a $a receipt" ] && [ -n "$(wst "$A" shape_at)" ]; } && ok "a message id on a record of no pinned shape gives SHAPE and stores shape_at" || no "shape (rc=$RC): $OUT"
watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "the next run gives no second SHAPE" || no "shape repeat (rc=$RC): $OUT"

for shape in a b; do
  case_; worker "$A"; stored "$A" busy; sent "$A" "$M1" 400; agents "$(BUSY "$A")"; transcript "$RFIX/receipt-shape-$shape.jsonl" "$A"; watch
  { [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(nf message-receipt)" = 1 ]; } && ok "a receipt on shape ${shape} is recorded and the message gives no UNREAD" || no "shape $shape receipt (rc=$RC): $OUT $(nf message-receipt)"
done

case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"; transcript "$RFIX/sender.jsonl" "$SELF"
sed "s/$M1/$M2/" "$RFIX/receipt-shape-a.jsonl" > "$T/projects/-repo-a/$A.jsonl"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(nf message-sent) $(nf message-receipt)" = "1 1" ]; } && ok "an observed message gets a sent fact and a receipt and gives no event" || no "observed (rc=$RC): $OUT $(nf message-sent) $(nf message-receipt)"

case_; worker "$A"; stored "$A" busy; sent "$A" "$M1" 0; agents "$(BUSY "$A")"; transcript "$RFIX/receipt-shape-a.jsonl" "$A"; watch
rm -f "$SP/worker-watch.cursor"; watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ] && [ "$(nf message-receipt)" = 1 ]; } && ok "a cursor file deleted mid-watch gives no second receipt and no extra event" || no "cursor deleted (rc=$RC): $OUT $(nf message-receipt)"

# The lead chain and the heal
case_; succ "$SELF" "$OLD"; worker "$A" spawned "$OLD"; stored "$A" busy "" 0 "$OLD"; agents "$(IDLE_DONE "$A")"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "IDLE worker-execute-$a $a done" ]; } && ok "after a succession the old lead's entry and stored state are read for the new lead" || no "succession (rc=$RC): $OUT $ERR"

case_; worker "$A" spawned "$OLD"; agents "$(WAITING "$A")"
urec "$OLD" "$(ux 1)"; urec "$OLD" "$(ux 2)"; urec "$SELF" "$(ux 1)"; urec "$SELF" "$(ux 2)"; urec "$SELF" "$(ux 3)"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-execute-$a $a input" ] && [ "$(nf lead-succession)" = 1 ]; } && ok "a new lead id with no link is linked by the self link on its first round and watches the old entry" || no "self link (rc=$RC): $OUT $(nf lead-succession)"

FIRST="You are the worker session worker-plan-heal. Your lead is the session \"lead-fixture\", session id"
case_; worker "$A"; stored "$A" busy; urec "$W5" "$(ux 9)" "$FIRST $SELF."
agents "$(BUSY "$A")" "$(row "$W5" waiting blocked 'input needed' 4242 background "$T/repo" '' worker-plan-heal)"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "NEEDS worker-plan-heal ${W5:0:8} input" ] && [ "$(nf worker-entry)" = 2 ]; } && ok "a worker whose spawn missed its row is healed and watched in the same round" || no "heal (rc=$RC): $OUT $ERR"
watch
{ [ "$RC" -eq 10 ] && [ "$OUT" = BOUND ]; } && ok "the healed worker is watched from then on with no UNOWNED" || no "heal after (rc=$RC): $OUT"

case_; worker "$A"; stored "$A" busy; urec "$W5" "$(ux 9)" "$FIRST $L2."
agents "$(BUSY "$A")" "$(row "$W5" busy working '' 4242 background "$T/repo" '' worker-plan-heal)"; watch
{ [ "$RC" -eq 0 ] && [ "$OUT" = "UNOWNED 1: worker-plan-heal (${W5:0:8})" ] && [ "$(nf worker-entry)" = 1 ]; } && ok "a live worker row of another lead with no entry is not healed and reads UNOWNED" || no "other lead row (rc=$RC): $OUT"

case_; succ "$SELF" "$OLD"; succ "$OLD" "$SELF"; worker "$A"; agents "$(BUSY "$A")"; watch
{ [ "$RC" -eq 3 ] && [[ $ERR == *CHAIN_BROKEN* ]]; } && ok "a looping lead chain exits 3 on the first round with CHAIN_BROKEN" || no "chain broken (rc=$RC): $ERR"

# Interpreter and arguments
mkdir -p "$T/oldpy"
printf '#!/usr/bin/env bash\necho "ENV_OLD worker records are unavailable: they need Python 3.9 and SQLite 3.35.0 and this machine has Python 3.8.0 and SQLite 3.31.1"\nexit 18\n' > "$T/oldpy/python3"
chmod +x "$T/oldpy/python3"
case_; worker "$A"; stored "$A" busy; agents "$(BUSY "$A")"
OUT="$(PATH="$T/oldpy:$PATH" TOOLKIT_TEST_CLOCK="$CASE/test-clock" bash "$WATCH" wait --scratchpad "$SP" --interval 1 --bound 3s 2>"$CASE/err")"; RC=$?; announced "$CASE/err"; ERR="$(cat "$CASE/err")"
{ [ "$RC" -eq 3 ] && [ "$ERR" = "error: ENV_OLD worker records are unavailable: they need Python 3.9 and SQLite 3.35.0 and this machine has Python 3.8.0 and SQLite 3.31.1" ]; } \
  && ok "a python3 below the floors exits 3 on the first round with its ENV_OLD line" || no "env old (rc=$RC): $ERR"

mkdir -p "$T/nopy"
for t in jq dirname basename stat date mkdir rm rmdir cat tail grep head awk touch sleep; do ln -s "$(command -v "$t")" "$T/nopy/$t"; done
case_; worker "$A"; agents "$(BUSY "$A")"
OUT="$(PATH="$T/nopy" TOOLKIT_TEST_CLOCK="$CASE/test-clock" "$BASH" "$WATCH" wait --scratchpad "$SP" --interval 1 --bound 3s 2>"$CASE/err")"; RC=$?; announced "$CASE/err"; ERR="$(cat "$CASE/err")"
{ [ "$RC" -eq 3 ] && [ "$ERR" = "error: python3 not found, so worker records are unavailable on this machine" ]; } && ok "a PATH with no python3 exits 3 with the python3 not found line" || no "no python3 (rc=$RC): $ERR"

case_; watch --self "${SELF:0:8}"
[ "$RC" -eq 2 ] && ok "an 8-hex --self exits 2" || no "short self (rc=$RC): $ERR"
case_; watch --self 'bad id'
[ "$RC" -eq 2 ] && ok "a bad --self id exits 2" || no "bad self (rc=$RC): $ERR"
for h in xyz A1A1A1A1 a1a1a1a; do
  case_; watch --hold "$h"
  [ "$RC" -eq 2 ] && ok "a malformed --hold id $h exits 2" || no "bad hold $h (rc=$RC): $ERR"
done
case_; run wait --interval 1
[ "$RC" -eq 2 ] && ok "a missing --scratchpad exits 2" || no "missing scratchpad (rc=$RC): $ERR"
case_; run name 'bad id'
[ "$RC" -eq 2 ] && ok "a bad name session id exits 2" || no "bad name id (rc=$RC): $ERR"

[ ! -s "$GITLOG" ] && ok "no case ran git" || no "git ran: $(head -3 "$GITLOG")"

fi

# Review cases

echo
suite_only_check || FAIL=$((FAIL+1))
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
