#!/usr/bin/env bash
# Behavior suite for run-files.py. Every case runs the script for real against a temp state folder, a temp HOME and temp scratchpads
# at <tmp>/<session id>/scratchpad, with CLAUDE_CODE_SESSION_ID set per call. Cases that need no repo runner run from $T, which is no checkout.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
RF="$TOOLKIT/scripts/run-files.py"
STATE="$TOOLKIT/scripts/state.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$RF"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID TOOLKIT_TEST_SEAMS GIT_DIR GIT_WORK_TREE
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/state" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR"

A=aaaaaaaa-1111-4111-8111-111111111111
B=bbbbbbbb-2222-4222-8222-222222222222
P=fixture-plan
SCRIPT="$TOOLKIT/workflows/execute-runner.js"
SID="$A"
cd "$T" || exit 3

N=0
# Starts a case: its own state folder and folder C.
case_() {
  N=$((N + 1)); C="$T/c$N"; mkdir -p "$C"
  export TOOLKIT_STATE_DIR="$C/state"
}
pad() { echo "$T/$1/scratchpad"; }
mkdir -p "$(pad "$A")" "$(pad "$B")"
rf() { run env CLAUDE_CODE_SESSION_ID="$SID" python3 -I "$RF" "$@"; }
# rec <family> <run id> [<script>] [more flags]: record from the current session's own scratchpad.
rec() {
  local fam=$1 id=$2 script=${3:-$SCRIPT}
  shift 2; [ $# -gt 0 ] && shift
  rf record --family "$fam" --plan "$P" --scratchpad "$(pad "$SID")" --run-id "$id" --script "$script" "$@"
}
show() { rf show --family "$1" --plan "$P"; }
facts() { python3 -I "$STATE" get --kind workflow-run --history --format json; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
line_ok() { if [ "$STATUS" = "$2" ] && want_code "${2%% *}"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
# refused <name> <code>: the status code and exit match and no fact was written.
refused() {
  if [ "${STATUS%% *}" = "$2" ] && want_code "$2" && grep -q '"records":\[\]' <<<"$(facts)"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi
}

if suite_case path; then

rf path --family plan-flow --plan "$P" --scratchpad "$(pad "$A")" --file args
line_ok "path: the plan flow's args file sits in the session's scratchpad" "PATH $(pad "$A")/plan-flow-$P.args.json"
rf path --family seat --plan "$P" --scratchpad "$(pad "$A")" --file return
line_ok "path: the seat run's return file sits in the session's scratchpad" "PATH $(pad "$A")/seat-run-$P.return"
rf path --family plan-flow --plan "$P" --scratchpad "$(pad "$A")" --file result
line_ok "path: the plan flow's result file sits in the session's scratchpad" "PATH $(pad "$A")/plan-flow-$P.result.json"
rf path --family execute --plan "$P" --scratchpad "$(pad "$A")" --file args
code_ok "path: execute has no args file" REFUSED_VALUE
rf path --family plan-flow --plan "$P" --scratchpad "$(pad "$B")" --file args
code_ok "path: a scratchpad whose parent folder names another session is refused" REFUSED_SCRATCHPAD
mkdir -p "$T/$A/pad"
rf path --family plan-flow --plan "$P" --scratchpad "$T/$A/pad" --file args
code_ok "path: a folder not named scratchpad is refused" REFUSED_SCRATCHPAD

fi

if suite_case check; then

ARGS="$(pad "$A")/plan-flow-$P.args.json"
RET="$(pad "$A")/seat-run-$P.return"
BASE='"brief":"b","repoRoot":"/r","repoName":"r","planName":"p","recallHits":"none","knownEvidence":"k","approveIf":"a","maxRounds":2,"models":{"planner":{"model":"opus"}}'
chk_args() { printf '%s' "$1" > "$ARGS"; rf check --family plan-flow --plan "$P" --scratchpad "$(pad "$A")" --file args; }
chk_ret() { printf '%b' "$1" > "$RET"; rf check --family seat --plan "$P" --scratchpad "$(pad "$A")" --file return; }

chk_args "{$BASE}"
line_ok "check: an args file in the plan flow's shape passes and prints its sha256" "CHECKED $(shasum -a 256 "$ARGS" | awk '{print $1}')"
chk_args "{$BASE,\"skipDiscovery\":true}"
code_ok "check: an args file with skipDiscovery and no grill passes" CHECKED
chk_args "{$BASE,\"grill\":\"Agreed in the grill: one\"}"
code_ok "check: an args file with grill passes" CHECKED
chk_args '{"brief":"b","repoRoot":"/r","repoName":"r","recallHits":"none","models":{"planner":{"model":"opus"}}}'
code_ok "check: an args file without planName is a bad file" BAD_FILE
chk_args "{$BASE,\"nope\":1}"
code_ok "check: an args file with a key outside the plan flow's args is a bad file" BAD_FILE
chk_args '{"brief":"b","repoRoot":"","repoName":"r","planName":"p","recallHits":"none","models":{"planner":{"model":"opus"}}}'
code_ok "check: an args file with an empty repoRoot is a bad file" BAD_FILE
chk_args '{"brief":"b","repoRoot":"/r","repoName":"r","planName":"p","recallHits":"none","models":["opus"]}'
code_ok "check: an args file whose models is a list is a bad file" BAD_FILE
chk_args '[]'
code_ok "check: an args file that holds a JSON list is a bad file" BAD_FILE
rm -f "$ARGS"
rf check --family plan-flow --plan "$P" --scratchpad "$(pad "$A")" --file args
line_ok "check: a missing args file is no file" "NO_FILE $ARGS"

RES="$(pad "$A")/plan-flow-$P.result.json"
chk_res() { printf '%s' "$1" > "$RES"; rf check --family plan-flow --plan "$P" --scratchpad "$(pad "$A")" --file result; }
chk_res '{"planName":"p","result":{"plan":"p"}}'
line_ok "check: a result file with a string planName and an object result passes and prints its sha256" "CHECKED $(shasum -a 256 "$RES" | awk '{print $1}')"
chk_res '{"planName":"p","result":"text"}'
code_ok "check: a result file whose result is not an object is a bad file" BAD_FILE
chk_res '{"result":{}}'
code_ok "check: a result file with no planName is a bad file" BAD_FILE
chk_res 'not json'
code_ok "check: a result file that is not JSON is a bad file" BAD_FILE
rm -f "$RES"

chk_ret "$T\n"
line_ok "check: a return file naming an existing directory passes and prints its sha256" "CHECKED $(shasum -a 256 "$RET" | awk '{print $1}')"
chk_ret "relative/dir\n"
code_ok "check: a return file with a relative path is a bad file" BAD_FILE
chk_ret "$T\n$T\n"
code_ok "check: a return file with two lines is a bad file" BAD_FILE
chk_ret "$T/missing\n"
code_ok "check: a return file naming a missing directory is a bad file" BAD_FILE
rm -f "$RET"; mkdir "$RET"
rf check --family seat --plan "$P" --scratchpad "$(pad "$A")" --file return
code_ok "check: a return file path that is a directory and cannot be read is ENV" ENV
rmdir "$RET"

fi

if suite_case record; then

case_; rec execute r1; show execute
line_ok "record: show prints the recorded run id, session and script" "RUN r1 $A - $SCRIPT"
case_; rec execute r1; rec execute r2; show execute
line_ok "record: a second record for the same family replaces the first in show" "RUN r2 $A - $SCRIPT"
case_; rec execute r1; show execute; BEFORE="$STATUS"; rec seat s1; show execute
line_ok "record: a seat record leaves the execute fact as it was" "$BEFORE"
case_; rec execute r1 toolkit:execute-runner; show execute
line_ok "record: a name launch stores the workflow name as the script" "RUN r1 $A - toolkit:execute-runner"
case_; rec plan-flow r1 toolkit:plan-builder
code_ok "record: a plan flow name launch is recorded" RECORDED
case_; rec execute r1 'toolkit:../x'
refused "record: a workflow name must be the family's runner name" REFUSED_SCRIPT
case_; rec execute r1 toolkit:Execute-runner
refused "record: a workflow name must match the runner name's case" REFUSED_SCRIPT
case_; rec execute 'r 1'
refused "record: a run id with a space is refused" REFUSED_VALUE
case_; rec execute r1 "$T/missing.js"
refused "record: a script path must name an existing file" REFUSED_SCRIPT
case_; rec execute r1 execute-runner.js
refused "record: a script path must be absolute" REFUSED_SCRIPT
case_; rec execute r1 "$(printf 'toolkit:execute-runner\nx')"
refused "record: a script value must be one line" REFUSED_VALUE
case_; : > "$C/runner.js"; rec execute r1 "$C/runner.js"
refused "record: a script file must be the family's runner" REFUSED_SCRIPT
case_; mkdir -p "$C/elsewhere"; cp "$SCRIPT" "$C/elsewhere/execute-runner.js"; rec execute r1 "$C/elsewhere/execute-runner.js"
refused "record: a runner file must sit in the plugin root, the repo or the caller's scratchpad" REFUSED_SCRIPT
case_; cp "$SCRIPT" "$C/execute-runner.js"; ln -sf "$C/execute-runner.js" "$(pad "$A")/execute-runner.js"; rec execute r1 "$(pad "$A")/execute-runner.js"
refused "record: a scratchpad runner must sit in the scratchpad once its links are resolved" REFUSED_SCRIPT
rm -f "$(pad "$A")/execute-runner.js"
case_; { cat "$SCRIPT"; printf ' '; } > "$(pad "$A")/execute-runner.js"; rec execute r1 "$(pad "$A")/execute-runner.js"
refused "record: a scratchpad runner must hold the plugin-root runner's bytes" REFUSED_SCRIPT
rm -f "$(pad "$A")/execute-runner.js"
case_; LS="$C/repo$(printf '\342\200\250')x"; mkdir -p "$LS/plugins/toolkit/workflows"; git init -q "$LS"; cp "$SCRIPT" "$LS/plugins/toolkit/workflows/execute-runner.js"
cd "$LS" || exit 3; rec execute r1 "$LS/plugins/toolkit/workflows/execute-runner.js"; cd "$T" || exit 3
refused "record: a script path must be one line" REFUSED_SCRIPT
case_; rec execute r1 "$TOOLKIT/scripts/../workflows/execute-runner.js"
refused "record: a script path must be in normal form with no . or .. segment" REFUSED_SCRIPT
case_; rec seat s1 replay
refused "record: replay is accepted for the execute family only" REFUSED_SCRIPT
case_; rec execute r1 toolkit:plan-builder
refused "record: an execute run must name the execute runner, not the plan builder" REFUSED_SCRIPT
case_; rec execute r1 "$TOOLKIT/workflows/plan-builder.js"
refused "record: an execute run must launch the execute runner file, not the plan builder file" REFUSED_SCRIPT
case_; rec plan-flow r1 "$TOOLKIT/workflows/plan-builder.js"; show plan-flow
line_ok "record: a plan flow run accepts the plugin-root plan builder" "RUN r1 $A - $TOOLKIT/workflows/plan-builder.js"
case_; rec execute r1; show execute
line_ok "record: the plugin-root runner is accepted and shown" "RUN r1 $A - $SCRIPT"
case_; mkdir -p "$C/repo/plugins/toolkit/workflows" "$C/repo/sub"; git init -q "$C/repo"; : > "$C/repo/plugins/toolkit/workflows/execute-runner.js"
cd "$C/repo/sub" || exit 3; rec execute r1 "$C/repo/plugins/toolkit/workflows/execute-runner.js"; show execute; cd "$T" || exit 3
line_ok "record: the repo's own runner is accepted and shown from inside that repo" "RUN r1 $A - $C/repo/plugins/toolkit/workflows/execute-runner.js"
case_; mkdir -p "$C/repo/plugins/toolkit" "$C/other"; git init -q "$C/repo"; ln -s "$C/other" "$C/repo/plugins/toolkit/workflows"; : > "$C/other/execute-runner.js"
cd "$C/repo" || exit 3; rec execute r1 "$C/repo/plugins/toolkit/workflows/execute-runner.js"; cd "$T" || exit 3
refused "record: a repo runner must sit in the repo's own workflows folder, not one it links to" REFUSED_SCRIPT
case_; cp "$SCRIPT" "$(pad "$A")/execute-runner.js"; rec execute r1 "$(pad "$A")/execute-runner.js"; show execute
line_ok "record: a byte-identical runner copy in the caller's scratchpad is accepted and shown" "RUN r1 $A - $(pad "$A")/execute-runner.js"
rm -f "$(pad "$A")/execute-runner.js"
case_; rec execute r1 replay; show execute
line_ok "record: replay is accepted for execute and shown as it is" "RUN r1 $A - replay"
case_; cp "$SCRIPT" "$(pad "$A")/execute-runner.js"; rec execute r1 "$(pad "$A")/execute-runner.js"; printf ' ' >> "$(pad "$A")/execute-runner.js"; show execute
if [[ "$STATUS" == "STALE_SCRIPT r1 $A - "* ]] && want_code STALE_SCRIPT && [[ "$STATUS" != *"$(pad "$A")"* ]]; then
  ok "show: a scratchpad runner changed after record is stale and its path is not printed"
else no "show: a scratchpad runner changed after record" "$STATUS (exit $CODE)"; fi
rf show --family execute --plan "$P" --format json
check_json="$(python3 -I -c 'import json, sys
o = json.loads(sys.argv[1]); r = o["records"][0]
print(o["outcome"], r["run_id"], r["session"], "script" in r)' "$OUT")"
if [ "$check_json" = "STALE_SCRIPT r1 $A False" ]; then ok "show: --format json for a stale script carries the run id and no script"; else no "show: --format json for a stale script" "$check_json | $OUT"; fi
rm -f "$(pad "$A")/execute-runner.js"
case_; cp "$SCRIPT" "$(pad "$A")/execute-runner.js"; rec execute r1 "$(pad "$A")/execute-runner.js"; rm -f "$(pad "$A")/execute-runner.js"; show execute
code_ok "show: a runner removed after record is stale" STALE_SCRIPT
case_; rec execute r1 "$SCRIPT" --note-sha "$(printf '%063d' 0)"
refused "record: a note sha of 63 characters is refused" REFUSED_VALUE
NSHA="$(printf '%064d' 0 | tr 0 a)"
case_; rec execute r1 "$SCRIPT" --note-sha "$NSHA"; show execute
line_ok "record: show prints the recorded note sha" "RUN r1 $A $NSHA $SCRIPT"
rf show --family execute --plan "$P" --format json
check_json="$(python3 -I -c 'import json, sys
o = json.loads(sys.argv[1]); r = o["records"][0]
print(o["outcome"], r["run_id"], r["session"], r["note_sha"], r["script"], isinstance(r["id"], int), bool(r["at"]))' "$OUT")"
if [ "$check_json" = "RUN r1 $A $NSHA $SCRIPT True True" ]; then ok "record: show --format json prints the run's fields with its row id and at"; else no "record: show --format json" "$check_json | $OUT"; fi
case_; SID="$A"; rf record --family execute --plan "$P" --scratchpad "$(pad "$B")" --run-id r1 --script "$SCRIPT"
refused "record: a scratchpad whose parent folder names another session is refused" REFUSED_SCRATCHPAD
case_; mkdir -p "$C/link/$A"; ln -s "$(pad "$B")" "$C/link/$A/scratchpad"
rf record --family execute --plan "$P" --scratchpad "$C/link/$A/scratchpad" --run-id r1 --script "$SCRIPT"
refused "record: a scratchpad named for this session that links to another session's scratchpad is refused" REFUSED_SCRATCHPAD

fi

if suite_case clear; then

case_; rec execute r1; rf clear --family execute --plan "$P" --scratchpad "$(pad "$A")"; show execute
code_ok "clear: show prints no run after a clear" NO_RUN
case_; rf clear --family execute --plan "$P" --scratchpad "$(pad "$A")"
code_ok "clear: a clear with no fact prints no run" NO_RUN
case_; rec execute r1; rf clear --family execute --plan "$P" --scratchpad "$(pad "$B")"
code_ok "clear: a scratchpad whose parent folder names another session is refused" REFUSED_SCRATCHPAD
show execute
line_ok "clear: that refusal leaves the fact in place" "RUN r1 $A - $SCRIPT"

fi

if suite_case fresh-session; then

case_; SID="$A"; rec execute r1; SID="$B"; show execute; SID="$A"
line_ok "fresh-session: another session's show prints the first session's run and session id" "RUN r1 $A - $SCRIPT"

fi

if suite_case several-repos; then

case_; several_repos_fixture "$C" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }
cd "$SR_PROJECTS" || exit 3
P="$SR_PLAN"
rec execute r1; show execute; cd "$T" || exit 3
OUTF="$(facts)"
if [ "$STATUS" = "RUN r1 $A - $SCRIPT" ] && grep -qF '"repo":""' <<<"$OUTF"; then
  ok "several-repos: record and show from a projects root that is no checkout store the fact with an empty repo"
else no "several-repos: record and show from a projects root" "$STATUS | $OUTF"; fi
case_; mkdir -p "$SR_PROJECTS/$SR_REPO1/plugins/toolkit/workflows"; cp "$SCRIPT" "$SR_PROJECTS/$SR_REPO1/plugins/toolkit/workflows/execute-runner.js"
cd "$SR_PROJECTS" || exit 3; rec execute r1 "$SR_PROJECTS/$SR_REPO1/plugins/toolkit/workflows/execute-runner.js"; cd "$T" || exit 3
refused "several-repos: a projects root above two repos takes no repo runner from either repo" REFUSED_SCRIPT
P=fixture-plan

fi

if suite_case outcomes; then

OUTC="$(python3 -I "$RF" --outcomes)"
if grep -qx 'path REFUSED_SCRATCHPAD 11' <<<"$OUTC" && grep -qx 'check NO_FILE 13' <<<"$OUTC" && grep -qx 'record BUSY 14' <<<"$OUTC" \
  && grep -qx 'clear CLEARED 0' <<<"$OUTC" && grep -qx 'show RUN 0' <<<"$OUTC" && ! grep -qx 'show REFUSED_SCRATCHPAD 11' <<<"$OUTC" \
  && grep -qx 'record REFUSED_SCRIPT 19' <<<"$OUTC" && grep -qx 'show STALE_SCRIPT 20' <<<"$OUTC"; then
  ok "outcomes: --outcomes lists each subcommand's own codes"
else no "outcomes: --outcomes lists each subcommand's own codes" "$OUTC"; fi
run python3 -I "$RF" --outcomes nope
code_ok "outcomes: --outcomes with an unknown subcommand is usage" USAGE

fi

suite_end
