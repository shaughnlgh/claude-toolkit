#!/usr/bin/env bash
# Behavior suite for ship-wait.py. Every case runs the script for real on result and launch fixtures and plugin root folders under mktemp -d.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
SW="$TOOLKIT/scripts/ship-wait.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
SUITE_SCRIPT="$SW"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"

H=1111111111111111111111111111111111111111
H2=2222222222222222222222222222222222222222
H3=3333333333333333333333333333333333333333
M=4444444444444444444444444444444444444444
S64=5555555555555555555555555555555555555555555555555555555555555555
S65=${S64}5
export H H2 H3 M S64 S65
PR1="$T/root-one" PR2="$T/root-two" LR="$T/launch-root" EMPTY="$T/empty-root"
for r in "$PR1" "$PR2" "$LR"; do mkdir -p "$r/scripts" && : > "$r/scripts/watch-mr.sh"; done
mkdir -p "$EMPTY"

BASE_R='def one($c): .blocked = ["a sentence"] | .blockedCodes = [$c]; {"blocked":[],"blockedCodes":[],"incomplete":[],"handoff":null,"headSha":$h,"mr":{"url":"https://github.com/acme/widgets/pull/7","number":7},"pipeline":null,"threads":null,"reviewShas":[$h],"mergeReasonCodes":[],"merged":null}'
BASE_L='{"host":"github","remotePath":"acme/widgets","pluginRoot":$lr,"defaultBranch":"main"}'
# mkres <jq update>: prints the path of a fresh result file, the base result with the update applied. Each call runs in a subshell, so mktemp names the file.
mkres() { local f; f="$(mktemp "$T/result.XXXXXX")" && jq -n --arg h "$H" "$BASE_R | $1" > "$f" && printf '%s' "$f"; }
# mklaunch <jq update>: prints the path of a fresh launch file.
mklaunch() { local f; f="$(mktemp "$T/launch.XXXXXX")" && jq -n --arg lr "$LR" "$BASE_L | $1" > "$f" && printf '%s' "$f"; }
L0="$(mklaunch .)"
W="bash $PR1/scripts/watch-mr.sh github acme/widgets 7"

# dec <result> <launch> <count> [args]: decide in JSON with the first plugin root unless the args give another.
dec() { local r=$1 l=$2 c=$3; shift 3; [ $# -gt 0 ] || set -- --plugin-root "$PR1"; run python3 -I "$SW" decide --result "$r" --launch "$l" --count "$c" --format json "$@"; }
aft() { run python3 -I "$SW" after --mode "$1" --exit "$2" --status "$3" --launch "${4:-$L0}" --format json; }
bud() { run python3 -I "$SW" budgets --format json "$@"; }
jf() { printf '%s' "$OUT" | jq -r "$1"; }
# is <name> <outcome> [<jq filter> <expected>]: passes when the exit and the outcome match the code and the filter prints the expected value.
is() {
  local name=$1 want=$2 got
  suite_case "$name" || return 0
  if ! want_code "$want" || [ "$(jf .outcome)" != "$want" ]; then no "$name" "exit $CODE: $OUT"; return; fi
  if [ $# -ge 4 ]; then
    got="$(jf "$3")"
    [ "$got" = "$4" ] || { no "$name" "$3 printed $got, wanted $4"; return; }
  fi
  ok "$name"
}

# --outcomes
run python3 -I "$SW" --outcomes
if [ "$CODE" = 0 ] && grep -qxF 'decide WAIT 0' <<<"$OUT" && grep -qxF 'after STOP_MISMATCH 13' <<<"$OUT" && grep -qxF 'budgets ENV_OLD 17' <<<"$OUT"; then ok "outcomes: lists each subcommand's codes"; else no "outcomes: lists each subcommand's codes" "$OUT"; fi

# decide: each wait code and its command form.
dec "$(mkres 'one("pipeline-pending")')" "$L0" 0
is "decide: pipeline-pending waits in mode pipeline on the head" WAIT .command "$W pipeline --sha $H --bound 180"
L="$(mklaunch '.noCiConfig = true | .reviewStatuses = ["ci/build", "lint check"]')"
dec "$(mkres 'one("pipeline-pending") | .pipeline = {"sha": env.H2, "pipelineId": 42, "rounds": 0}')" "$L" 0
is "decide: pipeline wait takes pipeline.sha, --none 2 under noCiConfig, --pipeline and one --review-status per name" WAIT .command "$W pipeline --sha $H2 --bound 180 --none 2 --pipeline 42 --review-status ci/build --review-status 'lint check'"
L="$(mklaunch '.botAuthors = ["review-bot[bot]"] | .botLogins = ["other-bot[bot]"]')"
dec "$(mkres 'one("bot-review-missing")')" "$L" 1
is "decide: bot-review-missing waits in mode threads with one --bot per botAuthors entry only" WAIT .command "$W threads --sha $H --bound 180 --bot 'review-bot[bot]'"
L="$(mklaunch '.botAuthors = ["a-bot[bot]", "b-bot[bot]"] | .botLogins = ["b-bot[bot]", "c-bot[bot]"]')"
dec "$(mkres 'one("bot-review-in-progress")')" "$L" 2
is "decide: bot-review-in-progress waits in mode review with each botAuthors then botLogins login once" WAIT .command "$W review --sha $H --bound 180 --bot 'a-bot[bot]' --bot 'b-bot[bot]' --bot 'c-bot[bot]'"
L="$(mklaunch '.reviewBot = "codex-bot[bot]" | .reviewer = "jo-reviewer"')"
dec "$(mkres 'one("requested-review-pending")')" "$L" 0
is "decide: requested-review-pending with no earlier review sha waits on reviewBot with --requested and no --also-sha" WAIT .command "$W review --sha $H --bound 180 --bot 'codex-bot[bot]' --requested"
dec "$(mkres 'one("requested-review-pending") | .reviewShas = [env.H2, $h, env.H3]')" "$L" 0
is "decide: requested wait passes one --also-sha per earlier review sha" WAIT .command "$W review --sha $H --bound 180 --bot 'codex-bot[bot]' --requested --also-sha $H2 --also-sha $H3"
dec "$(mkres 'one("requested-review-pending") | .reviewShas = [env.H2, "XYZ not a sha", "ABCDEF1234"]')" "$L" 0
is "decide: requested wait drops a review sha that is not lowercase hex, as the runner does" WAIT .command "$W review --sha $H --bound 180 --bot 'codex-bot[bot]' --requested --also-sha $H2"
dec "$(mkres 'one("requested-review-pending") | .reviewShas = [env.S64, env.S65]')" "$L" 0
is "decide: requested wait passes a 64-character review sha and drops a 65-character one, as the runner and the watch do" WAIT .command "$W review --sha $H --bound 180 --bot 'codex-bot[bot]' --requested --also-sha $S64"
dec "$(mkres 'one("pipeline-pending")')" "$(mklaunch 'del(.host)')" 0
is "decide: a wait whose launch lacks the host gives a report naming host" REPORT .detail "the wait needs host, which the result and the launch lack"
L="$(mklaunch '.reviewer = "jo-reviewer"')"
dec "$(mkres 'one("requested-review-pending")')" "$L" 0
is "decide: requested wait falls back to the reviewer with no reviewBot" WAIT .command "$W review --sha $H --bound 180 --bot jo-reviewer --requested"
dec "$(mkres 'one("post-merge-pending") | .merged = {"sha": env.M, "kind": "merge"}')" "$L0" 0
is "decide: post-merge wait names the given --plugin-root, not the launch's pluginRoot, on the default branch" WAIT .command "$W post-merge --sha $M --branch main --bound 180 --none 2"
L="$(mklaunch '.baseBranch = "release-line"')"
dec "$(mkres 'one("post-merge-pending") | .merged = {"sha": env.M, "kind": "merge"}')" "$L" 0
is "decide: post-merge wait takes baseBranch before the default branch" WAIT .command "$W post-merge --sha $M --branch release-line --bound 180 --none 2"
run python3 -I "$SW" decide --result "$(mkres 'one("pipeline-pending")')" --launch "$L0" --count 0 --plugin-root "$PR1"
if [ "$CODE" = 0 ] && [ "$STATUS" = "WAIT pipeline-pending waits in mode pipeline" ] && [ "$(printf '%s\n' "$OUT" | sed -n 2p)" = "$W pipeline --sha $H --bound 180" ]; then ok "decide: the text form prints the status line, then the command"; else no "decide: the text form prints the status line, then the command" "$OUT"; fi

# decide: the read hold, the reports and the cap.
dec "$(mkres 'one("carried-read-pending")')" "$L0" 0
is "decide: carried-read-pending alone gives the read hold with no command" READ_HOLD '.command // "none"' none
dec "$(mkres 'one("unknown-code")')" "$L0" 0
is "decide: the result code unknown-code gives UNKNOWN_CODE" UNKNOWN_CODE
dec "$(mkres 'one("merge-refused") | .mergeReasonCodes = ["unknown-code"]')" "$L0" 0
is "decide: unknown-code in mergeReasonCodes gives UNKNOWN_CODE" UNKNOWN_CODE
dec "$(mkres 'one("requested-review-account-mismatch")')" "$L0" 0
is "decide: requested-review-account-mismatch gives a report" REPORT
dec "$(mkres 'one("pipeline-pending")')" "$L0" 3
is "decide: a wait at count 3 gives the cap" CAP '.command // "none"' none
dec "$(mkres 'one("carried-read-pending")')" "$L0" 3
is "decide: a read hold at count 3 gives the cap" CAP
dec "$(mkres '.blocked = ["a", "b"] | .blockedCodes = ["pipeline-pending", "threads-open"]')" "$L0" 0
is "decide: a wait code beside another code gives a report" REPORT
dec "$(mkres 'one("pipeline-pending") | .handoff = {"stage": "push:branch", "command": "git push"}')" "$L0" 0
is "decide: a wait code with a handoff gives a report" REPORT
dec "$(mkres '.blocked = ["a"] | .blockedCodes = ["agent-returned-nothing"] | .incomplete = ["threads:ruled:2"]')" "$L0" 0
is "decide: an incomplete label with a numbered stem is known and gives a report" REPORT
dec "$(mkres '.blocked = ["a"] | .blockedCodes = ["merge-refused"] | .mergeReasonCodes = ["review-not-landed", "review-account-mismatch"]')" "$L0" 0
is "decide: a refused merge gives a report that names its merge reason codes" REPORT .detail "codes merge-refused review-not-landed review-account-mismatch"
dec "$(mkres 'one("pipeline-pending") | .threads = {"fixed": [{"id": "PRRT_a1", "ruled": true}], "rounds": 1}')" "$L0" 0
is "decide: a ruled threads.fixed entry beside pipeline-pending gives a report with no command" REPORT '.command // "none"' none

# decide: fail closed.
dec "$(mkres 'del(.blocked)')" "$L0" 0
is "decide: a result with no blocked key gives CODES_MISSING" CODES_MISSING
dec "$(mkres 'del(.incomplete)')" "$L0" 0
is "decide: a result with no incomplete key gives CODES_MISSING" CODES_MISSING
dec "$(mkres 'del(.handoff)')" "$L0" 0
is "decide: a result with no handoff key gives CODES_MISSING" CODES_MISSING
dec "$(mkres '.blocked = ["a"] | del(.blockedCodes)')" "$L0" 0
is "decide: blocked entries with no blockedCodes give CODES_MISSING" CODES_MISSING
dec "$(mkres '.blocked = ["a", "b"] | .blockedCodes = ["pipeline-pending"]')" "$L0" 0
is "decide: lists of different length give LISTS_DIFFER" LISTS_DIFFER
dec "$(mkres 'one("pipeline-stalled")')" "$L0" 0
is "decide: a blockedCodes code not in CODES gives UNKNOWN_CODE" UNKNOWN_CODE
dec "$(mkres 'one("merge-refused") | .mergeReasonCodes = ["review-late"]')" "$L0" 0
is "decide: a mergeReasonCodes code not in CODES gives UNKNOWN_CODE" UNKNOWN_CODE
dec "$(mkres '.rulingsSkipped = [{"id": "PRRT_a1", "code": "ruling-lost"}]')" "$L0" 0
is "decide: a rulingsSkipped code not in CODES gives UNKNOWN_CODE" UNKNOWN_CODE
dec "$(mkres '.rulingsSkipped = [{"id": "PRRT_a1", "code": "ruling-malformed"}]')" "$L0" 0
is "decide: a known rulingsSkipped code on a run with no threads gives a report" REPORT
dec "$(mkres 'one("agent-returned-nothing") | .incomplete = ["threads:guess:1"]')" "$L0" 0
is "decide: an incomplete stem not in STAGE_LABELS gives UNKNOWN_LABEL" UNKNOWN_LABEL

# decide: the plugin root.
R="$(mkres 'one("post-merge-pending") | .merged = {"sha": env.M, "kind": "merge"}')"
run python3 -I "$SW" decide --result "$R" --launch "$L0" --count 0 --format json
is "decide: no --plugin-root gives USAGE" USAGE
dec "$R" "$L0" 0 --plugin-root "$EMPTY"
is "decide: a --plugin-root with no scripts/watch-mr.sh gives USAGE" USAGE

# after
aft post-merge 0 "GREEN $M"; is "after: post-merge GREEN relaunches for the release" RELAUNCH_RELEASE
aft post-merge 10 "RED $M"; is "after: post-merge RED relaunches for the release" RELAUNCH_RELEASE
aft post-merge 13 "NONE $M"; is "after: post-merge NONE relaunches for the release" RELAUNCH_RELEASE
aft post-merge 12 "BOUND $M"; is "after: post-merge BOUND stops the wait" STOP_WAIT
aft post-merge 14 "MOVED $M"; is "after: post-merge MOVED stops the wait" STOP_WAIT
aft pipeline 0 "GREEN $H"; is "after: GREEN relaunches to merge" RELAUNCH_MERGE
aft requested 0 "LANDED $H codex-bot[bot]"; is "after: LANDED relaunches to merge" RELAUNCH_MERGE
aft review 15 "QUIET $H"; is "after: QUIET relaunches to merge" RELAUNCH_MERGE
aft threads 16 "UNREVIEWED $H"; is "after: UNREVIEWED relaunches to merge" RELAUNCH_MERGE
aft pipeline 10 "RED $H"; is "after: RED relaunches to merge" RELAUNCH_MERGE
aft pipeline 13 "NONE $H"; is "after: NONE without noCiConfig stops the wait" STOP_WAIT
aft pipeline 13 "NONE $H" "$(mklaunch '.noCiConfig = true')"; is "after: NONE under noCiConfig relaunches to merge" RELAUNCH_MERGE
aft pipeline 11 "STUCK $H 12"; is "after: STUCK stops with the minutes from the status line" STOP_STUCK .minutes 12
aft requested 17 "MISMATCH $H codex-bot User"; is "after: exit 17 stops on the mismatch with the login and type" STOP_MISMATCH '"\(.login) \(.type)"' "codex-bot User"
aft pipeline 12 "BOUND $H"; is "after: BOUND stops the wait" STOP_WAIT
aft review 127 "bash: watch-mr.sh: command not found"; is "after: exit 127 stops the wait with the status line" STOP_WAIT .detail "watch exit 127: bash: watch-mr.sh: command not found"

# budgets
R1="$(mkres '.pipeline = {"rounds": 0} | .threads = {"fixed": [], "rounds": 1}')"
bud --first-launch "$L0" --result "$R1"
is "budgets: the default first launch value of 1 less no fix round, and 3 less one thread round" BUDGETS '"\(.maxFixRounds) \(.maxThreadRounds)"' "1 2"
F3="$(mklaunch '.maxFixRounds = 3')"
R2="$(mkres '.pipeline = {"rounds": 1} | .threads = {"fixed": [], "rounds": 2}')"
bud --first-launch "$F3" --result "$R2" --result "$R2"
is "budgets: the rounds of every result add up and the thread budget stops at 0" BUDGETS '"\(.maxFixRounds) \(.maxThreadRounds)"' "1 0"
R3="$(mkres '.pipeline = {"rounds": 2}')"
bud --first-launch "$L0" --result "$R3"
is "budgets: a fix budget spent past the first launch value stops at 0" BUDGETS .maxFixRounds 0
F2="$(mklaunch '.maxFixRounds = 2')"
bud --first-launch "$F2" --result "$(mkres '.pipeline = {"rounds": 1}')" --result "$(mkres '.pipeline = {"rounds": 0}')"
is "budgets: a first launch of 2 less results that spent 1 and 0 gives 1, with no later launch value read" BUDGETS .maxFixRounds 1
bud --first-launch "$L0" --result "$R1" --result "$(mkres '.blocked = ["a", "b"] | .blockedCodes = ["pipeline-pending"]')"
is "budgets: lists of different length in any result give LISTS_DIFFER" LISTS_DIFFER
bud --first-launch "$L0" --result "$(mkres 'del(.handoff)')"
is "budgets: a result with no handoff key gives CODES_MISSING" CODES_MISSING
bud --first-launch "$L0" --result "$(mkres 'one("pipeline-stalled")')"
is "budgets: a code not in CODES gives UNKNOWN_CODE" UNKNOWN_CODE
bud --first-launch "$L0" --result "$R1" --result "$(mkres 'one("unknown-code")')"
is "budgets: the result code unknown-code in any result gives UNKNOWN_CODE" UNKNOWN_CODE
bud --first-launch "$L0" --result "$(mkres 'one("agent-returned-nothing") | .incomplete = ["threads:guess"]')"
is "budgets: an incomplete stem not in STAGE_LABELS gives UNKNOWN_LABEL" UNKNOWN_LABEL

# several repos: each result's command carries its own repo's values and the given plugin root.
LA="$(mklaunch '.remotePath = "acme/widgets"')"
LB="$(mklaunch '.remotePath = "acme/gadgets" | .noCiConfig = true')"
RA="$(mkres 'one("pipeline-pending")')"
RB="$(mkres 'one("pipeline-pending") | .headSha = env.H2 | .mr = {"url": "https://github.com/acme/gadgets/pull/12", "number": 12}')"
dec "$RA" "$LA" 0 --plugin-root "$PR1"
is "several repos: the first repo's wait carries its own remotePath, number and plugin root" WAIT .command "bash $PR1/scripts/watch-mr.sh github acme/widgets 7 pipeline --sha $H --bound 180"
dec "$RB" "$LB" 1 --plugin-root "$PR2"
is "several repos: the second repo's wait carries its own remotePath, number and plugin root" WAIT .command "bash $PR2/scripts/watch-mr.sh github acme/gadgets 12 pipeline --sha $H2 --bound 180 --none 2"
RA="$(mkres 'one("pipeline-pending") | .threads = {"fixed": [{"id": "PRRT_a1", "ruled": true}], "rounds": 1}')"
RB="$(mkres '.headSha = env.H2 | .mergeReady = true')"
dec "$RA" "$LA" 0 --plugin-root "$PR1"
is "several repos: the repo with a ruled fix gives a report with no command" REPORT '.command // "none"' none
dec "$RB" "$LB" 0 --plugin-root "$PR2"
is "several repos: the merge-ready repo beside it gives a report with no command" REPORT '.command // "none"' none

suite_end
