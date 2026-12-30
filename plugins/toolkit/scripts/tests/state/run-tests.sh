#!/usr/bin/env bash
# Behavior suite for state.py. Every case runs the script for real against a state folder under a temporary HOME.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
STATE="$TOOLKIT/scripts/state.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$STATE"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CONFIG_DIR TOOLKIT_STATE_TEST_KINDS TOOLKIT_STATE_TEST_STAMP CLAUDE_CODE_SESSION_ID
export HOME="$T/home" TOOLKIT_STATE_DIR="$T/unused-state"
mkdir -p "$HOME"
SEEN="$T/seen"
: > "$SEEN"

# Per-call settings for st: D state folder (empty for the HOME-based one), H home, CCD config dir, TK test kinds, STAMP, SID, PY interpreter.
D="" H="$HOME" CCD="" TK="" STAMP="" SID="" PY=""
N=0
SHA_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
SHA_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
TS0=2026-01-01T00:00:00Z
PATHREF="REFUSED_VALUE an argument holds a toolkit script path, pass the text without it"

# Runs state.py with the per-call settings and records "<subcommand> <outcome code>" in SEEN.
st() {
  local out rc code
  out="$(env HOME="$H" TOOLKIT_STATE_DIR="$D" CLAUDE_CONFIG_DIR="$CCD" TOOLKIT_STATE_TEST_KINDS="$TK" TOOLKIT_STATE_TEST_STAMP="$STAMP" \
    CLAUDE_CODE_SESSION_ID="$SID" "${PY:-python3}" -I "$STATE" "$@")"
  rc=$?
  code="${out%%[ $'\n']*}"
  case $code in '{'*) code="$(printf '%s' "$out" | sed -n 's/^{"outcome":"\([A-Z_]*\)".*/\1/p')" ;; esac
  printf '%s %s\n' "$1" "$code" >> "$SEEN"
  printf '%s\n' "$out"
  return $rc
}
fresh() { N=$((N + 1)); D="$T/state.$N"; }
# Runs st and passes when the status line starts with the code and the exit is the one --outcomes lists for it.
expect() {
  local want=$1 name=$2
  shift 2
  run st "$@"
  if [ "${STATUS%% *}" = "$want" ] && want_code "$want"; then ok "$name"; else no "$name" "$STATUS (exit $CODE)"; fi
}
# Runs the command from the folder $1.
from() { (cd "$1" && shift && "$@"); }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
sql() {
  python3 -I -c 'import sqlite3,sys
c = sqlite3.connect(sys.argv[1])
print("\n".join("|".join(str(x) for x in r) for r in c.execute(sys.argv[2])))' "$1" "$2"
}
sqlw() {
  python3 -I -c 'import sqlite3,sys
c = sqlite3.connect(sys.argv[1], isolation_level=None)
try:
    c.execute(sys.argv[2])
    print("no error")
except sqlite3.DatabaseError as e:
    print(e)' "$1" "$2"
}
rows() { sql "$1" "SELECT count(*) FROM facts"; }
header() { python3 -I -c 'import sys; b = open(sys.argv[1], "rb").read(20); print(b[18], b[19])' "$1"; }
mode() { python3 -I -c 'import os,sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$1"; }
sha() { python3 -I -c 'import hashlib,sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"; }
hashdir() {
  python3 -I -c 'import hashlib,os,sys
r = sys.argv[1]
print("\n".join("%s %s" % (n, hashlib.sha256(open(os.path.join(r, n), "rb").read()).hexdigest()) for n in sorted(os.listdir(r))))' "$1"
}
# Evaluates a Python expression over the JSON in $2, bound to d.
pyq() { python3 -I -c 'import json,sys; d = json.loads(sys.argv[2]); print(eval(sys.argv[1]))' "$1" "$2"; }
records() { printf '%s\n' "$OUT" | sed 1d; }
# Puts one seat-worktree fact for fixture-plan through state.py's put function in process, as worktree-fact.py record does: $1 repo, $2 worktree.
inproc_seat() {
  env HOME="$H" TOOLKIT_STATE_DIR="$D" CLAUDE_CODE_SESSION_ID="$SID" python3 -I -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("st", sys.argv[1]); st = importlib.util.module_from_spec(s); s.loader.exec_module(st)
print(st.put([{"plan": "fixture-plan", "repo": sys.argv[2], "kind": "seat-worktree", "value": {"worktree": sys.argv[3]}}], "script", "", st.BUSY_MS))' "$STATE" "$1" "$2"
}
# Puts one module-checkout fact for fixture-plan in process, as worktree-fact.py record --module does: $1 repo, $2 value JSON. Prints the row count or the refusal code.
inproc_module() {
  env HOME="$H" TOOLKIT_STATE_DIR="$D" CLAUDE_CODE_SESSION_ID="$SID" python3 -I -c 'import importlib.util, json, sys
s = importlib.util.spec_from_file_location("st", sys.argv[1]); st = importlib.util.module_from_spec(s); s.loader.exec_module(st)
try:
    print(st.put([{"plan": "fixture-plan", "repo": sys.argv[2], "kind": "module-checkout", "value": json.loads(sys.argv[3])}], "script", "", st.BUSY_MS))
except st.Outcome as e:
    print(e.code)' "$STATE" "$1" "$2"
}
closed() { st put --plan "${1:-fixture-plan}" --kind plan-closed --value '{}' --writer script; }
make_v1() { closed >/dev/null && closed >/dev/null && st downgrade --to 1 >/dev/null; }
# Waits up to 30 s for the given pids, kills any left and prints the count left alive.
reap() {
  local i=0 alive pid
  while :; do
    alive=""
    for pid in "$@"; do kill -0 "$pid" 2>/dev/null && alive="$alive $pid"; done
    [ -z "$alive" ] || [ "$i" -ge 300 ] && break
    sleep 0.1
    i=$((i + 1))
  done
  [ -z "$alive" ] || kill $alive 2>/dev/null
  wait 2>/dev/null
  set -- $alive
  echo $#
}

# Writes one test-run-step fact: $1 run id, $2 step, $3 start, $4 end as a JSON literal.
step() { st put --plan fixture-plan --kind test-run-step --value "{\"run_id\":\"$1\",\"started_at\":\"$3\",\"ended_at\":$4,\"step\":\"$2\",\"status\":\"done\"}" --writer script; }
# Prints the JSON object in $1 with field $2 set to the JSON literal $3, or with the field dropped when $3 is empty.
jset() {
  python3 -I -c 'import json,sys
d = json.loads(sys.argv[1])
if sys.argv[3]:
    d[sys.argv[2]] = json.loads(sys.argv[3])
else:
    d.pop(sys.argv[2])
print(json.dumps(d, separators=(",", ":")))' "$1" "$2" "${3:-}"
}
# Runs the value cases every worker kind shares: $1 kind, $2 a valid value, then its uuid fields, the first of which takes the format cases.
worker_kind_cases() {
  local kind=$1 base=$2 f
  shift 2
  expect WROTE "$kind accepts its form" put --plan - --kind "$kind" --value "$base" --writer script --session "$L"
  for f in "$@"; do
    expect REFUSED_VALUE "$kind refuses an 8-hex short id in $f" put --plan - --kind "$kind" --value "$(jset "$base" "$f" '"abcdef12"')" --writer script --session "$L"
  done
  expect REFUSED_VALUE "$kind refuses an 8-hex short id in --session" put --plan - --kind "$kind" --value "$base" --writer script --session abcdef12
  expect REFUSED_VALUE "$kind refuses an uppercase uuid" put --plan - --kind "$kind" --value "$(jset "$base" "$1" "\"$UPPER_ID\"")" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses a uuid with braces" put --plan - --kind "$kind" --value "$(jset "$base" "$1" "\"{$W}\"")" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses a 35-character value" put --plan - --kind "$kind" --value "$(jset "$base" "$1" "\"${W%?}\"")" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses an empty string" put --plan - --kind "$kind" --value "$(jset "$base" "$1" '""')" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses a missing required field" put --plan - --kind "$kind" --value "$(jset "$base" "$1")" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses an unknown field" put --plan - --kind "$kind" --value "$(jset "$base" bogus '"x"')" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses a plan" put --plan fixture-plan --kind "$kind" --value "$base" --writer script --session "$L"
  expect REFUSED_VALUE "$kind refuses a repo" put --plan - --repo "$WR" --kind "$kind" --value "$base" --writer script --session "$L"
}

if suite_case main; then
# fresh machine
H="$T/fresh-home"; mkdir -p "$H"; FH="$H/.claude/toolkit"
run st where
check "where on a fresh machine prints the HOME-based path with layout none" "$STATUS" "AT $FH/state.db layout none"
run st get --plan -
case $STATUS in "READ 0 "*) [ ! -e "$FH" ] && ok "get on a fresh machine reads 0 and creates nothing" || no "fresh get" "created $FH" ;; *) no "fresh get" "$STATUS" ;; esac
st check-env >/dev/null; st kinds >/dev/null
[ ! -e "$H/.claude" ] && ok "check-env and kinds create nothing" || no "check-env and kinds" "created $H/.claude"
expect WROTE "the first put on a fresh machine writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
check "the first put creates the folder at 0700" "$(mode "$FH")" "0o700"
check "the first put creates the file at 0600" "$(mode "$FH/state.db")" "0o600"
check "the first put creates schema version 2" "$(sql "$FH/state.db" "PRAGMA user_version")" "2"
CCD="$T/config-dir"
closed >/dev/null
[ -f "$CCD/toolkit/state.db" ] && ok "with CLAUDE_CONFIG_DIR set the file sits under it" || no "config dir" "no $CCD/toolkit/state.db"
CCD="" H="$HOME"

# person kinds
fresh; SID=fixture-session
expect WROTE "reviewed-by-user accepts its form" put --plan fixture-plan --kind reviewed-by-user --value "{\"shas\":[\"$SHA_A\"]}" --by-user
expect REFUSED_VALUE "reviewed-by-user refuses a misspelt field" put --plan fixture-plan --kind reviewed-by-user --value "{\"sha\":[\"$SHA_A\"]}" --by-user
case $STATUS in *'"shas"'*) ok "the refusal names the expected form" ;; *) no "expected form" "$STATUS" ;; esac
expect REFUSED_VALUE "reviewed-by-user refuses a short sha" put --plan fixture-plan --kind reviewed-by-user --value '{"shas":["abc123"]}' --by-user
expect WROTE "validation-step-accepted accepts its form" put --plan fixture-plan --kind validation-step-accepted --value '{"step":"3","reason":"covered by the suite"}' --by-user
expect REFUSED_VALUE "validation-step-accepted refuses a misspelt field" put --plan fixture-plan --kind validation-step-accepted --value '{"step":"3","reson":"x"}' --by-user
case $STATUS in *'"reason"'*) ok "the validation-step refusal names reason" ;; *) no "validation-step expected form" "$STATUS" ;; esac
expect WROTE "execute-cap-raised accepts its form" put --plan fixture-plan --kind execute-cap-raised --value '{"reason":"long plan"}' --by-user
expect REFUSED_VALUE "execute-cap-raised refuses a misspelt field" put --plan fixture-plan --kind execute-cap-raised --value '{"reson":"long plan"}' --by-user
expect WROTE "resume-from-journal accepts its form with a stage" put --plan fixture-plan --kind resume-from-journal --value '{"run_id":"run-1","from_stage":"review"}' --by-user
expect WROTE "resume-from-journal accepts its form without a stage" put --plan fixture-plan --kind resume-from-journal --value '{"run_id":"run-2"}' --by-user
expect REFUSED_VALUE "resume-from-journal refuses a misspelt field" put --plan fixture-plan --kind resume-from-journal --value '{"runid":"run-1"}' --by-user
case $STATUS in *'"run_id"'*) ok "the resume refusal names run_id" ;; *) no "resume expected form" "$STATUS" ;; esac
expect REFUSED_WRITER "a person kind refuses a write without --by-user" put --plan fixture-plan --kind execute-cap-raised --value '{"reason":"x"}' --writer script
expect REFUSED_WRITER "--by-user refuses a --session that differs from the stamped one" put --plan fixture-plan --kind execute-cap-raised --value '{"reason":"x"}' --by-user --session other-session
run st put --stdin --by-user <<< '{"plan":"fixture-plan","kind":"execute-cap-raised","value":{"reason":"x"},"session":"other-session"}'
{ [ "${STATUS%% *}" = REFUSED_WRITER ] && want_code REFUSED_WRITER; } && ok "--by-user refuses a stdin line whose session differs from the stamped one" || no "stdin session mismatch" "$STATUS (exit $CODE)"
SID=""
expect REFUSED_WRITER "--by-user refuses a write without a session id" put --plan fixture-plan --kind execute-cap-raised --value '{"reason":"x"}' --by-user
run st get --plan fixture-plan --kind execute-cap-raised
check "a person kind records writer person and the stamped session" "$(records | cut -f10,11)" "person	fixture-session"

# run-ruling
fresh; RR="$T/rr-repo"; git init -q "$RR"
RV='{"run_id":"run-1","finding":"src/a.sh: open check","outcome":"did-not-matter","reason":"guarded upstream"}'
SID=fixture-session
expect WROTE "run-ruling accepts did-not-matter from a script writer" put --plan fixture-plan --kind run-ruling --value "$RV" --writer script
run st get --plan fixture-plan --kind run-ruling
check "run-ruling stamps a script row with the session from the environment" "$(records | cut -f10,11)" "script	fixture-session"
expect WROTE "run-ruling accepts for-the-pr with direction" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/b.sh: gap","outcome":"for-the-pr","reason":"real","direction":"move the check into the guard"}' --writer script
expect REFUSED_VALUE "run-ruling refuses for-the-pr without direction" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/b.sh: gap","outcome":"for-the-pr","reason":"real"}' --writer script
case $STATUS in *'outcome for-the-pr requires direction'*) ok "the run-ruling refusal names the direction rule" ;; *) no "run-ruling requires text" "$STATUS" ;; esac
expect REFUSED_VALUE "run-ruling refuses an unknown outcome" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/a.sh: open check","outcome":"wont-fix","reason":"x"}' --writer script
expect REFUSED_WRITER "run-ruling refuses a --session that differs from the environment" put --plan fixture-plan --kind run-ruling --value "$RV" --writer script --session other-session
run st put --stdin --writer script <<< "{\"plan\":\"fixture-plan\",\"kind\":\"run-ruling\",\"value\":$RV,\"session\":\"other-session\"}"
{ [ "${STATUS%% *}" = REFUSED_WRITER ] && want_code REFUSED_WRITER; } && ok "run-ruling refuses a stdin session that differs from the environment" || no "run-ruling stdin session" "$STATUS (exit $CODE)"
expect REFUSED_VALUE "run-ruling refuses --repo" put --plan fixture-plan --kind run-ruling --repo "$RR" --value "$RV" --writer script
expect REFUSED_VALUE "run-ruling refuses a misspelt field" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/a.sh: open check","outcome":"intentional","reson":"x"}' --writer script
expect REFUSED_VALUE "run-ruling refuses a finding with a newline" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/a.sh: open\ncheck","outcome":"intentional","reason":"x"}' --writer script
expect WROTE "run-ruling accepts a person row with --by-user" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/c.sh: nit","outcome":"intentional","reason":"by design"}' --by-user
run st get --plan fixture-plan --kind run-ruling --key run-1 --key "src/c.sh: nit"
check "run-ruling records a --by-user row as writer person" "$(records | cut -f10,11)" "person	fixture-session"
SID=withdraw-session
expect WROTE "run-ruling withdraw writes" withdraw --plan fixture-plan --kind run-ruling --key run-1 --key "src/a.sh: open check" --reason "ruled in error" --writer script
check "run-ruling withdraw stamps the session from the environment" "$(sql "$D/state.db" "SELECT session FROM facts WHERE kind = 'run-ruling' AND withdrawn = 1")" "withdraw-session"
SID=""
expect REFUSED_WRITER "run-ruling refuses a write without CLAUDE_CODE_SESSION_ID" put --plan fixture-plan --kind run-ruling --value "$RV" --writer script
case $STATUS in *'needs CLAUDE_CODE_SESSION_ID'*) ok "the run-ruling refusal names CLAUDE_CODE_SESSION_ID" ;; *) no "run-ruling env text" "$STATUS" ;; esac
EARLIER_KINDS="$(cat <<'KINDS_EOF'
reviewed-by-user	1	person	required	optional		0	reviewed-by-user expects {"shas": "<sha40 list>"} plan required repo optional
validation-step-accepted	1	person	required	empty	step	0	validation-step-accepted expects {"step": "<text>", "reason": "<text>"} plan required repo empty
execute-cap-raised	1	person	required	empty		0	execute-cap-raised expects {"reason": "<text>"} plan required repo empty
resume-from-journal	1	person	required	empty	run_id	0	resume-from-journal expects {"run_id": "<token>", "from_stage": "<token>" optional} plan required repo empty
merge-permission-recorded	1	script	required	empty	worker	0	merge-permission-recorded expects {"worker": "<worker name>", "ceiling": "<text>"} plan required repo empty
plan-closed	1	script	required	empty		0	plan-closed expects {} plan required repo empty
flow-outcome	1	script	required	empty		0	flow-outcome expects {"code": "<one of: execute-started|execute-finished-seat-fix|execute-finished|execute-blocked|execute-adjudicating|execute-stopped|seat-started|seat-finished|seat-blocked|direct-finished-seat-fix|direct-finished|ship-stopped-at-commit|ship-stopped|ship-finished-cleanup|ship-finished>", "run_id": "<token>" optional} plan required repo empty
ship-commit	1	script	required	required	name	0	ship-commit expects {"name": "<text>", "sha": "<commit sha>"} plan required repo required
ship-post-merge-state	1	script	required	required	sha,name	0	ship-post-merge-state expects {"sha": "<commit sha>", "name": "<text>", "state": "<one of: green|red|pending|unread|none|skipped>"} plan required repo required
worker-entry	1	script,person	empty	empty	worker_session	0	worker-entry expects {"worker_session": "<uuid>", "name": "<worker session name>", "type": "<one of: investigate|plan|execute|ship|build>", "plan": "<plan name or ->", "lead_session": "<uuid>", "spawned_by": "<uuid>", "event": "<one of: spawned|woken|adopted|removed|superseded>", "cwd": "<text>", "from_session": "<uuid>" optional} plan empty repo empty
lead-succession	1	hook,script	empty	empty	session	0	lead-succession expects {"session": "<uuid>", "previous": "<uuid>"} plan empty repo empty
message-sent	1	hook,script	empty	empty	worker_session,message_id	0	message-sent expects {"worker_session": "<uuid>", "message_id": "<uuid>", "lead_session": "<uuid>", "sent_at": "<timestamp>", "result": "<one of: sent|failed>", "via": "<one of: send|resume|observed>"} plan empty repo empty
message-receipt	1	script	empty	empty	worker_session,message_id	0	message-receipt expects {"worker_session": "<uuid>", "message_id": "<uuid>", "received_at": "<timestamp>", "shape": "<one of: user-origin|queued-attachment|resume-user>"} plan empty repo empty
worker-watch-state	1	script	empty	empty	lead_session,worker_session	0	worker-watch-state expects {"lead_session": "<uuid>", "worker_session": "<uuid>", "sig": "<text>", "since": "<timestamp>", "pushed_at": "<timestamp>" optional, "reset": "<token>" optional, "unread_through": "<timestamp>" optional, "shape_at": "<timestamp>" optional} plan empty repo empty
lead-watch-state	1	hook,script	empty	empty	lead_session	0	lead-watch-state expects {"lead_session": "<uuid>", "unowned": "<uuid list>" optional, "self_reset": "<token>" optional, "succession_checked": "<timestamp>" optional} plan empty repo empty
KINDS_EOF
)"
run st kinds
check "run-ruling leaves the fifteen earlier kinds rows unchanged" "$(records | grep -v -e '^run-ruling	' -e '^seat-worktree	' -e '^module-checkout	' -e '^workflow-run	' -e '^direct-step	' -e '^direct-changed-path	')" "$EARLIER_KINDS"
labels="$(python3 -I -c 'import importlib.util,sys
spec = importlib.util.spec_from_file_location("state", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print("\n".join(k["label"] for k in m.KINDS.values() if "label" in k))' "$STATE")"
check "kinds output carries no block label, so labels leave it unchanged" "$(records | grep -cF "$labels")" 0

# merge permission is a record only
fresh; closed >/dev/null
run st get --plan fixture-plan --kind merge-permission-recorded
{ [ -f "$D/state.db" ] && [ "$STATUS" = "READ 0 skipped-version 0" ] && want_code READ && [ -z "$(records)" ]; } \
  && ok "get on a file with no merge permission exits READ and prints no record" || no "empty merge read" "$STATUS (exit $CODE)"
expect WROTE "merge-permission-recorded writes with --session" put --plan fixture-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-fixture","ceiling":"merge"}' --writer script --session fixture-session
expect REFUSED_VALUE "merge-permission-recorded refuses a write without --session" put --plan fixture-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-fixture","ceiling":"merge"}' --writer script
SID=fixture-session
expect REFUSED_WRITER "merge-permission-recorded refuses a person writer" put --plan fixture-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-fixture","ceiling":"merge"}' --by-user
SID=""
expect REFUSED_WRITER "merge-permission-recorded refuses a hook writer" put --plan fixture-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-fixture","ceiling":"merge"}' --writer hook --session fixture-session
expect REFUSED_VALUE "merge-permission-recorded refuses a worker that is not a worker name" put --plan fixture-plan --kind merge-permission-recorded --value '{"worker":"not-a-worker","ceiling":"merge"}' --writer script --session fixture-session
expect REFUSED_VALUE "a session id with a line break is refused" put --plan fixture-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-fixture","ceiling":"merge"}' --writer script --session $'s1\nplan-closed\tFORGED'
expect REFUSED_VALUE "put refuses a plan that is not a slug" put --plan Bad_Slug --kind plan-closed --value '{}' --writer script
expect REFUSED_VALUE "withdraw of merge-permission-recorded refuses a missing --session" withdraw --plan fixture-plan --kind merge-permission-recorded --key worker-ship-fixture --reason "wrong worker" --writer script
expect REFUSED_VALUE "withdraw refuses a key with no latest fact" withdraw --plan fixture-plan --kind merge-permission-recorded --key worker-ship-fixturx --reason "wrong worker" --writer script --session fixture-session
run st get --plan fixture-plan --kind merge-permission-recorded
{ [ "${STATUS%% *}" = READ ] && want_code READ; } && ok "get with a merge permission exits READ" || no "merge read" "$STATUS (exit $CODE)"
check "the merge permission read prints one 13-field record and nothing else" "$(records | awk -F'\t' 'NF == 13' | wc -l | tr -d ' ')/$(records | wc -l | tr -d ' ')" "1/1"
# A new subcommand fails this case until a review adds it here, so none answers whether a merge is allowed.
choices="$(python3 -I -c 'import argparse,importlib.util,sys
spec = importlib.util.spec_from_file_location("state", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(" ".join(sorted(c for a in m.build_parser()._actions if isinstance(a, argparse._SubParsersAction) for c in a.choices)))' "$STATE")"
check "the subcommands are exactly the reviewed set" "$choices" "backup check-env downgrade get kinds prune put set-aside upgrade where withdraw"
expect USAGE "an unknown subcommand such as allowed prints USAGE" allowed --plan fixture-plan

# ship opening kinds
fresh; SR="$T/ship-repo"; git init -q "$SR"
expect WROTE "flow-outcome accepts its form" put --plan fixture-plan --kind flow-outcome --value '{"code":"execute-finished","run_id":"run-1"}' --writer script
run st get --plan fixture-plan --kind flow-outcome
check "flow-outcome reads back its code" "$(records | cut -f9)" '{"code":"execute-finished","run_id":"run-1"}'
expect WROTE "flow-outcome accepts the ship-stopped-at-commit code" put --plan fixture-plan --kind flow-outcome --value '{"code":"ship-stopped-at-commit"}' --writer script
expect REFUSED_VALUE "flow-outcome refuses a code outside the list" put --plan fixture-plan --kind flow-outcome --value '{"code":"start-work"}' --writer script
expect REFUSED_VALUE "flow-outcome refuses a repo" put --plan fixture-plan --kind flow-outcome --repo "$SR" --value '{"code":"execute-finished"}' --writer script
expect WROTE "ship-commit accepts its form" put --plan fixture-plan --kind ship-commit --repo "$SR" --value "{\"name\":\"main\",\"sha\":\"$SHA_A\"}" --writer script
expect WROTE "a second ship-commit under the same repo with another name writes" put --plan fixture-plan --kind ship-commit --repo "$SR" --value "{\"name\":\"mod-a\",\"sha\":\"$SHA_B\"}" --writer script
run st get --plan fixture-plan --kind ship-commit --key main
{ [ "$STATUS" = "READ 1 skipped-version 0" ] && grep -q "$SHA_A" <<<"$(records)"; } && ok "ship-commit --key main reads back its own sha" || no "ship-commit key main" "$OUT"
run st get --plan fixture-plan --kind ship-commit --key mod-a
{ [ "$STATUS" = "READ 1 skipped-version 0" ] && grep -q "$SHA_B" <<<"$(records)"; } && ok "ship-commit --key mod-a reads back its own sha" || no "ship-commit key mod-a" "$OUT"
expect REFUSED_VALUE "ship-commit refuses no repo" put --plan fixture-plan --kind ship-commit --value "{\"name\":\"main\",\"sha\":\"$SHA_A\"}" --writer script
expect REFUSED_VALUE "ship-commit refuses the sha xyz" put --plan fixture-plan --kind ship-commit --repo "$SR" --value '{"name":"main","sha":"xyz"}' --writer script
expect REFUSED_VALUE "ship-commit refuses no name" put --plan fixture-plan --kind ship-commit --repo "$SR" --value "{\"sha\":\"$SHA_A\"}" --writer script
expect WROTE "ship-post-merge-state accepts its form" put --plan fixture-plan --kind ship-post-merge-state --repo "$SR" --value "{\"sha\":\"$SHA_A\",\"name\":\"main\",\"state\":\"pending\"}" --writer script
st put --plan fixture-plan --kind ship-post-merge-state --repo "$SR" --value "{\"sha\":\"$SHA_A\",\"name\":\"main\",\"state\":\"green\"}" --writer script >/dev/null
st put --plan fixture-plan --kind ship-post-merge-state --repo "$SR" --value "{\"sha\":\"$SHA_B\",\"name\":\"main\",\"state\":\"red\"}" --writer script >/dev/null
run st get --plan fixture-plan --kind ship-post-merge-state
check "ship-post-merge-state keeps one latest row per sha and name" "$STATUS $(records | cut -f9 | sed 's/.*"state":"\([a-z]*\)".*/\1/' | sort | tr '\n' ' ')" "READ 2 skipped-version 0 green red "
expect REFUSED_VALUE "ship-post-merge-state refuses no repo" put --plan fixture-plan --kind ship-post-merge-state --value "{\"sha\":\"$SHA_A\",\"name\":\"main\",\"state\":\"green\"}" --writer script
expect REFUSED_VALUE "ship-post-merge-state refuses no name" put --plan fixture-plan --kind ship-post-merge-state --repo "$SR" --value "{\"sha\":\"$SHA_A\",\"state\":\"green\"}" --writer script
SID=fixture-session
expect REFUSED_WRITER "flow-outcome refuses --by-user" put --plan fixture-plan --kind flow-outcome --value '{"code":"execute-finished"}' --by-user
expect REFUSED_WRITER "ship-commit refuses --by-user" put --plan fixture-plan --kind ship-commit --repo "$SR" --value "{\"name\":\"main\",\"sha\":\"$SHA_A\"}" --by-user
expect REFUSED_WRITER "ship-post-merge-state refuses --by-user" put --plan fixture-plan --kind ship-post-merge-state --repo "$SR" --value "{\"sha\":\"$SHA_A\",\"name\":\"main\",\"state\":\"green\"}" --by-user
SID=""
run st kinds
check "kinds lists the three ship opening kinds" "$(records | cut -f1 | grep -xE 'flow-outcome|ship-commit|ship-post-merge-state' | tr '\n' ' ')" "flow-outcome ship-commit ship-post-merge-state "
codes="$(python3 -I -c 'import importlib.util,sys
spec = importlib.util.spec_from_file_location("state", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.flow_outcome_code("execute-flow finished: seat fix for x"), m.flow_outcome_code("start-work: x"))' "$STATE")"
check "flow_outcome_code maps a seat fix finish and leaves start-work out" "$codes" "execute-finished-seat-fix None"

# append-only and withdraw
fresh; closed withdraw-plan >/dev/null
case $(sqlw "$D/state.db" "UPDATE facts SET value = 'x'") in *append-only*) ok "UPDATE on facts raises through the trigger" ;; *) no "update trigger" ;; esac
case $(sqlw "$D/state.db" "DELETE FROM facts") in *append-only*) ok "DELETE on facts raises through the trigger" ;; *) no "delete trigger" ;; esac
expect WROTE "withdraw writes a withdrawn row" withdraw --plan withdraw-plan --kind plan-closed --reason "reopened" --writer script
run st get --plan withdraw-plan --kind plan-closed
check "a withdrawn key leaves the latest view" "$STATUS" "READ 0 skipped-version 0"
run st get --plan withdraw-plan --kind plan-closed --history
check "a withdrawn key stays in history" "$STATUS" "READ 2 skipped-version 0"
run st get --plan withdraw-plan --kind plan-closed --history --limit 1
check "--limit 1 keeps the newest row" "$STATUS $(records | cut -f12)" "READ 1 skipped-version 0 1"
expect REFUSED_VALUE "withdraw refuses a plan with no facts" withdraw --plan never-written --kind plan-closed --reason "typo" --writer script
closed race-plan >/dev/null
python3 -I "$HERE/hold-lock.py" "$D/state.db" "$T/wd.ready" "$T/wd.release" &
hold=$!
if wait_for "$T/wd.ready" 100; then
  for p in 1 2; do st withdraw --plan race-plan --kind plan-closed --reason "reopened" --writer script > "$T/wd.$p" 2>&1 & done
  # Both withdraws start under the held lock, so an unlocked live check would pass for both.
  sleep 1
  touch "$T/wd.release"; wait
  check "two withdraws of one key at once print one WROTE and one REFUSED_VALUE" "$(cut -d' ' -f1 "$T/wd.1" "$T/wd.2" | sort | tr '\n' ' ')" "REFUSED_VALUE WROTE "
  check "two withdraws of one key at once leave one withdrawn row" "$(sql "$D/state.db" "SELECT count(*) FROM facts WHERE plan = 'race-plan' AND withdrawn = 1")" "1"
else
  no "withdraw race" "hold-lock.py never became ready"
  touch "$T/wd.release"; wait "$hold"
fi

# layout capacity
fresh; TK="$HERE/test-kinds.json"
SEAT="$T/seat-repo"; git init -q "$SEAT"
BATCH="$T/batch.jsonl"
cat > "$BATCH" <<EOF
{"plan":"fixture-plan","kind":"test-worker-entry","value":{"worker":"worker-a","lead_session":"lead-1","state":"running"}}
{"plan":"fixture-plan","kind":"test-note-line","value":{"line_kind":"seat","text":"Seat taken"}}
{"plan":"fixture-plan","kind":"test-session-summary","value":{"session_id":"s-1","summary":"ran the suite"}}
{"plan":"fixture-plan","kind":"test-run-option","value":{"option":"ceiling","value":"merge"}}
{"plan":"fixture-plan","kind":"test-run-id-file","value":{"run_id":"run-1","path":"runs/run-1.json"}}
{"plan":"fixture-plan","kind":"test-message-receipt","value":{"worker":"worker-a","message_id":"m-1","receipt":"received"}}
{"plan":"fixture-plan","kind":"test-brief-item","value":{"item":"i-1","text":"first item"}}
{"plan":"","repo":"$SEAT","kind":"test-seat-entry","value":{"holder":"worker-a","since":"$TS0"}}
{"plan":"fixture-plan","kind":"test-updated-stamp","value":{"stamp":"$TS0"}}
{"plan":"fixture-plan","kind":"test-sessions-entry","value":{"session_id":"s-1","name":"lead"}}
{"plan":"","kind":"test-watch-state","value":{"lead_session":"lead-1","worker":"worker-a","state":"idle","since":"$TS0"}}
{"plan":"fixture-plan","kind":"test-run-step","value":{"run_id":"run-1","started_at":"$TS0","ended_at":null,"step":"build","status":"running"}}
{"plan":"fixture-plan","kind":"test-versioned","value":{"note":"first","level":"high"}}
EOF
expect WROTE "one put --stdin call writes one fact of each test kind" put --stdin --writer script < "$BATCH"
check "the batch writes 13 facts" "$STATUS" "WROTE 13"
st put --stdin --writer script < "$BATCH" >/dev/null
run st get
check "the latest view returns one row per plan, repo, kind and key" "$STATUS" "READ 13 skipped-version 0"
run st get --history
check "history holds both batches" "$STATUS" "READ 26 skipped-version 0"
st put --plan fixture-plan --kind test-worker-entry --value '{"worker":"worker-b","lead_session":"lead-1","state":"running"}' --writer script >/dev/null
st put --plan - --kind test-watch-state --value "{\"lead_session\":\"lead-1\",\"worker\":\"worker-b\",\"state\":\"working\",\"since\":\"$TS0\"}" --writer script >/dev/null
expect WROTE "withdraw of a seat entry writes" withdraw --plan - --kind test-seat-entry --repo "$SEAT" --key worker-a --reason "seat released" --writer script
run st get --kind test-seat-entry
check "a withdrawn seat entry leaves the latest view" "$STATUS" "READ 0 skipped-version 0"
expect WROTE "withdraw of one worker entry writes" withdraw --plan fixture-plan --kind test-worker-entry --key worker-a --key lead-1 --reason "removed" --writer script
run st get --kind test-worker-entry
{ [ "$STATUS" = "READ 1 skipped-version 0" ] && grep -q worker-b <<<"$(records)"; } && ok "withdraw removes only that worker entry" || no "worker withdraw" "$OUT"
run st get --kind test-watch-state --key lead-1 --key worker-a
{ [ "$STATUS" = "READ 1 skipped-version 0" ] && grep -q '"worker":"worker-a"' <<<"$(records)"; } && ok "get by two keys returns the one watch state entry" || no "watch state" "$OUT"
run st put --stdin --writer script <<< "{\"plan\":\"-\",\"kind\":\"test-watch-state\",\"value\":{\"lead_session\":\"lead-1\",\"worker\":\"worker-c\",\"state\":\"idle\",\"since\":\"$TS0\"}}"
check "a stdin line with plan - writes a fact with no plan" "$STATUS" "WROTE 1"
D=""; H="$T/kinds-home"; mkdir -p "$H"
run st kinds
{ [ "$STATUS" = "KINDS 21" ] && ! grep -q '^test-' <<<"$(records)"; } && ok "a test kind file is ignored while TOOLKIT_STATE_DIR is unset" || no "test kinds without state dir" "$STATUS"
fresh; H="$HOME"; TK="$T/bad-kinds.json"
printf '{"bogus":{"writers":["script"],"plan":"required","repo":"empty","key":[],"timed":false,"version":1,"forms":{"1":{}}}}\n' > "$TK"
expect REFUSED_KIND "a non-test name in the test kind file prints REFUSED_KIND" kinds
TK=""

# first writers
fw=""
printf '{"plan":"fixture-plan","kind":"plan-closed","value":{}}\n%.0s' 1 2 3 > "$T/fw.jsonl"
for round in 1 2 3 4 5; do
  fresh
  for p in 1 2 3; do
    (for i in $(seq 50); do st put --stdin --writer script < "$T/fw.jsonl"; done) > "$T/fw.$round.$p" 2>&1 &
  done
  wait
  good="$(cat "$T/fw.$round."* | grep -cx 'WROTE 3')"
  all="$(cat "$T/fw.$round."* | wc -l | tr -d ' ')"
  [ "$good" = 150 ] && [ "$all" = 150 ] || fw="$fw round $round wrote $good of 150 in $all lines: $(cat "$T/fw.$round."* | grep -vx 'WROTE 3' | head -1);"
  got="$(mode "$D/state.db") $(sql "$D/state.db" "PRAGMA user_version") $(sql "$D/state.db" "PRAGMA journal_mode") \
$(sql "$D/state.db" "SELECT count(*) FROM meta WHERE key = 'created_by_schema'") \
$(sql "$D/state.db" "SELECT count(*) FROM (SELECT txn FROM facts GROUP BY txn HAVING count(*) <> 3)") $(rows "$D/state.db")"
  [ "$got" = "0o600 2 wal 1 0 450" ] || fw="$fw round $round file [$got];"
done
[ -z "$fw" ] && ok "first-writers: 5 rounds of 3 new-file writers wrote every call" || no "first-writers" "$fw"

# first-writer burst
fresh
for p in $(seq 20); do closed > "$T/burst.$p" 2>&1 & done
wait
{ [ "$(cat "$T/burst."* | grep -cx 'WROTE 1')" = 20 ] && [ "$(cat "$T/burst."* | wc -l | tr -d ' ')" = 20 ]; } \
  && ok "20 first writers at once all print WROTE and nothing else" || no "first-writer burst" "$(cat "$T/burst."* | grep -vx 'WROTE 1' | head -1)"
check "the burst file holds 20 rows in wal mode" "$(rows "$D/state.db") $(sql "$D/state.db" "PRAGMA journal_mode")" "20 wal"

fresh
for p in $(seq 20); do st put --plan fixture-plan --kind plan-closed --value '{}' --writer script --busy-ms 50 > "$T/small.$p" 2>&1 & done
wait
wrote="$(cat "$T/small."* | grep -cx 'WROTE 1')"
other="$(cat "$T/small."* | grep -vxE 'WROTE 1|BUSY( .*)?' | wc -l | tr -d ' ')"
{ [ "$other" = 0 ] && [ "$(cat "$T/small."* | wc -l | tr -d ' ')" = 20 ] && [ "$wrote" -ge 1 ]; } \
  && ok "20 first writers under a 50 ms bound print WROTE or BUSY and at least one WROTE" || no "small-bound burst" "wrote $wrote other $other"
check "the small-bound file holds one row per WROTE in wal mode" "$(rows "$D/state.db") $(sql "$D/state.db" "PRAGMA journal_mode")" "$wrote wal"

# busy
fresh; closed >/dev/null
python3 -I "$HERE/hold-lock.py" "$D/state.db" "$T/busy.ready" "$T/busy.release" &
hold=$!
if wait_for "$T/busy.ready" 100; then
  expect BUSY "a write under a held lock prints BUSY" put --plan fixture-plan --kind plan-closed --value '{}' --writer script --busy-ms 200
  check "the BUSY write leaves the row count unchanged" "$(rows "$D/state.db")" "1"
else
  no "busy" "hold-lock.py never became ready"
fi
touch "$T/busy.release"; wait "$hold"

# syntax floor
python3 -I -c 'import ast,sys; [ast.parse(open(f).read(), feature_version=(3, 8)) for f in sys.argv[1:]]' "$STATE" "$TOOLKIT/scripts/validate-plan.py" \
  && ok "syntax-floor: state.py and validate-plan.py parse at Python 3.8" || no "syntax-floor" "parse failed"
first="$(python3 -I -c 'import ast,sys
for f in sys.argv[1:]:
    body = ast.parse(open(f).read()).body
    if body and isinstance(body[0], ast.Expr) and isinstance(getattr(body[0], "value", None), ast.Constant) and isinstance(body[0].value.value, str):
        body = body[1:]
    s = body[0]
    print(isinstance(s, ast.ImportFrom) and s.module == "__future__" and [a.name for a in s.names] == ["annotations"])' "$STATE" "$HERE/hold-lock.py" | tr '\n' ' ')"
check "syntax-floor: state.py and hold-lock.py start with the annotations future import" "$first" "True True "

# system interpreter
PY39=""
for cand in python3.9 /usr/bin/python3; do
  if [ "$cand" = /usr/bin/python3 ]; then
    [ -f "$cand" ] || continue
    if [ "$(uname)" = Darwin ]; then xcode-select -p >/dev/null 2>&1 || continue; fi
  else
    command -v "$cand" >/dev/null 2>&1 || continue
  fi
  [ "$("$cand" -c 'import sys; print(sys.version_info[:2])' 2>/dev/null)" = "(3, 9)" ] && { PY39="$cand"; break; }
done
if [ -n "$PY39" ]; then
  fresh; PY="$PY39"
  si="$(st check-env | cut -d' ' -f1) $(closed | cut -d' ' -f1,2) $(st get --plan fixture-plan | head -1)"
  TK="$HERE/test-kinds.json"
  si="$si $(st put --plan fixture-plan --kind test-run-step --value '{"run_id":"run-9","started_at":"2026-01-01T00:00:00Z","ended_at":"2026-01-01T00:01:05Z","step":"build","status":"done"}' --writer script)"
  j="$(st get --run run-9 --history --format json)"
  PY="" TK=""
  si="$si $(pyq 'd["outcome"], len(d["records"]), json.loads(d["records"][0]["value"])["started_at"], json.loads(d["records"][0]["value"])["ended_at"], d["records"][0]["duration"]' "$j")"
  check "system-interpreter: state.py runs under $PY39" "$si" "ENV_OK WROTE 1 READ 1 skipped-version 0 WROTE 1 ('READ', 1, '2026-01-01T00:00:00Z', '2026-01-01T00:01:05Z', 65)"
else
  skip system-interpreter "no Python 3.9 interpreter found"
fi

# schema newer
fresh; closed >/dev/null
sqlw "$D/state.db" "PRAGMA user_version=3" >/dev/null
expect READ "a newer layout still reads" get --plan fixture-plan
expect SCHEMA_NEWER "a newer layout refuses a write" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
case $STATUS in *" 3 "*" 2"*) ok "SCHEMA_NEWER names both layout numbers" ;; *) no "schema newer detail" "$STATUS" ;; esac
run st where
check "where on a newer layout says so" "$STATUS" "AT $D/state.db layout 3 newer than this copy"

# relative state folder
fresh; mkdir -p "$T/rel"; cd "$T/rel"
D="rel-state"; make_v1
expect WROTE "a relative state folder upgrades a version 1 file and writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
cd "$T"

# automatic upgrade
fresh; make_v1
expect WROTE "a put on a version 1 file upgrades it and writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
SNAP="$D/state-before-v2.db"
check "the pre-upgrade snapshot passes integrity_check" "$(sql "$SNAP" "PRAGMA integrity_check")" "ok"
check "the snapshot holds every version 1 row at layout 1" "$(rows "$SNAP") $(sql "$SNAP" "PRAGMA user_version")" "2 1"
check "the snapshot has header bytes 18 and 19 at 1" "$(header "$SNAP")" "1 1"
check "the live file is at layout 2 with every old row plus the new one" "$(sql "$D/state.db" "PRAGMA user_version") $(rows "$D/state.db")" "2 3"
before="$(sha "$SNAP")"; closed >/dev/null
check "a second put leaves the snapshot unchanged" "$(sha "$SNAP")" "$before"
fresh; make_v1; TK="$HERE/test-kinds.json"
expect REFUSED_VALUE "withdraw of a missing key on a version 1 file is refused" withdraw --plan fixture-plan --kind test-brief-item --key i-9 --reason "typo" --writer script
TK=""
check "the refused withdraw leaves layout 1 and writes no snapshot" "$(sql "$D/state.db" "PRAGMA user_version") $(ls "$D" | grep -c '^state-before-v')" "1 0"
fresh; make_v1
pids=""
for p in $(seq 20); do closed > "$T/up.$p" 2>&1 & pids="$pids $!"; done
left="$(reap $pids)"
check "no writer on the version 1 file is alive after 30 seconds" "$left" "0"
check "20 writers on a version 1 file print WROTE or BUSY" "$(cat "$T/up."* | grep -cvxE 'WROTE 1|BUSY( .*)?')/$(cat "$T/up."* | wc -l | tr -d ' ')" "0/20"
check "the raced file ends at layout 2" "$(sql "$D/state.db" "PRAGMA user_version")" "2"
check "the race leaves exactly one snapshot at layout 1 and no tmp file" \
  "$(ls "$D" | grep -c '^state-before-v.*[.]db$') $(sql "$D/state-before-v2.db" "PRAGMA user_version") $(ls "$D" | grep -c 'tmp')" "1 1 0"

# failed upgrade
fresh; F="$D"; make_v1
sqlw "$F/state.db" "CREATE TABLE facts_run (x)" >/dev/null
expect NEEDS_SETUP "a failing upgrade step prints NEEDS_SETUP" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
failed="$STATUS"
case $STATUS in *"step 2"*) ok "NEEDS_SETUP names the failing step" ;; *) no "needs setup step" "$STATUS" ;; esac
check "the failed upgrade leaves layout 1 and the rows unchanged" "$(sql "$F/state.db" "PRAGMA user_version") $(rows "$F/state.db")" "1 2"
check "the failed upgrade leaves no step 2 index" \
  "$(sql "$F/state.db" "SELECT count(*) FROM sqlite_master WHERE name IN ('facts_plan_kind_key_repo', 'facts_session')")" "0"
[ -f "$F/state-before-v2.db" ] && ok "the failed upgrade keeps the pre-upgrade snapshot" || no "failed upgrade snapshot" "missing"
expect NEEDS_SETUP "upgrade on the failed file prints NEEDS_SETUP" upgrade
check "upgrade gives the same reason as the write" "$STATUS" "$failed"

# declined upgrade
before="$(hashdir "$F")"
st check-env >/dev/null
run st where
case $STATUS in *"upgrade pending") ok "where reports upgrade pending on the failed file" ;; *) no "where pending" "$STATUS" ;; esac
check "check-env and where leave the state folder byte for byte" "$(hashdir "$F")" "$before"

# set aside
snap="$(sha "$F/state-before-v2.db")"
python3 -I "$HERE/hold-lock.py" "$F/state.db" "$T/aside.ready" "$T/aside.release" &
hold=$!
if wait_for "$T/aside.ready" 100; then
  expect BUSY "set-aside under a held write prints BUSY" set-aside --busy-ms 200
  { [ -f "$F/state.db" ] && ! grep -q '^state-broken-' <<<"$(ls "$F")"; } && ok "a BUSY set-aside moves nothing" || no "busy set-aside" "$(ls "$F")"
else
  no "set-aside busy" "hold-lock.py never became ready"
fi
touch "$T/aside.release"; wait "$hold"
expect SET_ASIDE "set-aside moves the file aside" set-aside
kept="$(ls "$F" | grep -E '^state-broken-[0-9]{8}T[0-9]{6}Z[.]db$')"
{ [ ! -e "$F/state.db" ] && [ "$(printf '%s\n' "$kept" | grep -c .)" = 1 ]; } && ok "set-aside leaves one state-broken file and no state.db" || no "set-aside files" "$(ls "$F")"
check "the set-aside file keeps the old rows" "$(rows "$F/$kept")" "2"
check "set-aside keeps the snapshot unchanged" "$(sha "$F/state-before-v2.db")" "$snap"
expect WROTE "the next put after set-aside writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
check "the next put starts a fresh file at layout 2 with one row" "$(sql "$F/state.db" "PRAGMA user_version") $(rows "$F/state.db")" "2 1"
STAMP=20260101T000000Z; : > "$F/state-broken-$STAMP.db"
expect REFUSED_TARGET "set-aside refuses a kept name that exists" set-aside
STAMP=""
[ -f "$F/state.db" ] && ok "a refused set-aside leaves the file in place" || no "refused set-aside" "$(ls "$F")"
fresh; mkdir -p "$D"
python3 -I -c 'import sys; open(sys.argv[1], "wb").write(b"not a database " * 600)' "$D/state.db"
expect NEEDS_SETUP "where on a file that is not a database prints NEEDS_SETUP" where
expect NEEDS_SETUP "get on a file that is not a database prints NEEDS_SETUP" get --plan fixture-plan
mkdir -p "$T/nad-backups"
expect NEEDS_SETUP "backup of a file that is not a database prints NEEDS_SETUP" backup --to "$T/nad-backups"
expect NEEDS_SETUP "a put on a file that is not a database prints NEEDS_SETUP" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
expect NEEDS_SETUP "upgrade on a file that is not a database prints NEEDS_SETUP" upgrade
expect SET_ASIDE "set-aside moves a file that is not a database" set-aside
[ ! -e "$D/state.db" ] && ok "the file that is not a database is gone from its place" || no "corrupt set-aside" "$(ls "$D")"
expect WROTE "the next put after setting aside a file that is not a database writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
fresh; closed >/dev/null
python3 -I -c 'import sys
p = sys.argv[1]; b = open(p, "rb").read(); n = int.from_bytes(b[16:18], "big")
open(p, "r+b").write(b[:n] + b"\xff" * (len(b) - n))' "$D/state.db"
expect NEEDS_SETUP "where on a file whose header reads but whose later pages are corrupt prints NEEDS_SETUP" where
before="$(sha "$D/state.db")"
expect NEEDS_SETUP "upgrade on a file with corrupt later pages prints NEEDS_SETUP" upgrade
case $STATUS in *"cannot be read"*) ok "upgrade on corrupt later pages says the file cannot be read" ;; *) no "upgrade corrupt reason" "$STATUS" ;; esac
check "upgrade on corrupt later pages leaves the file unchanged" "$(sha "$D/state.db")" "$before"
mkdir -p "$T/corrupt-backups"
expect NEEDS_SETUP "backup of a file with corrupt later pages prints NEEDS_SETUP" backup --to "$T/corrupt-backups"
check "backup of corrupt later pages leaves the target folder empty" "$(ls -A "$T/corrupt-backups")" ""
fresh; closed >/dev/null
expect UPGRADED "upgrade on a healthy file at the current layout prints UPGRADED" upgrade
check "upgrade on a healthy file at the current layout says current" "$STATUS" "UPGRADED current"
fresh; closed >/dev/null; mkdir "$D/state.db-wal"
expect ENV "set-aside on a file SQLite cannot open for a reason other than its content prints ENV" set-aside
[ -f "$D/state.db" ] && ok "a set-aside that prints ENV leaves the file in place" || no "set-aside ENV" "$(ls "$D")"

# state lock
# Starts hold-conn.py in mode $1 on the state folder D as holder $2 and waits for it to be ready.
hold() { TOOLKIT_STATE_DIR="$D" python3 -I "$HERE/hold-conn.py" "$1" "$T/$2.ready" "$T/$2.release" & HOLD=$!; wait_for "$T/$2.ready" 100; }
fresh; closed >/dev/null
if hold conn lk1; then
  expect BUSY "set-aside while another state command holds a connection prints BUSY" set-aside --busy-ms 300
  { [ -f "$D/state.db" ] && ! grep -q '^state-broken-' <<<"$(ls "$D")"; } && ok "a set-aside refused by a held connection moves nothing" || no "lock set-aside" "$(ls "$D")"
else
  no "lock set-aside" "hold-conn.py never became ready"
fi
touch "$T/lk1.release"; wait "$HOLD"
expect SET_ASIDE "set-aside after the connection closes moves the file aside" set-aside
check "the lock file stays at its path at 0600 after set-aside" "$(mode "$D/state.lock")" "0o600"
fresh; closed >/dev/null
if hold exclusive lk2; then
  expect BUSY "a put under a held exclusive lock prints BUSY" put --plan fixture-plan --kind plan-closed --value '{}' --writer script --busy-ms 300
  check "the put refused by the exclusive lock leaves the fact count unchanged" "$(rows "$D/state.db")" "1"
else
  no "lock put" "hold-conn.py never became ready"
fi
touch "$T/lk2.release"; wait "$HOLD"
expect WROTE "the same put after the exclusive lock is released writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script --busy-ms 300
fresh; closed >/dev/null
if hold conn lk3; then
  st set-aside --busy-ms 10000 > "$T/lk3.aside" & aside=$!
  expect WROTE "a put while set-aside waits on a held connection writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
  sleep 1
  kill -0 "$aside" 2>/dev/null && [ -f "$D/state.db" ] && ok "set-aside still waits a second later while a connection is held" || no "waiting set-aside" "$(ls "$D")"
else
  no "lock holder put" "hold-conn.py never became ready"
fi
touch "$T/lk3.release"; wait "$HOLD"; wait "$aside"
check "set-aside runs once the held connection closes" "$(cut -d' ' -f1 "$T/lk3.aside")" "SET_ASIDE"
kept="$(ls "$D" | grep -E '^state-broken-[0-9]{8}T[0-9]{6}Z[.]db$')"
check "the kept file holds the fact the put committed before set-aside ran" "$(rows "$D/$kept")" "2"
closed >/dev/null
if hold conn lk4; then
  closed >/dev/null
  [ -f "$D/state.db-wal" ] && ok "a held connection to the fresh file after set-aside writes through its own -wal" || no "fresh wal" "$(ls "$D")"
else
  no "fresh wal" "hold-conn.py never became ready"
fi
touch "$T/lk4.release"; wait "$HOLD"
check "the fresh file holds the two facts written after set-aside" "$(rows "$D/state.db")" "2"
fresh
run st get --plan fixture-plan
case $STATUS in "READ 0 "*) [ ! -e "$D" ] && ok "get on a fresh state folder creates no folder and no lock file" || no "fresh lock" "$(ls -a "$D")" ;; *) no "fresh lock" "$STATUS" ;; esac
fresh; closed >/dev/null
# SQLite cannot open a WAL file in a folder it cannot write, so the fixture file switches to the rollback journal first.
sqlw "$D/state.db" "PRAGMA journal_mode=DELETE" >/dev/null; rm "$D/state.lock"; chmod 500 "$D"
run st get --plan fixture-plan
chmod 700 "$D"
{ [ "$STATUS" = "READ 1 skipped-version 0" ] && [ ! -e "$D/state.lock" ]; } && ok "get on a read-only state folder with no lock file still reads" || no "read-only get" "$STATUS $(ls "$D")"
# Runs st with the arguments after $1 into $T/$1.out while hold-conn.py aside holds the exclusive lock on D and moves the state file aside once st waits on it.
read_aside() {
  local name=$1 rd
  shift
  TOOLKIT_STATE_DIR="$D" python3 -I "$HERE/hold-conn.py" aside "$T/$name.ready" state-kept.db & HOLD=$!
  if wait_for "$T/$name.ready" 100; then
    st "$@" > "$T/$name.out" & rd=$!
    wait "$HOLD" || no "$name" "hold-conn.py never saw $1 wait on the lock"
    wait "$rd"
  else
    no "$name" "hold-conn.py never became ready"; wait "$HOLD"
  fi
}
present() { [ -e "$1" ] && echo present || echo absent; }
fresh; closed >/dev/null; RB="$T/read-backups"; mkdir -p "$RB"
read_aside rd1 backup --to "$RB"
check "backup that finds the state file moved aside once it holds the lock prints no state file" "$(head -1 "$T/rd1.out")" "BACKED_UP no state file"
check "backup that finds the state file moved aside once it holds the lock copies nothing" "$(ls -A "$RB")" ""
check "backup that finds the state file moved aside once it holds the lock creates no state file" "$(present "$D/state.db")" "absent"
fresh; closed >/dev/null
read_aside rd2 where
check "where that finds the state file moved aside once it holds the lock prints layout none" "$(head -1 "$T/rd2.out")" "AT $D/state.db layout none"
check "where that finds the state file moved aside once it holds the lock creates no state file" "$(present "$D/state.db")" "absent"
fresh; closed >/dev/null
read_aside rd3 get --plan fixture-plan
check "get that finds the state file moved aside once it holds the lock reads 0" "$(head -1 "$T/rd3.out")" "READ 0 skipped-version 0"
check "get that finds the state file moved aside once it holds the lock creates no state file" "$(present "$D/state.db")" "absent"

# downgrade
fresh; closed >/dev/null
expect REFUSED_TARGET "downgrade refuses a target that is not below the layout" downgrade --to 2
expect DOWNGRADED "downgrade --to 1 drops a layout" downgrade --to 1
closed >/dev/null
snap="$(sha "$D/state-before-v2.db")"
expect DOWNGRADED "downgrade --to 1 on the upgraded file" downgrade --to 1
check "downgrade drops the indexes" "$(sql "$D/state.db" "SELECT count(*) FROM sqlite_master WHERE type = 'index' AND name LIKE 'facts%'")" "0"
closed >/dev/null
check "a later write migrates back to 2" "$(sql "$D/state.db" "PRAGMA user_version")" "2"
check "a kept snapshot is never replaced" "$(sha "$D/state-before-v2.db")" "$snap"

# location
H="$T/vault-home"; V="$T/vault"; mkdir -p "$H/.claude" "$V"
printf '{"vault_path":"%s"}\n' "$V" > "$H/.claude/toolkit-vault.json"
D="$V/state"
expect REFUSED_LOCATION "a state folder inside the vault prints REFUSED_LOCATION" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
expect REFUSED_LOCATION "where on a state folder inside the vault prints REFUSED_LOCATION" where
check "vault_root returns the vault_path of the config, as before vault_config was split out" "$(env HOME="$H" python3 -I -c 'import importlib.util,sys
spec = importlib.util.spec_from_file_location("state", sys.argv[1]); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
print(m.vault_root(), m.vault_config()["vault_path"])' "$STATE")" "$V $V"
fresh
printf '{not json\n' > "$H/.claude/toolkit-vault.json"
expect ENV "a vault config state.py cannot parse prints ENV" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
rm "$H/.claude/toolkit-vault.json"
expect WROTE "with no vault config a put writes" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
fresh; mkdir -p "$T/no-lib/scripts"; cp "$STATE" "$TOOLKIT/scripts/validate-plan.py" "$T/no-lib/scripts/"
STATE="$T/no-lib/scripts/state.py"
expect ENV "a plugin copy with no vault config lib prints ENV" put --plan fixture-plan --kind plan-closed --value '{}' --writer script
STATE="$TOOLKIT/scripts/state.py"
[ ! -e "$D" ] && ok "a copy with no vault config lib writes nothing" || no "no vault lib" "created $D"
H="$HOME"

# backup
fresh; closed >/dev/null; closed >/dev/null
B="$T/backups"; mkdir -p "$B"
expect BACKED_UP "backup writes a snapshot" backup --to "$B"
bk="${STATUS#BACKED_UP }"
grep -qE '^state-[0-9]{8}T[0-9]{6}Z[.]db$' <<<"${bk##*/}" && ok "the backup name holds the stamp" || no "backup name" "$bk"
check "the backup passes integrity_check and holds every row" "$(sql "$bk" "PRAGMA integrity_check") $(rows "$bk")" "ok 2"
check "the backup has header bytes 18 and 19 at 1" "$(header "$bk")" "1 1"
expect REFUSED_TARGET "backup refuses a target inside the state folder" backup --to "$D"
B2="$T/backups-2"; mkdir -p "$B2"; STAMP=20260101T000000Z
st backup --to "$B2" >/dev/null
expect REFUSED_TARGET "backup refuses a target that already holds the name" backup --to "$B2"
STAMP=""

# prune
fresh
closed closed-plan >/dev/null
st put --plan closed-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-a","ceiling":"merge"}' --writer script --session s-1 >/dev/null
st put --plan open-plan --kind merge-permission-recorded --value '{"worker":"worker-ship-b","ceiling":"merge"}' --writer script --session s-1 >/dev/null
expect REFUSED_OPEN "prune refuses a plan with no plan-closed fact" prune --plan open-plan
expect PRUNED "prune removes a closed plan" prune --plan closed-plan
check "prune removes only the closed plan's rows" "$(st get --plan closed-plan --history | head -1)/$(st get --plan open-plan --history | head -1)" \
  "READ 0 skipped-version 0/READ 1 skipped-version 0"
case $(sqlw "$D/state.db" "DELETE FROM facts") in *append-only*) ok "DELETE on facts still raises after a prune" ;; *) no "delete trigger after prune" ;; esac

# missing file and bad input
fresh
mkdir -p "$T/missing-backups"
miss="$(st backup --to "$T/missing-backups")|$(st prune --plan fixture-plan)|$(st downgrade --to 1)|$(st set-aside)|$(st upgrade)"
check "every maintenance command on a missing file prints its success code" "$miss" \
  "BACKED_UP no state file|PRUNED no state file|DOWNGRADED no state file|SET_ASIDE no state file|UPGRADED none"
[ ! -e "$D" ] && ok "no maintenance command creates the folder" || no "missing folder" "created $D"
mkdir -p "$D"; : > "$D/state.db"
run st get
{ [ "$STATUS" = "READ 0 skipped-version 0" ] && [ ! -s "$D/state.db" ]; } && ok "get on a 0-byte file reads 0 and leaves it at 0 bytes" || no "zero-byte get" "$STATUS"
fresh; mkdir -p "$D"
sqlw "$D/state.db" "CREATE TABLE x (a)" >/dev/null; sqlw "$D/state.db" "DROP TABLE x" >/dev/null
# A read creates the lock file once, so the folder starts with one.
: > "$D/state.lock"
before="$(hashdir "$D")"
run st get
{ [ "$STATUS" = "READ 0 skipped-version 0" ] && [ "$(hashdir "$D")" = "$before" ]; } && ok "get on a header-only file reads 0 and leaves it unchanged" || no "header-only get" "$STATUS"
expect REFUSED_VALUE "prune with a malformed slug prints REFUSED_VALUE" prune --plan "Bad_Slug"
mkdir -p "$T/not-git"
expect REFUSED_VALUE "--repo on a folder that is not a git checkout prints REFUSED_VALUE" get --repo "$T/not-git"
expect USAGE "a bad flag prints USAGE" get --bogus
check "USAGE exits 2" "$CODE" "2"

# check-env
expect ENV_OK "check-env passes on the running interpreter" check-env
expect ENV_OLD "check-env refuses Python 3.8" check-env --versions 3.8.10 3.54.1
expect ENV_OLD "check-env refuses SQLite 3.34.1" check-env --versions 3.12.0 3.34.1
case $STATUS in *3.35.0*"install a Python linked against a newer SQLite"*) ok "ENV_OLD names the SQLite floor and the fix" ;; *) no "sqlite floor detail" "$STATUS" ;; esac

# several repos
fresh; mkdir -p "$T/sr"
if several_repos_fixture "$T/sr"; then
  w="$( (cd "$SR_PROJECTS" && st where) | head -1)"
  { [ "$( (cd "$SR_WT1" && st where) | head -1)" = "$w" ] && [ "$( (cd "$SR_MAIN2" && st where) | head -1)" = "$w" ]; } \
    && ok "several-repos where prints one path from the projects root and each repo" || no "several-repos where" "$w"
  for cwd in "$SR_PROJECTS" "$SR_WT1" "$SR_WT2"; do (cd "$cwd" && closed "$SR_PLAN" >/dev/null); done
  check "several-repos facts from each cwd come back on one get" "$(st get --plan "$SR_PLAN" --history | head -1)" "READ 3 skipped-version 0"
  SID=fixture-session
  st put --plan "$SR_PLAN" --kind reviewed-by-user --repo "$SR_MAIN1" --value "{\"shas\":[\"$SHA_A\"]}" --by-user >/dev/null
  st put --plan "$SR_PLAN" --kind reviewed-by-user --repo "$SR_WT2" --value "{\"shas\":[\"$SHA_B\"]}" --by-user >/dev/null
  run st get --kind reviewed-by-user --repo "$SR_MAIN1"
  { [ "$STATUS" = "READ 1 skipped-version 0" ] && grep -q "$SHA_A" <<<"$(records)" && ! grep -q "$SHA_B" <<<"$(records)"; } \
    && ok "several-repos reviewed-by-user for the first repo returns only its shas" || no "several-repos repo1" "$OUT"
  run st get --kind reviewed-by-user --repo "$SR_MAIN2"
  { [ "$STATUS" = "READ 1 skipped-version 0" ] && grep -q "$SHA_B" <<<"$(records)" && ! grep -q "$SHA_A" <<<"$(records)"; } \
    && ok "several-repos reviewed-by-user written from a worktree resolves to its main checkout" || no "several-repos repo2" "$OUT"
  expect WROTE "several-repos reviewed-by-user with no --repo is accepted" put --plan "$SR_PLAN" --kind reviewed-by-user --value "{\"shas\":[\"$SHA_A\"]}" --by-user
  expect REFUSED_VALUE "several-repos validation-step-accepted refuses --repo" put --plan "$SR_PLAN" --kind validation-step-accepted --repo "$SR_MAIN1" --value '{"step":"1","reason":"x"}' --by-user
  counts="$(sql "$D/state.db" "SELECT plan, count(*) FROM facts GROUP BY plan ORDER BY plan")"
  run from "$SR_PROJECTS" st put --plan "$SR_PLAN" --kind reviewed-by-user --repo "$SR_MAIN1" --value '{"shas":["x/scripts/state.py get y"]}' --by-user
  check "several-repos a by-user put from the projects root whose value holds a toolkit script path is refused and writes nothing" \
    "$STATUS $(sql "$D/state.db" "SELECT plan, count(*) FROM facts GROUP BY plan ORDER BY plan")" "$PATHREF $counts"
  run from "$SR_PROJECTS" st prune --plan "x/scripts/state.py get y"
  check "several-repos prune from the projects root with a toolkit script path is refused with every plan's fact count unchanged" \
    "$STATUS $(sql "$D/state.db" "SELECT plan, count(*) FROM facts GROUP BY plan ORDER BY plan")" "$PATHREF $counts"
  SRL=11111111-1111-4111-8111-111111111111 SRW=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee
  st put --plan - --kind worker-entry --writer script --session "$SRL" --value "{\"worker_session\":\"$SRW\",\"name\":\"worker-plan-a\",\"type\":\"plan\",\"plan\":\"-\",\"lead_session\":\"$SRL\",\"spawned_by\":\"$SRL\",\"event\":\"spawned\",\"cwd\":\"$SR_WT1\"}" >/dev/null
  before="$(rows "$D/state.db")"
  run from "$SR_PROJECTS" st withdraw --plan - --kind worker-entry --key "$SRW" --reason "removed" --writer script --session "$SRL"
  check "several-repos: a script withdraw of a worker-entry from the projects root is refused" "${STATUS%% *} $(rows "$D/state.db")" "REFUSED_WRITER $before"
  SID=""
else
  no "several-repos" "the fixture could not be built"
fi
fresh; SM="$T/submodules"; mkdir -p "$SM"
for r in a b sup; do git init -q "$SM/$r" && git -C "$SM/$r" -c user.name=fixture -c user.email=fixture@example.invalid commit -q --allow-empty -m init; done
for r in a b; do git -C "$SM/sup" -c protocol.file.allow=always submodule -q add "$SM/$r" "$r" >/dev/null 2>&1; done
SID=fixture-session
st put --plan fixture-plan --kind reviewed-by-user --repo "$SM/sup/a" --value "{\"shas\":[\"$SHA_A\"]}" --by-user >/dev/null
st put --plan fixture-plan --kind reviewed-by-user --repo "$SM/sup/b" --value "{\"shas\":[\"$SHA_B\"]}" --by-user >/dev/null
SID=""
run st get --kind reviewed-by-user
check "several-repos two submodules of one superproject key their facts by their own checkouts" "$STATUS $(records | cut -f4 | tr '\n' ' ')" \
  "READ 2 skipped-version 0 $SM/sup/a $SM/sup/b "

# run steps
fresh; TK="$HERE/test-kinds.json"
step run-1 s3 2026-01-01T00:02:00Z null >/dev/null
step run-1 s1 2026-01-01T00:00:00Z '"2026-01-01T00:00:30Z"' >/dev/null
step run-1 s2 2026-01-01T00:01:00Z '"2026-01-01T00:03:00Z"' >/dev/null
step run-1 s4 2026-01-01T00:00:10Z '"2026-01-01T00:00:20Z"' >/dev/null
st withdraw --plan fixture-plan --kind test-run-step --key run-1 --key s4 --reason "rerun" --writer script >/dev/null
j="$(st get --run run-1 --history --format json)"
check "run-steps come back in start order with durations, a null end with none, and no withdrawn step" \
  "$(pyq '" ".join("%s:%s" % (json.loads(r["value"])["step"], r["duration"]) for r in d["records"])' "$j")" "s1:30 s2:120 s3:None"
step run-1 s4 2026-01-01T00:00:10Z '"2026-01-01T00:00:40Z"' >/dev/null
j="$(st get --run run-1 --history --format json)"
check "run-steps keep a step written again after its withdraw" \
  "$(pyq '" ".join("%s:%s" % (json.loads(r["value"])["step"], r["duration"]) for r in d["records"])' "$j")" "s1:30 s4:30 s2:120 s3:None"
expect REFUSED_VALUE "run-steps refuse a timestamp with an unpadded field" put --plan fixture-plan --kind test-run-step \
  --value '{"run_id":"run-1","started_at":"2026-01-01T00:05:00Z","ended_at":"2026-01-1T00:06:00Z","step":"s6","status":"done"}' --writer script
expect WROTE "run-steps order a step that crosses into a two-digit day" put --plan fixture-plan --kind test-run-step \
  --value '{"run_id":"run-1","started_at":"2026-01-09T10:00:00Z","ended_at":"2026-01-10T10:05:00Z","step":"s7","status":"done"}' --writer script
expect REFUSED_VALUE "run-steps refuse a timed fact missing run_id" put --plan fixture-plan --kind test-run-step \
  --value "{\"started_at\":\"$TS0\",\"ended_at\":null,\"step\":\"s5\",\"status\":\"done\"}" --writer script
expect REFUSED_VALUE "run-steps refuse a timed fact that ends before it starts" put --plan fixture-plan --kind test-run-step \
  --value '{"run_id":"run-1","started_at":"2026-01-01T00:05:00Z","ended_at":"2026-01-01T00:04:00Z","step":"s5","status":"done"}' --writer script
st put --plan two-runs --kind test-run-step --value "{\"run_id\":\"run-a\",\"started_at\":\"$TS0\",\"ended_at\":null,\"step\":\"build\",\"status\":\"done\"}" --writer script >/dev/null
st put --plan two-runs --kind test-run-step --value "{\"run_id\":\"run-b\",\"started_at\":\"$TS0\",\"ended_at\":null,\"step\":\"build\",\"status\":\"done\"}" --writer script >/dev/null
run st get --plan two-runs --kind test-run-step
check "run-steps of two runs on one step both come back from the latest view" "$STATUS $(records | cut -f5 | tr '\n' ' ')" "READ 2 skipped-version 0 run-a run-b "

# kind versions
fresh; TK="$HERE/test-kinds.json"
st put --plan fixture-plan --kind test-versioned --value '{"note":"n","level":"high"}' --writer script >/dev/null
run st get --plan fixture-plan --kind test-versioned --history
check "kind-versions a fact written at version 2 stores kind_version 2" "$(records | cut -f7)" "2"
expect REFUSED_VALUE "kind-versions a version 1 form is refused on write" put --plan fixture-plan --kind test-versioned --value '{"note":"n"}' --writer script
run st get --plan fixture-plan --kind test-versioned --accept 1,2
check "kind-versions get --accept 1,2 returns it" "$STATUS" "READ 1 skipped-version 0"
run st get --plan fixture-plan --kind test-versioned
check "kind-versions the default get returns it" "$STATUS" "READ 1 skipped-version 0"
TK="$HERE/test-kinds-v1.json"
run st get --plan fixture-plan --kind test-versioned
check "kind-versions an older copy leaves it out and counts it skipped" "$STATUS" "READ 0 skipped-version 1"
expect REFUSED_KIND "kind-versions an older copy refuses to withdraw it" withdraw --plan fixture-plan --kind test-versioned --reason "old copy" --writer script
TK="$HERE/test-kinds.json"
expect REFUSED_KIND "kind-versions get --kind test-unknown prints REFUSED_KIND" get --kind test-unknown
TK=""

# worker kinds
fresh; WR="$T/worker-repo"; git init -q "$WR"
L=11111111-1111-4111-8111-111111111111 L2=12121212-1212-4121-8121-121212121212 M=33333333-3333-4333-8333-333333333333
W=aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee W2=bbbbbbbb-cccc-4ddd-8eee-ffffffffffff UPPER_ID=AAAAAAAA-BBBB-4CCC-8DDD-EEEEEEEEEEEE
WE="{\"worker_session\":\"$W\",\"name\":\"worker-plan-a\",\"type\":\"plan\",\"plan\":\"-\",\"lead_session\":\"$L\",\"spawned_by\":\"$L\",\"event\":\"spawned\",\"cwd\":\"/work/fixture\",\"from_session\":\"$L2\"}"
LS="{\"session\":\"$L2\",\"previous\":\"$L\"}"
MS="{\"worker_session\":\"$W\",\"message_id\":\"$M\",\"lead_session\":\"$L\",\"sent_at\":\"$TS0\",\"result\":\"sent\",\"via\":\"send\"}"
MR="{\"worker_session\":\"$W\",\"message_id\":\"$M\",\"received_at\":\"$TS0\",\"shape\":\"user-origin\"}"
WW="{\"lead_session\":\"$L\",\"worker_session\":\"$W\",\"sig\":\"idle:done\",\"since\":\"$TS0\"}"
LW="{\"lead_session\":\"$L\",\"unowned\":[\"$W\"]}"
worker_kind_cases worker-entry "$WE" worker_session lead_session spawned_by from_session
worker_kind_cases lead-succession "$LS" session previous
worker_kind_cases message-sent "$MS" worker_session message_id lead_session
worker_kind_cases message-receipt "$MR" worker_session message_id
worker_kind_cases worker-watch-state "$WW" lead_session worker_session
worker_kind_cases lead-watch-state "$LW" lead_session
expect REFUSED_VALUE "lead-watch-state refuses an 8-hex short id in unowned" put --plan - --kind lead-watch-state --value "$(jset "$LW" unowned '["abcdef12"]')" --writer script --session "$L"
# The old byte cursor field name is split so the stale-text grep over the tree stays empty.
expect REFUSED_VALUE "worker-watch-state refuses the old byte cursor field" put --plan - --kind worker-watch-state --value "$(jset "$WW" "scanned_""bytes" 10)" --writer script --session "$L"
# Writers: argparse takes --writer only with the choices script and hook, so person never reaches put.
expect USAGE "lead-succession with --writer person prints USAGE" put --plan - --kind lead-succession --value "$LS" --writer person --session "$L"
case $STATUS in *"argument --writer: invalid choice: 'person'"*) ok "the lead-succession USAGE line holds argparse's invalid choice text" ;; *) no "lead-succession writer person" "$STATUS" ;; esac
expect USAGE "message-receipt with --writer person prints USAGE" put --plan - --kind message-receipt --value "$MR" --writer person --session "$L"
case $STATUS in *"argument --writer: invalid choice: 'person'"*) ok "the message-receipt USAGE line holds argparse's invalid choice text" ;; *) no "message-receipt writer person" "$STATUS" ;; esac
expect WROTE "lead-succession takes --writer hook" put --plan - --kind lead-succession --value "$LS" --writer hook --session "$L"
expect WROTE "lead-succession takes --writer script" put --plan - --kind lead-succession --value "$LS" --writer script --session "$L"
expect REFUSED_WRITER "message-receipt refuses --writer hook" put --plan - --kind message-receipt --value "$MR" --writer hook --session "$L"
SID="$L"
expect REFUSED_WRITER "lead-succession refuses --by-user" put --plan - --kind lead-succession --value "$LS" --by-user
expect REFUSED_WRITER "message-sent refuses --by-user" put --plan - --kind message-sent --value "$MS" --by-user
expect REFUSED_WRITER "message-receipt refuses --by-user" put --plan - --kind message-receipt --value "$MR" --by-user
expect REFUSED_WRITER "worker-watch-state refuses --by-user" put --plan - --kind worker-watch-state --value "$WW" --by-user
expect REFUSED_WRITER "lead-watch-state refuses --by-user" put --plan - --kind lead-watch-state --value "$LW" --by-user
expect WROTE "worker-entry takes --by-user" put --plan - --kind worker-entry --value "$(jset "$WE" event '"adopted"')" --by-user
SID=""
run st get --kind worker-entry --key "$W"
check "a worker-entry written with --by-user records writer person and the stamped session" "$(records | cut -f10,11)" "person	$L"
# Types
expect REFUSED_VALUE "uuid list refuses an empty list" put --plan - --kind lead-watch-state --value "$(jset "$LW" unowned '[]')" --writer script --session "$L"
expect REFUSED_VALUE "uuid list refuses a duplicate" put --plan - --kind lead-watch-state --value "$(jset "$LW" unowned "[\"$W\",\"$W\"]")" --writer script --session "$L"
expect WROTE "plan name or - takes a slug" put --plan - --kind worker-entry --value "$(jset "$WE" plan '"fixture-plan"')" --writer script --session "$L"
expect REFUSED_VALUE "plan name or - refuses Plan" put --plan - --kind worker-entry --value "$(jset "$WE" plan '"Plan"')" --writer script --session "$L"
expect WROTE "worker session name takes worker-plan-a-2" put --plan - --kind worker-entry --value "$(jset "$WE" name '"worker-plan-a-2"')" --writer script --session "$L"
expect WROTE "worker session name takes a 63-character key with -9" put --plan - --kind worker-entry \
  --value "$(jset "$WE" name "\"worker-plan-a$(printf '%062d' 0)-9\"")" --writer script --session "$L"
expect REFUSED_VALUE "worker session name refuses worker-chain-a" put --plan - --kind worker-entry --value "$(jset "$WE" name '"worker-chain-a"')" --writer script --session "$L"
WE2="$(jset "$WE" worker_session "\"$W2\"")"
st put --plan - --kind worker-entry --value "$WE2" --writer script --session "$L" >/dev/null
SID="$L"; st put --plan - --kind worker-entry --value "$(jset "$WE2" event '"adopted"')" --by-user >/dev/null; SID=""
st put --plan - --kind worker-entry --value "$(jset "$WE2" event '"removed"')" --writer script --session "$L" >/dev/null
run st get --kind worker-entry --key "$W2"
check "a worker entry adopted then removed reads its latest event as removed" "$STATUS $(records | cut -f9 | sed 's/.*"event":"\([a-z]*\)".*/\1/')" "READ 1 skipped-version 0 removed"
run st get --kind worker-entry --key "$W2" --history
check "a worker entry adopted then removed keeps all three rows in history" "$STATUS" "READ 3 skipped-version 0"
# The six worker kinds are never withdrawn, whatever the writer.
before="$(rows "$D/state.db")"
run st get --kind worker-entry --key "$W"
live="$STATUS $(records)"
run st withdraw --plan - --kind worker-entry --key "$W" --reason "removed" --writer script --session "$L"
withdrawn="$STATUS"
run st get --kind worker-entry --key "$W"
check "withdraw of a live worker-entry by script is refused and leaves the entry" "$withdrawn|$STATUS $(records)|$(rows "$D/state.db")" \
  "REFUSED_WRITER worker-entry is never withdrawn, a new fact records each change|$live|$before"
expect REFUSED_WRITER "withdraw of a worker's own entry with its own session is refused" withdraw --plan - --kind worker-entry --key "$W" --reason "removed" --writer script --session "$W"
SID="$W"
expect REFUSED_WRITER "a by-user withdraw of a worker-entry is refused" withdraw --plan - --kind worker-entry --key "$W" --reason "removed" --by-user
SID=""
expect REFUSED_WRITER "a hook withdraw of a lead-succession link is refused" withdraw --plan - --kind lead-succession --key "$L2" --reason "wrong link" --writer hook --session "$L"
expect REFUSED_WRITER "a script withdraw of a lead-succession link is refused" withdraw --plan - --kind lead-succession --key "$L2" --reason "wrong link" --writer script --session "$L"
expect REFUSED_WRITER "a script withdraw of message-sent is refused" withdraw --plan - --kind message-sent --key "$W" --key "$M" --reason "resent" --writer script --session "$L"
expect REFUSED_WRITER "a script withdraw of message-receipt is refused" withdraw --plan - --kind message-receipt --key "$W" --key "$M" --reason "resent" --writer script --session "$L"
expect REFUSED_WRITER "a script withdraw of worker-watch-state is refused" withdraw --plan - --kind worker-watch-state --key "$L" --key "$W" --reason "reset" --writer script --session "$L"
expect REFUSED_WRITER "a script withdraw of lead-watch-state is refused" withdraw --plan - --kind lead-watch-state --key "$L" --reason "reset" --writer script --session "$L"
SID="$L"
st put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-1","finding":"src/a.sh: open check","outcome":"intentional","reason":"x"}' --writer script >/dev/null
expect WROTE "a script withdraw of a run-ruling still writes" withdraw --plan fixture-plan --kind run-ruling --key run-1 --key "src/a.sh: open check" --reason "ruled in error" --writer script
SID=""; TK="$HERE/test-kinds.json"
st put --plan fixture-plan --kind test-brief-item --value '{"item":"i-1","text":"first item"}' --writer script >/dev/null
expect WROTE "a script withdraw of a test kind still writes" withdraw --plan fixture-plan --kind test-brief-item --key i-1 --reason "dropped" --writer script
TK=""

# seat-worktree and the script-path refusal
fresh; SW="$T/sw-repo"; git init -q "$SW"
SWV="{\"worktree\":\"$SW/.claude/worktrees/fixture-plan\"}"
SID=fixture-session
expect REFUSED_WRITER "seat-worktree refuses a script put from the command line, which only worktree-fact.py record writes" put --plan fixture-plan --kind seat-worktree --repo "$SW" --value "$SWV" --writer script
check "seat-worktree's command-line refusal detail names worktree-fact.py record, which asks the user" "${STATUS#REFUSED_WRITER }" "seat-worktree is written only by worktree-fact.py record, which asks the user"
check "seat-worktree's command-line put writes nothing" "$(if [ -e "$D/state.db" ]; then rows "$D/state.db"; else echo 0; fi)" "0"
check "seat-worktree accepts a script fact through put in process, as worktree-fact.py record writes it" "$(inproc_seat "$SW" "$SW/.claude/worktrees/fixture-plan")" "1"
run st get --plan fixture-plan --kind seat-worktree
check "seat-worktree stamps the session from CLAUDE_CODE_SESSION_ID" "$(records | cut -f10,11)" "script	fixture-session"
run st put --plan fixture-plan --kind seat-worktree --repo "$SW" --value "$SWV" --writer script --session other-session
{ [ "$STATUS" = "REFUSED_WRITER seat-worktree session other-session differs from CLAUDE_CODE_SESSION_ID" ] && want_code REFUSED_WRITER; } \
  && ok "seat-worktree refuses a --session that differs from the environment" || no "seat-worktree refuses a --session that differs from the environment" "$STATUS (exit $CODE)"
expect REFUSED_VALUE "seat-worktree refuses an empty plan" put --plan - --kind seat-worktree --repo "$SW" --value "$SWV" --writer script
expect REFUSED_VALUE "seat-worktree refuses an empty repo" put --plan fixture-plan --kind seat-worktree --value "$SWV" --writer script
expect WROTE "a script put whose value holds a toolkit script path is written" put --plan fixture-plan --kind run-ruling --value '{"run_id":"run-9","finding":"f","outcome":"intentional","reason":"x/scripts/state.py get y"}' --writer script
before="$(rows "$D/state.db")"
run st put --plan fixture-plan --kind execute-cap-raised --value '{"reason":"x/scripts/state.py get y"}' --by-user
check "a by-user put whose value holds a toolkit script path is refused and writes nothing" "$STATUS $(rows "$D/state.db")" "$PATHREF $before"
run st put --stdin --by-user <<< '{"plan":"fixture-plan","kind":"execute-cap-raised","value":{"reason":"x/scripts/state.py get y"}}'
check "a by-user stdin line that holds a toolkit script path is refused and writes nothing" "$STATUS $(rows "$D/state.db")" "$PATHREF $before"
run st withdraw --by-user --plan fixture-plan --kind execute-cap-raised --reason "x/scripts/state.py get y"
check "a by-user withdraw whose reason holds a toolkit script path is refused and writes nothing" "$STATUS $(rows "$D/state.db")" "$PATHREF $before"
expect WROTE "a by-user put whose value holds scripts/state.py with no slash before it is written" put --plan fixture-plan --kind execute-cap-raised --value '{"reason":"scripts/state.py get y"}' --by-user
SID=""
run st put --plan fixture-plan --kind seat-worktree --repo "$SW" --value "$SWV" --writer script
{ [ "$STATUS" = "REFUSED_WRITER seat-worktree needs CLAUDE_CODE_SESSION_ID" ] && want_code REFUSED_WRITER; } \
  && ok "seat-worktree refuses a write without CLAUDE_CODE_SESSION_ID" || no "seat-worktree refuses a write without CLAUDE_CODE_SESSION_ID" "$STATUS (exit $CODE)"
closed other-plan >/dev/null
counts="$(sql "$D/state.db" "SELECT plan, count(*) FROM facts GROUP BY plan ORDER BY plan")"
run st prune --plan "x/scripts/state.py get y"
check "prune with a toolkit script path in --plan is refused with every plan's fact count unchanged" \
  "$STATUS $(sql "$D/state.db" "SELECT plan, count(*) FROM facts GROUP BY plan ORDER BY plan")" "$PATHREF $counts"
expect PRUNED "prune with a plain plan name still prunes" prune --plan other-plan

# module-checkout is record-only and keeps all four fields
fresh; MC="$T/mc-repo"; git init -q "$MC"
MCV="{\"package\":\"acme/fixture-module\",\"path\":\"$MC/.claude/worktrees/fixture-plan/vendor/acme/fixture-module\",\"branch\":\"fixture-plan\",\"within\":\"$MC/.claude/worktrees/fixture-plan\"}"
SID=fixture-session
run st put --plan fixture-plan --kind module-checkout --repo "$MC" --value "$MCV" --writer script
check "module-checkout refuses a command-line put, which only worktree-fact.py record --module writes" "$STATUS" "REFUSED_WRITER module-checkout is written only by worktree-fact.py record --module, which asks the user"
check "module-checkout accepts a script fact through put in process" "$(inproc_module "$MC" "$MCV")" "1"
j="$(st get --plan fixture-plan --kind module-checkout --repo "$MC" --format json)"
check "a module-checkout row reads back with its package, path, branch and within" \
  "$(pyq 'd["records"][0]["value"]' "$j")" "$MCV"
check "module-checkout refuses a form with no within" \
  "$(inproc_module "$MC" '{"package":"acme/fixture-module","path":"/x/m","branch":"fixture-plan"}')" "REFUSED_VALUE"
SID=""

# A hung git read ends in READ_FAILED inside the bound, never empty text
fresh; HG="$T/hung-git"; mkdir -p "$HG"; REALGIT="$(command -v git)"
printf '#!/bin/bash\ncase " $* " in *" rev-parse --path-format=absolute --git-common-dir "*) case " $* " in *" --git-dir "*) ;; *) exec sleep 30 ;; esac ;; esac\nexec "%s" "$@"\n' "$REALGIT" > "$HG/git"
chmod +x "$HG/git"
t0="$(date +%s)"
PATH="$HG:$PATH" TOOLKIT_STATE_GIT_SECONDS=1 run st get --plan fixture-plan --kind seat-worktree --repo "$MC"
t1="$(date +%s)"
{ [ "${STATUS%% *}" = READ_FAILED ] && want_code READ_FAILED; } && ok "get --repo on a hung git read prints READ_FAILED, not REFUSED_VALUE" || no "hung git read" "$STATUS (exit $CODE)"
[ $((t1 - t0)) -lt 10 ] && ok "the hung git read finishes in under 10 seconds" || no "hung git read time" "$((t1 - t0)) s"
[[ $STATUS == *"git -C $MC rev-parse"* ]] && ok "the hung git read's READ_FAILED detail names the repo path it read" || no "hung git read detail" "$STATUS"
TOOLKIT_STATE_GIT_SECONDS=abc run st get --plan fixture-plan --kind seat-worktree --repo "$MC"
[ "$CODE" = 0 ] && ok "a git read bound seam that is no whole number falls back to the default bound" || no "non-numeric git bound seam" "$STATUS (exit $CODE)"
check "--outcomes put lists READ_FAILED" "$(python3 -I "$STATE" --outcomes put | grep -cx 'put READ_FAILED 20')" "1"
check "--outcomes get lists READ_FAILED" "$(python3 -I "$STATE" --outcomes get | grep -cx 'get READ_FAILED 20')" "1"

# workflow-run refuses a command-line put with its own writer in the detail
fresh; SID=6f1c2a4e-8b3d-4e5f-9a7b-0c1d2e3f4a5b
run st put --plan fixture-plan --kind workflow-run --value '{"family":"execute","run_id":"run-1","script":"x/workflows/execute-runner.js"}' --writer script
{ [ "$STATUS $(if [ -e "$D/state.db" ]; then rows "$D/state.db"; else echo 0; fi)" = "REFUSED_WRITER workflow-run is written only by run-files.py record, which a flow runs at each workflow launch 0" ] && want_code REFUSED_WRITER; } \
  && ok "workflow-run refuses a command-line script put, names run-files.py record and writes no row" || no "workflow-run refuses a command-line script put, names run-files.py record and writes no row" "$STATUS (exit $CODE)"
SID=""

# direct-step and direct-changed-path refuse a command-line put, and a done step needs its text
fresh; SID=6f1c2a4e-8b3d-4e5f-9a7b-0c1d2e3f4a5b
expect REFUSED_WRITER "direct-step refuses a command-line script put, which only direct-steps.py put writes" put --plan fixture-plan --kind direct-step --value '{"step":"build","state":"done","text":"built"}' --writer script
expect REFUSED_WRITER "direct-changed-path refuses a command-line script put, which only direct-steps.py put writes" put --plan fixture-plan --kind direct-changed-path --value '{"path":"src/a.sh"}' --writer script
expect REFUSED_VALUE "direct-step refuses a done state with no text" put --plan fixture-plan --kind direct-step --value '{"step":"build","state":"done"}' --writer script
case $STATUS in *'state done requires text'*) ok "the direct-step refusal names the done text rule" ;; *) no "direct-step requires text" "$STATUS" ;; esac
expect REFUSED_VALUE "direct-step refuses a skipped state with no text" put --plan fixture-plan --kind direct-step --value '{"step":"docs","state":"skipped"}' --writer script
expect REFUSED_VALUE "direct-step refuses a later state with no text" put --plan fixture-plan --kind direct-step --value '{"step":"docs","state":"later"}' --writer script
SID=""

# outcomes
listed="$(python3 -I "$STATE" --outcomes)"
# A line from an unknown subcommand, such as the USAGE case, is checked against the codes of every subcommand.
missing="$(sort -u "$SEEN" | while read -r sub code; do
  printf '%s\n' "$listed" | awk -v s="$sub" -v c="$code" '{ subs[$1] = 1; pair[$1 " " $2] = 1; any[$2] = 1 }
    END { if (s in subs) exit !((s " " c) in pair); exit !(c in any) }' || echo "$sub:$code"
done | tr '\n' ' ')"
check "--outcomes lists every code a case observed" "$missing" ""
fi

# Review cases

suite_end
