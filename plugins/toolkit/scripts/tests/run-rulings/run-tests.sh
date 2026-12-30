#!/usr/bin/env bash
# Behavior suite for run-rulings.py. Every case runs the script for real against a fixture plan note and a state folder under mktemp -d,
# with worker-entry, lead-succession and run-ruling rows written through state.py and CLAUDE_CODE_SESSION_ID set per case.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
RR="$TOOLKIT/scripts/run-rulings.py"
STATE="$TOOLKIT/scripts/state.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
SUITE_SCRIPT="$RR"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID TOOLKIT_TEST_SEAMS
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config"
mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR"

L=11111111-1111-4111-8111-111111111111
L2=22222222-2222-4222-8222-222222222222
X=33333333-3333-4333-8333-333333333333
W=a1a1a1a1-0000-4000-8000-000000000001
W2=a2a2a2a2-0000-4000-8000-000000000002
P=fixture-plan
K1="src/a.sh: open check"
K2="src/b.sh: gap"
TAB=$'\t'

N=0
NOTE="" SESS="" CHANGES=""
# Starts a case: its own state folder and note, the worker W's own sessions entry, two open held findings and the execute-adjudicating fact.
case_() {
  N=$((N + 1)); C="$T/c$N"; mkdir -p "$C"
  export TOOLKIT_STATE_DIR="$C/state"
  NOTE="$C/plan - $P.md"
  SESS="$(entry "$W" worker-execute-p1 'execute-flow adjudicating: 2 findings')"
  CHANGES="$(held "$K1")"$'\n'"$(held "$K2")"
  fo execute-adjudicating
}
entry() { printf '  - date: 2026-12-18\n    id: %s\n    name: %s\n    summary: %s\n' "$1" "$2" "$3"; }
held() { printf -- '- Finding held: %s [important, score 0.7, final 0.7, bar 0.6] (the approach may be off)' "$1"; }
writenote() { printf -- '---\ntype: plan\nplan: %s\nsessions:\n%s\n---\n# Plan: %s\n\n## Plan Changes During Execution\n\n%s\n' "$P" "$SESS" "$P" "$CHANGES" > "$NOTE"; }
st() { python3 -I "$STATE" "$@" >/dev/null; }
# fo <code>: the flow-outcome fact note-record.py record writes.
fo() { st put --plan "$P" --kind flow-outcome --writer script --value "{\"code\":\"$1\"}"; }
# wentry <worker> <lead> [<event> <from>]: the worker-entry row worker-records.py record writes.
wentry() {
  local from=""; [ -z "${4:-}" ] || from=",\"from_session\":\"$4\""
  st put --plan - --kind worker-entry --writer script --session "$2" --value "{\"worker_session\":\"$1\",\"name\":\"worker-execute-p1\",\"type\":\"execute\",\"plan\":\"$P\",\"lead_session\":\"$2\",\"spawned_by\":\"$2\",\"event\":\"${3:-spawned}\",\"cwd\":\"$T\"$from}"
}
succ() { st put --plan - --kind lead-succession --writer script --session "$1" --value "{\"session\":\"$1\",\"previous\":\"$2\"}"; }
# rule <session> <writer flag> <finding> <outcome> <reason> [<direction>] [<run>]: a run-ruling row stamped with <session>.
rule() {
  local dir=""; [ -z "${6:-}" ] || dir=",\"direction\":\"$6\""
  CLAUDE_CODE_SESSION_ID="$1" st put --plan "$P" --kind run-ruling $2 --value "{\"run_id\":\"${7:-run-1}\",\"finding\":\"$3\",\"outcome\":\"$4\",\"reason\":\"$5\"$dir}"
}
# read_ <session> [args]: the read as the calling session.
read_() { local me=$1; shift; writenote; run env CLAUDE_CODE_SESSION_ID="$me" python3 -I "$RR" read --note "$NOTE" --plan "$P" --run run-1 "$@"; }
# threads_ <session> <repo name> [args]: the thread rulings read as the calling session.
threads_() { local me=$1 repo=$2; shift 2; writenote; run env CLAUDE_CODE_SESSION_ID="$me" python3 -I "$RR" threads --note "$NOTE" --plan "$P" --repo "$repo" "$@"; }
# trule <session> <writer flag> <repo name> <id> <outcome> <reason> [<direction>]: a ship-thread run-ruling row for one review thread.
trule() { rule "$1" "$2" "thread:$3:$4" "$5" "$6" "${7:-}" ship-thread; }
has() { grep -qxF -- "$1" <<<"$OUT"; }
line_ok() { if has "$2"; then ok "$1"; else no "$1" "$(printf '%s' "$OUT" | tr '\n' '|')"; fi; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
S="$(echo "$L" | cut -c1-8)"

if suite_case main; then

# Refusals
case_; wentry "$W" "$L"; rule "$W" "--writer script" "$K1" did-not-matter "fine"
read_ "$W"; line_ok "own-session: a script row stamped with the executing session settles nothing" "OPEN${TAB}$K1${TAB}own-session"
case_; wentry "$W" "$L"; rule "$W" --by-user "$K1" did-not-matter "fine"
read_ "$W"; line_ok "own-session: a person row stamped with the executing session in a worker settles nothing" "OPEN${TAB}$K1${TAB}own-session"
case_; wentry "$W" "$L"; rule "$X" "--writer script" "$K1" did-not-matter "fine"
read_ "$W"; line_ok "not-on-lead-chain: a row from a session off the lead chain settles nothing" "OPEN${TAB}$K1${TAB}not-on-lead-chain"
case_; wentry "$W" "$L"; wentry "$W2" "$L"; succ "$W2" "$L"; rule "$W2" "--writer script" "$K1" for-the-pr "real" "rewrite the guard"
read_ "$W"; line_ok "worker-on-lead-chain: a sibling worker that links itself to the lead settles nothing" "OPEN${TAB}$K1${TAB}worker-on-lead-chain"
case_; wentry "$W" "$L"; wentry "$W2" "$L"; succ "$L2" "$W2"; succ "$W2" "$L"; rule "$L2" "--writer script" "$K1" did-not-matter "fine"
read_ "$W"; line_ok "worker-on-lead-chain: a chain to the lead through a worker session settles nothing" "OPEN${TAB}$K1${TAB}worker-on-lead-chain"
case_; rule "$L" "--writer script" "$K1" did-not-matter "fine"; rule "$L" "--writer script" "$K2" intentional "by design"
read_ "$W"
{ has "OPEN${TAB}$K1${TAB}worker-record-missing" && has "OPEN${TAB}$K2${TAB}worker-record-missing"; } \
  && ok "worker-record-missing: every lead row settles nothing on a worker note with no worker record" || no "worker-record-missing lead rows" "$OUT"
case_; SESS="$(entry "$L" lead-p1 'execute-flow adjudicating: 2 findings')"; rule "$X" "--writer script" "$K1" did-not-matter "fine"
read_ "$L"; line_ok "not-person: a script row in a session that is not a worker settles nothing" "OPEN${TAB}$K1${TAB}not-person"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" for-the-pr "real" "use x]: then y"
read_ "$W"; line_ok "direction-malformed: a for-the-pr direction holding ]: settles nothing" "OPEN${TAB}$K1${TAB}direction-malformed"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" for-the-pr "real" "$(printf '%01001d' 0)"
read_ "$W"; line_ok "direction-malformed: a for-the-pr direction over 1000 characters settles nothing" "OPEN${TAB}$K1${TAB}direction-malformed"
case_; wentry "$W" "$L"; D1000="$(printf '%01000d' 0)"; rule "$L" "--writer script" "$K1" for-the-pr "real" "$D1000"
read_ "$W"; line_ok "direction: a for-the-pr direction of exactly 1000 characters settles" "SETTLED${TAB}$K1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}$D1000"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "see x [nit"
read_ "$W"; line_ok "reason-malformed: a reason holding a space and [ settles nothing" "OPEN${TAB}$K1${TAB}reason-malformed"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" intentional "see x]: y"
read_ "$W"; line_ok "reason-malformed: a reason holding ]: settles nothing" "OPEN${TAB}$K1${TAB}reason-malformed"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "fine"
CLAUDE_CODE_SESSION_ID="$L" st withdraw --plan "$P" --kind run-ruling --key run-1 --key "$K1" --reason "ruled in error" --writer script
read_ "$W"; line_ok "a withdrawn latest row means no ruling" "OPEN${TAB}$K1${TAB}no-ruling"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "fine" "" run-2
read_ "$W"
{ has "OPEN${TAB}$K1${TAB}no-ruling" && ! grep -q '^UNUSED' <<<"$OUT"; } && ok "a row for another run id is not read" || no "another run id" "$OUT"
case_; CHANGES="$(held "api: $K1")"; wentry "$W" "$L"; rule "$L" "--writer script" "web: $K1" did-not-matter "fine"
read_ "$W"
{ has "OPEN${TAB}api: $K1${TAB}no-ruling" && has "UNUSED${TAB}web: $K1"; } \
  && ok "a ruling for a root-prefixed finding that names another repo settles nothing and prints UNUSED" || no "root prefix" "$OUT"
case_; SESS="$SESS"$'\n'"$(entry "$L" lead-p1 'execute-flow blocked: the fix stage died')"; wentry "$W" "$L"; fo execute-blocked
read_ "$W"; code_ok "a run whose latest flow outcome is execute-blocked prints REFUSED_BLOCKED" REFUSED_BLOCKED
case_; SESS="$(entry "$W" worker-execute-p1 'seat-run blocked: step 3 failed')"; wentry "$W" "$L"; fo seat-blocked
read_ "$W"; code_ok "a run whose latest flow outcome is seat-blocked prints REFUSED_BLOCKED" REFUSED_BLOCKED
case_; SESS="$SESS"$'\n'"$(entry "$L" lead-p1 'execute-flow blocked: the fix stage died')"; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "fine"
read_ "$W"; line_ok "a blocked last summary with an execute-adjudicating fact reads rulings" "SETTLED${TAB}$K1${TAB}did-not-matter${TAB}script${TAB}$S${TAB}fine"
case_; export TOOLKIT_STATE_DIR="$C/no-facts"; wentry "$W" "$L"
read_ "$W"; code_ok "a plan with no flow-outcome fact on this machine prints NO_OUTCOME" NO_OUTCOME
case $STATUS in *"another machine"*) ok "the NO_OUTCOME detail names the other machine" ;; *) no "the NO_OUTCOME detail names the other machine" "$STATUS" ;; esac
case_; fo execute-finished; CHANGES="$CHANGES"$'\n'"- Finding for the PR: $K2 [important, score 0.7, final 0.7] (ruled by $S): move it"
SESS="$SESS"$'\n'"$(entry "$X" ship-p1 'ship rulings read')"; rule "$X" --by-user "$K1" did-not-matter "the user said so"
read_ "$X"
{ has "SETTLED${TAB}$K1${TAB}did-not-matter${TAB}person${TAB}33333333${TAB}the user said so" && has "RULINGS 1 0"; } \
  && ok "a ship session found by its own ship rulings read entry reads RULINGS with its person row settled" || no "ship resume entry" "$OUT"
case_; CHANGES="Fix rounds used: 1"
read_ "$W"; code_ok "a note with no open Finding held: line prints NO_HELD" NO_HELD
case_; writenote; run env -u CLAUDE_CODE_SESSION_ID python3 -I "$RR" read --note "$NOTE" --plan "$P" --run run-1
code_ok "a missing CLAUDE_CODE_SESSION_ID prints ENV" ENV
case_; run env CLAUDE_CODE_SESSION_ID="$W" python3 -I "$RR" read --note "$C/absent.md" --plan "$P" --run run-1
code_ok "an unreadable note prints NOTE_UNREADABLE" NOTE_UNREADABLE
case_; printf '# no frontmatter\n' > "$C/bare.md"; run env CLAUDE_CODE_SESSION_ID="$W" python3 -I "$RR" read --note "$C/bare.md" --plan "$P" --run run-1
code_ok "a note with no frontmatter block prints NOTE_UNREADABLE" NOTE_UNREADABLE
case_; wentry "$W" "$L"; succ "$L2" "$X"; succ "$X" "$L2"; rule "$L2" "--writer script" "$K1" did-not-matter "fine"
read_ "$W"; code_ok "a lead chain that loops prints CHAIN_BROKEN" CHAIN_BROKEN
case_; mkdir -p "$TOOLKIT_STATE_DIR"; printf 'not a database at all, only text\n' > "$TOOLKIT_STATE_DIR/state.db"
read_ "$W"; code_ok "an unreadable state file prints STATE_UNREADABLE" STATE_UNREADABLE
case_; writenote; run env CLAUDE_CODE_SESSION_ID="$W" python3 -I "$RR" read --note "$NOTE" --plan "$P"
code_ok "a read with no --run prints USAGE" USAGE
case_; writenote; run env CLAUDE_CODE_SESSION_ID="$W" python3 -I "$RR" read --note "$NOTE" --plan "$P" --run run-1 --writer script
code_ok "an unknown option prints USAGE" USAGE
case_; CHANGES="$CHANGES"$'\n'"- Validation step held: 3. Run the suite (fails on the base too)"; wentry "$W" "$L"
rule "$L" "--writer script" "3. Run the suite" did-not-matter "fine"
read_ "$W"
{ has "UNUSED${TAB}3. Run the suite" && has "RULINGS 0 2"; } && ok "a row naming a held Validation Step's first line settles nothing and prints UNUSED" || no "validation step row" "$OUT"

# Accepting cases
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "guarded upstream"
read_ "$W"; line_ok "a lead script row settles its held finding" "SETTLED${TAB}$K1${TAB}did-not-matter${TAB}script${TAB}$S${TAB}guarded upstream"
code_ok "a read that settles prints RULINGS" RULINGS
line_ok "the status line counts settled and open held findings" "RULINGS 1 1"
case_; wentry "$W" "$L"; succ "$L2" "$L"; rule "$L2" "--writer script" "$K1" intentional "by design"
read_ "$W"; line_ok "a row from a later session on the lead chain settles" "SETTLED${TAB}$K1${TAB}intentional${TAB}script${TAB}22222222${TAB}by design"
case_; wentry "$W" "$L"; rule "$L" --by-user "$K1" did-not-matter "the user said so"
read_ "$W"; line_ok "a person row the lead wrote on the user's words settles" "SETTLED${TAB}$K1${TAB}did-not-matter${TAB}person${TAB}$S${TAB}the user said so"
case_; SESS="$(entry "$L" lead-p1 'execute-flow adjudicating: 2 findings')"; rule "$X" --by-user "$K1" intentional "by design"
read_ "$L"; line_ok "other-session: a person row from another session settles nothing in a session that is not a worker with its own entry" "OPEN${TAB}$K1${TAB}other-session"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "first"; rule "$L" "--writer script" "$K1" intentional "second"
read_ "$W"; line_ok "the latest of two rows for one finding settles" "SETTLED${TAB}$K1${TAB}intentional${TAB}script${TAB}$S${TAB}second"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" for-the-pr "real" "move the check into the guard"
read_ "$W"; line_ok "a for-the-pr row prints its direction" "SETTLED${TAB}$K1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}move the check into the guard"
case_; CHANGES="$CHANGES"$'\n'"- Finding did not matter: $K1"; wentry "$W" "$L"; rule "$L" "--writer script" "$K2" did-not-matter "fine"
read_ "$W"
{ ! grep -q "^[A-Z]*${TAB}$K1${TAB}" <<<"$OUT" && has "RULINGS 1 0"; } && ok "a held finding settled on the note is not offered again" || no "settled held" "$OUT"
case_
read_ "$W"
{ has "OPEN${TAB}$K1${TAB}no-ruling" && has "OPEN${TAB}$K2${TAB}no-ruling" && has "RULINGS 0 2"; } \
  && ok "a state file with no run-ruling row leaves every held finding open with reason no-ruling" || no "no ruling rows" "$OUT"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "fine"
read_ "$W" --format json
printf '%s' "$OUT" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); r=d["records"]; sys.exit(0 if d["outcome"]=="RULINGS" and r[0]["row"]=="settled" and r[1]=={"row":"open","key":"src/b.sh: gap","reason":"no-ruling"} else 1)' \
  && ok "--format json prints one object with the settled and open records" || no "json form" "$OUT"
run python3 -I "$RR" --outcomes
check_lines="$(printf '%s\n' "$OUT" | awk '{print $1 ":" $2}' | tr '\n' ' ')"
[ "$check_lines" = "read:RULINGS read:USAGE read:ENV read:NOTE_UNREADABLE read:REFUSED_BLOCKED read:NO_HELD read:STATE_UNREADABLE read:CHAIN_BROKEN read:NO_OUTCOME threads:RULINGS threads:USAGE threads:ENV threads:NOTE_UNREADABLE threads:REFUSED_BLOCKED threads:STATE_UNREADABLE threads:CHAIN_BROKEN threads:NO_OUTCOME threads:NO_RULINGS " ] \
  && ok "--outcomes lists every code of both subcommands" || no "--outcomes" "$OUT"

# Key cases
FPR="- Finding for the PR: $K1 [important, score 0.7, final 0.7] (ruled by $S): move the check into the guard"
case_; CHANGES="$CHANGES"$'\n'"$FPR"; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" for-the-pr "real" "move the check into the guard"
writenote; before="$(shasum -a 256 "$NOTE")"; rows_before="$(python3 -I "$STATE" get --plan "$P" --kind run-ruling --history | wc -l)"
read_ "$W" --key "$K1"
line_ok "--key on a held key section 8 settled for the PR, with a live lead for-the-pr row, prints SETTLED with its direction" \
  "SETTLED${TAB}$K1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}move the check into the guard"
{ [ "$before" = "$(shasum -a 256 "$NOTE")" ] && [ "$rows_before" = "$(python3 -I "$STATE" get --plan "$P" --kind run-ruling --history | wc -l)" ]; } \
  && ok "--key read writes nothing to the note or the state file" || no "--key writes" "changed"
case_; CHANGES="$CHANGES"$'\n'"$FPR"; wentry "$W" "$L"
read_ "$W" --key "$K1"; line_ok "--key on a Finding for the PR: line holding , ruled by with no run-ruling fact prints OPEN no-ruling" "OPEN${TAB}$K1${TAB}no-ruling"
case_; wentry "$W" "$L"
read_ "$W" --key "src/c.sh: other"; code_ok "--key on a key with no Finding held: line prints NO_HELD" NO_HELD
case_; CHANGES="$CHANGES"$'\n'"$FPR"; SESS="$SESS"$'\n'"$(entry "$W2" worker-ship-p1 'worker-ship-p1: in progress')"
wentry "$W2" "$L"; rule "$L" "--writer script" "$K1" for-the-pr "real" "move the check into the guard"
read_ "$W2" --key "$K1"; line_ok "--key from a ship worker that claimed its spawn placeholder entry prints SETTLED for a lead for-the-pr row" \
  "SETTLED${TAB}$K1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}move the check into the guard"
case_; CHANGES="$CHANGES"$'\n'"$FPR"; SESS="$SESS"$'\n'"  - date: 2026-12-18"$'\n'"    summary: \"worker-ship-p1: in progress\""$'\n'"    id:"$'\n'"    name: \"worker-ship-p1\""
wentry "$W2" "$L"; rule "$L" "--writer script" "$K1" for-the-pr "real" "move the check into the guard"
read_ "$W2" --key "$K1"; line_ok "--key from a ship worker whose spawn placeholder entry is unclaimed prints worker-record-missing" "OPEN${TAB}$K1${TAB}worker-record-missing"
case_; CHANGES="$CHANGES"$'\n'"$FPR"; SESS="$(entry "$L" lead-p1 'ship-flow in progress')"; rule "$X" --by-user "$K1" for-the-pr "real" "move the check into the guard"
read_ "$L" --key "$K1"
{ has "OPEN${TAB}$K1${TAB}other-session" && ! grep -qF "move the check into the guard" <<<"$OUT"; } \
  && ok "--key other-session: a for-the-pr person row from another session in a session that is not a worker prints OPEN with no direction" || no "--key other-session" "$OUT"
case_; CHANGES="$CHANGES"$'\n'"$FPR"; SESS="$(entry "$L" lead-p1 'ship-flow in progress')"; rule "$L" --by-user "$K1" for-the-pr "real" "move the check into the guard"
read_ "$L" --key "$K1"; line_ok "--key mode: a for-the-pr person row stamped with the calling session in a session that is not a worker prints SETTLED with its direction" \
  "SETTLED${TAB}$K1${TAB}for-the-pr${TAB}person${TAB}$S${TAB}move the check into the guard"

# Mode and wake cases
case_; SESS="$SESS"$'\n'"$(entry "$L" lead-p1 'lead closing step')"; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "fine"
read_ "$W"; line_ok "mode: a later lead entry after the worker's own entry keeps worker mode and the lead's script row settles" \
  "SETTLED${TAB}$K1${TAB}did-not-matter${TAB}script${TAB}$S${TAB}fine"
rule "$W" --by-user "$K2" did-not-matter "mine"
read_ "$W"; line_ok "mode: on that note the worker's own --by-user row prints own-session" "OPEN${TAB}$K2${TAB}own-session"
case_; SESS="$(entry "$W" execute-p1 'execute-flow adjudicating: 2 findings')"; wentry "$W" "$L"; rule "$W" --by-user "$K1" did-not-matter "fine"
read_ "$W"; line_ok "mode: a worker entry in the state file keeps worker mode when the note entry name lacks worker-, so the worker's own row prints own-session" "OPEN${TAB}$K1${TAB}own-session"
run env CLAUDE_CODE_SESSION_ID="$W" python3 -I "$STATE" withdraw --plan - --kind worker-entry --key "$W" --reason "removed" --writer script --session "$W"
case $STATUS in "REFUSED_WRITER "*) ok "withdraw: a worker's own script withdraw of its entry is refused" ;; *) no "withdraw: a worker's own script withdraw of its entry is refused" "$STATUS" ;; esac
read_ "$W"; line_ok "withdraw: after the refused withdraw the worker's own row still prints own-session" "OPEN${TAB}$K1${TAB}own-session"
case_; SESS="$(entry "$L" lead-p1 'execute-flow adjudicating: 2 findings')"; rule "$W" --by-user "$K1" did-not-matter "fine"
read_ "$W"; line_ok "mode: a row stamped with the calling session prints own-session in pending mode" "OPEN${TAB}$K1${TAB}own-session"
case_; SESS="$(entry "$L" lead-p1 'execute-flow adjudicating: 2 findings')"; rule "$L" --by-user "$K1" intentional "user typed it"
read_ "$L"; line_ok "mode: a person row stamped with the calling session settles in a session that is not a worker" \
  "SETTLED${TAB}$K1${TAB}intentional${TAB}person${TAB}$S${TAB}user typed it"
case_; SESS="$(entry "$L" lead-p1 'execute-flow adjudicating: 2 findings')"; rule "$L" "--writer script" "$K1" intentional "my reading"
read_ "$L"; line_ok "mode: a script row stamped with the calling session prints not-person in a session that is not a worker" "OPEN${TAB}$K1${TAB}not-person"
case_; wentry "$W" "$L"; rule "$L" "--writer script" "$K1" did-not-matter "fine"; rule "$L" "--writer script" "$K2" intentional "by design"
read_ "$W2"
{ has "OPEN${TAB}$K1${TAB}worker-record-missing" && has "OPEN${TAB}$K2${TAB}worker-record-missing"; } \
  && ok "woken: a new session id with no sessions entry and no record reads pending and prints worker-record-missing for each lead row" || no "woken pending" "$OUT"
case_; SESS="$SESS"$'\n'"$(entry "$W2" worker-execute-p1 'execute-flow adjudicating: 2 findings')"; wentry "$W" "$L"
rule "$L" "--writer script" "$K1" did-not-matter "fine"; rule "$L" "--writer script" "$K2" intentional "by design"
read_ "$W2"
{ has "OPEN${TAB}$K1${TAB}worker-record-missing" && has "OPEN${TAB}$K2${TAB}worker-record-missing"; } \
  && ok "woken: a new id with a worker- sessions entry and no record prints worker-record-missing for each lead row" || no "woken no record" "$OUT"
wentry "$W2" "$L" woken "$W"
read_ "$W2"; line_ok "woken: after a woken worker-entry row for the new id, as record --woken-from writes it, the lead's script row settles" \
  "SETTLED${TAB}$K1${TAB}did-not-matter${TAB}script${TAB}$S${TAB}fine"
case_; SESS="$(entry "$L" lead-p1 'execute-flow adjudicating: 2 findings')"; rule "$X" --by-user "$K1" intentional "by design"
read_ "$W"; line_ok "mode: a calling session with no sessions entry on a note with no worker- entry reads pending and prints worker-record-missing for a person row" \
  "OPEN${TAB}$K1${TAB}worker-record-missing"

# Thread cases
R=fixture-repo
case_; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 for-the-pr "real" "add a test for the empty input"
threads_ "$W" "$R"; line_ok "threads: a lead for-the-pr row on a thread of this repo prints SETTLED with its direction" \
  "SETTLED${TAB}thread:$R:T1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}add a test for the empty input"
case_; wentry "$W" "$L"; trule "$L" "--writer script" "$R" "T1/x" for-the-pr "real" "add a test"
threads_ "$W" "$R"; line_ok "threads: an id outside the thread id pattern prints id-malformed" "OPEN${TAB}thread:$R:T1/x${TAB}id-malformed"
case_; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 did-not-matter "fine"
threads_ "$W" "$R"; line_ok "threads: an outcome other than for-the-pr prints not-for-the-pr" "OPEN${TAB}thread:$R:T1${TAB}not-for-the-pr"
case_; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 for-the-pr "real" "use x]: then y"
threads_ "$W" "$R"; line_ok "threads: a direction holding ]: prints direction-malformed" "OPEN${TAB}thread:$R:T1${TAB}direction-malformed"
case_; wentry "$W" "$L"; trule "$W" "--writer script" "$R" T1 for-the-pr "real" "add a test"
threads_ "$W" "$R"; line_ok "threads: a worker's own row prints own-session" "OPEN${TAB}thread:$R:T1${TAB}own-session"
case_; wentry "$W" "$L"; succ "$L2" "$L"; trule "$L2" "--writer script" "$R" T1 for-the-pr "real" "add a test"
threads_ "$W" "$R"; line_ok "threads: a row from a later session on the lead chain prints SETTLED" \
  "SETTLED${TAB}thread:$R:T1${TAB}for-the-pr${TAB}script${TAB}22222222${TAB}add a test"
case_; SESS="$(entry "$L" lead-p1 'ship-flow in progress')"; trule "$X" --by-user "$R" T1 for-the-pr "real" "add a test"
threads_ "$L" "$R"; line_ok "threads: a person row from another session in a session that is not a worker prints other-session" "OPEN${TAB}thread:$R:T1${TAB}other-session"
case_; wentry "$W" "$L"; trule "$L" "--writer script" other-repo T1 for-the-pr "real" "add a test"
threads_ "$W" "$R"; code_ok "threads: a plan with thread rulings only for another repo prints NO_RULINGS" NO_RULINGS
case_; SESS="$SESS"$'\n'"$(entry "$L" lead-p1 'execute-flow blocked: the fix stage died')"; wentry "$W" "$L"; fo execute-blocked
trule "$L" "--writer script" "$R" T1 for-the-pr "real" "add a test"
threads_ "$W" "$R"; code_ok "threads: a run whose latest flow outcome is execute-blocked prints REFUSED_BLOCKED" REFUSED_BLOCKED
case_; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 for-the-pr "real" "add a test"
threads_ "$W" "acme:pay"; code_ok "threads: a --repo holding a colon prints USAGE" USAGE
case_; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 for-the-pr "real" "add a test"
read_ "$W"
{ ! grep -qF "thread:" <<<"$OUT" && has "RULINGS 0 2"; } && ok "threads: a ship-thread row is absent from a read of a run id of the same plan" || no "ship-thread row in read" "$OUT"
case_; CHANGES="$CHANGES"$'\n'"- Carried fix: abc1234 for src/a.py: Ruled thread T1"; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 for-the-pr "real" "add a test"
threads_ "$W" "$R"; line_ok "threads: a settled ruling whose id a one-repo Carried fix: line names prints done" "OPEN${TAB}thread:$R:T1${TAB}done"
case_; CHANGES="$CHANGES"$'\n'"- Carried fix: abc1234 for src/a.py: Ruled thread T2"; wentry "$W" "$L"; trule "$L" "--writer script" "$R" T1 for-the-pr "real" "add a test"
threads_ "$W" "$R"; line_ok "threads: a Carried fix: line naming another id leaves the ruling settled" \
  "SETTLED${TAB}thread:$R:T1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}add a test"
case_; CHANGES="$CHANGES"$'\n'"- acme/module-ship: Carried fix: abc1234 for src/a.py: Ruled thread T1"; wentry "$W" "$L"
trule "$L" "--writer script" acme/module-pay T1 for-the-pr "real" "add a test"
threads_ "$W" acme/module-pay --several; pay="$OUT"
threads_ "$W" acme/module-ship --several
{ grep -qxF "SETTLED${TAB}thread:acme/module-pay:T1${TAB}for-the-pr${TAB}script${TAB}$S${TAB}add a test" <<<"$pay" && [ "${STATUS%% *}" = NO_RULINGS ]; } \
  && ok "threads: on a several-repos note a ruling reaches only its own repo and another repo's Carried fix: line does not mark it done" || no "several repos" "$pay|$OUT"
case_; CHANGES="$CHANGES"$'\n'"- acme/module-pay: Carried fix: abc1234 for src/a.py: Ruled thread T1"; wentry "$W" "$L"
trule "$L" "--writer script" acme/module-pay T1 for-the-pr "real" "add a test"
threads_ "$W" acme/module-pay --several; line_ok "threads: on a several-repos note the repo's own Carried fix: line marks its ruling done" "OPEN${TAB}thread:acme/module-pay:T1${TAB}done"

fi

# Review cases

suite_end
