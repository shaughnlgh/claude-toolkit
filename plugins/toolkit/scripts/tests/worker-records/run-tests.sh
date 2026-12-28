#!/usr/bin/env bash
# Behavior suite for worker-records.py. Every case runs the script for real against a state folder and a Claude config folder
# under a temporary HOME, with a stub claude that answers the agents read and a stub git that logs and exits 99 first on PATH.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
WR="$TOOLKIT/scripts/worker-records.py"
STATE="$TOOLKIT/scripts/state.py"
HOLD="$TOOLKIT/scripts/tests/state/hold-lock.py"
FIX="$HERE/fixtures"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$WR"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
REAL_PATH="$PATH"
unset CLAUDE_CODE_SESSION_ID TOOLKIT_AGENTS_FILE TOOLKIT_PROJECTS_DIR TOOLKIT_LEAD_FLOWS
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/state"
mkdir -p "$HOME" "$T/bin" "$T/work"
GITLOG="$T/git.log"
: > "$GITLOG"

# The stub claude logs each call, answers agents --json --all from $CASE/agents.<n> before $CASE/agents for the n-th agents call,
# sleeps $CASE/agents.sleep seconds first when that file exists and then writes $CASE/agents.woke, and starts a background session under the id in $CASE/bg.id.
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CASE/claude.log"
case "$1" in
  agents)
    n=$(( $(cat "$CASE/.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CASE/.n"
    [ -e "$CASE/agents.sleep" ] && sleep "$(cat "$CASE/agents.sleep")" && : > "$CASE/agents.woke"
    if [ -e "$CASE/agents.$n" ]; then cat "$CASE/agents.$n"; else cat "$CASE/agents"; fi ;;
  --help) echo '  --bg  start the session in the background' ;;
  --bg) printf 'backgrounded · %s · %s\n' "$(cat "$CASE/bg.id")" "$3" ;;
  *) exit 1 ;;
esac
STUB
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 99\n' "$GITLOG" > "$T/bin/git"
chmod +x "$T/bin/claude" "$T/bin/git"
export PATH="$T/bin:$PATH"

L=11111111-1111-4111-8111-111111111111
L0=10101010-1010-4010-8010-101010101010
L2=22222222-2222-4222-8222-222222222222
L3=33333333-3333-4333-8333-333333333333
L4=44444444-4444-4444-8444-444444444444
LU=ABCDEF00-0000-4000-8000-000000000001
X1=55555555-5555-4555-8555-555555555555
X2=66666666-6666-4666-8666-666666666666
SN=77777777-7777-4777-8777-777777777777
PA=88888888-8888-4888-8888-888888888888
PB=99999999-9999-4999-8999-999999999999
W1=a1a1a1a1-0000-4000-8000-000000000001 S1=a1a1a1a1
W1B=a1a1a1a1-0000-4000-8000-0000000000b1
W2=a2a2a2a2-0000-4000-8000-000000000002 S2=a2a2a2a2
W3=a3a3a3a3-0000-4000-8000-000000000003
W4=a4a4a4a4-0000-4000-8000-000000000004
W5=a5a5a5a5-0000-4000-8000-000000000005 S5=a5a5a5a5
W6=a6a6a6a6-0000-4000-8000-000000000006 S6=a6a6a6a6
W9=a9a9a9a9-0000-4000-8000-000000000009
R1=b1b1b1b1-0000-4000-8000-000000000001
R2=b2b2b2b2-0000-4000-8000-000000000002
R3=b3b3b3b3-0000-4000-8000-000000000003
R4=b4b4b4b4-0000-4000-8000-000000000004
R6=b6b6b6b6-0000-4000-8000-000000000006
M1=e1e1e1e1-0000-4000-8000-000000000001
M2=e1e1e1e1-0000-4000-8000-000000000002
M3=e1e1e1e1-0000-4000-8000-000000000003
TS0=2026-12-15T10:00:00Z

N=0
# Starts a case: its own state folder, config folder, projects folder P, empty agents list and no stamped session.
case_() {
  N=$((N + 1)); C="$T/c$N"; export CASE="$C"
  export TOOLKIT_STATE_DIR="$C/state" CLAUDE_CONFIG_DIR="$C/config"
  P="$C/config/projects/-work"
  CUR="$C/scratchpad/worker-watch.cursor"
  mkdir -p "$P" "$C/scratchpad"
  echo '[]' > "$C/agents"
  unset CLAUDE_CODE_SESSION_ID
}
wr() { python3 -I "$WR" "$@"; }
# Runs worker-records.py and passes when the status line starts with the code and the exit is the one --outcomes lists for it.
expect() {
  local want=$1 name=$2
  shift 2
  run wr "$@"
  if [ "${STATUS%% *}" = "$want" ] && want_code "$want"; then ok "$name"; else no "$name" "$STATUS (exit $CODE)"; fi
}
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
exists() { if [ -e "$1" ]; then echo made; else echo none; fi; }
outc() { printf '%s\n' "$OUT" | grep -c "$@"; }
# Prints the tab field $1 of every OUT line whose first field is $2, joined by spaces.
col() { printf '%s\n' "$OUT" | awk -F'\t' -v f="$1" -v s="$2" 'index($1, s) == 1 { print $f }' | paste -s -d ' ' -; }
wcol() { col "$1" "worker: "; }
lastline() { printf '%s\n' "$OUT" | tail -1; }
calls() { local n; n=$(grep -c '^agents' "$CASE/claude.log" 2>/dev/null); echo "${n:-0}"; }
tl() { local IFS=$'\t'; printf '%s' "$*"; }
ux() { printf 'dddddddd-0000-4000-8000-%012d' "$1"; }
ts_ago() { python3 -I -c 'import datetime,sys; print((datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(seconds=int(sys.argv[1]))).strftime("%Y-%m-%dT%H:%M:%SZ"))' "$1"; }
stamp_ago() { python3 -I -c 'import sys,time; print(time.strftime("%Y%m%d%H%M.%S", time.localtime(time.time() - int(sys.argv[1]))))' "$1"; }
touch_ago() { touch -t "$(stamp_ago "$2")" "$1"; }
# Runs a command with stdout to file $1 and prints the CPU seconds it and its children used, which machine load does not stretch, and its exit.
cpu_run() {
  local out=$1
  shift
  python3 -I -c 'import resource,subprocess,sys
r = subprocess.run(sys.argv[2:], stdout=open(sys.argv[1], "wb")); u = resource.getrusage(resource.RUSAGE_CHILDREN); print("%.3f %d" % (u.ru_utime + u.ru_stime, r.returncode))' "$out" "$@"
}
below() { python3 -I -c 'import sys; sys.exit(0 if float(sys.argv[1]) < float(sys.argv[2]) else 1)' "$1" "$2"; }

# Reads the case's state file: q runs one SQL statement, nf counts facts of a kind or of every kind.
q() {
  [ -f "$TOOLKIT_STATE_DIR/state.db" ] || return 0
  python3 -I -c 'import sqlite3,sys
c = sqlite3.connect(sys.argv[1])
print("\n".join("|".join(str(x) for x in r) for r in c.execute(sys.argv[2])))' "$TOOLKIT_STATE_DIR/state.db" "$1"
}
nf() { local n; n=$(q "SELECT count(*) FROM facts${1:+ WHERE kind = '$1'}"); echo "${n:-0}"; }
# Prints the named value fields of each fact of kind $1 with an id above $2, one fact per line, fields space-joined, lists as JSON.
fv() {
  local kind=$1 after=$2
  shift 2
  [ -f "$TOOLKIT_STATE_DIR/state.db" ] || return 0
  python3 -I -c 'import json,sqlite3,sys
c = sqlite3.connect(sys.argv[1])
for (v,) in c.execute("SELECT value FROM facts WHERE kind = ? AND id > ? ORDER BY id", (sys.argv[2], int(sys.argv[3]))):
    d = json.loads(v)
    print(" ".join(json.dumps(d[k], separators=(",", ":")) if isinstance(d.get(k), (list, dict)) else str(d.get(k, "-")) for k in sys.argv[4:]))' \
    "$TOOLKIT_STATE_DIR/state.db" "$kind" "$after" "$@"
}
fvs() { fv "$@" | paste -s -d ';' -; }
lastv() { fv "$1" 0 "$2" | tail -1; }
lastw() { q "SELECT writer || ' ' || session FROM facts WHERE kind = '$1' ORDER BY id DESC LIMIT 1"; }

# Seeds facts through state.py with no state folder prefix of its own.
put_fact() { python3 -I "$STATE" put --plan - --kind "$1" --value "$2" --writer "${4:-script}" --session "$3" >/dev/null || no "seed $1" "state.py put failed"; }
# $1 worker, $2 name, $3 lead, $4 event, $5 plan, $6 cwd, $7 spawned_by, $8 from_session
ent() {
  jq -cn --arg w "$1" --arg n "$2" --arg l "$3" --arg e "${4:-spawned}" --arg p "${5:--}" --arg c "${6:-$T/work}" --arg s "${7:-$3}" --arg f "${8:-}" \
    '{worker_session: $w, name: $n, type: ($n | capture("^worker-(?<t>[a-z]+)-").t), plan: $p, lead_session: $l, spawned_by: $s, event: $e, cwd: $c}
     + (if $f == "" then {} else {from_session: $f} end)'
}
seed_entry() { put_fact worker-entry "$(ent "$@")" "$3"; }
seed_succ() { put_fact lead-succession "{\"session\":\"$1\",\"previous\":\"$2\"}" "$1"; }
# $1 worker, $2 message id, $3 lead, $4 sent_at, $5 via
seed_sent() {
  put_fact message-sent "$(jq -cn --arg w "$1" --arg m "$2" --arg l "$3" --arg t "$4" --arg v "${5:-send}" \
    '{worker_session: $w, message_id: $m, lead_session: $l, sent_at: $t, result: "sent", via: $v}')" "$3"
}

# $1 sessionId, $2 name, $3 pid or null, $4 cwd, $5 kind, $6 status, $7 state, $8 waitingFor, $9 id
arow() {
  jq -cn --arg sid "$1" --arg n "${2:-worker-plan-a}" --arg p "${3:-4242}" --arg c "${4-$T/work}" --arg k "${5:-background}" \
    --arg st "${6:-idle}" --arg s "${7:-done}" --arg w "${8:-}" --arg id "${9:-${1:0:8}}" \
    '{id: $id, sessionId: $sid, name: $n, kind: $k, pid: (if $p == "null" then null else ($p | tonumber) end), cwd: $c, status: $st, state: $s,
      waitingFor: (if $w == "" then null else $w end)}'
}
agents() { local IFS=,; printf '[%s]\n' "$*" > "$CASE/agents"; }

# Transcripts: urec appends one user record ($1 session, $2 uuid, $3 text, $4 timestamp), urecs one per uuid number.
urec() {
  mkdir -p "$P"
  jq -cn --arg u "$2" --arg t "${3:-hello}" --arg ts "${4:-2026-12-15T10:00:00.000Z}" \
    '{type: "user", uuid: $u, timestamp: $ts, message: {role: "user", content: $t}}' >> "$P/$1.jsonl"
}
urecs() { local s=$1 n; shift; for n in "$@"; do urec "$s" "$(ux "$n")"; done; }
prompt_text() { printf 'You are the worker session %s. Your lead is the session "lead-fixture", session id %s.\nTask: wait for the lead\nPlan note: %s' "$1" "$2" "${3:-none}"; }
# $1 worker session, $2 name, $3 lead named in the first prompt, $4 plan note path, $5 uuid
first_prompt() { urec "$1" "${5:-$(ux 900)}" "$(prompt_text "$2" "$3" "${4:-none}")"; }
lock_on() {
  rm -f "$CASE/ready" "$CASE/release"
  python3 -I "$HOLD" "$TOOLKIT_STATE_DIR/state.db" "$CASE/ready" "$CASE/release" &
  HOLD_PID=$!
  wait_for "$CASE/ready" 50
}
lock_off() { touch "$CASE/release"; wait "$HOLD_PID"; }
wread() { wr watch-read --lead "${2:-$L}" --cursor "$CUR" --rows - <<< "${1:-[]}"; }
wwrite() { printf '%s\n' "$@" | wr watch-write --lead "$L"; }
pending_of() { col 5 pending; }

if suite_case main; then

# record
REC=(--short "$S1" --name worker-plan-a --type plan --plan - --cwd "$T/work")
case_; agents "$(arow "$W1")"
expect RECORDED "record: a row listed on the one read prints RECORDED" record --lead "$L" "${REC[@]}"
check "record: the listed row writes one spawned worker entry for the full id, led and spawned by the lead, plan -" \
  "$(nf worker-entry)|$(fv worker-entry 0 worker_session event lead_session spawned_by plan)" "1|$W1 spawned $L $L -"
check "record: the listed row takes one agents call" "$(calls)" 1

case_
expect UNLISTED "record: a row never listed prints UNLISTED" record --lead "$L" "${REC[@]}"
check "record: UNLISTED writes nothing and takes one agents call" "$(exists "$TOOLKIT_STATE_DIR") $(calls)" "none 1"

# $1 label, $2 the agents row
bad_sid() {
  case_; agents "$2"
  expect BAD_ID "record: a sessionId $1 prints BAD_ID" record --lead "$L" "${REC[@]}"
  check "record: a sessionId $1 writes nothing" "$(nf)" 0
}
bad_sid "of 8 characters" "$(arow "$S1")"
bad_sid "in uppercase" "$(arow "A1A1A1A1-0000-4000-8000-000000000001" worker-plan-a 4242 "$T/work" background idle done "" "$S1")"
bad_sid "that is malformed" "$(arow "a1a1a1a1-not-a-session-id")"
bad_sid "with another prefix" "$(arow "b0b0b0b0-0000-4000-8000-000000000001" worker-plan-a 4242 "$T/work" background idle done "" "$S1")"
bad_sid "that is missing" "{\"id\":\"$S1\",\"name\":\"worker-plan-a\",\"kind\":\"background\",\"pid\":4242}"

case_; cp "$FIX/agents/not-json.txt" "$CASE/agents"
expect AGENTS_FAILED "record: a failed agents read prints AGENTS_FAILED" record --lead "$L" "${REC[@]}"
check "record: AGENTS_FAILED writes nothing and takes one agents call" "$(nf) $(calls)" "0 1"
case_; cp "$FIX/agents/not-array.json" "$CASE/agents"
expect AGENTS_FAILED "record: an agents answer that is no array prints AGENTS_FAILED" record --lead "$L" "${REC[@]}"
case_; agents "$(arow "$W1")"; echo '[]' > "$CASE/agents.1"
expect RECORDED "record: --tries 3 finds a row listed on the second read" record --lead "$L" "${REC[@]}" --tries 3
check "record: --tries 3 stops at the read that lists the row" "$(calls)" 2
case_; agents "$(arow "$W1")"; echo '[]' > "$CASE/agents.1"
expect UNLISTED "record: --tries 1 gives UNLISTED when only the second read lists the row" record --lead "$L" "${REC[@]}" --tries 1
check "record: --tries 1 writes nothing and takes one agents call" "$(nf) $(calls)" "0 1"
expect USAGE "record: --tries 4 prints USAGE" record --lead "$L" "${REC[@]}" --tries 4
case_; agents 1 '"text"' "$(arow "$W1")"
expect RECORDED "record: a non-object element beside the row is skipped" record --lead "$L" "${REC[@]}"
case_; agents "$(arow "$W1")" "$(arow "$W1B" worker-plan-b 4242 "$T/work" background idle done "" "$S1")"
expect RECORDED "record: two rows with one id print RECORDED" record --lead "$L" "${REC[@]}"
check "record: two rows with one id record the first" "$(lastv worker-entry worker_session)" "$W1"

case_; agents "$(arow "$W1")"
expect BAD_ID "record: an 8-hex --lead prints BAD_ID" record --lead "${L:0:8}" "${REC[@]}"
expect BAD_ID "record: an uppercase --lead prints BAD_ID" record --lead "$LU" "${REC[@]}"
expect BAD_ID "record: an empty --lead prints BAD_ID" record --lead "" "${REC[@]}"
expect USAGE "record: a repeated --lead prints USAGE" record --lead "$L" --lead "$L" "${REC[@]}"
check "record: the refused --lead forms write nothing" "$(nf)" 0

K63="k$(printf '%062d' 0)"
case_; agents "$(arow "$W1")"
expect RECORDED "record: a 63-character key with -2 prints RECORDED" record --lead "$L" --short "$S1" --name "worker-plan-$K63-2" --type plan --plan - --cwd "$T/work"
check "record: the numbered name is stored as given" "$(lastv worker-entry name)" "worker-plan-$K63-2"

SA="$(ts_ago 5)"
case_; seed_entry "$W1" worker-plan-a "$L"; agents "$(arow "$W1")"
expect RECORDED "record: a wake under the same id prints RECORDED" record --lead "$L" "${REC[@]}" --woken-from "$W1" --sent-at "$SA"
check "record: the same-id wake writes event woken on the old key and a resume message sent at --sent-at" \
  "$(nf worker-entry)|$(lastv worker-entry worker_session) $(lastv worker-entry event)|$(fv message-sent 0 worker_session via result sent_at)" \
  "2|$W1 woken|$W1 resume sent $SA"
case_; seed_entry "$W1" worker-plan-a "$L"; agents "$(arow "$W2")"
expect RECORDED "record: a wake that started a new id prints RECORDED" \
  record --lead "$L" --short "$S2" --name worker-plan-a --type plan --plan - --cwd "$T/work" --woken-from "$W1" --sent-at "$SA"
check "record: the new id gets a woken entry from the old id and the old key a superseded fact" \
  "$(fvs worker-entry 1 worker_session event from_session)" "$W2 woken $W1;$W1 superseded -"
check "record: the wake's entries and its resume message share one transaction" "$(fv message-sent 0 worker_session via) $(q "SELECT count(DISTINCT txn) FROM facts WHERE id > 1")" "$W2 resume 1"
case_; agents "$(arow "$W2")"
expect UNKNOWN "record: a wake from an id with no live entry prints UNKNOWN" \
  record --lead "$L" --short "$S2" --name worker-plan-a --type plan --plan - --cwd "$T/work" --woken-from "$W3" --sent-at "$SA"
case_; seed_entry "$W3" worker-plan-c "$L2"; agents "$(arow "$W2")"
expect NOT_OWNED "record: a wake from another lead's entry prints NOT_OWNED" \
  record --lead "$L" --short "$S2" --name worker-plan-a --type plan --plan - --cwd "$T/work" --woken-from "$W3" --sent-at "$SA"
check "record: NOT_OWNED writes nothing" "$(nf)" 1
case_; seed_entry "$W1" worker-plan-a "$L"; agents "$(arow "$W2")" "$(arow "$W1")"
expect RECORDED "record: a wake copy beside an original that still runs prints RECORDED" \
  record --lead "$L" --short "$S2" --name worker-plan-a --type plan --plan - --cwd "$T/work" --woken-from "$W1" --sent-at "$(ts_ago 5)"
check "record: an original that still runs keeps its live entry beside the copy" "$(fvs worker-entry 1 worker_session event)" "$W2 woken"

case_; seed_entry "$W1" worker-plan-a "$L"; agents "$(arow "$W1")"
WK=(record --lead "$L" "${REC[@]}" --woken-from "$W1")
expect USAGE "record: --sent-at with a space in place of T prints USAGE" "${WK[@]}" --sent-at "2026-12-15 10:20:30"
expect USAGE "record: --sent-at with milliseconds prints USAGE" "${WK[@]}" --sent-at "2026-12-15T10:20:30.123Z"
expect USAGE "record: --sent-at with no value prints USAGE" "${WK[@]}" --sent-at
expect USAGE "record: --sent-at 120 s after the clock prints USAGE" "${WK[@]}" --sent-at "$(ts_ago -120)"
expect USAGE "record: --sent-at without --woken-from prints USAGE" record --lead "$L" "${REC[@]}" --sent-at "$SA"
check "record: every refused --sent-at form writes nothing" "$(nf)" 1

# identity arguments, through status
case_
expect STATUS "identity: --lead a full lowercase uuid is accepted" status --lead "$L"
expect BAD_ID "identity: --lead an 8-hex id prints BAD_ID" status --lead "${L:0:8}"
expect BAD_ID "identity: --lead an uppercase uuid prints BAD_ID" status --lead "$LU"
expect USAGE "identity: --lead with no value prints USAGE" status --lead
expect USAGE "identity: neither identity flag prints USAGE" status
expect USAGE "identity: both identity flags print USAGE" status --lead "$L" --scratchpad "$C/$L/scratchpad"
expect STATUS "identity: --scratchpad in a folder named for a full lowercase uuid is accepted" status --scratchpad "$C/$L/scratchpad"
expect BAD_ID "identity: --scratchpad whose parent is an 8-hex id prints BAD_ID" status --scratchpad "$C/${L:0:8}/scratchpad"
expect BAD_ID "identity: --scratchpad whose parent is an uppercase uuid prints BAD_ID" status --scratchpad "$C/$LU/scratchpad"
expect BAD_ID "identity: --scratchpad whose parent is no uuid prints BAD_ID" status --scratchpad "$C/lead-fixture/scratchpad"
expect BAD_ID "identity: --scratchpad whose basename is not scratchpad prints BAD_ID" status --scratchpad "$C/$L/notes"
expect USAGE "identity: --scratchpad with no value prints USAGE" status --scratchpad
check "identity: no identity form creates the state folder" "$(exists "$TOOLKIT_STATE_DIR")" none

# chain and heads
case_
expect CHAIN "chain: one id prints CHAIN" chain --lead "$L"
check "chain: one id lists itself with no previous" "$STATUS|${OUT#*$'\n'}" "CHAIN 1|$(tl "$L" -)"
case_; seed_succ "$X2" "$X1"; seed_succ "$L" "$X2"
expect CHAIN "chain: three ids print CHAIN" chain --lead "$L"
check "chain: three ids list newest first" "$STATUS|$(printf '%s\n' "$OUT" | sed 1d | paste -s -d ';' -)" "CHAIN 3|$(tl "$L" "$X2");$(tl "$X2" "$X1");$(tl "$X1" -)"
cid() { printf 'c0c0c0c0-0000-4000-8000-%012d' "$1"; }
case_; i=1; : > "$CASE/links"
while [ "$i" -le 33 ]; do
  printf '{"plan":"-","kind":"lead-succession","value":{"session":"%s","previous":"%s"},"session":"%s"}\n' "$(cid "$i")" "$(cid $((i - 1)))" "$(cid "$i")" >> "$CASE/links"
  i=$((i + 1))
done
head -32 "$CASE/links" | python3 -I "$STATE" put --stdin --writer script --session "$(cid 1)" >/dev/null
expect CHAIN "chain: exactly 32 links print CHAIN" chain --lead "$(cid 32)"
check "chain: exactly 32 links list 33 ids" "$STATUS" "CHAIN 33"
tail -1 "$CASE/links" | python3 -I "$STATE" put --stdin --writer script --session "$(cid 33)" >/dev/null
expect CHAIN_BROKEN "chain: 33 links print CHAIN_BROKEN" chain --lead "$(cid 33)"
case_; seed_succ "$X1" "$X2"; seed_succ "$X2" "$X1"
expect CHAIN_BROKEN "chain: a two-id loop prints CHAIN_BROKEN" chain --lead "$X1"
check "chain: the loop detail names the repeated id" "$STATUS" "CHAIN_BROKEN loop at ${X1:0:8}"
case_; seed_succ "$X1" "$X1"
expect CHAIN_BROKEN "chain: a self loop prints CHAIN_BROKEN" chain --lead "$X1"

# liveness, from stubbed agents rows only, read through status --outside of lead L over W2 recorded under L2
lead_of() { wr status --lead "$L" --outside | awk -F'\t' '/^outside-entry: /{ print $4 }'; }
# $1 name, $2 want, then agents rows
live_case() {
  local name=$1 want=$2
  shift 2
  case_; seed_entry "$W2" worker-plan-b "$L2"; agents "$@"
  check "liveness: $name reads $want" "$(lead_of)" "$want"
}
live_case "an agents row of the lead with a pid" "lead live" "$(arow "$L2" lead-b 4242 "$T/work" interactive)"
live_case "an agents row of the lead with no pid" "lead gone" "$(arow "$L2" lead-b null)"
live_case "no agents row" "lead unproven"
case_; seed_entry "$W2" worker-plan-b "$L2"; cp "$FIX/agents/not-json.txt" "$CASE/agents"
check "liveness: a failed agents read reads lead unknown" "$(lead_of)" "lead unknown"
case_; seed_entry "$W2" worker-plan-b "$L2"; seed_succ "$X1" "$L2"; agents "$(arow "$X1" lead-b null)"
check "liveness: a chain whose earlier id has no row and whose head's row has no pid reads lead gone" "$(lead_of)" "lead gone"
case_; seed_entry "$W2" worker-plan-b "$L2"; seed_succ "$X1" "$L2"; agents "$(arow "$L2" lead-b null)"
check "liveness: a chain whose head has no row reads lead unproven" "$(lead_of)" "lead unproven"
case_; seed_entry "$W2" worker-plan-b "$L2"; seed_succ "$X1" "$L2"; agents "$(arow "$X1" lead-b 4242)"
check "liveness: a successor head live by row reads lead live" "$(lead_of)" "lead live"
case_; seed_entry "$W2" worker-plan-b "$L2"; urecs "$L2" 1; touch_ago "$P/$L2.jsonl" 300
check "liveness: no row and a transcript written 5 minutes ago reads lead unproven" "$(lead_of)" "lead unproven"
case_; seed_entry "$W2" worker-plan-b "$L2"; seed_succ "$X1" "$L2"; seed_succ "$X2" "$L2"; agents "$(arow "$X1" lead-b null)" "$(arow "$X2" lead-c 4242)"
check "chain and heads: two heads after a fork, the second live by row, read lead live" "$(lead_of)" "lead live"

# succession
succ() { wr succession --session "$1" --transcript "$P/$1.jsonl" "${@:2}"; }
case_
expect NONE "succession: no transcript prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; : > "$P/$SN.jsonl"
expect NONE "succession: an empty transcript prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; seed_succ "$SN" "$PA"; seed_entry "$W1" worker-plan-a "$PB"; urecs "$PB" 1 2; urecs "$SN" 1 2 3
expect NONE "succession: a session already linked prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession: an already linked session gets no second fact" "$(nf lead-succession)" 1
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2 3
expect LINKED "succession: one candidate prints LINKED" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession: the link names the candidate and is written by the hook" "$(fv lead-succession 0 session previous) $(lastw lead-succession)" "$SN $PA hook $SN"
case_; seed_entry "$W1" worker-plan-a "$PA"; seed_entry "$W2" worker-plan-b "$PB"; urecs "$PA" 1; urecs "$PB" 1 2; urecs "$SN" 1 2 3
expect LINKED "succession: two candidates print LINKED" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession: of two candidates the newer predecessor wins" "$(lastv lead-succession previous)" "$PB"
case_; seed_entry "$W1" worker-plan-a "$L0"; seed_entry "$W2" worker-plan-b "$X1"; seed_entry "$W3" worker-plan-c "$X2"
urecs "$L0" 1 2; urecs "$X1" 1 2 11; urecs "$X2" 1 2 21
expect LINKED "succession: the first of two sibling forks prints LINKED" succession --session "$X1" --transcript "$P/$X1.jsonl"
expect LINKED "succession: the second of two sibling forks prints LINKED" succession --session "$X2" --transcript "$P/$X2.jsonl"
check "succession: two sibling forks each link to the common ancestor and never to each other" "$(fvs lead-succession 0 session previous)" "$X1 $L0;$X2 $L0"
case_; seed_entry "$W1" worker-plan-a "$L0"; seed_entry "$W2" worker-plan-b "$X1"; seed_succ "$X1" "$L0"
urecs "$L0" 1 2 3; urecs "$X1" 1 2 11; urecs "$X2" 1 2 21; touch_ago "$P/$L0.jsonl" 60
expect NONE "succession: a second fork of an ancestor that kept writing prints NONE, because no candidate qualifies" succession --session "$X2" --transcript "$P/$X2.jsonl"
check "succession: a second fork links neither to the ancestor that kept writing nor to the newer sibling fork" "$(nf lead-succession)" 1
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2 3; urecs "$SN" 1 2 4
expect NONE "succession: a predecessor that wrote records after the fork does not qualify and prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession: a candidate that does not qualify gets no link" "$(nf lead-succession)" 0
case_; seed_succ "$X1" "$SN"; urecs "$X1" 1 2 3; urecs "$SN" 1 2
expect NONE "succession: a candidate whose chain holds this session is skipped" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; seed_succ "$PB" "$PA"; urecs "$PB" 1 2 3; urecs "$PA" 1 2 4
expect NONE "succession: a resume of an ancestor under its own id prints NONE" succession --session "$PA" --transcript "$P/$PA.jsonl"
check "succession: the ancestor's resume writes no loop" "$(nf lead-succession)" 1
case_; seed_entry "$W1" worker-plan-a "$PA"; urec "$PA" f0f0f0f0-0000-4000-8000-000000000001; urec "$PA" f0f0f0f0-0000-4000-8000-000000000002
cp "$FIX/transcripts/uuid-spaced.jsonl" "$P/$SN.jsonl"
expect LINKED "succession: shared uuids written with a space after the colon still link" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; seed_entry "$W1" worker-plan-a "$PA"; urec "$PA" f0f0f0f0-0000-4000-8000-000000000001; cp "$FIX/transcripts/uuid-escaped.jsonl" "$P/$SN.jsonl"
expect NONE "succession: a uuid that appears only escaped inside message text is not shared" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1; cp "$FIX/transcripts/no-uuid-field.jsonl" "$P/$SN.jsonl"
expect SHAPE "succession: user and assistant records with no uuid field print SHAPE" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1; cp "$FIX/transcripts/no-message-records.jsonl" "$P/$SN.jsonl"
expect NONE "succession: a transcript of only summary and attachment records prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
cand() { printf 'cacacaca-0000-4000-8000-%012d' "$1"; }
case_; i=1; : > "$CASE/cands"
while [ "$i" -le 17 ]; do
  printf '{"plan":"-","kind":"worker-entry","value":%s,"session":"%s"}\n' "$(ent "$(printf 'c1c1c1c1-0000-4000-8000-%012d' "$i")" worker-plan-c "$(cand "$i")")" "$(cand "$i")" >> "$CASE/cands"
  if [ "$i" -eq 17 ]; then urecs "$(cand "$i")" 1 2; touch_ago "$P/$(cand "$i").jsonl" 3600; else urecs "$(cand "$i")" $((500 + i)); touch_ago "$P/$(cand "$i").jsonl" 60; fi
  i=$((i + 1))
done
python3 -I "$STATE" put --stdin --writer script --session "$(cand 1)" < "$CASE/cands" >/dev/null
urecs "$SN" 1 2 3
expect NONE "succession: of more than 16 candidates only the 16 newest are read" succession --session "$SN" --transcript "$P/$SN.jsonl"
case_; urecs "$SN" 1
expect NONE "succession: no state file prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession: no state file creates no state folder" "$(exists "$TOOLKIT_STATE_DIR")" none
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2 3
expect DEADLINE "succession: a deadline of 1 ms prints DEADLINE" succession --session "$SN" --transcript "$P/$SN.jsonl" --deadline-ms 1
check "succession: DEADLINE writes nothing" "$(nf lead-succession)" 0
case_; seed_entry "$W1" worker-plan-a "$X1"; urecs "$X1" 1 2 3; urecs "$X2" 1 2 3 4
expect LINKED "succession: an account switch as a new id holding the earlier session's records links them" succession --session "$X2" --transcript "$P/$X2.jsonl"
case_; seed_entry "$W1" worker-plan-a "$PA"
out="$(python3 -I "$STATE" put --plan - --kind lead-succession --value "{\"session\":\"$SN\",\"previous\":\"$PA\"}" --writer person --session "$SN" 2>&1)"; rc=$?
check "succession: a state.py put with --writer person exits 2 with argparse's invalid choice text and writes nothing" \
  "$rc $(printf '%s' "$out" | grep -c "invalid choice: 'person'") $(nf lead-succession)" "2 1 0"
out="$(CLAUDE_CODE_SESSION_ID="$SN" python3 -I "$STATE" put --plan - --kind lead-succession --value "{\"session\":\"$SN\",\"previous\":\"$PA\"}" --by-user)"
check "succession: a state.py put with --by-user prints REFUSED_WRITER" "${out%% *} $(nf lead-succession)" "REFUSED_WRITER 0"

# self link
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2 3
run wr status --lead "$SN"
check "self link: the first status of a new id prints the linked line after the STATUS line and lists the predecessor's worker" \
  "$STATUS|$(printf '%s\n' "$OUT" | sed -n 2p)|$(wcol 2)" "STATUS 1 live 0 unread|linked: ${PA:0:8}|$S1"
check "self link: the link is written by script" "$(fv lead-succession 0 session previous) $(lastw lead-succession)" "$SN $PA script $SN"
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2 3; agents "$(arow "$W2" worker-plan-b)"
expect RECORDED "self link: the first record of a new id prints RECORDED" record --lead "$SN" --short "$S2" --name worker-plan-b --type plan --plan - --cwd "$T/work"
check "self link: the first record writes the link before its entry" \
  "$(q "SELECT kind FROM facts WHERE id > 1 ORDER BY id" | paste -s -d ' ' -)" "lead-succession worker-entry"
case_; seed_entry "$W9" worker-plan-i "$L2"; urecs "$SN" 1 2
run wr status --lead "$SN"
check "self link: a lead with no predecessor gets succession_checked on its first status" \
  "$(nf lead-watch-state) $(lastv lead-watch-state succession_checked | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T')" "1 1"
chmod 000 "$P/$SN.jsonl"
run wr status --lead "$SN"
check "self link: the second status reads no transcript and still prints STATUS" "${STATUS%% *} $(nf lead-watch-state)" "STATUS 1"
chmod 600 "$P/$SN.jsonl"
case_; seed_entry "$W9" worker-plan-i "$L2"
run wr status --lead "$SN"
check "self link: a missing transcript marks nothing" "${STATUS%% *} $(nf lead-watch-state)" "STATUS 0"
case_; seed_entry "$W9" worker-plan-i "$L2"; urecs "$SN" 1 2; chmod 000 "$P/$SN.jsonl"
run wr status --lead "$SN"
check "self link: a transcript that cannot be read marks nothing" "${STATUS%% *} $(nf lead-watch-state)" "STATUS 0"
chmod 600 "$P/$SN.jsonl"
case_; seed_entry "$W9" worker-plan-i "$L2"; cp "$FIX/transcripts/no-uuid-field.jsonl" "$P/$SN.jsonl"
run wr status --lead "$SN"
check "self link: a transcript with no message uuid field gets succession_checked, so later calls skip the search" "${STATUS%% *} $(nf lead-watch-state)" "STATUS 1"
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2 3
if lock_on; then
  run wr status --lead "$SN" --busy-ms 300
  check "self link: a busy state file during the link leaves status's outcome STATUS" "${STATUS%% *}" STATUS
  lock_off
  check "self link: the busy link writes nothing" "$(nf lead-succession)" 0
else
  no "self link: busy" "hold-lock.py never became ready"; lock_off
fi
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; first_prompt "$W2" worker-plan-b "$L" none "$(ux 1)"; urecs "$W2" 2 3
run wr status --lead "$W2"
check "self link: a worker transcript writes no link" "${STATUS%% *} $(nf lead-succession)" "STATUS 0"

# adopt, run as adopt --by-user with CLAUDE_CODE_SESSION_ID the adopter L, standing in for the user's typed yes
adopt_case() { case_; seed_entry "$W1" worker-plan-a "$L0" "${1:-spawned}"; export CLAUDE_CODE_SESSION_ID="$L"; }
ADOPT=(adopt --by-user --lead "$L" --worker "$W1")
adopt_case; agents "$(arow "$L0" lead-a 4242 "$T/work" interactive)"
expect LEAD_LIVE "adopt: the recorded lead live by row prints LEAD_LIVE" "${ADOPT[@]}"
check "adopt: LEAD_LIVE writes nothing" "$(nf)" 1
adopt_case; seed_succ "$X1" "$L0"; agents "$(arow "$X1" lead-a 4242)"
expect LEAD_LIVE "adopt: a successor head of the recorded lead live by row prints LEAD_LIVE" "${ADOPT[@]}"
adopt_case; seed_succ "$L0" "$X1"; agents "$(arow "$X1" lead-a 4242)"
expect ADOPTED "adopt: a predecessor of the recorded lead live by row does not stop the adopt" "${ADOPT[@]}"
adopt_case; agents "$(arow "$L0" lead-a null)"
expect ADOPTED "adopt: the recorded lead's row with no pid prints ADOPTED" "${ADOPT[@]}"
check "adopt: the adopted fact has writer person, the adopter's session, event adopted, the adopter as lead and the old lead as from_session" \
  "$(lastw worker-entry)|$(fv worker-entry 1 event lead_session from_session)" "person $L|adopted $L $L0"
check "adopt: the earlier row stays unchanged under --history" \
  "$(fv worker-entry 0 event lead_session | head -1)|$(python3 -I "$STATE" get --kind worker-entry --key "$W1" --history | head -1)" "spawned $L0|READ 2 skipped-version 0"
adopt_case
expect ADOPTED "adopt: no row of the recorded lead reads lead unproven and prints ADOPTED" "${ADOPT[@]}"
adopt_case; cp "$FIX/agents/not-json.txt" "$CASE/agents"
expect PROOF_UNREADABLE "adopt: a failed agents read prints PROOF_UNREADABLE" "${ADOPT[@]}"
check "adopt: PROOF_UNREADABLE names the agents read and writes nothing" "$(printf '%s' "$STATUS" | cut -d' ' -f2) $(nf)" "agents: 1"
adopt_case; seed_succ "$L" "$L0"
expect ALREADY_OWNED "adopt: an adopter on the recorded lead's chain prints ALREADY_OWNED" "${ADOPT[@]}"
adopt_case; agents "$(arow "$L0" lead-a null)" "$(arow "$W1" worker-plan-a null)"
expect ADOPTED "adopt: a gone lead's entry whose worker row has no pid prints ADOPTED" "${ADOPT[@]}"
adopt_case; agents "$(arow "$L0" lead-a null)"
expect ADOPTED "adopt: a gone lead's entry with no worker row prints ADOPTED" "${ADOPT[@]}"
adopt_case removed
expect WORKER_NOT_LIVE "adopt: a removed entry prints WORKER_NOT_LIVE" "${ADOPT[@]}"
adopt_case superseded
expect WORKER_NOT_LIVE "adopt: a superseded entry prints WORKER_NOT_LIVE" "${ADOPT[@]}"
adopt_case
expect BAD_ID "adopt: an 8-hex --worker prints BAD_ID" adopt --by-user --lead "$L" --worker "$S1"
expect USAGE "adopt: the call without --by-user prints USAGE" adopt --lead "$L" --worker "$W1"
check "adopt: the call without --by-user writes nothing" "$(nf)" 1
adopt_case; unset CLAUDE_CODE_SESSION_ID
expect REFUSED_WRITER "adopt: CLAUDE_CODE_SESSION_ID unset prints REFUSED_WRITER" "${ADOPT[@]}"
adopt_case; export CLAUDE_CODE_SESSION_ID="$L2"
expect REFUSED_WRITER "adopt: CLAUDE_CODE_SESSION_ID differing from --lead prints REFUSED_WRITER" "${ADOPT[@]}"
expect REFUSED_WRITER "adopt: CLAUDE_CODE_SESSION_ID differing from the scratchpad parent prints REFUSED_WRITER" adopt --by-user --scratchpad "$C/$L/scratchpad" --worker "$W1"
check "adopt: the REFUSED_WRITER calls write nothing" "$(nf)" 1
adopt_case; agents "$(arow "$L0" lead-a null)"
expect USAGE "adopt: an argument holding a toolkit script path prints USAGE" adopt --by-user --scratchpad "x/scripts/worker-records.py status y/$L/scratchpad" --worker "$W1"
check "adopt: the script path call adopts nothing and reads no agents list" "$(nf) $(calls)" "1 0"

ADOPT5=(adopt --by-user --lead "$L" --worker "$W5")
# Fresh case with no entry for W5, the adopter L, and W5's row given by the rest.
orphan_case() { case_; export CLAUDE_CODE_SESSION_ID="$L"; agents "$@"; }
orphan_case
expect NO_ENTRY "adopt: no entry and no row prints NO_ENTRY" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e)"; first_prompt "$W5" worker-plan-e "$L2" "/notes/plan - alpha.md"
expect ADOPTED "adopt: an unrecorded row whose string first prompt names another lead prints ADOPTED" "${ADOPT5[@]}"
check "adopt: the unrecorded row's entry takes the plan from the note name and that lead as spawner and from_session" \
  "$(fv worker-entry 0 worker_session name type plan lead_session spawned_by from_session event cwd)|$(lastw worker-entry)" \
  "$W5 worker-plan-e plan alpha $L $L2 $L2 adopted $T/work|person $L"
# Projects root: the same worker's transcript under the home folder names another lead, so only the CLAUDE_CONFIG_DIR root gives L2.
orphan_case "$(arow "$W5" worker-plan-e)"; first_prompt "$W5" worker-plan-e "$L2" "/notes/plan - alpha.md"
P="$HOME/.claude/projects/-work"; first_prompt "$W5" worker-plan-e "$L3" "/notes/plan - alpha.md"; P="$C/config/projects/-work"
run wr "${ADOPT5[@]}"
check "projects root: with TOOLKIT_PROJECTS_DIR unset, adopt reads the transcript under the CLAUDE_CONFIG_DIR projects root" "$(fv worker-entry 0 spawned_by)" "$L2"
rm -f "$HOME/.claude/projects/-work/$W5.jsonl"
# Several repos: the session started in the parent folder of two repos keeps its transcript under that folder's slug, and a repo slug beside it holds another session's.
orphan_case "$(arow "$W5" worker-plan-e)"; first_prompt "$W5" worker-plan-e "$L2" "/notes/plan - alpha.md"
P="$C/config/projects/-work-shop"; first_prompt "$W6" worker-plan-f "$L3" "/notes/plan - beta.md"; P="$C/config/projects/-work"
run wr "${ADOPT5[@]}"
check "several repos: a worker started in a parent folder of several repos reads its own transcript under that folder's slug" "$(fv worker-entry 0 spawned_by plan)" "$L2 alpha"
orphan_case "$(arow "$W5" worker-plan-e)"
jq -cn --arg t "$(prompt_text worker-plan-e "$L2" "/notes/plan - alpha.md")" '{type: "user", uuid: "dddddddd-0000-4000-8000-000000000001", message: {role: "user", content: [{type: "text", text: $t}]}}' > "$P/$W5.jsonl"
expect ADOPTED "adopt: a first prompt as an array whose first text item holds it prints ADOPTED" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e)"
printf '%s\n' '{"type":"user","uuid":"dddddddd-0000-4000-8000-000000000001","message":{"role":"user","content":[{"type":"image","source":{"type":"base64","data":""}}]}}' > "$P/$W5.jsonl"
expect UNREADABLE "adopt: a first prompt array with no text item prints UNREADABLE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e)"
expect UNREADABLE "adopt: an unrecorded row with no transcript prints UNREADABLE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e)"; urec "$W5" "$(ux 1)" "Please read the logs."
expect UNREADABLE "adopt: a first prompt with no template line prints UNREADABLE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e)"; first_prompt "$W5" worker-plan-e "${L2:0:8}"
expect UNREADABLE "adopt: a first prompt with a short lead id prints UNREADABLE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e)"; first_prompt "$W5" worker-plan-e "$L"
expect ALREADY_OWNED "adopt: an unrecorded row naming this lead's chain prints ALREADY_OWNED" "${ADOPT5[@]}"
check "adopt: the row naming this lead's chain writes nothing" "$(nf)" 0
orphan_case "$(arow "$W5" worker-plan-e)" "$(arow "$L2" lead-b 4242 "$T/work" interactive)"; first_prompt "$W5" worker-plan-e "$L2"
expect LEAD_LIVE "adopt: an unrecorded row whose named lead is live by row prints LEAD_LIVE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" helper-session)"; first_prompt "$W5" worker-plan-e "$L2"
expect WORKER_NOT_LIVE "adopt: a row whose name is not a worker name prints WORKER_NOT_LIVE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e null)"; first_prompt "$W5" worker-plan-e "$L2"
expect WORKER_NOT_LIVE "adopt: an unrecorded row with no pid prints WORKER_NOT_LIVE" "${ADOPT5[@]}"
orphan_case "$(arow "$W5" worker-plan-e 4242 "")"; first_prompt "$W5" worker-plan-e "$L2"
expect UNREADABLE "adopt: an unrecorded row with an empty cwd prints UNREADABLE" "${ADOPT5[@]}"
check "adopt: the empty cwd writes nothing" "$(nf)" 0

case_; seed_entry "$W1" worker-plan-a "$L"
CLAUDE_CODE_SESSION_ID="$L2" python3 -I "$STATE" put --plan - --kind worker-entry --value "$(ent "$W1" worker-plan-a "$L2")" --by-user >/dev/null
run wr status --lead "$L"
check "adopt: a spawned row put by state.py --by-user is skipped and status shows the earlier one" "$(wcol 2) $(col 5 outside-entry)" "$S1 "

case_; seed_entry "$W1" worker-plan-a "$L"; seed_entry "$W2" worker-plan-b "$L2"
first_prompt "$W3" worker-plan-c "$L"; first_prompt "$W4" worker-plan-d "$L2"
ROWS34="[$(arow "$W3" worker-plan-c),$(arow "$W4" worker-plan-d)]"
printf '%s\n' "$ROWS34" > "$CASE/agents"
# $1 this lead, $2 the other lead's entry, $3 the other lead's unrecorded row, $4 tag
two_leads() {
  local before
  run wr status --lead "$1" --outside
  check "two leads: $4 status --outside shows the other's entry with lead unproven" \
    "$(printf '%s\n' "$OUT" | awk -F'\t' -v w="$2" '/^outside-entry: / && $5 == w { print $4 }')" "lead unproven"
  before=$(nf)
  expect USAGE "two leads: $4 adopt without --by-user prints USAGE" adopt --lead "$1" --worker "$2"
  check "two leads: $4 adopt without --by-user writes nothing" "$(nf)" "$before"
  mkdir -p "$CASE/$1/scratchpad"
  wr watch-read --lead "$1" --cursor "$CASE/$1/scratchpad/worker-watch.cursor" --rows - <<< "$ROWS34" >/dev/null
  check "two leads: $4 heal leaves the other's unrecorded row alone" "$(fv worker-entry 0 worker_session lead_session | grep -c "^$3 $1$")" 0
}
two_leads "$L" "$W2" "$W4" "the first lead's"
two_leads "$L2" "$W1" "$W3" "the second lead's"
export CLAUDE_CODE_SESSION_ID="$L"
expect ADOPTED "two leads: only adopt --by-user with the taking lead's session prints ADOPTED" adopt --by-user --lead "$L" --worker "$W2"
check "two leads: the takeover is written by person" "$(lastw worker-entry)" "person $L"
unset CLAUDE_CODE_SESSION_ID

# real-use checks, over saved files and a temporary root, with no TOOLKIT_REAL_USE
RU="$HERE/real-use.sh"
RUF="$FIX/real-use"
RT=/work/copy/plugins/toolkit
# $1 OK or PLUGINS, $2 name, then the real-use.sh arguments
ru() {
  local want=$1 name=$2 code=7
  shift 2
  [ "$want" = OK ] && code=0
  run env -u TOOLKIT_REAL_USE bash "$RU" "$@"
  if [ "$STATUS" = "$want" ] && [ "$CODE" = "$code" ]; then ok "real-use: $name"; else no "real-use: $name" "$STATUS (exit $CODE)"; fi
}
ru OK "an init event with one inline toolkit at the root beside another plugin prints OK" --check-init "$RUF/init-one-inline.jsonl" "$RT"
ru PLUGINS "two toolkit entries print PLUGINS exit 7" --check-init "$RUF/init-two-toolkits.jsonl" "$RT"
ru PLUGINS "one toolkit at the root with a marketplace source prints PLUGINS" --check-init "$RUF/init-marketplace.jsonl" "$RT"
ru PLUGINS "one inline toolkit at another path prints PLUGINS" --check-init "$RUF/init-other-path.jsonl" "$RT"
ru PLUGINS "no init event prints PLUGINS" --check-init "$RUF/no-init.jsonl" "$RT"
ru PLUGINS "an init event with no plugins key prints PLUGINS" --check-init "$RUF/init-no-plugins.jsonl" "$RT"
ru OK "a transcript with one SessionStart hook naming the root in the doctrine line prints OK" --check-transcript "$RUF/transcript-one-hook.jsonl" "$RT"
ru PLUGINS "two doctrine hooks, the second naming a cache root, print PLUGINS" --check-transcript "$RUF/transcript-two-hooks.jsonl" "$RT"
ru PLUGINS "one doctrine hook naming another root prints PLUGINS" --check-transcript "$RUF/transcript-other-root.jsonl" "$RT"
ru PLUGINS "no doctrine hook prints PLUGINS" --check-transcript "$RUF/transcript-no-hook.jsonl" "$RT"
ru PLUGINS "a transcript with a non-JSON line prints PLUGINS" --check-transcript "$RUF/transcript-non-json.jsonl" "$RT"
case_; RUT="$CASE/ru"; mkdir -p "$RUT" "$CASE/wd"
run env -u TOOLKIT_REAL_USE bash "$RU" --spawn-argv "$RUT" "$L" "$TOOLKIT" "$CASE/wd"
check "real-use: --spawn-argv exits 0 and its argv holds --lead-name and --task-file" "$CODE $(outc -xE -- '--lead-name|--task-file')" "0 2"
check "real-use: the mode record reads permission_mode: default" "$(cat "$RUT/$L/scratchpad/worker-spawn-mode" 2>/dev/null)" "permission_mode: default"
check "real-use: the mode record is no older than the task file" "$([ "$RUT/$L/task.md" -nt "$RUT/$L/scratchpad/worker-spawn-mode" ] && echo older || echo fresh)" fresh
ARGV=()
while IFS= read -r a; do [ -n "$a" ] && ARGV+=("$a"); done <<< "$OUT"
echo "$S6" > "$CASE/bg.id"
echo '[]' > "$CASE/agents.1"
agents "$(arow "$W6" worker-investigate-t3a-proof)"
run ${ARGV[@]+"${ARGV[@]}"}
check "real-use: worker-spawn.sh run with that argv against the stub claude exits 0 with STARTED last, carrying the recorded full id" "$CODE|$(lastline)" "0|STARTED $S6 worker-investigate-t3a-proof $W6"
touch_ago "$RUT/$L/scratchpad/worker-spawn-mode" 600
run ${ARGV[@]+"${ARGV[@]}"}
check "real-use: the same argv after the mode record is made older than the task file exits 13 NOMODE" "$CODE|$OUT" "13|NOMODE"

# resolve and removed
case_; seed_entry "$W1" worker-plan-a "$L"; seed_entry "$W2" worker-plan-b "$L2"
expect RESOLVED "resolve: a short id of an owned entry prints RESOLVED" resolve --lead "$L" --id "$S1"
expect RESOLVED "resolve: a full id of an owned entry prints RESOLVED" resolve --lead "$L" --id "$W1"
expect NOT_OWNED "resolve: another lead's entry prints NOT_OWNED" resolve --lead "$L" --id "$W2"
check "resolve: NOT_OWNED names the other lead's short id" "$STATUS" "NOT_OWNED a2a2a2a2 belongs to lead ${L2:0:8}"
expect UNKNOWN "resolve: an unknown id prints UNKNOWN" resolve --lead "$L" --id a9a9a9a9
expect BAD_ID "resolve: an id of neither form prints BAD_ID" resolve --lead "$L" --id worker-plan-a
expect NOT_OWNED "removed: another lead's entry prints NOT_OWNED" removed --lead "$L" --worker "$W2"
expect UNKNOWN "removed: an unknown id prints UNKNOWN" removed --lead "$L" --worker "$W9"
expect BAD_ID "removed: a short id prints BAD_ID" removed --lead "$L" --worker "$S1"
seed_entry "$W1B" worker-plan-c "$L"
expect AMBIGUOUS "resolve: a short id two owned entries share prints AMBIGUOUS" resolve --lead "$L" --id "$S1"
check "resolve: AMBIGUOUS names both full ids" "$STATUS" "AMBIGUOUS $S1 matches $W1 and $W1B"
expect RECORDED "removed: an owned entry prints RECORDED" removed --lead "$L" --worker "$W1"
check "removed: the entry's latest event reads removed" "$(fv worker-entry 0 worker_session event | grep "^$W1 " | tail -1)" "$W1 removed"

# resolve --live, read from the JSON line
live_of() { run wr resolve --lead "$L" --id "$S1" --live --format json; jq -r '[.outcome, .live.state, .live.reset] | join(" ")' <<<"$OUT"; }
# $1 want state, then agents rows
live_state() {
  local want=$1
  shift
  case_; seed_entry "$W1" worker-plan-a "$L"; agents "$@"
  check "resolve --live: a row built $want reports $want" "$(live_of)" "RESOLVED $want "
}
live_state running "$(arow "$W1" worker-plan-a 4242 "$T/work" background busy working)"
live_state waiting "$(arow "$W1" worker-plan-a 4242 "$T/work" background idle done permission)"
live_state idle "$(arow "$W1")"
live_state ended "$(arow "$W1" worker-plan-a null)"
live_state unlisted
case_; seed_entry "$W1" worker-plan-a "$L"; agents "$(arow "$W1" worker-plan-a 4242 "$T/work" background idle done usage)"
put_fact worker-watch-state "{\"lead_session\":\"$L\",\"worker_session\":\"$W1\",\"sig\":\"limit\",\"since\":\"$TS0\",\"reset\":\"limit-key-1\"}" "$L"
check "resolve --live: the stored reset key is reported" "$(live_of)" "RESOLVED waiting limit-key-1"
case_; seed_entry "$W1" worker-plan-a "$L"; cp "$FIX/agents/not-json.txt" "$CASE/agents"
expect AGENTS_FAILED "resolve --live: a list that is not JSON prints AGENTS_FAILED" resolve --lead "$L" --id "$S1" --live
check "resolve --live: the unreadable list is read three times" "$(calls)" 3
case_; seed_entry "$W1" worker-plan-a "$L"
run wr resolve --lead "$L" --id "$S1" --format json
check "resolve: without --live the JSON has no live key and reads no agents list" "$(jq -r 'has("live")' <<<"$OUT") $(calls)" "false 0"

# worker_ids, with the withdrawn entry seeded by a direct insert, the shape a direct writer of the file leaves
case_; seed_entry "$W1" worker-plan-a "$L"; seed_entry "$W2" worker-plan-b "$L"; seed_entry "$W2" worker-plan-b "$L" removed
seed_entry "$W3" worker-plan-c "$L2"
python3 -I -c 'import sqlite3,sys
c = sqlite3.connect(sys.argv[1])
c.execute("INSERT INTO facts (at, plan, repo, run, kind, kind_version, key, value, writer, session, withdrawn, txn) SELECT at, plan, repo, run, kind, "
          "kind_version, key, ?, writer, session, 1, ? FROM facts WHERE kind = ? AND key = ?", ("{\"reason\":\"x\"}", "direct", "worker-entry", "[\"%s\"]" % sys.argv[2]))
c.commit()' "$TOOLKIT_STATE_DIR/state.db" "$W3"
ids_of() {
  python3 -I -c 'import importlib.util,sys
spec = importlib.util.spec_from_file_location("wr", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
m.ST = m.load_state()
print(" ".join(sorted(m.worker_ids(m.Store(1000)))))' "$WR"
}
check "worker_ids: the live, removed and withdrawn entries' workers are listed and no lead id" "$(ids_of)" "$W1 $W2 $W3"
check "worker_ids: the direct insert withdrew the entry for Store.entries" "$(wr resolve --lead "$L2" --id "$W3" | head -1)" "UNKNOWN ${W3:0:8} is no live worker entry"
case_; seed_entry "$W1" worker-plan-a "$L"
out="$(python3 -I "$STATE" withdraw --plan - --kind worker-entry --key "$W1" --reason "removed" --writer script --session "$L")"
run wr status --lead "$L"
check "a refused withdraw leaves the entry resolvable and listed" "${out%% *}|$(wr resolve --lead "$L" --id "$S1" | cut -d' ' -f1 | head -1)|$(wcol 2)" "REFUSED_WRITER|RESOLVED|$S1"

# sent, from recorded payload fixtures
# $1 want, $2 name, $3 payload fixture. The fact grep reads only the sent and receipt kinds, because a worker entry holds its cwd.
sent_case() {
  run wr sent < "$FIX/payloads/$3"
  if [ "${STATUS%% *}" = "$1" ] && want_code "$1"; then ok "sent: $2"; else no "sent: $2" "$STATUS (exit $CODE)"; fi
  check "sent: $2 leaves no message text, first line or path in a sent or receipt fact" \
    "$(q "SELECT value FROM facts WHERE kind IN ('message-sent', 'message-receipt')" | grep -cE 'Private|note text|/')" 0
}
sent_seed() { case_; seed_entry "$W1" worker-plan-a "$L"; }
sent_seed; sent_case SENT "to a worker name prints SENT" to-name.json
check "sent: to a worker name writes one sent fact via send with the result's message id, written by the hook" \
  "$(fv message-sent 0 worker_session message_id lead_session result via)|$(lastw message-sent)" "$W1 $M1 $L sent send|hook $L"
sent_seed; seed_entry "$W2" worker-plan-a "$L"; sent_case SENT "to a name two live entries carry prints SENT" to-name.json
check "sent: a reused name records the newer entry's worker" "$(lastv message-sent worker_session)" "$W2"
sent_seed; sent_case SENT "to a full id prints SENT" to-full-id.json
sent_seed; sent_case SENT "to an 8-hex short id prints SENT" to-short-id.json
check "sent: a short id resolves to the full id" "$(lastv message-sent worker_session)" "$W1"
sent_seed; sent_case SENT "recipient with no to prints SENT" recipient.json
sent_seed; sent_case SKIPPED "to the lead's own name prints SKIPPED" to-lead.json
sent_seed; seed_entry "$W1" worker-plan-a "$L" removed; sent_case SKIPPED "to a removed worker prints SKIPPED" to-name.json
sent_seed; sent_case SKIPPED "with to missing prints SKIPPED" to-missing.json
sent_seed; sent_case SKIPPED "with to empty prints SKIPPED" to-empty.json
sent_seed; sent_case SENT "a tool_response as a JSON string prints SENT" response-string.json
sent_seed; sent_case SENT "success false prints SENT" success-false.json
check "sent: success false records result failed" "$(lastv message-sent result)" failed
sent_seed; sent_case SHAPE "msg_id missing with success true prints SHAPE" msg-id-missing.json
sent_seed; sent_case SHAPE "a uuid msg_id with no success key prints SHAPE" no-success.json
check "sent: a response with no success key writes nothing" "$(nf message-sent)" 0
sent_seed; sent_case SHAPE "a msg_id that is no uuid prints SHAPE" msg-id-bad.json
SENT_LIST='{"session_id":"'"$L"'","tool_name":"SendMessage","tool_input":{"to":"worker-plan-a"},"tool_response":[{"type":"text","text":"sent"}]}'
sent_seed; run wr sent <<< "$SENT_LIST"
check "sent: a response that is a list of content blocks to a live worker prints SHAPE and writes nothing" "${STATUS%% *} $(nf message-sent)" "SHAPE 0"
sent_seed; run wr sent <<< '{"session_id":"'"$L"'","tool_name":"SendMessage","tool_input":{"to":"worker-plan-a"},"tool_response":"Message sent"}'
check "sent: a response that is a plain string to a live worker prints SHAPE" "${STATUS%% *} $(nf message-sent)" "SHAPE 0"
sent_seed; run wr sent <<< "${SENT_LIST/worker-plan-a/lead-x}"
check "sent: a non-object response to a recipient that is no worker entry prints SKIPPED" "${STATUS%% *}" SKIPPED
sent_seed; sent_case SKIPPED "a tool_name that is not SendMessage prints SKIPPED" other-tool.json
case_; sent_case SKIPPED "no state file prints SKIPPED" to-name.json
check "sent: no state file creates no state folder" "$(exists "$TOOLKIT_STATE_DIR")" none
sent_seed
if lock_on; then
  run wr sent --busy-ms 2000 < "$FIX/payloads/to-name.json"
  if [ "${STATUS%% *}" = BUSY ] && want_code BUSY; then ok "sent: a held lock with --busy-ms 2000 prints BUSY"; else no "sent: busy" "$STATUS (exit $CODE)"; fi
  lock_off
  check "sent: BUSY writes nothing" "$(nf message-sent)" 0
else
  no "sent: busy" "hold-lock.py never became ready"; lock_off
fi
sent_seed; sent_case SHAPE "stdin that is not one JSON object prints SHAPE" not-json.txt
check "sent: stdin that is not JSON writes nothing" "$(nf message-sent)" 0
sent_seed; run wr sent <<< '[{"session_id":"'"$L"'"}]'
check "sent: a JSON array on stdin prints SHAPE" "${STATUS%% *} $(nf message-sent)" "SHAPE 0"
sent_seed; sent_case SHAPE "a missing session_id prints SHAPE" session-missing.json
sent_seed; sent_case SHAPE "an 8-hex session_id prints SHAPE" session-short.json

# watch-read receipts
# A fresh case with W1 owned by L and M1 sent to it: $1 sent_at, $2 via.
rcpt_case() { case_; seed_entry "$W1" worker-plan-a "$L"; seed_sent "$W1" "$M1" "$L" "${1:-$TS0}" "${2:-send}"; }
rshape() { fvs message-receipt 0 shape; }
rcpt_case; cp "$FIX/transcripts/receipt-shape-a.jsonl" "$P/$W1.jsonl"; run wread
check "receipts: a send matched on shape A records a user-origin receipt" "$STATUS|$(rshape)" "READ 1 owned|user-origin"
check "receipts: the receipt takes the record's time" "$(lastv message-receipt received_at)" "2026-12-15T10:00:05Z"
rcpt_case; cp "$FIX/transcripts/receipt-shape-a-hop.jsonl" "$P/$W1.jsonl"; run wread
check "receipts: shape A with hopChain and fullHopChain keys still matches" "$(rshape)" "user-origin"
rcpt_case; cp "$FIX/transcripts/receipt-shape-b.jsonl" "$P/$W1.jsonl"; run wread
check "receipts: a send matched on shape B records a queued-attachment receipt" "$(rshape)" "queued-attachment"
rcpt_case "$(ts_ago 600)"; urec "$W1" "$(ux 1)" "working"; run wread
check "receipts: an unmatched send older than five minutes stays pending ok" "$(pending_of)|$(nf message-receipt)" "ok|0"
rcpt_case; printf '{"type":"system","uuid":"%s","origin":{"kind":"peer","msg_id":"%s"}}\n' "$(ux 1)" "$M1" > "$P/$W1.jsonl"; run wread
check "receipts: a message id only on a record of another shape reads pending shape" "$(pending_of)|$(nf message-receipt)" "shape|0"
rcpt_case; printf '{"type":"user","uuid":"%s","timestamp":"2026-12-15T10:01:00.000Z","origin":{"kind":"peer","from":"/tmp/peer.sock"},"message":{"role":"user","content":"hi"}}\n' "$(ux 1)" > "$P/$W1.jsonl"; run wread
check "receipts: a peer user record with no msg_id after a send reads pending shape" "$(pending_of)" shape
rcpt_case; printf '{"type":"user","uuid":"%s","timestamp":"2026-12-15T10:01:00.000Z","origin":{"kind":"peer","handback":{"summary":"done"}},"message":{"role":"user","content":"done"}}\n' "$(ux 1)" > "$P/$W1.jsonl"; run wread
check "receipts: a handback record is ignored" "$(pending_of)" ok
rcpt_case 2026-12-15T10:20:30Z resume; urec "$W1" "$(ux 1)" "earlier" 2026-12-15T10:00:00.000Z; urec "$W1" "$(ux 2)" "the resend" 2026-12-15T10:20:31.000Z; run wread
check "receipts: a resume is matched by the next user record" "$(fvs message-receipt 0 shape received_at)" "resume-user 2026-12-15T10:20:31Z"
rcpt_case 2026-12-15T10:20:30Z resume
printf '{"type":"user","uuid":"%s","timestamp":"2026-12-15T10:20:31.000Z","toolUseResult":{"stdout":""},"message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":""}]}}\n' "$(ux 1)" > "$P/$W1.jsonl"
urec "$W1" "$(ux 2)" "the resend" 2026-12-15T10:20:32.000Z; run wread
check "receipts: a resume skips a tool result and takes the text user record after it" "$(fvs message-receipt 0 shape received_at)" "resume-user 2026-12-15T10:20:32Z"
rcpt_case 2026-12-15T10:20:30Z resume; urec "$W1" "$(ux 2)" "the resend" 2026-12-15T10:20:30.999Z; run wread
check "receipts: a resume prompt at .999Z in the second of sent_at matches by whole seconds" "$(fvs message-receipt 0 shape received_at)" "resume-user 2026-12-15T10:20:30Z"
rcpt_case 2026-12-15T10:20:30Z resume; printf '{"type":"user","uuid":"%s","message":{"role":"user","content":"the resend"}}\n' "$(ux 1)" > "$P/$W1.jsonl"; run wread
check "receipts: a user record with no timestamp is not matched" "$(nf message-receipt) $(pending_of)" "0 ok"
rcpt_case; urec "$W1" "$(ux 1)" "working"; run wread
check "receipts: a message the receiver holds stays pending" "$(nf message-receipt) $(pending_of)" "0 ok"
case_; seed_entry "$W1" worker-plan-a "$L"; cp "$FIX/transcripts/receipt-shape-a.jsonl" "$P/$W1.jsonl"; touch_ago "$P/$W1.jsonl" 600
wread >/dev/null; seed_sent "$W1" "$M1" "$L" "$TS0"; run wread
check "receipts: a delivery written before the sent fact is found by the 1 MiB look-back" "$(rshape)" "user-origin"
case_; seed_entry "$W1" worker-plan-a "$L"; cp "$FIX/transcripts/receipt-shape-a.jsonl" "$P/$W1.jsonl"
wread >/dev/null; seed_sent "$W1" "$M1" "$L" "$TS0"
ns=$(python3 -I -c 'import calendar,sys,time; print(calendar.timegm(time.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ")) * 10 ** 9 + 500000000)' "$(q "SELECT at FROM facts WHERE kind = 'message-sent'")")
awk -F'\t' -v OFS='\t' -v n="$ns" '{ $3 = n; print }' "$CUR" > "$CUR.t" && mv "$CUR.t" "$CUR"; run wread
check "receipts: a sent fact written in the same second as the last scan still gets the look-back" "$(rshape)" "user-origin"
rcpt_case; seed_entry "$W1" worker-plan-a "$L" removed; run wread
check "receipts: a removed worker's message is not listed" "$(outc '^pending')" 0
case_; seed_succ "$L" "$L0"; seed_entry "$W1" worker-plan-a "$L"; cp "$FIX/transcripts/sender.jsonl" "$P/$L0.jsonl"
sed "s/$M1/$M2/" "$FIX/transcripts/receipt-shape-a.jsonl" > "$P/$W1.jsonl"; run wread
check "receipts: an observed message whose sender record sits in the predecessor's transcript gets a sent fact via observed and its receipt" \
  "$(fvs message-sent 0 message_id via lead_session)|$(fvs message-receipt 0 message_id shape)" "$M2 observed $L0|$M2 user-origin"
check "receipts: the observed pair shares one transaction" "$(q "SELECT count(DISTINCT txn) FROM facts WHERE kind IN ('message-sent', 'message-receipt')")" 1
case_; seed_entry "$W1" worker-plan-a "$L"; sed "s/$M1/$M3/" "$FIX/transcripts/receipt-shape-a.jsonl" > "$P/$W1.jsonl"; run wread
check "receipts: a peer message with no sender record on the chain writes nothing" "$(nf message-sent) $(nf message-receipt)" "0 0"
rcpt_case; printf '%s\r\n' "$(cat "$FIX/transcripts/receipt-shape-a.jsonl")" > "$P/$W1.jsonl"; run wread
check "receipts: a CRLF-ended record still matches" "$(rshape)" "user-origin"
rcpt_case; printf '{"type":"summary","summary":"first"}\n' > "$P/$W1.jsonl"; head1=$(wc -c < "$P/$W1.jsonl" | tr -d ' ')
printf '%s' "$(cat "$FIX/transcripts/receipt-shape-a.jsonl")" >> "$P/$W1.jsonl"; run wread
check "receipts: a partial last line is held for the next round" "$(nf message-receipt) $(col 4 scan)" "0 $head1"
printf '\n' >> "$P/$W1.jsonl"; run wread
check "receipts: the held line matches once it is whole" "$(rshape) $(col 3 scan)" "user-origin $head1"
rcpt_case; mkdir -p "$CLAUDE_CONFIG_DIR/projects/-other"; printf '{"type":"summary","summary":"old"}\n' > "$P/$W1.jsonl"; touch_ago "$P/$W1.jsonl" 600
cp "$FIX/transcripts/receipt-shape-a.jsonl" "$CLAUDE_CONFIG_DIR/projects/-other/$W1.jsonl"; run wread
check "receipts: of two transcripts with one id in two slugs the newest is read" "$(rshape)" "user-origin"
rcpt_case; i=0; while [ "$i" -lt 100 ]; do printf '{"type":"summary","summary":"filler line %03d"}\n' "$i"; i=$((i + 1)); done > "$P/$W1.jsonl"
wread >/dev/null; cp "$FIX/transcripts/receipt-shape-a.jsonl" "$P/$W1.jsonl"; run wread
check "receipts: a transcript that shrank is scanned from 0" "$(col 3 scan) $(rshape)" "0 user-origin"

# heal, through watch-read --rows -
ROWS5="[$(arow "$W5" worker-plan-e)]"
heal_case() { case_; first_prompt "$W5" worker-plan-e "$1" "${2:-none}"; }
heal_case "$L"; run wread "$ROWS5"
check "heal: a live worker row naming this lead gets one spawned entry written by script" \
  "$STATUS|$(fv worker-entry 0 worker_session event lead_session spawned_by type plan cwd)|$(lastw worker-entry)" "READ 1 owned|$W5 spawned $L $L plan - $T/work|script $L"
check "heal: the round prints a healed line and owns the worker in the same round" "$(outc "^$(tl healed "$W5" worker-plan-e)$") $(col 7 owned)" "1 $W5"
run wread "$ROWS5"
check "heal: the same row on a second round writes nothing" "$(nf worker-entry) $(outc '^healed')" "1 0"
heal_case "$L0"; seed_succ "$L" "$L0"; run wread "$ROWS5"
check "heal: a row naming a predecessor on the chain is healed under that predecessor" "$(fv worker-entry 0 worker_session lead_session)" "$W5 $L0"
heal_case "$L2"; run wread "$ROWS5"
check "heal: a row that names another lead is left alone" "${STATUS%% *} $(nf)" "READ 0"
case_; run wread "$ROWS5"
check "heal: a row whose first record cannot be read is left alone" "${STATUS%% *} $(nf)" "READ 0"
heal_case "$L"; run wread "[$(arow "$W5" worker-plan-e null)]"
check "heal: a row with no pid is left alone" "${STATUS%% *} $(nf)" "READ 0"
heal_case "$L"; run wread "[$(arow "a5a5a5a5-not-a-session" worker-plan-e)]"
check "heal: a row whose sessionId is not a full uuid is left alone" "${STATUS%% *} $(nf)" "READ 0"
heal_case "$L"; run wread "[$(arow "$W5" worker-plan-e 4242 "")]"
check "heal: a row with an empty cwd is left alone" "${STATUS%% *} $(nf)" "READ 0"
heal_case "$L"; run wread "[$(arow "$W5" helper-session)]"
check "heal: a row whose name is not a worker name and that is no wake copy is left alone" "${STATUS%% *} $(nf)" "READ 0"
heal_case "$L"; run wread '{"rows":[]}'
check "heal: stdin that is not a JSON array prints PARTIAL and writes nothing" "${STATUS%% *} $(nf)" "PARTIAL 0"
case_; seed_entry "$W1" worker-plan-a "$L"
first_prompt "$W1" worker-plan-a "$L" none "$(ux 1)"; urec "$W1" "$(ux 2)" "worker reply" 2026-12-15T10:05:00.000Z
cp "$P/$W1.jsonl" "$P/$W2.jsonl"; urec "$W2" "$(ux 3)" "the resend" 2026-12-15T11:00:00.500Z
run wread "[$(arow "$W2" copy-session)]"
check "heal: a wake copy writes a woken entry from the old id and a superseded fact on the old key" \
  "$(fvs worker-entry 1 worker_session event from_session name lead_session)" "$W2 woken $W1 worker-plan-a $L;$W1 superseded - worker-plan-a $L"
check "heal: the wake copy gets a resume message sent at the copy's resumed prompt time" "$(fvs message-sent 0 worker_session via result sent_at)" "$W2 resume sent 2026-12-15T11:00:00Z"
check "heal: the same round records the copy's receipt with shape resume-user" "$(fvs message-receipt 0 worker_session shape received_at)" "$W2 resume-user 2026-12-15T11:00:00Z"
check "heal: the wake copy's facts share one transaction" "$(q "SELECT count(DISTINCT txn) FROM facts WHERE id > 1")" 1
check "heal: the round that heals a wake copy owns the copy and not the superseded old id" "$(col 7 owned)" "$W2"
LINE1="You are the worker session worker-plan-e. Your lead is the session \"lead-fixture\", session id $L."
# $1 name, $2 want, $3 the lines after the template's first two
plan_case() {
  case_; urec "$W5" "$(ux 1)" "$LINE1"$'\nTask: wait\n'"$3"; run wread "$ROWS5"
  check "heal: $1 gives plan $2" "$(lastv worker-entry plan)" "$2"
}
plan_case "a bare Plan note path" alpha "Plan note: /notes/plan - alpha.md"
plan_case "a quoted Plan note path" alpha 'Plan note: "/notes/plan - alpha.md"'
plan_case "a Plan note path with spaces in its folders" alpha "Plan note: /my notes/x y/plan - alpha.md"
plan_case "no Plan note line" - "Job: wait"
plan_case "two Plan note lines" alpha "Plan note: /notes/plan - alpha.md"$'\n'"Plan note: /notes/plan - beta.md"
heal_case "$L"; agents "$(arow "$W5" worker-plan-e)"; run wr status --lead "$L" --outside
check "heal: a worker never listed to its spawn is counted on the pending line and not in the outside count" \
  "$(printf '%s\n' "$OUT" | grep '^pending:')|$(lastline)" "pending: 1|outside: 0 (entries 0, unrecorded rows 0)"
check "heal: --outside lists the pending worker marked pending" "$(printf '%s\n' "$OUT" | grep '^unrecorded:')" "unrecorded: $(tl worker-plan-e "$S5" "$T/work" "$W5" pending)"

# watch-write
NOW=$(date +%s)
ww_case() { case_; seed_entry "$W1" worker-plan-a "$L"; }
ww_case; run wwrite "$(tl lead "not-a-uuid,$W3" "")"
check "watch-write: a lead line with a non-uuid unowned id beside a uuid keeps only the uuid" "$STATUS|$(lastv lead-watch-state unowned)" "WROTE 1|[\"$W3\"]"
# $1 name, then the stdin lines
ww_bad() {
  local name=$1
  shift
  ww_case; run wwrite "$@"
  if [ "${STATUS%% *}" = BAD_LINE ] && want_code BAD_LINE && [ "$(nf)" = 1 ]; then ok "watch-write: $name prints BAD_LINE and writes nothing"
  else no "watch-write: $name" "$STATUS (exit $CODE), $(nf) facts"; fi
}
ww_bad "a state line whose sig is empty" "$(tl state "$W1" "" "$NOW" 0 "" 0 0)"
ww_bad "a state line with one field too few" "$(tl state "$W1" busy "$NOW" 0 "" 0)"
ww_bad "a state line with one field too many" "$(tl state "$W1" busy "$NOW" 0 "" 0 0 0)"
ww_bad "a lead line with one field too few" "$(tl lead "$W3")"
ww_bad "a line whose section is neither state nor lead" "$(tl watch "$W1" busy)"
ww_bad "a state line whose since epoch is not numeric" "$(tl state "$W1" busy soon 0 "" 0 0)"
ww_bad "a state line whose id is not a full session id" "$(tl state "${W1:0:8}" busy "$NOW" 0 "" 0 0)"
ww_case; run wwrite "$(tl state "$W3" busy "$NOW" 0 "" 0 0)" "$(tl lead "$W4" "")"
check "watch-write: a state line whose worker is no longer owned is skipped and the lead line is stored" "$STATUS|$(nf worker-watch-state)|$(lastv lead-watch-state unowned)" "WROTE 1|0|[\"$W4\"]"
case_; seed_entry "$W9" worker-plan-i "$L2"; urecs "$SN" 1 2; wr status --lead "$SN" >/dev/null
printf '%s\n' "$(tl lead "$W3" "")" | wr watch-write --lead "$SN" >/dev/null
check "watch-write: a new unowned set keeps succession_checked on the lead-watch-state fact" \
  "$(nf lead-watch-state) $(lastv lead-watch-state succession_checked | grep -cE '^[0-9]{4}-[0-9]{2}-[0-9]{2}T')" "2 1"
ww_bad "two state lines for one worker" "$(tl state "$W1" busy "$NOW" 0 "" 0 0)" "$(tl state "$W1" idle "$NOW" 0 "" 0 0)"

# cursor file forms
cur_case() { case_; seed_entry "$W1" worker-plan-a "$L"; printf '{"type":"summary","summary":"first line"}\n{"type":"summary","summary":"second line"}\n' > "$P/$W1.jsonl"; }
scan_of() { printf '%s\n' "$OUT" | awk -F'\t' -v w="$W1" '$1 == "scan" && $2 == w { print $3 }'; }
cur_case; run wread
check "cursor: a missing file gives a tail scan" "$(scan_of)" 0
# $1 fixture, $2 name
cur_form() { cur_case; cp "$FIX/cursor/$1.txt" "$CUR"; run wread; check "cursor: $2 is skipped and the worker gets a tail scan" "${STATUS%% *} $(scan_of)" "READ 0"; }
cur_form empty "an empty file"
cur_form two-fields "a line with two fields"
cur_form four-fields "a line with four fields"
cur_form short-key "an 8-hex key"
cur_form upper-key "an uppercase uuid key"
cur_form non-numeric "a non-numeric number"
cur_form negative "a negative number"
cur_case; first=$(head -1 "$P/$W1.jsonl" | wc -c | tr -d ' '); printf '%s\t%s\t1\n%s\t0\t1\n' "$W1" "$first" "$W1" > "$CUR"; run wread
check "cursor: of a repeated id the first line wins" "$(scan_of)" "$first"
cur_case; printf '%s\t0\t1\n%s\t0\t1\n' "$W9" "$W1" > "$CUR"; run wread
check "cursor: an id that is no owned entry is dropped on the next write" "$(grep -c "^$W9" "$CUR") $(grep -c "^$W1" "$CUR")" "0 1"
cur_case; mkdir "$CUR"; run wread
check "cursor: a cursor path that is a directory keeps the round READ, adds the unwritable line and writes no fact" \
  "${STATUS%% *} $(outc "^$(tl cursor unwritable)$") $(nf)" "READ 1 1"
rcpt_case; cp "$FIX/transcripts/receipt-shape-a.jsonl" "$P/$W1.jsonl"; wread >/dev/null; rm -f "$CUR"; run wread
check "cursor: a file deleted after a receipt gives a tail rescan and no second receipt fact" "$(scan_of) $(nf message-receipt)" "0 1"
case_; printf 'keep\n' > "$C/victim.txt"; run wr watch-read --lead "$L" --cursor "$C/victim.txt" --rows - <<< '[]'
check "cursor: a --cursor that is not worker-watch.cursor prints USAGE and leaves that file as it was" "${STATUS%% *} $(cat "$C/victim.txt")" "USAGE keep"
mkdir -p "$C/notes"; run wr watch-read --lead "$L" --cursor "$C/notes/worker-watch.cursor" --rows - <<< '[]'
check "cursor: a worker-watch.cursor outside a folder named scratchpad prints USAGE and writes no file" "${STATUS%% *} $(exists "$C/notes/worker-watch.cursor")" "USAGE none"

# scan cursor over a 32 MiB fixture built at run time, with no timing assertion
rcpt_case
python3 -I -c 'import sys
head = b"{\"type\":\"summary\",\"summary\":\""
line = head + b"x" * (1024 - len(head) - 3) + b"\"}\n"
with open(sys.argv[1], "wb") as f:
    f.write(line * 32768)' "$P/$W1.jsonl"
run wread
check "scan cursor: the first round's scan line reads the 32 MiB file to its end" "$(scan_of) $(col 4 scan)" "0 33554432"
run wread
check "scan cursor: an unchanged file gives a scan line whose from equals its to" "$(scan_of) $(col 4 scan)" "33554432 33554432"
cat "$FIX/transcripts/receipt-shape-a.jsonl" >> "$P/$W1.jsonl"; run wread
check "scan cursor: an appended record is read from the previous end and records its receipt" "$(scan_of) $(rshape)" "33554432 user-origin"

# fact growth bound
case_; seed_entry "$W1" worker-plan-a "$L"; printf '{"type":"summary","summary":"start"}\n' > "$P/$W1.jsonl"
SINCE=$(date +%s)
ROWSB="[$(arow "$W1" worker-plan-a 4242 "$T/work" background busy working)]"
# One watch round: watch-read over the busy row, then watch-write with the round's state line for sig $1.
grow_round() {
  wread "$ROWSB" >/dev/null
  wwrite "$(tl state "$W1" "$1" "$SINCE" 0 "" 0 0)" "$(tl lead "" "")" >/dev/null
}
watch_facts() { q "SELECT count(*) FROM facts WHERE kind IN ('worker-watch-state', 'lead-watch-state')"; }
grow_round busy; after1=$(watch_facts); i=2
while [ "$i" -le 20 ]; do grow_round busy; i=$((i + 1)); done
while [ "$i" -le 40 ]; do printf '{"type":"summary","summary":"round %d"}\n' "$i" >> "$P/$W1.jsonl"; grow_round busy; i=$((i + 1)); done
check "fact growth: 20 unchanged and 20 growing rounds write no watch fact after round 1" "$after1 $(watch_facts)" "1 1"
grow_round idle
check "fact growth: a busy to idle change in round 41 adds exactly one worker-watch-state fact" "$(nf worker-watch-state)" 2

# status
case_; run wr status --lead "$L"
check "status: no state file prints STATUS, pending, the records line and the outside line last" "$OUT" "STATUS 0 live 0 unread
pending: 0
records: none under $CASE/state. A lead started under another Claude config folder keeps its records in that folder.
outside: 0 (entries 0, unrecorded rows 0)"
check "status: no state file creates no state folder" "$(exists "$TOOLKIT_STATE_DIR")" none
case_
seed_entry "$W1" worker-plan-a "$L" spawned alpha; seed_entry "$W2" worker-plan-b "$L"; seed_entry "$W3" worker-plan-c "$L"
seed_entry "$W4" worker-plan-d "$L"; seed_entry "$W5" worker-plan-e "$L"; seed_sent "$W1" "$M1" "$L" "$TS0"
agents "$(arow "$W1" worker-plan-a 4242 "$T/work" background busy working)" "$(arow "$W2" worker-plan-b 4242 "$T/work" background waiting blocked permission)" \
  "$(arow "$W3" worker-plan-c)" "$(arow "$W4" worker-plan-d null)"
run wr status --lead "$L"
check "status: running, waiting, idle, ended and unlisted states" "$(wcol 5)" "running waiting idle ended unlisted"
check "status: owes values" "$(wcol 7)" "receipt:1 answer:permission none removal none"
check "status: the STATUS line counts five live and one unread" "$STATUS" "STATUS 5 live 1 unread"
check "status: the outside line is the last line of the default form" "$(lastline)" "outside: 0 (entries 0, unrecorded rows 0)"
run wr status --lead "$L" --plan alpha
check "status: --plan keeps only that plan's workers" "$(wcol 1)" "worker: worker-plan-a"
case_
expect USAGE "status: --plan Plan prints USAGE" status --lead "$L" --plan Plan
expect USAGE "status: --plan ../x prints USAGE" status --lead "$L" --plan ../x
check "status: a refused --plan reads nothing" "$(calls) $(exists "$TOOLKIT_STATE_DIR")" "0 none"
case_; seed_entry "$W2" worker-plan-b "$L2"; cp "$FIX/agents/not-json.txt" "$CASE/agents"; run wr status --lead "$L"
check "status: a failed agents read prints PARTIAL, pending unknown and the outside line last with unrecorded rows unknown" \
  "${STATUS%% *}|$(printf '%s\n' "$OUT" | grep '^pending:')|$(lastline)" "PARTIAL|pending: unknown|outside: 1 (entries 1, unrecorded rows unknown)"
LONG="worker-plan-$(printf '%028d' 0)"
case_; seed_entry "$W1" worker-plan-a "$L"; seed_entry "$W2" "$LONG" "$L"; seed_entry "$W3" worker-plan-c "$L"; seed_entry "$W4" worker-plan-d "$L"
run wr status --lead "$L" --brief
check "status: --brief names three entries with names cut to 32 characters and counts the rest" "$STATUS|${OUT#*$'\n'}" \
  "STATUS 4 live 0 unread|worker-plan-a ($S1, unlisted), ${LONG:0:32} ($S2, unlisted), worker-plan-c (a3a3a3a3, unlisted) and 1 more"
case_; seed_entry "$W1" worker-plan-a "$L"; seed_entry "$W2" worker-plan-b "$L2"; first_prompt "$W5" worker-plan-e "$L"; agents "$(arow "$W5" worker-plan-e)"
run wr status --lead "$L" --brief
check "status: --brief adds the pending and outside counts" "${OUT#*$'\n'}" "worker-plan-a ($S1, unlisted); pending 1; outside 1"
run wr session-start --session "$L" --transcript "$P/$L.jsonl" --source resume
check "session-start: the brief line carries the pending and outside counts" "$(printf '%s\n' "$OUT" | sed -n 2p)" "brief: worker-plan-a ($S1, unlisted); pending 1; outside 1"
case_
seed_entry "$W1" worker-plan-a "$L2"; seed_entry "$W2" worker-plan-b "$L2"; seed_entry "$W3" worker-plan-c "$L2" removed
seed_entry "$W4" worker-plan-d "$L2" superseded; seed_entry "$W5" worker-plan-e "$L"
first_prompt "$R4" worker-plan-b "$L2"; urec "$R3" "$(ux 1)" "A plain background task."; first_prompt "$R6" worker-plan-f "$L"
agents "$(arow "$W1" worker-plan-a)" "$(arow "$W2" worker-plan-b null)" "$(arow "$R1" worker-plan-g)" "$(arow "$R2" worker-plan-h null)" \
  "$(arow "$R3" helper-task)" "$(arow "$R4" copy-session)" "$(arow "r5r5r5r5-not-a-session" worker-plan-i)" "$(arow "$R6" worker-plan-f)"
run wr status --lead "$L"
check "status: the outside count over its fixture is entries 2, unrecorded rows 2 and pending 1" \
  "$(printf '%s\n' "$OUT" | grep '^pending:')|$(lastline)" "pending: 1|outside: 4 (entries 2, unrecorded rows 2)"
run wr status --lead "$L" --outside
check "status: --outside lists the running copy of another lead's woken worker as an unrecorded line marked -" \
  "$(printf '%s\n' "$OUT" | grep '^unrecorded: copy-session')" "unrecorded: $(tl copy-session "${R4:0:8}" "$T/work" "$R4" -)"
check "status: the outside line is the last line of the --outside form" "$(lastline)" "outside: 4 (entries 2, unrecorded rows 2)"
run wr status --lead "$L" --outside --format json
check "status: the JSON record set matches the schema in text order with the outside record last" "$(python3 -I -c 'import json,sys
d = json.loads(sys.argv[1]); r = d["records"]; rows = [x["row"] for x in r]
worker = {"row", "worker_session", "short", "name", "type", "plan", "lead_session", "spawned_by", "event", "cwd", "state", "status", "waitingFor",
          "unread", "last_receipt_at", "watch"}
order = ["worker", "pending", "outside-entry", "unrecorded", "records", "outside"]
bad = [x for x in r if x["row"] == "worker" and set(x) != worker]
bad += [x for x in r if x["row"] == "pending" and set(x) != {"row", "count"}]
bad += [x for x in r if x["row"] == "outside-entry" and x.get("lead_state") not in ("live", "gone", "unproven", "unknown")]
bad += [x for x in r if x["row"] == "unrecorded" and not isinstance(x.get("pending"), bool)]
bad += [r[-1]] if set(r[-1]) != {"row", "count", "entries", "unrecorded_rows"} or rows[-1] != "outside" else []
print("ok" if not bad and rows == sorted(rows, key=order.index) else "bad %s %s" % (rows, bad))' "$OUT")" ok
case_
seed_entry "$W1" worker-plan-a "$L2"; seed_entry "$W2" worker-plan-b "$L3"; seed_entry "$W3" worker-plan-c "$L4"
first_prompt "$R1" worker-plan-g "$L"; first_prompt "$R2" worker-plan-h "$L2"
agents "$(arow "$L2" lead-b 4242 "$T/work" interactive)" "$(arow "$L3" lead-c null)" "$(arow "$R1" worker-plan-g)" "$(arow "$R2" worker-plan-h)"
run wr status --lead "$L" --outside
check "status: --outside lists each other lead's live entry with lead live, lead gone and lead unproven" "$(col 4 outside-entry)" "lead live lead gone lead unproven"
check "status: the lead unproven note line prints once" "$(outc '^note: lead unproven means no session list entry shows that lead running or ended, as with a plain terminal lead.$')" 1
check "status: unrecorded rows are marked pending for this lead's chain and - for another lead" "$(col 5 unrecorded)" "pending -"
check "status: the records line is absent and the outside line last when entries exist" "$(outc '^records:') $(lastline)" "0 outside: 4 (entries 3, unrecorded rows 1)"
case_; seed_entry "$W2" worker-plan-b "$L2"; cp "$FIX/agents/not-json.txt" "$CASE/agents"; run wr status --lead "$L" --outside
check "status: --outside with a failed agents read lists lead unknown" "${STATUS%% *} $(col 4 outside-entry)" "PARTIAL lead unknown"
case_; OLDHOME="$HOME"; export HOME="$CASE/home"; mkdir -p "$HOME"
env -u CLAUDE_CONFIG_DIR TOOLKIT_STATE_DIR="$HOME/.claude/toolkit" python3 -I "$STATE" put --plan - --kind worker-entry --value "$(ent "$W1" worker-plan-a "$L")" --writer script --session "$L" >/dev/null
unset TOOLKIT_STATE_DIR; export CLAUDE_CONFIG_DIR="$CASE/empty"
run wr status --lead "$L"
check "status: a config folder with no state file shows no workers and names that folder in the records line before the outside line" \
  "$STATUS|$(printf '%s\n' "$OUT" | tail -2 | head -1)|$(lastline)" \
  "STATUS 0 live 0 unread|records: none under $CASE/empty/toolkit. A lead started under another Claude config folder keeps its records in that folder.|outside: 0 (entries 0, unrecorded rows 0)"
export HOME="$OLDHOME"

# session-start
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2 3
run wr session-start --session "$SN" --transcript "$P/$SN.jsonl" --source resume
check "session-start: a resume with a predecessor prints LINKED and the brief line" "$STATUS|$(printf '%s\n' "$OUT" | sed -n 2p)" "LINKED $PA|brief: worker-plan-a ($S1, unlisted)"
case_; seed_succ "$X1" "$X2"; urecs "$SN" 1
run wr session-start --session "$SN" --transcript "$P/$SN.jsonl" --source compact
check "session-start: a compact with no workers prints NONE and no brief line" "${STATUS%% *} $(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "NONE 1"
case_; seed_entry "$W2" worker-plan-b "$L2"; urecs "$SN" 1; agents "$(arow "$W2" worker-plan-b)"
run wr session-start --session "$SN" --transcript "$P/$SN.jsonl" --source startup
check "session-start: a startup that links nothing reads no agents rows and prints no brief line" "${STATUS%% *} $(printf '%s\n' "$OUT" | wc -l | tr -d ' ') $(calls)" "NONE 1 0"
run wr session-start --session "$SN" --transcript "$P/$SN.jsonl" --source resume
check "session-start: a resume of a session that owns no workers prints no brief line for another lead's workers" "$(outc '^brief:')" 0
case_; seed_entry "$W1" worker-plan-a "$X1"; seed_succ "$X1" "$X2"; seed_succ "$X2" "$X1"; urecs "$X1" 1
run wr session-start --session "$X1" --transcript "$P/$X1.jsonl" --source compact
check "session-start: a brief that cannot be built prints brief: unlisted" "$STATUS|$(printf '%s\n' "$OUT" | sed -n 2p)" "NONE already linked|brief: unlisted"
case_; seed_entry "$W1" worker-plan-a "$SN"; urecs "$SN" 1; echo 10 > "$CASE/agents.sleep"
python3 -I "$WR" session-start --session "$SN" --transcript "$P/$SN.jsonl" --source resume > "$CASE/ss.out"
check "session-start: an agents read sleeping 10 s gives brief: unlisted on the second line" "$(sed -n 2p "$CASE/ss.out" | cut -c1-15)" "brief: unlisted"
check "session-start: the call returns before the sleeping agents read wakes, so its 1800 ms bound cut the read" "$(exists "$CASE/agents.woke")" none
rm -f "$CASE/agents.sleep"
# $1 session id, $2 first uuid number, $3 record count: about 4 MiB of user records with numbered uuids.
big_tx() {
  python3 -I -c 'import sys
folder, sid, first, n = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
pad = "x" * 80
with open("%s/%s.jsonl" % (folder, sid), "w") as f:
    for i in range(first, first + n):
        f.write("{\"type\":\"user\",\"uuid\":\"dddddddd-0000-4000-8000-%012d\",\"message\":{\"role\":\"user\",\"content\":\"%s\"}}\n" % (i, pad))' "$P" "$1" "$2" "$3"
}
case_; i=1
while [ "$i" -le 4 ]; do seed_entry "$(printf 'c1c1c1c1-0000-4000-8000-%012d' "$i")" worker-plan-c "$(cand "$i")"; big_tx "$(cand "$i")" $((i * 100000)) 26500; i=$((i + 1)); done
urecs "$SN" 426497 426498 426499 1
python3 -I "$WR" session-start --session "$SN" --transcript "$P/$SN.jsonl" --source compact --deadline-ms 1 > "$CASE/ss.out"
check "session-start: 4 candidates of 4 MiB with --deadline-ms 1 print DEADLINE and write nothing" "$(head -1 "$CASE/ss.out" | cut -d' ' -f1) $(nf lead-succession)" "DEADLINE 0"
r=$(cpu_run "$CASE/ss.out" python3 -I "$WR" session-start --session "$SN" --transcript "$P/$SN.jsonl" --source compact --deadline-ms 60000 --total-ms 60000)
check "session-start: the same 4 candidates with no wall deadline in reach print LINKED" "$(head -1 "$CASE/ss.out")" "LINKED $(cand 4)"
if below "${r%% *}" 1.2; then ok "session-start: the 4 candidates of 4 MiB link in less CPU time than the 1200 ms default deadline"; else no "session-start: 4 MiB candidates" "used ${r%% *} CPU s"; fi

# several repos
case_
if PATH="$REAL_PATH" several_repos_fixture "$CASE"; then
  seed_entry "$W1" worker-plan-a "$L" spawned - "$SR_WT1"; seed_entry "$W2" worker-plan-b "$L" spawned - "$SR_WT2"; seed_entry "$W3" worker-plan-c "$L2" spawned - "$SR_WT2"
  run wr status --lead "$L"
  check "several repos: the projects-root lead lists a worker in each repo with its cwd and counts one outside" "$(wcol 8)|$(lastline)" "$SR_WT1 $SR_WT2|outside: 1 (entries 1, unrecorded rows 0)"
  run wr status --lead "$L2"
  check "several repos: the second checkout's lead lists one worker and counts two outside" "$(wcol 8)|$(lastline)" "$SR_WT2|outside: 2 (entries 2, unrecorded rows 0)"
  run wread "[$(arow "$W3" worker-plan-c)]"
  check "several repos: watch-read for the projects-root lead lists the other lead's listed worker under recorded" "$(outc "^$(tl recorded "$W3")$")" 1
  run wread
  check "several repos: watch-read lists no recorded line for an entry with no agents row" "$(outc '^recorded')" 0
else
  no "several repos" "the fixture could not be built"
fi

# seam
case_; SEAM="$CASE/seam-suite.sh"
printf '%s\n' '#!/usr/bin/env bash' ". \"$TOOLKIT/scripts/tests/lib/suite.sh\"" 'suite_args "$@"' 'suite_case alpha && ok alpha' 'suite_case beta && ok beta' \
  "suite_case 'a*a' && ok 'a*a'" "suite_case 'review: x y' && ok 'review: x y'" 'suite_end' > "$SEAM"
run "$BASH" "$SEAM" --only beta
check "suite_case runs only the matching case under --only" "$CODE|$(outc '^ok ')|$(outc '^ok beta$')|$(lastline)" "0|1|1|RESULT: 1 passed, 0 failed, 0 skipped"
run "$BASH" "$SEAM" --only gamma
check "seam: --only gamma exits 1 with the matched no case line" "$CODE|$(outc '^FAIL --only gamma matched no case$')" "1|1"
run "$BASH" "$SEAM" --only 'review: x y'
check "seam: a quoted pattern holding a space runs that case alone" "$CODE|$(printf '%s\n' "$OUT" | grep '^ok ')" "0|ok review: x y"
run "$BASH" "$SEAM" --only 'a*a'
check "seam: a pattern holding * runs only the case of that literal name" "$CODE|$(printf '%s\n' "$OUT" | grep '^ok ')" "0|ok a*a"
OUT="$("$BASH" "$SEAM" --only '' 2>&1)"; CODE=$?
check "seam: an empty --only pattern exits 2 with the usage line and runs no case" "$CODE|$(outc '^usage: ')|$(outc '^ok ')" "2|1|0"
OUT="$("$BASH" "$SEAM" --only 2>&1)"; CODE=$?
check "seam: --only with no value exits 2 with the usage line and runs no case" "$CODE|$(outc '^usage: ')|$(outc '^ok ')" "2|1|0"
RA="$TOOLKIT/hooks/tests/run-all.sh"
OUT="$("$BASH" "$RA" --only '' 2>&1)"; CODE=$?
check "seam: run-all.sh with an empty --only pattern exits 2 with its usage line" "$CODE|$(outc '^usage: run-all.sh')" "2|1"
OUT="$("$BASH" "$RA" --only 2>&1)"; CODE=$?
check "seam: run-all.sh with --only and no value exits 2 with its usage line" "$CODE|$(outc '^usage: run-all.sh')" "2|1"
OUT="$("$BASH" "$RA" --only '*' 2>&1)"; CODE=$?
check "seam: run-all.sh --only '*' exits 1 because no fixture or check file name holds a literal *" "$CODE|$(outc '^FAIL --only \* matched no case$')" "1|1"

# no git
check "no git: every case leaves the git stub log empty" "$(wc -c < "$GITLOG" | tr -d ' ')" 0

fi

# Review cases

# A worker transcript gets no link even when it holds the newest message uuid of a predecessor that owns a worker.
if suite_case succession-worker; then
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; first_prompt "$SN" worker-plan-b "$L" none "$(ux 1)"; urecs "$SN" 2
expect NONE "succession-worker: a worker transcript by its template line prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession-worker: a worker transcript by its template line writes no lead-succession fact" "$(nf lead-succession)" 0
case_; seed_entry "$W1" worker-plan-a "$PA"; urecs "$PA" 1 2; urecs "$SN" 1 2; printf '{"type":"custom-title","customTitle":"worker-plan-b","sessionId":"%s"}\n' "$SN" >> "$P/$SN.jsonl"
expect NONE "succession-worker: a worker transcript by its customTitle prints NONE" succession --session "$SN" --transcript "$P/$SN.jsonl"
check "succession-worker: a worker transcript by its customTitle writes no lead-succession fact" "$(nf lead-succession)" 0
fi

# The watch heals a wake copy whose original still runs without superseding the original.
if suite_case heal-live-original; then
case_; seed_entry "$W1" worker-plan-a "$L"
first_prompt "$W1" worker-plan-a "$L" none "$(ux 1)"; urec "$W1" "$(ux 2)" "worker reply" 2026-12-15T10:05:00.000Z
cp "$P/$W1.jsonl" "$P/$W2.jsonl"; urec "$W2" "$(ux 3)" "the resend" 2026-12-15T11:00:00.500Z
ROWS12="[$(arow "$W1" worker-plan-a),$(arow "$W2" copy-session)]"
run wread "$ROWS12"
check "heal-live-original: the round that heals a wake copy beside a running original owns both" "$(col 7 owned)" "$W1 $W2"
check "heal-live-original: a running original writes no superseded fact" "$(fv worker-entry 0 event | grep -c '^superseded$')" 0
check "heal-live-original: a running original keeps its spawned entry as its latest" "$(fv worker-entry 0 worker_session event | grep "^$W1 " | tail -1)" "$W1 spawned"
check "heal-live-original: the copy gets a woken entry from the running original" \
  "$(fv worker-entry 0 worker_session event from_session name lead_session | grep "^$W2 ")" "$W2 woken $W1 worker-plan-a $L"
run wread "$ROWS12"
check "heal-live-original: a later round from the stored facts still owns both" "$(col 7 owned)" "$W1 $W2"
fi

suite_end
