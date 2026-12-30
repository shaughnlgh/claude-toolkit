#!/usr/bin/env bash
# Hermetic behavior suite for watch-mr.sh. Stub gh and glab executables on PATH answer
# from per-case fixture files, keyed by argument pattern with a per-pattern round counter,
# so a case can change its answer between polling rounds. No network. Everything lives
# under a mktemp dir cleaned on exit.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WATCH="$HERE/../../watch-mr.sh"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

unset TOOLKIT_TEST_CLOCK
W="$(mktemp -d "${TMPDIR:-/tmp}/watchmr.XXXXXX")"
trap 'rm -rf "$W"' EXIT
export GITLAB_TOKEN=fake-gl-token-123 GH_TOKEN=fake-gh-token-456
SHA=1111111111111111111111111111111111111111
NEW=2222222222222222222222222222222222222222
ALT=1111111aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
export SHA

# The stub answers <key>.<round> before <key>; a .err file answers on stderr with exit 1.
mkdir "$W/bin"
cat > "$W/bin/stub" <<'STUB'
#!/usr/bin/env bash
printf '%s %s\n' "$(basename "$0")" "$*" >> "$CASE/calls"
case "$(basename "$0") $*" in
  "glab api projects/g%2Fsub%2Fr/merge_requests/7") k=mr ;;
  "glab api projects/g%2Fsub%2Fr/pipelines/55/jobs?per_page=100 --paginate") k=jobs ;;
  "glab api projects/g%2Fsub%2Fr/pipelines/55/bridges?per_page=100 --paginate") k=bridges ;;
  "glab api projects/g%2Fsub%2Fr/repository/commits/$SHA/statuses?pipeline_id=55&all=true&per_page=100 --paginate") k=statuses ;;
  "glab api projects/g%2Fsub%2Fr/pipelines/77") k=pl77 ;;
  "glab api projects/g%2Fsub%2Fr/pipelines/77/jobs?per_page=100 --paginate") k=jobs77 ;;
  "glab api projects/g%2Fsub%2Fr/pipelines/77/bridges?per_page=100 --paginate") k=bridges77 ;;
  "glab api projects/g%2Fsub%2Fr/repository/commits/$SHA/statuses?pipeline_id=77&all=true&per_page=100 --paginate") k=statuses77 ;;
  "glab api projects/g%2Fsub%2Fr/merge_requests/7/notes?per_page=100 --paginate") k=notes ;;
  "glab api projects/g%2Fsub%2Fr/repository/commits/$SHA") k=commit ;;
  "gh pr view 7 -R o/r --json headRefOid") k=head ;;
  "gh pr checks 7 -R o/r --json name,bucket") k=checks ;;
  "gh run list --commit $SHA -R o/r --limit 100 --json status,conclusion") k=runs ;;
  "gh run list --commit $SHA --branch main --event push -R o/r --limit 100 --json databaseId,workflowName,status,conclusion,attempt") k=pmruns ;;
  "gh api repos/o/r/commits/1111111") k=ghcommit ;;
  "glab api projects/g%2Fsub%2Fr/pipelines?sha=$SHA&ref=main&source=push") k=pmpls ;;
  "glab api projects/g%2Fsub%2Fr/repository/commits/1111111") k=glcommit ;;
  "gh api repos/o/r/pulls/7/reviews --paginate") k=reviews ;;
  "gh api repos/o/r/issues/7/comments --paginate") k=comments ;;
  "gh api graphql --paginate -f query="*" -f owner=o -f name=r -F number=7 --jq .data.repository.pullRequest.reviews.nodes") k=gqlreviews ;;
  *) echo "stub: unexpected call: $(basename "$0") $*" >&2; exit 1 ;;
esac
n=$(( $(cat "$CASE/.n.$k" 2>/dev/null || echo 0) + 1 ))
echo "$n" > "$CASE/.n.$k"
for f in "$k.$n" "$k"; do
  [ -f "$CASE/$f.err" ] && { cat "$CASE/$f.err" >&2; exit 1; }
  [ -f "$CASE/$f" ] && { cat "$CASE/$f"; exit 0; }
done
echo "stub: no fixture for $k" >&2; exit 1
STUB
chmod +x "$W/bin/stub"; cp "$W/bin/stub" "$W/bin/gh"; cp "$W/bin/stub" "$W/bin/glab"
export PATH="$W/bin:$PATH"

# new: fresh case dir in $C; fx <file> <content>: one fixture file
new() { C="$(mktemp -d "$W/case.XXXXXX")"; printf '[]\n' > "$C/bridges"; printf '[]\n' > "$C/statuses"; printf '[]\n' > "$C/bridges77"; printf '[]\n' > "$C/statuses77"; printf '[]\n' > "$C/gqlreviews"; echo 0 > "$C/test-clock"; }
fx() { printf '%s\n' "$2" > "$C/$1"; }
# Checks that the first stderr line of a test-clock call is the announce line, then drops it.
announced() {
  local first=""; IFS= read -r first < "$1"
  case $first in "watch-mr: on the test clock "*) tail -n +2 "$1" > "$1.t" && mv "$1.t" "$1" ;; *) no "a test-clock call printed no announce line first: $first" ;; esac
}
# Runs the watch on the case's test clock, or with REAL=1 on the real clock through a clock path that does not exist.
run() {
  local clk=$C/test-clock; [ -z "${REAL:-}" ] || clk=$C/no-clock/test-clock
  CASE="$C" TOOLKIT_TEST_CLOCK="$clk" bash "$WATCH" "$@" >"$C/out" 2>"$C/err"; rc=$?
  [ -n "${REAL:-}" ] || announced "$C/err"
  cat "$C/out" "$C/err" >> "$W/all"
}
# expect <name> <exit> <line> <args...>: exit code, exact stdout line, exactly one line
expect() {
  local name=$1 want_rc=$2 want=$3; shift 3
  run "$@"
  local got lines; got=$(cat "$C/out"); lines=$(wc -l < "$C/out" | tr -d ' ')
  { [ "$rc" = "$want_rc" ] && [ "$got" = "$want" ] && [ "$lines" = 1 ]; } && ok "$name" || no "$name (exit $rc, stdout '$got', $lines lines, stderr '$(head -c 200 "$C/err")')"
}
# expect_err <name> <exit> <stderr substring> <args...>: exit code, empty stdout, stderr names the cause
expect_err() {
  local name=$1 want_rc=$2 needle=$3; shift 3
  run "$@"
  { [ "$rc" = "$want_rc" ] && [ ! -s "$C/out" ] && grep -qF -- "$needle" "$C/err"; } && ok "$name" || no "$name (exit $rc, stdout '$(cat "$C/out")', stderr '$(head -c 200 "$C/err")')"
}

GL=(gitlab g/sub/r 7)
GH=(github o/r 7)
glmr() { printf '{"sha":"%s","head_pipeline":{"id":55,"sha":"%s","status":"%s","ref":"feature","created_at":"2026-10-01T08:00:00.000-02:00"}}' "${3:-$SHA}" "${2:-$SHA}" "$1"; }
glpl() { printf '{"id":77,"sha":"%s","status":"%s","ref":"feature"}' "${2:-$SHA}" "$1"; }
job() { printf '{"name":"%s","stage":"%s","status":"%s","allow_failure":%s}' "$1" "$2" "$3" "${4:-false}"; }
# One entry of the commit statuses reply: it carries no stage, and a retried name appears once per attempt.
st() { printf '{"id":%s,"name":"%s","status":"%s","allow_failure":%s,"ref":"feature"}' "$1" "$2" "$3" "${4:-false}"; }
note() { printf '{"system":%s,"created_at":"%s","author":{"username":"%s","bot":%s},"body":"%s"}' "$1" "$2" "$3" "$4" "${5:-}"; }
ghuser() { printf '{"login":"%s","type":"%s"}' "$1" "$2"; }
ghcomment() { printf '{"user":%s,"body":"%s"}' "$(ghuser "$1" "$2")" "$3"; }
ghreview() { printf '{"commit_id":"%s","user":%s,"body":"%s"}' "$1" "$(ghuser "$2" Bot)" "$3"; }
COPILOT='copilot-pull-request-reviewer[bot]'
QUOTA='Copilot was unable to review this pull request because the user who requested the review has insufficient remaining quota.'
ERRORED='Copilot encountered an error and was unable to review this pull request.\nYou can try again by re-requesting a review.'
NOFILES="Copilot wasn't able to review any files in this pull request."
# The live CodeRabbit summary comment carries this marker line while a review runs.
BUSY='<!-- This is an auto-generated comment: review in progress by coderabbit.ai -->\n\nCurrently processing new changes in this PR.'
DONE='<!-- This is an auto-generated comment: summarize by coderabbit.ai -->\n\nWalkthrough.'
# CodeRabbit's rate-limit note opens with this marker and holds the refusal sentence in a warning block.
LIMITED='@alice has exceeded the limit for the number of commits or files that can be reviewed per hour.'
RATE="<!-- This is an auto-generated comment: rate limited by coderabbit.ai -->\\n\\n> [!WARNING]\\n> ## Rate limit exceeded\\n>\\n> $LIMITED Please wait 5 minutes before requesting another review."

echo "== usage errors =="
new; expect_err "missing --sha exits 2" 2 "missing --sha" "${GL[@]}" pipeline --interval 1
new; expect_err "unknown host exits 2" 2 "unknown host" bitbucket o/r 7 pipeline --sha "$SHA"
new; expect_err "unknown mode exits 2" 2 "unknown mode" "${GH[@]}" reviews --sha "$SHA"
new; expect_err "non-numeric number exits 2" 2 "bad number" github o/r seven pipeline --sha "$SHA"
new; CASE="$C" PATH="$W/bin" "$BASH" "$WATCH" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 2s >"$C/out" 2>"$C/err"; rc=$?
{ [ "$rc" = 3 ] && [ ! -s "$C/out" ] && grep -qF "jq not found" "$C/err"; } && ok "no jq on PATH exits 3 before any API call" || no "no jq on PATH exits 3 before any API call (exit $rc, stdout '$(cat "$C/out")')"
new; expect_err "non-numeric bound exits 2" 2 "bad duration" "${GH[@]}" pipeline --sha "$SHA" --bound ten
new; expect_err "a non-hex sha exits 2" 2 "bad sha" "${GH[@]}" pipeline --sha zzzzzzz
new; expect_err "a remotePath with a space exits 2" 2 "bad remotePath" github "o/r r" 7 pipeline --sha "$SHA"
new; expect_err "--none outside pipeline mode exits 2" 2 "--none applies to pipeline and post-merge modes only" "${GH[@]}" review --sha "$SHA" --none 2
new; expect_err "--review-status in threads mode exits 2" 2 "--review-status applies to pipeline mode only" "${GL[@]}" threads --sha "$SHA" --bot review-svc --review-status coderabbit
new; expect_err "--pipeline in threads mode exits 2" 2 "--pipeline applies" "${GL[@]}" threads --sha "$SHA" --bot review-svc --pipeline 77
new; expect_err "--pipeline on GitHub exits 2" 2 "--pipeline applies" "${GH[@]}" pipeline --sha "$SHA" --pipeline 77
new; expect_err "a non-numeric --pipeline exits 2" 2 "--pipeline applies" "${GL[@]}" pipeline --sha "$SHA" --pipeline abc

echo "== gitlab pipeline =="
new; fx mr "$(glmr success)"
expect "success is GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr manual)"; fx jobs "[$(job unit test success),$(job deploy deploy manual)]"; fx statuses "[$(st 1 unit success),$(st 2 deploy manual)]"
START=$SECONDS; REAL=1 run "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 2s
{ [ "$rc" = 12 ] && [ "$(cat "$C/out")" = "BOUND $SHA 0" ] && ! grep -q 'on the test clock' "$C/err" && [ $((SECONDS - START)) -ge 2 ]; } \
  && ok "a manual pipeline is not terminal and is BOUND on the real clock" || no "a manual pipeline is not terminal and is BOUND on the real clock (exit $rc, stdout '$(cat "$C/out")', $((SECONDS - START))s)"
new; fx mr "$(glmr running)"; fx jobs "[$(job e2e test running)]"; fx statuses "[$(st 1 e2e running)]"
expect "a running pipeline with --interval 600 --bound 60 on the test clock ends BOUND and never GREEN" 12 "BOUND $SHA 60" "${GL[@]}" pipeline --sha "$SHA" --interval 600 --bound 60
new; fx mr "$(glmr manual)"; fx jobs "[$(job unit test success),$(job deploy deploy manual)]"; fx statuses "[$(st 1 unit success),$(st 2 deploy manual)]"
expect "a pipeline held only by a blocking manual job is STUCK once the window passes" 11 "STUCK $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 30s
new; fx mr "$(glmr failed)"; fx jobs "[$(job build build failed),$(job lint test failed true),$(job unit test success),$(job deploy deploy canceled)]"
expect "failed is RED naming failed and cancelled jobs, not allow_failure ones" 10 "RED $SHA build,deploy" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr.1 "$(glmr skipped)"; fx mr "$(glmr success)"
expect "skipped is NONE on the first round" 13 "NONE $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "{\"sha\":\"$SHA\",\"head_pipeline\":null}"
expect "no pipeline is NONE at the bound" 13 "NONE $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 2s
new; fx mr.1 "{\"sha\":\"$SHA\",\"head_pipeline\":null}"; fx mr "$(glmr success)"
expect "a pipeline that appears inside the --none window is watched to GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --none 3s --bound 30s
new; fx mr.1 "$(glmr running)"; fx mr "$(glmr success)"; fx jobs "[$(job unit test running)]"; fx statuses "[$(st 1 unit running)]"
expect "running then success is GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
OWN_DONE="$(st 1 unit success),$(st 2 lint skipped)"
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 coderabbit running)]"
expect "terminal jobs with a hung external status are STUCK" 11 "STUCK $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 coderabbit running)]"
expect "the same statuses inside the stuck window are BOUND" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 60 --bound 2s
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job e2e test running)]"; fx statuses "[$(st 1 unit success),$(st 2 e2e running)]"
expect "a running job at the bound is BOUND" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 2s
new; fx mr.1 "$(glmr success "$SHA" "$NEW")"; fx mr "$(glmr success)"
expect "a different MR sha is MOVED on the first round" 14 "MOVED $SHA $NEW" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs '[]'
expect "an empty job list on a running pipeline is BOUND, not STUCK" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 2s
new; fx mr "$(glmr running)"; fx jobs '[]'; fx statuses "[$(st 1 coderabbit running)]"
expect "only an external status on a running pipeline is BOUND, not STUCK" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 2s
new; fx mr "$(glmr failed)"; printf '[%s]\n[%s]\n' "$(job build build failed)" "$(job deploy deploy canceled)" > "$C/jobs"
expect "paginated job pages merge and RED names jobs from both pages" 10 "RED $SHA build,deploy" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job e2e test running)]"; fx statuses "[$(st 1 e2e running)]"
REAL=1 run "${GL[@]}" pipeline --sha "$SHA" --interval 0 --bound 2s
{ [ "$rc" = 12 ] && [ "$(cat "$C/.n.mr")" -le 4 ]; } && ok "--interval 0 polls at most once a second" || no "--interval 0 polls at most once a second (exit $rc, $(cat "$C/.n.mr") rounds)"
new; fx mr.1.err "connection reset by peer"; fx mr "$(glmr success)"
expect "a transient failure then success is GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr.err "HTTP 502 bad gateway"
expect_err "five failed rounds exit 3 with the last error" 3 "HTTP 502 bad gateway" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job build build failed),$(job unit test success)]"; fx statuses "[$(st 1 build failed),$(st 2 unit success),$(st 3 coderabbit running)]"
expect "a running pipeline with a finished blocking failure is RED beside a running external status" 10 "RED $SHA build" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job build build failed),$(job e2e test running)]"; fx statuses "[$(st 1 build failed),$(st 2 e2e running)]"
expect "a failed own job beside a running own job is BOUND, never RED" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 60 --bound 2s
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 coderabbit running)]"
expect "green own jobs beside a running status named by --review-status are GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s --review-status coderabbit
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 coderabbit running)]"
expect "the same pipeline with no --review-status is STUCK, never GREEN" 11 "STUCK $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job build build success)]"; fx statuses "[$(st 1 build failed),$(st 4 build success)]"
expect "a retried own job's earlier failed entry never counts as external" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job build build failed)]"; fx statuses "[$(st 1 build failed),$(st 4 build failed)]"
expect "a retried failed own job is named once, never again as an external status" 10 "RED $SHA build" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 coderabbit failed)]"
expect "green own jobs beside a failed status named by --review-status are GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s --review-status coderabbit
new; fx mr "$(glmr failed)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 coderabbit failed)]"
expect "a pipeline failed only by a status named by --review-status is GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s --review-status coderabbit
new; fx mr "$(glmr failed)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$OWN_DONE,$(st 3 ext-svc failed)]"
expect "a pipeline failed by an unnamed external status is RED naming it" 10 "RED $SHA ext-svc" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s --review-status coderabbit
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success)]"; fx statuses "[$(st 1 unit success),$(st 3 ext-svc failed),$(st 5 ext-svc running)]"
expect "an external status whose earlier attempt failed and whose latest runs is held, never RED" 11 "STUCK $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success)]"; fx statuses "[$(st 1 unit success),$(st 3 ext-svc failed)]"
expect "a finished failed unlisted external status beside green own jobs is RED naming it" 10 "RED $SHA ext-svc" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job lint test failed true),$(job unit test success)]"; fx statuses "[$(st 1 lint failed true),$(st 2 unit success),$(st 3 coderabbit running)]"
expect "an allowed own failure with a listed running status is GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s --review-status coderabbit
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success)]"; fx bridges "[$(job downstream deploy running)]"; fx statuses "[$(st 1 unit success),$(st 2 downstream running)]"
expect "a running bridge beside finished green jobs is BOUND" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --stuck 60 --bound 2s
new; fx mr "$(glmr failed)"; fx jobs "[$(job unit test success)]"; fx bridges "[$(job downstream deploy failed)]"
expect "a failed blocking bridge under a failed pipeline is RED naming it" 10 "RED $SHA downstream" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr running)"; fx jobs "[$(job unit test success),$(job lint test skipped)]"; fx statuses "[$(st 1 unit success)]"
expect_err "a statuses reply that lacks an own job exits 3 and never GREEN" 3 "lacks a job or bridge" "${GL[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx mr "$(glmr success)"; fx pl77 "$(glpl running)"; fx jobs77 "[$(job unit test running)]"; fx statuses77 "[$(st 1 unit running)]"
expect "--pipeline 77 never reads GREEN from a green head pipeline 55" 12 "BOUND $SHA 0" "${GL[@]}" pipeline --sha "$SHA" --pipeline 77 --interval 1 --stuck 60 --bound 2s
new; fx mr "$(glmr running)"; fx pl77 "$(glpl success)"; fx jobs77 "[$(job unit test success)]"; fx statuses77 "[$(st 1 unit success)]"
expect "--pipeline 77 with a success status and green own jobs is GREEN" 0 "GREEN $SHA" "${GL[@]}" pipeline --sha "$SHA" --pipeline 77 --interval 1 --bound 30s
new; fx mr "$(glmr success)"; fx pl77 "$(glpl success "$NEW")"
expect "--pipeline 77 on another sha is NONE at the bound" 13 "NONE $SHA" "${GL[@]}" pipeline --sha "$SHA" --pipeline 77 --interval 1 --bound 2s

echo "== github pipeline =="
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pass"},{"name":"docs","bucket":"skipping"}]'
expect "passing checks are GREEN" 0 "GREEN $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pass"},{"name":"test","bucket":"fail"},{"name":"e2e","bucket":"cancel"},{"name":"lint","bucket":"pending"}]'
expect "a failed check is RED naming failed and cancelled checks" 10 "RED $SHA test,e2e" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks.1 '[{"name":"ci","bucket":"pending"}]'; fx checks '[{"name":"ci","bucket":"pass"}]'; fx runs '[{"status":"in_progress","conclusion":""}]'
expect "pending then pass is GREEN" 0 "GREEN $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pass"},{"name":"CodeRabbit","bucket":"pending"}]'; fx runs '[{"status":"completed","conclusion":"success"}]'
expect "completed runs with a pending check are STUCK" 11 "STUCK $SHA 0" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s
new; fx head.1 "{\"headRefOid\":\"$NEW\"}"; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pass"}]'
expect "a different headRefOid is MOVED on the first round" 14 "MOVED $SHA $NEW" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"circleci","bucket":"pending"}]'; fx runs '[]'
expect "no Actions runs with a pending check is BOUND, not STUCK" 12 "BOUND $SHA 0" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pending"}]'; fx runs '[{"status":"in_progress","conclusion":""}]'
expect "an in-progress Actions run with a pending check is BOUND, not STUCK" 12 "BOUND $SHA 0" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --stuck 0s --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"unit\ntests","bucket":"fail"}]'
expect "a check name with a newline stays on one status line" 10 "RED $SHA unit tests" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s
new; fx head '{"headRefOid":"abcdef0123456789abcdef0123456789abcdef01"}'; fx checks '[{"name":"ci","bucket":"pass"}]'
expect "an uppercase --sha matches the lowercase head" 0 "GREEN abcdef0123456789abcdef0123456789abcdef01" "${GH[@]}" pipeline --sha ABCDEF0123456789ABCDEF0123456789ABCDEF01 --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks.err "no checks reported on the 'feat' branch"
expect "no checks reported is NONE at the bound" 13 "NONE $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[]'
expect "an empty checks list is NONE at the bound" 13 "NONE $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks.1 '[]'; fx checks '[{"name":"ci","bucket":"pass"}]'
expect "a check that appears inside the --none window is watched to GREEN" 0 "GREEN $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --none 3s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks.1 '[]'; fx checks.2 '[]'; fx checks.3 '[]'; fx checks '[{"name":"ci","bucket":"pass"}]'
expect "no checks is NONE once --none passes, before a later check" 13 "NONE $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --none 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks.1 '[]'; fx checks.err "HTTP 502 bad gateway"
expect_err "failed checks reads after one empty read never end NONE" 3 "HTTP 502 bad gateway" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --none 3s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pending"}]'; fx runs '[{"status":"in_progress","conclusion":""}]'
expect "a pending check seen before --none runs on to BOUND" 12 "BOUND $SHA 0" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --none 1s --bound 3s

new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pass"}]'
expect "github pipeline mode accepts --review-status and ignores it" 0 "GREEN $SHA" "${GH[@]}" pipeline --sha "$SHA" --interval 1 --bound 30s --review-status coderabbit

echo "== gitlab threads =="
new; expect_err "gitlab threads without --bot exits 2" 2 "gitlab threads needs --bot" "${GL[@]}" threads --sha "$SHA" --interval 1
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z alice false),$(note false 2026-10-01T10:31:00.000Z review-svc false)]"
expect "a --bot login note is LANDED" 0 "LANDED $SHA review-svc" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot review-svc
new; fx mr "$(glmr running)"; fx notes "[$(note true 2026-10-01T10:30:00.000Z coderabbitai true)]"
expect "a bot system note is not landed" 12 "BOUND $SHA 0" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T09:00:00.000Z coderabbitai true)]"
expect "a bot note before the pipeline anchor is not landed" 12 "BOUND $SHA 0" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot coderabbitai
new; fx mr "{\"sha\":\"$SHA\",\"head_pipeline\":null}"; fx commit '{"committed_date":"2026-10-01T12:00:00.000+02:00"}'; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai true)]"
expect "without a pipeline the commit date anchors and a later bot note is LANDED" 0 "LANDED $SHA coderabbitai" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z sonar true),$(note false 2026-10-01T10:31:00.000Z coderabbitai false)]"
expect "under --bot only the listed login's note is LANDED, an unlisted bot note is skipped" 0 "LANDED $SHA coderabbitai" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[{\"system\":false,\"created_at\":\"2026-10-01T10:30:00.000Z\",\"author\":{\"username\":\"coderabbitai\"},\"position\":{\"head_sha\":\"$NEW\"}}]"
expect "a listed login's DiffNote on an earlier commit is not landed" 12 "BOUND $SHA 0" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$BUSY")]"
expect "gitlab threads skips a listed note that carries the in-progress marker" 12 "BOUND $SHA 0" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE")]"
expect "a rate-limit note from one of two listed bots does not land and is UNREVIEWED at the bound" 16 "UNREVIEWED $SHA coderabbitai $LIMITED" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot coderabbitai --bot review-svc
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE"),$(note false 2026-10-01T10:31:00.000Z review-svc false Overview.)]"
expect "with two listed bots a rate-limit note and a review lands the review" 0 "LANDED $SHA review-svc" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai --bot review-svc
new; fx mr "$(glmr running)"; fx notes.1 "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE")]"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE"),$(note false 2026-10-01T10:31:00.000Z review-svc false Overview.)]"
expect "a rate-limit note from one of two listed bots keeps waiting until the other bot's review lands" 0 "LANDED $SHA review-svc" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai --bot review-svc
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE")]"
expect "a rate-limit note from every listed bot is UNREVIEWED in round one" 16 "UNREVIEWED $SHA coderabbitai $LIMITED" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "Walkthrough. This MR treats a note that says $LIMITED as no review.")]"
expect "a listed note that quotes the rate-limit sentence without the marker is LANDED" 0 "LANDED $SHA coderabbitai" "${GL[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai

# Several repos: the ship flow watches each repo's PR or MR in turn, so a second run starts on a clock the first run moved.
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx checks '[{"name":"ci","bucket":"pending"}]'; fx runs '[{"status":"in_progress","conclusion":""}]'
fx mr "$(glmr running)"; fx jobs "[$(job e2e test running)]"; fx statuses "[$(st 1 e2e running)]"
run "${GH[@]}" pipeline --sha "$SHA" --interval 600 --bound 60; R1=$rc; O1=$(cat "$C/out")
run "${GL[@]}" pipeline --sha "$SHA" --interval 600 --bound 60
{ [ "$R1" = 12 ] && [ "$O1" = "BOUND $SHA 60" ] && [ "$rc" = 12 ] && [ "$(cat "$C/out")" = "BOUND $SHA 60" ] && [ "$(cat "$C/test-clock")" -ge 6000 ]; } \
  && ok "two repos watched one after another on one test clock each count their own bound" || no "two repos watched one after another on one test clock each count their own bound (github exit $R1 '$O1', gitlab exit $rc '$(cat "$C/out")', clock $(cat "$C/test-clock"))"

echo "== github threads =="
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a Bot review on the sha is LANDED" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$NEW\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a Bot review on another sha is not landed" 12 "BOUND $SHA 0" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$NEW\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "the listed login's review on an earlier commit under --bot is BOUND" 12 "BOUND $SHA 0" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot 'coderabbitai[bot]'
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a bare --bot login lands the [bot]-suffixed review" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot coderabbitai
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'github-actions[bot]' Bot)}]"
expect "an unlisted Bot review on the sha under --bot is BOUND" 12 "BOUND $SHA 0" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot 'coderabbitai[bot]'
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'github-actions[bot]' Bot)},{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "the listed login's review on the sha is LANDED" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot 'coderabbitai[bot]'
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a short --sha matches the head by prefix and the review on the full sha" 0 "LANDED 1111111 coderabbitai[bot]" "${GH[@]}" threads --sha 1111111 --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[{\"commit_id\":\"1111111\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a review whose commit_id is the literal short sha is not landed" 12 "BOUND 1111111 0" "${GH[@]}" threads --sha 1111111 --interval 1 --bound 2s
new; fx head.1 "{\"headRefOid\":\"$SHA\"}"; fx head "{\"headRefOid\":\"$ALT\"}"; fx reviews '[]'
expect "a new head sharing the short prefix in round two is MOVED" 14 "MOVED 1111111 $ALT" "${GH[@]}" threads --sha 1111111 --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews.1 "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA"),$(ghreview "$SHA" "$COPILOT" Overview.)]"
expect "a refusal from the only listed bot is UNREVIEWED in round one" 16 "UNREVIEWED $SHA $COPILOT $QUOTA" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot copilot-pull-request-reviewer
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews.1 "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA"),$(ghreview "$SHA" 'coderabbitai[bot]' Walkthrough.)]"
expect "a refusal from one listed bot waits for the other listed bot's review in a later round" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot copilot-pull-request-reviewer --bot coderabbitai
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"
expect "a refusal from one of two listed bots is UNREVIEWED at the bound" 16 "UNREVIEWED $SHA $COPILOT $QUOTA" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 3s --bot copilot-pull-request-reviewer --bot coderabbitai
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$ERRORED")]"
expect "a refusal with no --bot is UNREVIEWED at the bound with its text cut after the refusal sentence" 16 "UNREVIEWED $SHA $COPILOT Copilot encountered an error and was unable to review this pull request." "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "## Pull request overview\\nThis PR treats a review that says Copilot was unable to review this pull request as no review.")]"
expect "a real review that quotes the refusal wording past its opening is LANDED" 0 "LANDED $SHA $COPILOT" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s --bot copilot-pull-request-reviewer
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA"),$(ghreview "$SHA" 'coderabbitai[bot]' Walkthrough.)]"
expect "a real bot review after a refusal on the sha is LANDED" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[$(ghreview "$NEW" "$COPILOT" "$QUOTA")]"
expect "a refusal on another sha is BOUND" 12 "BOUND $SHA 0" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 2s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"
expect "a refusal by an unlisted bot under --bot is BOUND" 12 "BOUND $SHA 0" "${GH[@]}" threads --sha "$SHA" --interval 1 --bound 2s --bot coderabbitai

echo "== github review =="
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx reviews '[]'
expect "a Bot comment with the marker keeps the wait busy until BOUND" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 3s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews '[]'
expect "no marker and no review is QUIET after the settle window" 15 "QUIET $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghcomment 'coderabbitai[bot]' Bot "$DONE")]"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "no marker and a Bot review on the head is LANDED" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments.1 "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx comments "[$(ghcomment 'coderabbitai[bot]' Bot "$DONE")]"; fx reviews '[]'
expect "the marker in round one and gone in round two ends QUIET" 15 "QUIET $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghcomment alice User "$BUSY")]"; fx reviews '[]'
expect "the marker in a comment by a non-Bot user is ignored" 15 "QUIET $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews.1 '[]'; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a Bot review that lands inside the settle window is LANDED" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 3s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews "[{\"commit_id\":\"$NEW\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a Bot review on an earlier commit is QUIET, not LANDED" 15 "QUIET $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a Bot review on the head while the marker is present stays busy until BOUND" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 3s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments.1 '[]'; fx comments.2 "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx comments.3 "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx comments '[]'
fx reviews.1 '[]'; fx reviews.2 '[]'; fx reviews "[{\"commit_id\":\"$SHA\",\"user\":$(ghuser 'coderabbitai[bot]' Bot)}]"
expect "a marker after a quiet poll restarts the settle window" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$NEW\"}"; fx comments '[]'; fx reviews '[]'
expect "a moved head in review mode is MOVED" 14 "MOVED $SHA $NEW" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s
new; expect_err "a bad --settle exits 2" 2 "bad duration" "${GH[@]}" review --sha "$SHA" --settle soon
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$NOFILES")]"
expect "a refusal with no marker is UNREVIEWED after the settle window" 16 "UNREVIEWED $SHA $COPILOT $NOFILES" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews.1 "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"; fx reviews.2 "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"
fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA"),$(ghreview "$SHA" 'coderabbitai[bot]' Walkthrough.)]"
expect "a real review that lands inside the settle window after a refusal is LANDED" 0 "LANDED $SHA coderabbitai[bot]" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 3s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"
expect "a marker beside a refusal keeps the wait busy until BOUND" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 3s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments.1 '[]'; fx comments "[$(ghcomment 'coderabbitai[bot]' Bot "$BUSY")]"; fx reviews "[$(ghreview "$SHA" "$COPILOT" "$QUOTA")]"
expect "a refusal read in a quiet round does not survive a later busy round to the bound" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 3s --bound 4s

echo "== requested review =="
# A requested wait never ends QUIET inside the 10 minute floor, so a 1s settle that ends QUIET without --requested ends at the bound with it.
CODEX='chatgpt-codex-connector[bot]'
ghnote() { jq -cn --arg l "$1" --arg t "$2" --arg b "$3" '{user:{login:$l,type:$t},body:$b}'; }
# gqlnode <login> <type> <state> <body> [comments]: one GraphQL review node on the head.
gqlnode() { jq -cn --arg l "$1" --arg t "$2" --arg st "$3" --arg b "$4" --argjson c "${5:-[]}" '{databaseId:1,state:$st,body:$b,commit:{oid:env.SHA},author:{login:$l,__typename:$t},comments:{nodes:$c}}'; }
# The status comment keeps the head sha in a hidden marker and a table row, and the receipt names the reviewed commit in prose.
STATUS="<!-- review-state {\"commit_sha\":\"$SHA\",\"status\":\"completed\"} -->

| Review | Status | Commit |
| --- | --- | --- |
| Code Review | Completed | \`${SHA:0:7}\` |"
MARKER='<!-- codex-review-receipt:v1 -->'
PROSE="Review: no major issues.

**Reviewed commit:** \`${SHA:0:10}\`"
RECEIPT="$MARKER

Review: no major issues.

**Reviewed commit:** \`${SHA:0:10}\`"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews '[]'
expect "without --requested a quiet settle window ends QUIET" 15 "QUIET $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx reviews '[]'
expect "--requested holds a quiet wait past the same 1s settle window until BOUND" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 4s --requested --bot "$CODEX"
new; fx mr "$(glmr running)"; fx notes '[]'
expect "--requested holds a quiet gitlab wait until BOUND" 12 "BOUND $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 4s --requested
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$STATUS")]"; fx reviews '[]'
expect "--requested: a status comment that names the head only in a marker and a table row is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$STATUS"),$(ghnote "$CODEX" Bot "$PROSE")]"; fx reviews '[]'
expect "--requested: a Bot comment that names the head in prose without the receipt marker is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$STATUS"),$(ghnote "$CODEX" Bot "$RECEIPT")]"; fx reviews '[]'
expect "--requested: a Bot comment with the receipt marker that names the head in prose is LANDED" 0 "LANDED $SHA $CODEX" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments.1 "[$(ghnote "$CODEX" Bot "$STATUS")]"; fx comments "[$(ghnote "$CODEX" Bot "$STATUS"),$(ghnote "$CODEX" Bot "$RECEIPT")]"; fx reviews '[]'
expect "--requested: the receipt arriving after the status comment ends the wait" 0 "LANDED $SHA $CODEX" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MARKER

Reviewed commit: \`${SHA:0:7}\`")]"; fx reviews '[]'
expect "--requested: a 7 character prefix of the head in prose is LANDED" 0 "LANDED $SHA $CODEX" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MARKER

Reviewed commit: \`${SHA:0:6}\`")]"; fx reviews '[]'
expect "--requested: a 6 character prefix is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MARKER

**Reviewed commit:** \`${NEW:0:10}\`")]"; fx reviews '[]'
expect "--requested: a Bot comment that names another commit is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote alice User "$RECEIPT")]"; fx reviews '[]'
expect "--requested: a comment by a non-Bot user that names the head is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
MULTILINE="<!-- review-state
{\"commit_sha\":\"$SHA\",\"status\":\"in_progress\"}
-->

Review in progress."
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MARKER

$MULTILINE")]"; fx reviews '[]'
expect "--requested: a multi-line hidden marker that holds the head is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MULTILINE

$RECEIPT")]"; fx reviews '[]'
expect "--requested: prose that follows a multi-line hidden marker is LANDED" 0 "LANDED $SHA $CODEX" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MARKER

<!-- review-state $SHA")]"; fx reviews '[]'
expect "--requested: an unterminated hidden marker that holds the head is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$MARKER

Code Review | Pending | \`${SHA:0:7}\`")]"; fx reviews '[]'
expect "--requested: a table row with no leading pipe that holds the head is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$RECEIPT")]"; fx reviews '[]'
expect "--requested with --bot: a comment by an unlisted Bot is not LANDED" 12 "BOUND $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot coderabbitai
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote codecov[bot] Bot "$RECEIPT"),$(ghnote "$CODEX" Bot "$RECEIPT")]"; fx reviews '[]'
expect "--requested with --bot in the [bot] form: the listed Bot's comment is LANDED, not the first Bot's" 0 "LANDED $SHA $CODEX" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX"
new; expect_err "--requested on github without --bot exits 2" 2 "--requested on github needs exactly one --bot" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote chatgpt-codex-connector User "$RECEIPT")]"; fx reviews '[]'
expect "--requested with --bot: a User account of the listed login is a MISMATCH" 17 "MISMATCH $SHA chatgpt-codex-connector User" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$RECEIPT")]"; fx reviews '[]'
expect "--requested with --bot in the plain form: the [bot] Bot account is a MISMATCH" 17 "MISMATCH $SHA $CODEX Bot" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot chatgpt-codex-connector
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx gqlreviews "[$(gqlnode chatgpt-codex-connector User COMMENTED "")]"
expect "--bot: a User account of the listed login's review on the head is a MISMATCH" 17 "MISMATCH $SHA chatgpt-codex-connector User" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 4s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments "[$(ghnote "$CODEX" Bot "$RECEIPT")]"; fx reviews '[]'
expect "without --requested a Bot comment that names the head does not land and the wait ends QUIET" 15 "QUIET $SHA 0" "${GH[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 30s
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx gqlreviews "[$(gqlnode chatgpt-codex-connector Bot COMMENTED "" '[{"replyTo":null}]')]"
expect "--requested: a Bot review with an inline comment on the head is LANDED" 0 "LANDED $SHA chatgpt-codex-connector" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx gqlreviews "[$(gqlnode dana-reviewer User COMMENTED "Read the exporter change, the guard covers it.")]"
expect "--requested: a human reviewer's body-only review on the head is LANDED" 0 "LANDED $SHA dana-reviewer" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot dana-reviewer
new; expect_err "--requested outside review mode exits 2" 2 "--requested applies to review mode only" "${GH[@]}" pipeline --sha "$SHA" --requested
new; expect_err "--requested on github with two --bot values exits 2" 2 "--requested on github needs exactly one --bot" "${GH[@]}" review --sha "$SHA" --requested --bot "$CODEX" --bot coderabbitai
new; expect_err "--also-sha without --requested exits 2" 2 "--also-sha applies with --requested only" "${GH[@]}" review --sha "$SHA" --bot "$CODEX" --also-sha "$NEW"
new; expect_err "an --also-sha value that is not hex exits 2" 2 "bad also-sha" "${GH[@]}" review --sha "$SHA" --requested --bot "$CODEX" --also-sha zzzzzzz
ALSO64=$(printf '6%.0s' $(seq 64))
new; expect_err "an --also-sha value of 65 hex characters exits 2" 2 "bad also-sha" "${GH[@]}" review --sha "$SHA" --requested --bot "$CODEX" --also-sha "${ALSO64}6"
new; fx head "{\"headRefOid\":\"$SHA\"}"; fx comments '[]'; fx gqlreviews "[$(gqlnode chatgpt-codex-connector Bot COMMENTED "" '[{"replyTo":null}]' | jq -c --arg o "$ALSO64" '.commit.oid = $o')]"
expect "--requested: a 64-character --also-sha binds a review on that commit as LANDED" 0 "LANDED $SHA chatgpt-codex-connector" "${GH[@]}" review --sha "$SHA" --interval 1 --bound 30s --requested --bot "$CODEX" --also-sha "$ALSO64"

echo "== shared review table =="
# Every row of the table the ship runner harness also runs, with one expect for both consumers.
TABLE="$HERE/../lib/review-landing.json"
THEAD=$(jq -r .head "$TABLE")
for i in $(seq 0 $(($(jq '.rows | length' "$TABLE") - 1))); do
  new; fx head "{\"headRefOid\":\"$THEAD\"}"; jq -c ".rows[$i].comments" "$TABLE" > "$C/comments"; jq -c ".rows[$i].reviews" "$TABLE" > "$C/gqlreviews"
  name=$(jq -r ".rows[$i].name" "$TABLE"); asked=$(jq -r ".rows[$i].asked" "$TABLE"); want=$(jq -r ".rows[$i].expect" "$TABLE")
  also=(); while IFS= read -r x; do also+=(--also-sha "$x"); done < <(jq -r ".rows[$i].runShas[]" "$TABLE")
  case $want in landed) wrc=0 word=LANDED ;; refused) wrc=16 word=UNREVIEWED ;; not-landed) wrc=12 word=BOUND ;; mismatch) wrc=17 word=MISMATCH ;; *) wrc=x word=x ;; esac
  run "${GH[@]}" review --sha "$THEAD" --requested --bot "$asked" --bound 4s --interval 1 ${also[@]+"${also[@]}"}
  got=$(cat "$C/out"); lines=$(wc -l < "$C/out" | tr -d ' ')
  { [ "$rc" = "$wrc" ] && [ "${got%% *}" = "$word" ] && [ "$lines" = 1 ]; } && ok "table: $name" || no "table: $name (exit $rc, stdout '$got', stderr '$(head -c 200 "$C/err")')"
done

echo "== gitlab review =="
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$BUSY")]"
expect "a gitlab note with the marker keeps the wait busy until BOUND" 12 "BOUND $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 3s
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$DONE")]"
expect "gitlab review without --bot runs and ends QUIET" 15 "QUIET $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z alice false),$(note false 2026-10-01T10:31:00.000Z review-svc false)]"
expect "gitlab review with --bot lands a listed note" 0 "LANDED $SHA review-svc" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s --bot review-svc
new; fx mr "$(glmr running)"; fx notes.1 '[]'; fx notes "[$(note false 2026-10-01T10:31:00.000Z review-svc false)]"
expect "gitlab review lands a listed note that arrives inside the settle window" 0 "LANDED $SHA review-svc" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 3s --bound 30s --bot review-svc
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T09:00:00.000Z review-svc false)]"
expect "gitlab review with --bot skips a listed note before the pipeline anchor and ends QUIET" 15 "QUIET $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s --bot review-svc
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$BUSY"),$(note false 2026-10-01T10:31:00.000Z coderabbitai false)]"
expect "a listed note on the head while the marker is present stays busy until BOUND" 12 "BOUND $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 1s --bound 3s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z alice false "$BUSY")]"
expect "under --bot the marker in an unlisted author's note is ignored" 15 "QUIET $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE")]"
expect "a gitlab rate-limit note alone is UNREVIEWED after the settle window" 16 "UNREVIEWED $SHA coderabbitai $LIMITED" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 2s --bound 30s --bot coderabbitai
new; fx mr "$(glmr running)"; fx notes.1 "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE")]"; fx notes "[$(note false 2026-10-01T10:30:00.000Z coderabbitai false "$RATE"),$(note false 2026-10-01T10:31:00.000Z coderabbitai false "$BUSY")]"
expect "a gitlab rate-limit note read in a quiet round does not survive a later busy round to the bound" 12 "BOUND $SHA 0" "${GL[@]}" review --sha "$SHA" --interval 1 --settle 3s --bound 4s --bot coderabbitai

echo "== post-merge =="
PM=(post-merge --sha "$SHA" --branch main --interval 1)
run_ci() { printf '{"databaseId":%s,"workflowName":"%s","status":"%s","conclusion":"%s","attempt":%s}' "$1" "$2" "$3" "$4" "${5:-1}"; }
gljob() { printf '{"id":%s,"name":"%s","stage":"test","status":"%s","allow_failure":false}' "$1" "$2" "$3"; }
glpm() { printf '{"id":55,"sha":"%s","status":"%s","ref":"main"}' "${2:-$SHA}" "$1"; }
new; expect_err "post-merge without --branch exits 2" 2 "missing --branch" "${GH[@]}" post-merge --sha "$SHA"
new; expect_err "--branch outside post-merge mode exits 2" 2 "--branch applies to post-merge mode only" "${GH[@]}" pipeline --sha "$SHA" --branch main
new; expect_err "a branch with a space exits 2" 2 "bad branch" "${GH[@]}" post-merge --sha "$SHA" --branch "ma in"
new; expect_err "a branch with .. exits 2" 2 "bad branch" "${GH[@]}" post-merge --sha "$SHA" --branch "a..b"
new; expect_err "a branch that starts with a dash exits 2" 2 "bad branch" "${GH[@]}" post-merge --sha "$SHA" --branch "--x"
new; expect_err "--bot in post-merge mode exits 2" 2 "--bot does not apply to post-merge mode" "${GH[@]}" "${PM[@]}" --bot x
new; expect_err "--stuck in post-merge mode exits 2" 2 "--stuck does not apply to post-merge mode" "${GH[@]}" "${PM[@]}" --stuck 1
new; expect_err "--settle in post-merge mode exits 2" 2 "--settle does not apply to post-merge mode" "${GL[@]}" "${PM[@]}" --settle 1
new; expect_err "--requested in post-merge mode exits 2" 2 "--requested applies to review mode only" "${GH[@]}" "${PM[@]}" --requested
new; expect_err "--review-status in post-merge mode exits 2" 2 "--review-status applies to pipeline mode only" "${GH[@]}" "${PM[@]}" --review-status x
new; expect_err "--rerun outside post-merge mode exits 2" 2 "--rerun applies to post-merge mode only" "${GH[@]}" pipeline --sha "$SHA" --rerun 1:1
new; expect_err "a --rerun with no attempt exits 2" 2 "bad rerun" "${GH[@]}" "${PM[@]}" --rerun 11

new; fx pmruns "[$(run_ci 1 pages completed success),$(run_ci 2 ci completed skipped),$(run_ci 3 lint completed neutral)]"
expect "github post-merge: success, skipped and neutral runs are GREEN" 0 "GREEN $SHA" "${GH[@]}" "${PM[@]}" --bound 30s
grep -q -- '--event push' "$C/calls" && ok "github post-merge reads push-event runs only" || no "github post-merge reads push-event runs only"
new; fx pmruns "[$(run_ci 1 pages completed failure),$(run_ci 2 ci completed success),$(run_ci 3 lint completed cancelled)]"
expect "github post-merge: a failed run is RED naming its workflow" 10 "RED $SHA pages,lint" "${GH[@]}" "${PM[@]}" --bound 30s
new; fx pmruns.1 "[$(run_ci 1 pages in_progress '')]"; fx pmruns "[$(run_ci 1 pages completed success)]"
expect "github post-merge: pending then success is GREEN" 0 "GREEN $SHA" "${GH[@]}" "${PM[@]}" --bound 30s
new; fx pmruns "[$(run_ci 1 pages completed failure),$(run_ci 2 ci in_progress '')]"
expect "github post-merge: a failed run beside a pending run waits to BOUND" 12 "BOUND $SHA 0" "${GH[@]}" "${PM[@]}" --bound 2s
new; fx pmruns '[]'
expect "github post-merge: no run inside --none is NONE" 13 "NONE $SHA" "${GH[@]}" "${PM[@]}" --none 2s --bound 30s
new; fx pmruns '[]'
expect "github post-merge: no run and no --none reaches BOUND" 12 "BOUND $SHA 0" "${GH[@]}" "${PM[@]}" --bound 2s
new; fx pmruns.1 '[]'; fx pmruns "[$(run_ci 1 pages completed success)]"
expect "github post-merge: a run that appears inside --none is watched to GREEN" 0 "GREEN $SHA" "${GH[@]}" "${PM[@]}" --none 3s --bound 30s
new; fx ghcommit "{\"sha\":\"$SHA\"}"; fx pmruns "[$(run_ci 1 pages completed success)]"
expect "github post-merge: a short sha resolves to the full sha" 0 "GREEN 1111111" "${GH[@]}" post-merge --sha 1111111 --branch main --interval 1 --bound 30s
new; fx pmruns.1 "[$(run_ci 1 pages completed failure 1)]"; fx pmruns "[$(run_ci 1 pages completed success 2)]"
expect "github post-merge: under --rerun the old failed attempt reads pending and the new attempt decides" 0 "GREEN $SHA" "${GH[@]}" "${PM[@]}" --rerun 1:1 --bound 30s
new; fx pmruns "[$(run_ci 1 pages completed failure 1)]"
expect "github post-merge: under --rerun an attempt that never moves waits to BOUND, never RED" 12 "BOUND $SHA 0" "${GH[@]}" "${PM[@]}" --rerun 1:1 --bound 2s
new; fx pmruns.err "HTTP 502 bad gateway"
expect_err "github post-merge: five failed rounds exit 3" 3 "HTTP 502 bad gateway" "${GH[@]}" "${PM[@]}" --bound 30s
new; fx pmruns.1 '[]'; fx pmruns.err "HTTP 502 bad gateway"
expect_err "github post-merge: failed reads after one empty read never end NONE" 3 "HTTP 502 bad gateway" "${GH[@]}" "${PM[@]}" --none 3s --bound 30s

new; fx pmpls "[$(glpm success)]"
expect "gitlab post-merge: a successful push pipeline is GREEN" 0 "GREEN $SHA" "${GL[@]}" "${PM[@]}" --bound 30s
new; fx pmpls "[$(glpm failed)]"; fx jobs "[$(job build build failed),$(job unit test success)]"
expect "gitlab post-merge: a failed pipeline is RED naming the failed job" 10 "RED $SHA build" "${GL[@]}" "${PM[@]}" --bound 30s
new; fx pmpls '[]'
expect "gitlab post-merge: no pipeline inside --none is NONE" 13 "NONE $SHA" "${GL[@]}" "${PM[@]}" --none 2s --bound 30s
new; fx pmpls '[]'
expect "gitlab post-merge: no pipeline and no --none reaches BOUND" 12 "BOUND $SHA 0" "${GL[@]}" "${PM[@]}" --bound 2s
new; fx pmpls.1 "[$(glpm running)]"; fx pmpls "[$(glpm success)]"; fx jobs "[$(job unit test running)]"; fx statuses "[$(st 1 unit running)]"
expect "gitlab post-merge: running then success is GREEN" 0 "GREEN $SHA" "${GL[@]}" "${PM[@]}" --bound 30s
new; fx pmpls.1 "[$(glpm failed)]"; fx pmpls "[$(glpm success)]"; fx jobs "[$(gljob 900 build failed),$(gljob 899 unit success)]"
expect "gitlab post-merge: under --rerun a failed pipeline whose highest job id has not moved reads pending and the next read decides" 0 "GREEN $SHA" "${GL[@]}" "${PM[@]}" --rerun 55:900 --bound 30s
new; fx pmpls "[$(glpm failed)]"; fx jobs "[$(gljob 900 build failed),$(gljob 899 unit success)]"
expect "gitlab post-merge: under --rerun a job id that never moves waits to BOUND, never RED" 12 "BOUND $SHA 0" "${GL[@]}" "${PM[@]}" --rerun 55:900 --bound 2s
new; fx pmpls "[$(glpm failed)]"; fx jobs "[$(gljob 901 build failed),$(gljob 899 unit success)]"
expect "gitlab post-merge: under --rerun a retried job that failed again is RED" 10 "RED $SHA build" "${GL[@]}" "${PM[@]}" --rerun 55:900 --bound 30s
new; fx pmpls "[$(glpm failed)]"; fx jobs "[$(gljob 899 unit success)]"; fx bridges "[$(gljob 901 downstream failed)]"
expect "gitlab post-merge: under --rerun a retried bridge with a higher id moves the marker, so its failure is RED" 10 "RED $SHA downstream" "${GL[@]}" "${PM[@]}" --rerun 55:900 --bound 3s
new; fx pmpls.1 '[]'; fx pmpls.err "HTTP 502 bad gateway"
expect_err "gitlab post-merge: failed reads after one empty read never end NONE" 3 "HTTP 502 bad gateway" "${GL[@]}" "${PM[@]}" --none 3s --bound 30s
new; fx pmpls "[$(glpm success),{\"id\":54,\"sha\":\"$SHA\",\"status\":\"failed\",\"ref\":\"main\"}]"
expect "gitlab post-merge: the newest pipeline, listed first, decides" 0 "GREEN $SHA" "${GL[@]}" "${PM[@]}" --bound 30s
# Post-merge mode refuses --stuck, so a copy with a zero default stuck window proves the bypass.
sed 's/ stuck=10 / stuck=0s /' "$WATCH" > "$W/watch-stuck0.sh"; mkdir -p "$W/lib"; cp "$HERE/../../lib/test-clock.sh" "$W/lib/"
grep -q ' stuck=0s ' "$W/watch-stuck0.sh" && ok "the zero stuck window copy changed its default" || no "the zero stuck window copy changed its default"
new; fx pmpls "[$(glpm running)]"; fx jobs "[$(job unit test success),$(job deploy deploy manual)]"; fx statuses "[$(st 1 unit success),$(st 2 deploy manual)]"
CASE="$C" bash "$W/watch-stuck0.sh" "${GL[@]}" "${PM[@]}" --bound 2s >"$C/out" 2>"$C/err"; rc=$?
{ [ "$rc" = 12 ] && [ "$(cat "$C/out")" = "BOUND $SHA 0" ]; } && ok "gitlab post-merge: a pipeline held by a blocking manual job past the stuck window is BOUND, never STUCK" || no "gitlab post-merge: a pipeline held by a blocking manual job past the stuck window is BOUND, never STUCK (exit $rc, stdout '$(cat "$C/out")')"
new; fx glcommit "{\"id\":\"$SHA\"}"; fx pmpls "[$(glpm success)]"
expect "gitlab post-merge: a short sha resolves to the full sha" 0 "GREEN 1111111" "${GL[@]}" post-merge --sha 1111111 --branch main --interval 1 --bound 30s

echo "== secrets =="
grep -qE 'fake-gl-token-123|fake-gh-token-456' "$W/all" "$W"/case.*/calls && no "a token value reached output or a CLI argument" || ok "no token value in any output or CLI argument"

echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
