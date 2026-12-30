#!/usr/bin/env bash
# Waits on one MR or PR, or on the runs its merge commit started, until a terminal condition and prints one status line; exit codes 0 and 10 to 17 are outcomes, 2 and 3 script failures.
set -uo pipefail

usage() {
  printf 'watch-mr: %s\nusage: watch-mr.sh <github|gitlab> <remotePath> <number> <pipeline|threads|review|post-merge> --sha <sha> [--branch <ref>] [--bound <n>] [--stuck <n>] [--settle <n>] [--none <n>] [--interval <seconds>] [--bot <login>]... [--review-status <name>]... [--pipeline <id>] [--requested] [--also-sha <sha>]... [--rerun <id>:<attempt>]...\n' "$1" >&2
  exit 2
}
# Minutes by default, seconds with a trailing s.
to_secs() {
  [[ $2 =~ ^([0-9]+)(s?)$ ]] || usage "bad duration: $2"
  local n=$((10#${BASH_REMATCH[1]}))
  [ -n "${BASH_REMATCH[2]}" ] || n=$((n * 60))
  printf -v "$1" '%s' "$n"
}
finish() { printf '%s\n' "$2"; exit "$1"; }
case ${BASH_SOURCE[0]} in */*) HERE=${BASH_SOURCE[0]%/*} ;; *) HERE=. ;; esac
. "$HERE/lib/test-clock.sh" 2>/dev/null || { echo "watch-mr: scripts/lib/test-clock.sh not found" >&2; exit 3; }
clock_init watch-mr
command -v jq >/dev/null 2>&1 || { echo "watch-mr: jq not found on PATH" >&2; exit 3; }

[ $# -ge 4 ] || usage "missing arguments"
host=$1 path=$2 num=$3 mode=$4
shift 4
sha="" branch="" given="" bound=180 stuck=10 settle=2 interval=30 bots='[]' reviews='[]' none="" pipe="" requested="" reruns='{}' also='[]'
while [ $# -gt 0 ]; do
  if [ "$1" = --requested ]; then requested=1; shift; continue; fi
  [ $# -ge 2 ] || usage "missing value for $1"
  given="$given $1 "
  case $1 in
    --sha) sha=$2 ;;
    --branch) branch=$2 ;;
    --bound) bound=$2 ;;
    --stuck) stuck=$2 ;;
    --settle) settle=$2 ;;
    --none) none=$2 ;;
    --interval) interval=$2 ;;
    --bot) bots=$(jq -cn --argjson a "$bots" --arg b "$2" '$a + [$b]') ;;
    --review-status) reviews=$(jq -cn --argjson a "$reviews" --arg b "$2" '$a + [$b]') ;;
    --pipeline) pipe=$2 ;;
    --also-sha)
      [[ $2 =~ ^[0-9a-f]{7,64}$ ]] || usage "bad also-sha: $2"
      also=$(jq -cn --argjson a "$also" --arg b "$2" '$a + [$b]') ;;
    --rerun)
      [[ $2 =~ ^([0-9]+):([0-9]+)$ ]] || usage "bad rerun: $2"
      reruns=$(jq -cn --argjson a "$reruns" --arg k "$((10#${BASH_REMATCH[1]}))" --argjson n "$((10#${BASH_REMATCH[2]}))" '$a + {($k): $n}') ;;
    *) usage "unknown option: $1" ;;
  esac
  shift 2
done
case $host in github | gitlab) ;; *) usage "unknown host: $host" ;; esac
case $mode in pipeline | threads | review | post-merge) ;; *) usage "unknown mode: $mode" ;; esac
[ -n "$sha" ] || usage "missing --sha"
[ -z "$requested" ] || [ "$mode" = review ] || usage "--requested applies to review mode only"
[ "$also" = '[]' ] || [ -n "$requested" ] || usage "--also-sha applies with --requested only"
[ -z "$requested" ] || [ "$host" != github ] || [ "$(jq -n --argjson b "$bots" '$b | length')" = 1 ] || usage "--requested on github needs exactly one --bot"
[ -z "$none" ] || [ "$mode" = pipeline ] || [ "$mode" = post-merge ] || usage "--none applies to pipeline and post-merge modes only"
[ -z "$branch" ] || [ "$mode" = post-merge ] || usage "--branch applies to post-merge mode only"
[ "$reruns" = '{}' ] || [ "$mode" = post-merge ] || usage "--rerun applies to post-merge mode only"
if [ "$mode" = post-merge ]; then
  [ -n "$branch" ] || usage "missing --branch"
  [[ $branch =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ && $branch != *..* ]] || usage "bad branch: $branch"
  for f in --bot --stuck --settle; do [[ $given != *" $f "* ]] || usage "$f does not apply to post-merge mode"; done
fi
[ "$reviews" = '[]' ] || [ "$mode" = pipeline ] || usage "--review-status applies to pipeline mode only"
[ -z "$pipe" ] || { [ "$host$mode" = gitlabpipeline ] && [[ $pipe =~ ^[0-9]+$ ]]; } || usage "--pipeline applies to gitlab pipeline mode and takes a number"
[ "$host$mode" != gitlabthreads ] || [ "$bots" != '[]' ] || usage "gitlab threads needs --bot, because GitLab notes carry no bot flag"
[[ $sha =~ ^[0-9a-fA-F]{7,64}$ ]] || usage "bad sha: $sha"
sha=$(tr 'A-F' 'a-f' <<<"$sha")
[[ $path =~ ^[A-Za-z0-9._-]+(/[A-Za-z0-9._-]+)+$ ]] || usage "bad remotePath: $path"
[[ $num =~ ^[0-9]+$ ]] || usage "bad number: $num"
[[ $interval =~ ^[0-9]+$ ]] || usage "bad interval: $interval"
interval=$((10#$interval)); [ "$interval" -ge 1 ] || interval=1
to_secs bound_s "$bound"
to_secs stuck_s "$stuck"
to_secs settle_s "$settle"
# A review someone asked for outlasts a bot that answers in minutes, so it never ends QUIET before this floor.
[ -z "$requested" ] || [ "$settle_s" -ge 600 ] || settle_s=600
none_s=""
[ -z "$none" ] || to_secs none_s "$none"
enc=$(jq -rn --arg p "$path" '$p | @uri')

errf=$(mktemp) || { echo "watch-mr: cannot create a temp file" >&2; exit 3; }
trap 'rm -f "$errf"' EXIT
out="" mr="" at_bound=bound stuck_at="" full=$sha unrev=""
TS='def ts: capture("^(?<d>.{19})(?<f>\\.[0-9]+)?(Z|(?<sg>[+-])(?<h>[0-9]{2}):?(?<m>[0-9]{2}))$")
  | (.d + "Z" | fromdateiso8601) + ("0" + (.f // "") | tonumber)
    - (if .sg then (if .sg == "-" then -1 else 1 end) * ((.h | tonumber) * 3600 + (.m | tonumber) * 60) else 0 end);
def nb: sub("\\[bot\\]$"; "");
def isbot: if ($bots | length) > 0 then ((.username // .login) | nb) as $l | (.username != null or .type == "Bot") and any($bots[]; nb == $l) else (.bot == true) or (.type == "Bot") end;
# A Copilot refusal opens the body, so only its first 1000 characters are read; a CodeRabbit rate-limit note is keyed on its marker.
def refusal: (.body // "") as $b | first(
  ($b | .[0:1000] | gsub("\\s+"; " ") | capture("^ ?(?<t>Copilot [^.]{0,40}(was unable to review|wasn.t able to review any files in) this pull request[^.]*\\.?)"; "i").t),
  ($b | select(contains("rate limited by coderabbit.ai")) | (capture("(?<t>[^.>]*has exceeded the limit for the number of commits or files that can be reviewed[^.]*[.])").t | ltrimstr(" ")) // "rate limited by coderabbit.ai"));
def refused: [refusal] | length > 0;
# Either side may be the prefix, so a short --sha or --also-sha binds a full commit, and both are at least 7 characters.
def bound: ((. // "") | ascii_downcase) as $o | ($o | length) >= 7 and (([$s] + $also) | any(. as $x | ($x | ascii_downcase) as $c | ($c | startswith($o)) or ($o | startswith($c))));
def receipt: ascii_downcase | gsub("<!--[\\s\\S]*?-->"; "") | sub("<!--[\\s\\S]*$"; "") | split("\n") | map(select(test("\\|") | not)) | join("\n")
  | [scan("(?<![0-9a-z])[0-9a-f]{7,40}(?![0-9a-z])")] | any(.[]; bound);
# The account rule of a requested review: a [bot] login matches only a Bot account and a plain login only a User, case-insensitively.
def asked: ($bots[0] | ascii_downcase) as $w | {name: ($w | rtrimstr("[bot]")), type: (if ($w | endswith("[bot]")) then "Bot" else "User" end)};
def by_rest: ((.user.login // "") | ascii_downcase | rtrimstr("[bot]")) == asked.name and .user.type == asked.type;
def by_gql: ((.author.login // "") | ascii_downcase | rtrimstr("[bot]")) == asked.name and .author.__typename == asked.type;
def other_rest: ((.user.login // "") | ascii_downcase | rtrimstr("[bot]")) == asked.name and .user.type != asked.type;
def other_gql: ((.author.login // "") | ascii_downcase | rtrimstr("[bot]")) == asked.name and .author.__typename != asked.type;
def live: .state != "PENDING" and .state != "DISMISSED" and ((.commit.oid // "") | bound);
# The review-object rule of the ship runner on a GraphQL review node.
def counts: live and (refused | not) and ((([(.comments.nodes // [])[] | select(.replyTo == null)] | length) > 0)
  or (.author.__typename == "User" and .state == "APPROVED")
  or (.author.__typename == "User" and ((.body // "") | gsub("[[:space:]]"; "") | length) > 0)
  or (.author.__typename == "Bot" and ((.body // "") as $b | any($completion[]; . as $m | $b | contains($m)))));
def marked: ((.body // "") | contains($receipt)) and ((.body // "") | receipt);
# On a list of GraphQL review nodes: the latest APPROVED or CHANGES_REQUESTED review of the asked User, on any commit, is CHANGES_REQUESTED.
def held: ([.[] | select(by_gql and .author.__typename == "User" and (.state == "APPROVED" or .state == "CHANGES_REQUESTED"))] | last | .state) == "CHANGES_REQUESTED";'

# Paginated output may arrive as several concatenated arrays, so slurp and merge.
get() {
  local raw
  raw=$("$@" 2>"$errf") && out=$(printf '%s' "$raw" | jq -cs 'add' 2>"$errf")
}
MARK='review in progress by coderabbit.ai'
# verify.sh holds RECEIPT and REVIEWS_Q equal to the ship runner's.
RECEIPT='<!-- codex-review-receipt:v1 -->'
COMPLETION='["<!-- codex-review-receipt:v1 -->"]'
REVIEWS_Q='query($owner:String!,$name:String!,$number:Int!,$endCursor:String){repository(owner:$owner,name:$name){pullRequest(number:$number){reviews(first:100,after:$endCursor){pageInfo{hasNextPage hasPreviousPage endCursor} nodes{databaseId state body commit{oid} author{login __typename} comments(first:100){nodes{replyTo{databaseId}}}}}}}}'
q() { jq -r --arg s "$full" --arg mark "$MARK" --arg receipt "$RECEIPT" --argjson completion "$COMPLETION" --argjson also "$also" --argjson bots "$bots" --argjson reviews "$reviews" --argjson reruns "$reruns" "$TS $1" <<<"$2" 2>"$errf"; }

stuck_check() {
  [ "$mode" != post-merge ] || return 0
  if [ "$1" = true ]; then
    [ -n "$stuck_at" ] || stuck_at=$SECONDS
    [ $((SECONDS - stuck_at)) -lt "$stuck_s" ] || finish 11 "STUCK $sha $(((SECONDS - stuck_at) / 60))"
  else
    stuck_at=""
  fi
}

# A short --sha matches the head by prefix; once seen, the full head is what later rounds and reads compare against.
same_head() {
  [[ $1 =~ ^[0-9a-f]{40,64}$ ]] || { echo "watch-mr: unexpected head sha: $1" >"$errf"; return 1; }
  [[ $1 == "$full"* ]] || finish 14 "MOVED $sha $1"
  full=$1
}

gitlab_mr() {
  get glab api "projects/$enc/merge_requests/$num" || return 1
  mr=$out
  local head
  head=$(q '.sha' "$mr") || return 1
  same_head "$head" || return 1
}

github_head() {
  get gh pr view "$num" -R "$path" --json headRefOid || return 1
  local head
  head=$(q '.headRefOid' "$out") || return 1
  same_head "$head" || return 1
}

gitlab_pipeline() {
  gitlab_mr || return 1
  local pl
  if [ -n "$pipe" ]; then
    get glab api "projects/$enc/pipelines/$pipe" || return 1
    pl=$out
  else
    pl=$(q '.head_pipeline // {}' "$mr") || return 1
  fi
  gitlab_verdict "$pl"
}

# $1 is one pipeline object; a pipeline of another sha reads as none.
gitlab_verdict() {
  local pid st names jobs own verdict pl=$1 failed
  pid=$(q 'if .sha == $s then .id else "" end' "$pl") || return 1
  if [ -z "$pid" ]; then at_bound=none stuck_at=""; return 0; fi
  at_bound=bound
  st=$(q '.status' "$pl") || return 1
  case $st in
    success) finish 0 "GREEN $sha" ;;
    skipped) finish 13 "NONE $sha" ;;
  esac
  get glab api "projects/$enc/pipelines/$pid/jobs?per_page=100" --paginate || return 1
  jobs=$out
  get glab api "projects/$enc/pipelines/$pid/bridges?per_page=100" --paginate || return 1
  # A retry gives each retried job and bridge a new, higher id, so a pipeline under --rerun whose highest job or bridge id has not moved still shows the old result.
  [ "$(jq -r --argjson j "$jobs" --argjson r "$reruns" --arg p "$pid" '([$j[].id, .[].id] | max // 0) <= ($r[$p] // -1)' <<<"$out" 2>"$errf")" != true ] || { stuck_check false; return 0; }
  own=$(jq -c --argjson j "$jobs" '[$j[], .[] | select(.stage != "external")]' <<<"$out" 2>"$errf") || return 1
  failed=false
  if [ "$st" = failed ] || [ "$st" = canceled ]; then
    failed=true
    names=$(q '[.[] | select((.status == "failed" or .status == "canceled") and .allow_failure == false) | .name | gsub("[\\r\\n]"; " ")] | join(",")' "$own") || return 1
    [ -z "$names" ] || finish 10 "RED $sha $names"
  fi
  # The statuses reply also lists the own jobs, so a reply that misses one says nothing sure about the external statuses.
  get glab api "projects/$enc/repository/commits/$full/statuses?pipeline_id=$pid&all=true&per_page=100" --paginate || return 1
  # A failed pipeline with no failed own job and no failed unnamed status is RED unless a --review-status status caused it.
  verdict=$(jq -r --argjson own "$own" --argjson reviews "$reviews" --argjson failed "$failed" '
    def fin: .status | IN("success", "failed", "canceled", "skipped", "manual");
    def bad: (.status == "failed" or .status == "canceled") and .allow_failure == false;
    ($own | map(.name)) as $n
    | if ($n - map(.name) | length) > 0 then "partial"
      else ([.[] | select(.name | IN($n[]) | not)] | group_by(.name) | map(max_by(.id))) as $all
      | ($all | map(select(.name | IN($reviews[]) | not))) as $ext
      | [$own[], $ext[] | select(fin and bad) | .name | gsub("[\\r\\n]"; " ")] as $red
      | if $failed and ($red | length) == 0 and ($all | any(.[]; (.name | IN($reviews[])) and fin and bad) | not) then "red"
        elif ($own | length) == 0 or ($own | all(fin) | not) then "open"
        elif ($red | length) > 0 then "red " + ($red | join(","))
        elif ($ext | all(fin) | not) then "held"
        elif ([$own[], $ext[]] | any(.status == "manual" and .allow_failure == false)) then "held"
        else "green" end end' <<<"$out" 2>"$errf") || return 1
  case $verdict in
    partial) echo "watch-mr: the commit statuses read for pipeline $pid lacks a job or bridge of that pipeline" >"$errf"; return 1 ;;
    red*) finish 10 "RED $sha${verdict#red}" ;;
    green) finish 0 "GREEN $sha" ;;
    held) stuck_check true ;;
    *) stuck_check false ;;
  esac
}

# Resolves a short --sha through the host; $1 is the jq path of the full sha, the rest is the read.
full_sha() {
  [[ $full =~ ^[0-9a-f]{40,64}$ ]] && return 0
  local f=$1 v
  shift
  get "$@" || return 1
  v=$(q "$f" "$out") || return 1
  same_head "$v"
}

gitlab_post_merge() {
  full_sha .id glab api "projects/$enc/repository/commits/$sha" || return 1
  get glab api "projects/$enc/pipelines?sha=$full&ref=$(jq -rn --arg b "$branch" '$b | @uri')&source=push" || return 1
  gitlab_verdict "$(q '.[0] // {}' "$out")"
}

github_post_merge() {
  full_sha .sha gh api "repos/$path/commits/$sha" || return 1
  get gh run list --commit "$full" --branch "$branch" --event push -R "$path" --limit 100 --json databaseId,workflowName,status,conclusion,attempt || return 1
  local runs=$out names pending
  if [ "$(q 'length' "$runs")" = 0 ]; then at_bound=none; return 0; fi
  at_bound=bound
  # A run under --rerun whose attempt has not moved still shows the result from before the rerun.
  pending=$(q 'any(.[]; .status != "completed" or ((.attempt // 0) <= ($reruns[.databaseId | tostring] // -1)))' "$runs") || return 1
  [ "$pending" = false ] || return 0
  names=$(q '[.[] | select(.conclusion | IN("success", "skipped", "neutral") | not) | .workflowName | gsub("[\\r\\n]"; " ")] | join(",")' "$runs") || return 1
  [ -z "$names" ] || finish 10 "RED $sha $names"
  finish 0 "GREEN $sha"
}

github_pipeline() {
  github_head || return 1
  local checks names count pending held
  if ! get gh pr checks "$num" -R "$path" --json name,bucket; then
    grep -q 'no checks reported' "$errf" || return 1
    out='[]'
  fi
  checks=$out
  count=$(q 'length' "$checks") || return 1
  if [ "$count" = 0 ]; then at_bound=none stuck_at=""; return 0; fi
  at_bound=bound
  names=$(q '[.[] | select(.bucket == "fail" or .bucket == "cancel") | .name | gsub("[\\r\\n]"; " ")] | join(",")' "$checks") || return 1
  [ -z "$names" ] || finish 10 "RED $sha $names"
  pending=$(q 'any(.[]; .bucket == "pending")' "$checks") || return 1
  [ "$pending" = true ] || finish 0 "GREEN $sha"
  get gh run list --commit "$full" -R "$path" --limit 100 --json status,conclusion || return 1
  held=$(q 'length > 0 and all(.[]; .status == "completed")' "$out") || return 1
  stuck_check "$held"
}

# Lands the first listed-bot note from the anchor on that is neither an in-progress note nor a refusal, else keeps the first refusal in unrev; $1 is the notes JSON, and gl_notes keeps those listed-bot notes.
gl_landed() {
  local anchor who
  anchor=$(q 'if .head_pipeline.sha == $s then .head_pipeline.created_at else "" end' "$mr") || return 1
  if [ -z "$anchor" ]; then
    get glab api "projects/$enc/repository/commits/$full" || return 1
    anchor=$(q '.committed_date' "$out") || return 1
  fi
  gl_notes=$(jq -c --arg a "$anchor" --arg s "$full" --arg mark "$MARK" --arg receipt "$RECEIPT" --argjson completion "$COMPLETION" --argjson also "$also" --argjson bots "$bots" "$TS"' ($a | ts) as $t | [.[] | select(.system == false and (.author | isbot) and ((.body // "") | contains($mark) | not) and (.created_at | ts) >= $t and (.position.head_sha // $s) == $s)]' <<<"$1" 2>"$errf") || return 1
  who=$(q 'first(.[] | select(refused | not) | .author.username) // empty' "$gl_notes") || return 1
  [ -z "$who" ] || finish 0 "LANDED $sha $who"
  unrev=$(q 'first(.[] | select(refused) | "\(.author.username) \(refusal)") // empty' "$gl_notes") || return 1
}

# Lands the asked account's first comment that carries the receipt marker and names a bound commit in prose, because a status comment keeps the sha in a hidden marker and a table row. $1 is the comments JSON.
gh_named() {
  local who
  who=$(q 'first(.[] | select(by_rest and marked) | .user.login) // empty' "$1") || return 1
  [ -z "$who" ] || finish 0 "LANDED $sha $who"
}

# Lands the asked account's first counting review, else its receipt comment, else ends MISMATCH on a same-name account of the other type, else keeps the first refusal in unrev. $1 is the comments JSON.
gh_requested() {
  local who nodes
  get gh api graphql --paginate -f query="$REVIEWS_Q" -f owner="${path%%/*}" -f name="${path#*/}" -F number="$num" --jq '.data.repository.pullRequest.reviews.nodes' || return 1
  nodes=$out
  who=$(q 'if held then empty else first(.[] | select(by_gql and counts) | .author.login) end // empty' "$nodes") || return 1
  [ -z "$who" ] || finish 0 "LANDED $sha $who"
  gh_named "$1" || return 1
  who=$(q 'first(.[] | select(other_gql and live) | "\(.author.login) \(.author.__typename)") // empty' "$nodes") || return 1
  [ -n "$who" ] || who=$(q 'first(.[] | select(other_rest and marked) | "\(.user.login) \(.user.type)") // empty' "$1") || return 1
  [ -z "$who" ] || finish 17 "MISMATCH $sha $who"
  unrev=$(q 'first(.[] | select(by_gql and live and refused) | "\(.author.login) \(refusal)") // empty' "$nodes") || return 1
}

# Lands the first bot review on the head that is not a refusal, else keeps the first refusal there in unrev. $1 is the reviews JSON.
gh_landed() {
  local who
  who=$(q 'first(.[] | select(.commit_id == $s and (.user | isbot) and (refused | not)) | .user.login) // empty' "$1") || return 1
  [ -z "$who" ] || finish 0 "LANDED $sha $who"
  unrev=$(q 'first(.[] | select(.commit_id == $s and (.user | isbot) and refused) | "\(.user.login) \(refusal)") // empty' "$1") || return 1
}

gitlab_threads() {
  gitlab_mr || return 1
  local all
  get glab api "projects/$enc/merge_requests/$num/notes?per_page=100" --paginate || return 1
  gl_landed "$out" || return 1
  all=$(q '[.[] | select(refused) | .author.username | nb] as $r | all($bots[]; nb | IN($r[]))' "$gl_notes") || return 1
  [ "$all" = false ] || finish 16 "UNREVIEWED $sha $unrev"
}

github_threads() {
  github_head || return 1
  local all
  get gh api "repos/$path/pulls/$num/reviews" --paginate || return 1
  gh_landed "$out" || return 1
  # A refusal ends the wait at once only when every listed bot refused, because another listed bot may still review.
  all=$(q '[.[] | select(.commit_id == $s and refused) | .user.login | nb] as $r | ($bots | length) > 0 and all($bots[]; nb | IN($r[]))' "$out") || return 1
  [ "$all" = false ] || finish 16 "UNREVIEWED $sha $unrev"
}

quiet_at=""
# A review is over once no comment has carried the marker for the whole --settle window.
quiet_check() {
  if [ "$1" = true ]; then quiet_at=""; return 0; fi
  [ -n "$quiet_at" ] || quiet_at=$SECONDS
  [ $((SECONDS - quiet_at)) -lt "$settle_s" ] && return 0
  [ -z "$unrev" ] || finish 16 "UNREVIEWED $sha $unrev"
  finish 15 "QUIET $sha $(((SECONDS - quiet_at) / 60))"
}

github_review() {
  github_head || return 1
  local busy comments
  get gh api "repos/$path/issues/$num/comments" --paginate || return 1
  comments=$out
  busy=$(q 'any(.[]; (.user | isbot) and ((.body // "") | contains($mark)))' "$comments") || return 1
  unrev=""
  if [ "$busy" = false ]; then
    if [ -n "$requested" ]; then
      gh_requested "$comments" || return 1
    else
      get gh api "repos/$path/pulls/$num/reviews" --paginate || return 1
      gh_landed "$out" || return 1
    fi
  fi
  quiet_check "$busy"
}

gitlab_review() {
  gitlab_mr || return 1
  local busy notes
  get glab api "projects/$enc/merge_requests/$num/notes?per_page=100" --paginate || return 1
  notes=$out
  busy=$(q 'any(.[]; .system == false and ((.body // "") | contains($mark)) and ($bots == [] or (.author | isbot)))' "$notes") || return 1
  unrev=""
  if [ "$busy" = false ] && [ "$bots" != '[]' ]; then gl_landed "$notes" || return 1; fi
  quiet_check "$busy"
}

fails=0
while :; do
  if "${host}_${mode//-/_}"; then
    fails=0
  else
    # Only a clean empty read in the latest round may end NONE.
    at_bound=bound
    fails=$((fails + 1))
    if [ "$fails" -ge 5 ]; then
      { echo "watch-mr: five rounds in a row failed, last error:"; cat "$errf"; } >&2
      exit 3
    fi
  fi
  [ -n "$none_s" ] && [ "$at_bound" = none ] && [ "$SECONDS" -ge "$none_s" ] && finish 13 "NONE $sha"
  if [ "$SECONDS" -ge "$bound_s" ]; then
    [ "$at_bound" = none ] && [ "$mode" != post-merge ] && finish 13 "NONE $sha"
    [ -z "$unrev" ] || finish 16 "UNREVIEWED $sha $unrev"
    finish 12 "BOUND $sha $((SECONDS / 60))"
  fi
  left=$((bound_s - SECONDS))
  nap "$((interval < left ? interval : left))"
done
