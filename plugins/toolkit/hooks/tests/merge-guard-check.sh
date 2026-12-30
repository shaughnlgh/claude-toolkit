#!/usr/bin/env bash
# Exercises merge-guard.sh against stub claude, gh and glab first on PATH, scratch git repos and temp transcripts, which JSON fixtures cannot create.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters. Run directly, it supplies its own and prints a RESULT line.
# The temp directory is removed inline at the end, because run-all.sh owns the EXIT trap.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  PASS=0; FAIL=0; FAILED_NAMES=()
  MG_STANDALONE=1
fi

MG_GH_LINE='gh pr merge 5 --merge --match-head-commit abc1234'
MG_GL_LINE='glab mr merge 5 --sha abc1234 --auto-merge=false --yes'
# $1 case number. Prints a valid lowercase session id whose last group is always 12 digits.
_mg_id() { printf '%08x-0000-4000-8000-%012d' $((0xa0000000 + $1)) "$1"; }
MG_LEAD=$(_mg_id 1000)
MG_SID=$(_mg_id 1001)
MG_OPEN="You are the worker session worker-ship-demo. Your lead is the session \"lead-demo\", session id $MG_LEAD."
MG_CALLS=0

# $1 transcript path, $2 command, $3 agent id or empty, $4 cwd. Runs the hook as its caller's environment sets it and prints its stdout.
_mg_hook() {
  jq -nc --arg t "$1" --arg c "$2" --arg a "${3:-}" --arg w "${4:-$MG_REPO}" \
    '{session_id:"mg",transcript_path:$t,cwd:$w,tool_name:"Bash",tool_input:{command:$c}} + (if $a == "" then {} else {agent_id:$a} end)' \
    | PATH="$MG_TMP/bin:$PATH" TOOLKIT_PROJECTS_DIR="$MG_TMP/projects" MG_GH="$MG_TMP/gh" MG_GL="$MG_TMP/gl" "${MG_BASH:-bash}" "$ROOT/merge-guard.sh" 2>/dev/null
}

# $1 label, $2 1 when the check held. A missing hook file fails every case.
_mg_report() {
  [[ -f "$ROOT/merge-guard.sh" ]] || set -- "$1" 0
  if [[ $2 -eq 1 ]]; then
    printf '  PASS  merge-guard :: %s\n' "$1"
    PASS=$((PASS+1))
  else
    printf '  FAIL  merge-guard :: %s\n' "$1"
    FAIL=$((FAIL+1))
    FAILED_NAMES+=("merge-guard::$1")
  fi
}

# $1 label, $2 pass, deny or ask, $3 hook output.
_mg_check() {
  local ok=0 d
  d="$(printf '%s' "$3" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)"
  case "$2" in
    pass) [[ -z "$3" ]] && ok=1 ;;
    deny) [[ "$d" == deny ]] && ok=1 ;;
    ask) [[ "$d" == ask ]] && ok=1 ;;
  esac
  _mg_report "$1" "$ok"
}

# $1 label, $2 reason fragment, $3 hook output. Passes only on a deny whose reason holds the fragment.
_mg_deny_reason() {
  local ok=0
  [[ "$(printf '%s' "$3" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)" == deny \
    && "$(printf '%s' "$3" | jq -r '.hookSpecificOutput.permissionDecisionReason // empty' 2>/dev/null)" == *"$2"* ]] && ok=1
  _mg_report "$1" "$ok"
}

_mg_user() { jq -nc --arg c "$1" '{type:"user",message:{role:"user",content:$c}}'; }

# $1 transcript, $2 Bash command, $3 its stdout, $4 isSidechain of both records, default false, $5 isSidechain of the result record, default $4, $6 cwd of the tool_use record, none when empty. Appends the assistant tool_use record and the user tool_result record that pairs with it.
_mg_call() {
  MG_CALLS=$((MG_CALLS + 1))
  jq -nc --arg i "toolu_$MG_CALLS" --arg c "$2" --argjson s "${4:-false}" --arg w "${6:-}" '{type:"assistant",isSidechain:$s,message:{role:"assistant",content:[{type:"tool_use",id:$i,name:"Bash",input:{command:$c}}]}} + (if $w == "" then {} else {cwd:$w} end)' >> "$1"
  jq -nc --arg i "toolu_$MG_CALLS" --arg o "$3" --argjson s "${5:-${4:-false}}" '{type:"user",isSidechain:$s,message:{role:"user",content:[{type:"tool_result",tool_use_id:$i,content:$o}]}}' >> "$1"
}

# $1 starter session id, $2 plan note, $3 worker type, $4 id of the worker it starts, rest extra flags. Runs the real worker-spawn.sh as one plain call against the stub claude and keeps MG_SPAWN_CMD, MG_SPAWN_OUT and MG_SPAWN_RC.
# A --seat spawn starts in a fresh main checkout, any other in MG_SPAWN_DIR on branch MG_SPAWN_BRANCH, default the plan's worktree on feat/x, which the starter records as its worktree fact first.
# The session list names the started worker under another name, so its record reads the full id.
_mg_spawn() {
  local starter=$1 note=$2 type=$3 wid=$4 sp task rec dir; shift 4
  sp="$MG_TMP/sp/-mg/$starter/scratchpad"; task="$sp/task.md"; rec="$sp/worker-spawn-mode"
  dir="$MG_TMP/spdir/$wid"; mkdir -p "$sp" "$dir"
  if [[ " $* " == *" --seat "* ]]; then git init -q "$dir"; else dir=${MG_SPAWN_DIR:-$MG_WT}; fi
  [ "$type" != ship ] || HOME="$MG_TMP/home" CLAUDE_CODE_SESSION_ID=$starter TOOLKIT_PROJECTS_DIR="$MG_TMP/projects" python3 -I "$ROOT/../scripts/worktree-fact.py" record --scratchpad "$sp" --plan mgpath --path "$dir" --branch "${MG_SPAWN_BRANCH:-feat/x}" >/dev/null \
    || echo "FATAL: the worktree fact for $dir was not recorded" >&2
  printf '[{"id":"%s","sessionId":"%s","name":"mg-listed","kind":"background","pid":4242,"cwd":"%s","status":"idle","state":"working"}]\n' "${wid:0:8}" "$wid" "$dir" > "$MG_TMP/agents.json"
  printf 'do the thing\n' > "$task"; touch -t 202001010000 "$task"; printf 'permission_mode: auto\n' > "$rec"
  printf '%s' "${wid:0:8}" > "$MG_TMP/spawned/short"; rm -f "$MG_TMP/spawned/prompt"
  MG_SPAWN_CMD="bash $(cd "$ROOT/.." && pwd)/scripts/worker-spawn.sh --scratchpad '$sp' --type $type --key mgpath --plan mgpath --note '$note' --lead-name lead-demo --model opus --effort high --task-file '$task' --cwd '$dir' $*"
  MG_SPAWN_OUT=$(HOME="$MG_TMP/home" CLAUDE_CODE_SESSION_ID=$starter TOOLKIT_AGENTS_FILE="$MG_TMP/agents.json" TOOLKIT_PROJECTS_DIR="$MG_TMP/projects" PATH="$MG_TMP/bin:$PATH" bash -c "$MG_SPAWN_CMD" 2>"$MG_TMP/spawn.err")
  MG_SPAWN_RC=$?
}

# $1 case number, $2 plan note, $3 worker type, rest extra flags. Makes the lead transcript, runs the spawn and writes the rendered prompt as the new worker's first user record. RL_OPEN, when set, is the starter's first line. Sets RL, RW and RWID.
_mg_real() {
  local n=$1 note=$2 type=$3; shift 3
  RLID=$(_mg_id "$n"); RWID=$(_mg_id $((n + 100)))
  RL="$MG_TMP/projects/-mg/$RLID.jsonl"; RW="$MG_TMP/rp$n/$RWID.jsonl"
  mkdir -p "${RL%/*}" "${RW%/*}"; _mg_user "${RL_OPEN:-ship the thing}" > "$RL"
  _mg_spawn "$RLID" "$note" "$type" "$RWID" "$@"
  _mg_user "$(cat "$MG_TMP/spawned/prompt")" > "$RW"
}

# $1 path, $2 plan note path or none, $3 flows line, $4 lead transcript offset, default 0, or - for no offset line, $5 lead session id, default MG_LEAD
_mg_worker() {
  local o="${4:-0}" x=""
  [ "$o" = - ] || x=$'\nLead transcript offset: '"$o"
  mkdir -p "${1%/*}"; printf '%s\n' "$(_mg_user "${MG_OPEN/$MG_LEAD/${5:-$MG_LEAD}}"$'\nTask: ship it\nPlan note: '"$2"$'\nFlows granted: '"$3$x")" > "$1"
}

# $1 dir, $2 CLAUDE.md text or empty, committed on main. A repo on feat/x whose origin HEAD is main and whose origin also holds develop.
_mg_repo() {
  git init -q -b main "$1" && git init -q --bare -b main "$1.git" || return 1
  [[ -z "$2" ]] || printf '%s\n' "$2" > "$1/CLAUDE.md"
  (
    cd "$1" && git add -A && git -c commit.gpgsign=false -c user.name=t -c user.email=t@t commit -q --allow-empty -m init \
      && git remote add origin "$1.git" && git push -q origin main && git branch develop && git push -q origin develop && git remote set-head origin main && git checkout -q -b feat/x
  ) >/dev/null 2>&1
}

# $1 recording session, $2 plan, $3 checkout, $4 its branch, $5 and $6 the package and the top-level worktree of a nested module. Records the fact as that session from its own scratchpad and fails unless it reads RECORDED.
_mg_rec() {
  local sp="$MG_TMP/sp/-mg/$1/scratchpad" o; local -a m=()
  mkdir -p "$sp"
  [ -z "${5:-}" ] || m=(--module "$5" --within "$6")
  o=$(HOME="$MG_TMP/home" CLAUDE_CODE_SESSION_ID=$1 TOOLKIT_PROJECTS_DIR="$MG_TMP/projects" python3 -I "$ROOT/../scripts/worktree-fact.py" record --scratchpad "$sp" \
    --plan "$2" --path "$3" --branch "$4" ${m[@]+"${m[@]}"} 2>/dev/null)
  [ "${o%% *}" = RECORDED ]
}

# $1 folder, $2 branch. A repo of its own with one commit and a bare origin at $1.git whose HEAD is main, on that branch.
_mg_nested() {
  { git init -q -b main "$1" && git init -q --bare -b main "$1.git" \
    && git -C "$1" -c commit.gpgsign=false -c user.name=t -c user.email=t@t commit -q --allow-empty --no-verify -m init \
    && git -C "$1" remote add origin "$1.git" && git -C "$1" push -q origin main && git -C "$1" remote set-head origin main && git -C "$1" switch -q -c "$2"; } >/dev/null 2>&1
}

# $1 base the GitHub stub reports for the PR, $2 base the GitLab stub reports for the MR, default $1. Overwrites the green view answers.
_mg_bases() {
  echo '{"headRefName":"feat/x","headRefOid":"abc1234def00","baseRefName":"'"$1"'","isCrossRepository":false,"statusCheckRollup":[]}' > "$MG_TMP/gh/view-main.json"
  echo '{"source_branch":"feat/x","sha":"abc1234def00","target_branch":"'"${2:-$1}"'","source_project_id":9,"target_project_id":9}' > "$MG_TMP/gl/view.json"
}

# $1 head branch the GitHub stub reports for the PR, $2 its base, default main. Overwrites the green view answer.
_mg_head() { echo '{"headRefName":"'"$1"'","headRefOid":"abc1234def00","baseRefName":"'"${2:-main}"'","isCrossRepository":false,"statusCheckRollup":[]}' > "$MG_TMP/gh/view-main.json"; }

# $1 JSON array of GraphQL review nodes. Writes them as the one page the GitHub stub serves for the reviews read.
_mg_reviews() { jq -c '{data:{repository:{pullRequest:{reviews:{pageInfo:{hasNextPage:false,hasPreviousPage:false,endCursor:null},nodes:.}}}}}' <<<"$1" > "$MG_TMP/gh/reviews.json"; }

MG_TABLE="$ROOT/../scripts/tests/lib/review-landing.json"
# $1 row index of the shared review table, $2 head branch the GitHub stub reports. Serves that row's payloads for a PR at the table's head.
# The row's run commits are served as commits of the PR, because the guard binds a review to the PR's commits read at the pinned head.
_mg_row() {
  local th; th=$(jq -r .head "$MG_TABLE")
  _mg_reset
  jq -nc --arg b "$2" --arg h "$th" '{headRefName:$b,headRefOid:$h,baseRefName:"main",isCrossRepository:false,statusCheckRollup:[]}' > "$MG_TMP/gh/view-main.json"
  jq -c --arg h "$th" ".rows[$1] | {commits: ([\$h] + .runShas | map({oid: .}))}" "$MG_TABLE" > "$MG_TMP/gh/view-bot.json"
  _mg_reviews "$(jq -c ".rows[$1].reviews" "$MG_TABLE")"
  jq -c ".rows[$1].comments" "$MG_TABLE" > "$MG_TMP/gh/comments.json"
}

# $1 label, $2 the row's expect, $3 hook output. A landed row passes, a mismatch row is the review deny that names the other account type, and any other row is the review deny.
_mg_landing() {
  case $2 in
    landed) _mg_check "$1" pass "$3" ;;
    mismatch) _mg_deny_reason "$1" "account of that name has one on a commit of the PR, while the MR review bot line names a" "$3" ;;
    *) _mg_deny_reason "$1" "has landed on a commit of gh #5" "$3" ;;
  esac
}

# Writes the green stub answers and clears every sleep and fail marker.
_mg_reset() {
  local g="$MG_TMP/gh" l="$MG_TMP/gl"
  rm -f "$g"/sleep-* "$g"/fail-* "$l"/fail-*
  echo '{"headRefName":"feat/x","headRefOid":"abc1234def00","baseRefName":"main","isCrossRepository":false,"statusCheckRollup":[{"conclusion":"SUCCESS","status":"COMPLETED"},{"state":"SUCCESS"}]}' > "$g/view-main.json"
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":true}]}}}}}' > "$g/threads.json"
  echo '{"commits":[{"oid":"1111111aaaa0"},{"oid":"abc1234def00"}]}' > "$g/view-bot.json"
  _mg_reviews '[]'
  echo '[]' > "$g/comments.json"
  echo '{"source_branch":"feat/x","sha":"abc1234def00","target_branch":"main","source_project_id":9,"target_project_id":9}' > "$l/view.json"
  echo '{"detailed_merge_status":"mergeable"}' > "$l/status.json"
  echo '[{"notes":[{"resolvable":true,"resolved":true}]}]' > "$l/discussions.json"
  echo '[{"id":"abc1234def00"}]' > "$l/commits.json"
  echo '{"approved_by":[]}' > "$l/approvals.json"
}

run_merge_guard_checks() {
  local out lead w s sub t0 t1
  # The canonical path, because the cd form takes a recorded dir only as written canonically.
  MG_TMP="$(mktemp -d)" && MG_TMP="$(cd "$MG_TMP" && pwd -P)" || { echo "FATAL: mktemp failed for the merge-guard checks" >&2; return 1; }
  unset CLAUDE_CONFIG_DIR
  local TOOLKIT_STATE_DIR="$MG_TMP/state"
  export TOOLKIT_STATE_DIR
  mkdir -p "$MG_TMP/bin" "$MG_TMP/gh" "$MG_TMP/gl" "$MG_TMP/nojq" "$MG_TMP/spawned" "$MG_TMP/home"
  { printf "#!/bin/sh\nT='%s'\n" "$MG_TMP"; cat <<'STUB'; } > "$MG_TMP/bin/claude"
if [ "$1" = "--help" ]; then
  [ -f "$T/nobg" ] || echo "  --bg  run in the background"
  exit 0
fi
bg="" name="" prev="" last=""
for a in "$@"; do
  [ "$prev" = -n ] && name=$a
  [ "$a" = --bg ] && bg=1
  prev=$a last=$a
done
if [ -n "$bg" ]; then
  printf '%s' "$last" > "$T/spawned/prompt"
  printf 'backgrounded · %s · %s\n' "$(cat "$T/spawned/short")" "$name"
fi
exit 0
STUB
  cat > "$MG_TMP/bin/gh" <<'STUB'
#!/bin/sh
case "$1 $2" in
  "pr view") f=view-main.json; case "$*" in *commits*) g=view-bot.json ;; esac ;;
  "api graphql") f=reviews.json; case "$*" in *reviewThreads*) f=threads.json ;; esac ;;
  "api repos/"*) f=comments.json ;;
  *) exit 2 ;;
esac
for x in $f $g; do
  [ -f "$MG_GH/fail-$x" ] && exit 1
  [ -f "$MG_GH/sleep-$x" ] && sleep 30
done
if [ -n "$g" ]; then jq -s add "$MG_GH/$f" "$MG_GH/$g"; else cat "$MG_GH/$f"; fi
STUB
  cat > "$MG_TMP/bin/glab" <<'STUB'
#!/bin/sh
case "$*" in
  "mr view "*) f=view.json ;;
  *"/discussions"*) f=discussions.json ;;
  *"/commits"*) f=commits.json ;;
  *"/approvals") f=approvals.json ;;
  *"/merge_requests/5") f=status.json ;;
  *) exit 2 ;;
esac
[ -f "$MG_GL/fail-$f" ] && exit 1
cat "$MG_GL/$f"
STUB
  chmod +x "$MG_TMP/bin/claude" "$MG_TMP/bin/gh" "$MG_TMP/bin/glab"
  ln -s "$(command -v cat)" "$MG_TMP/nojq/cat"; ln -s "$(command -v grep)" "$MG_TMP/nojq/grep"
  unset TOOLKIT_LEAD_FLOWS MERGE_GUARD_READ_SECONDS
  MG_REPO="$MG_TMP/repo"; _mg_repo "$MG_REPO" "" || { echo "FATAL: the merge-guard fixture repo failed" >&2; return 1; }
  _mg_repo "$MG_TMP/repob" 'MR review bot: chatgpt-codex-connector[bot]' || { echo "FATAL: the merge-guard bot repo failed" >&2; return 1; }
  _mg_repo "$MG_TMP/repod" 'Base branch: develop' || { echo "FATAL: the merge-guard develop repo failed" >&2; return 1; }
  _mg_reset

  printf -- '---\nceiling: merge\n---\n' > "$MG_TMP/plan-ceiling.md"
  printf -- '---\nceiling: merge\nbase_branch: develop\n---\n' > "$MG_TMP/plan-dev.md"
  lead="$MG_TMP/projects/-mg/$MG_LEAD.jsonl"; mkdir -p "${lead%/*}"; _mg_user 'ship the thing' > "$lead"
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key demo --plan demo --note '$MG_TMP/plan-ceiling.md' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${MG_SID:0:8} worker-ship-demo $MG_SID"
  w="$MG_TMP/wk/$MG_SID.jsonl"; _mg_worker "$w" "$MG_TMP/plan-ceiling.md" 'run the ship flow on the plan note up to the ceiling merge.'

  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a worker and the pinned GitHub line pass" pass "$out"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a worker and the pinned GitLab line pass" pass "$out"
  out="$(_mg_hook "$w" "$MG_GH_LINE --admin")"
  _mg_check "a worker and the pinned line with --admin is denied" deny "$out"
  out="$(_mg_hook "$w" "$MG_GH_LINE && echo done")"
  _mg_check "a pinned line joined to another command with && is denied" deny "$out"
  out="$(_mg_hook "$lead" "$MG_GH_LINE")"
  _mg_check "a lead and the pinned line is denied" deny "$out"
  out="$(_mg_hook "$lead" "$MG_GH_LINE")"
  _mg_report "the lead denial names the ship worker" "$([[ "$out" == *'--type ship'* ]] && echo 1 || echo 0)"

  sub="$MG_TMP/lsess"; _mg_user 'ship the thing' > "$sub.jsonl"; mkdir -p "$sub/subagents"
  out="$(_mg_hook "$sub/subagents/agent-a.jsonl" "$MG_GH_LINE" agent-a)"
  _mg_check "a lead's subagent and the pinned line is denied" deny "$out"

  _mg_user 'ship the thing' > "$MG_TMP/plain.jsonl"
  : > "$MG_TMP/nobg"
  out="$(_mg_hook "$MG_TMP/plain.jsonl" "$MG_GH_LINE")"
  rm -f "$MG_TMP/nobg"
  _mg_check "a plain session with no --bg and the pinned line gets ask" ask "$out"
  out="$(TOOLKIT_LEAD_FLOWS=1 _mg_hook "$MG_TMP/plain.jsonl" "$MG_GH_LINE")"
  _mg_check "TOOLKIT_LEAD_FLOWS=1 with the pinned line gets ask" ask "$out"
  out="$(_mg_hook "$w" "gh pr view 5")"
  _mg_check "gh pr view 5 gives no output" pass "$out"

  echo '{"headRefName":"other","headRefOid":"abc1234def00","baseRefName":"main","isCrossRepository":false,"statusCheckRollup":[]}' > "$MG_TMP/gh/view-main.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a worker's pinned line for a PR whose head branch is another branch is denied" deny "$out"
  _mg_bases develop
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a PR whose base is develop with no base configured is denied" deny "$out"
  echo '{"headRefName":"feat/x","headRefOid":"abc1234def00","baseRefName":"main","isCrossRepository":true,"statusCheckRollup":[]}' > "$MG_TMP/gh/view-main.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a fork PR is denied" deny "$out"
  echo '{"headRefName":"feat/x","headRefOid":"fff9999def00","baseRefName":"main","isCrossRepository":false,"statusCheckRollup":[]}' > "$MG_TMP/gh/view-main.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a head commit that does not start with the pinned sha is denied" deny "$out"
  _mg_reset; : > "$MG_TMP/gh/fail-view-main.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a failed host read is denied" deny "$out"
  _mg_reset
  echo '{"headRefName":"feat/x","headRefOid":"abc1234def00","baseRefName":"main","isCrossRepository":false,"statusCheckRollup":[{"conclusion":"FAILURE","status":"COMPLETED"}]}' > "$MG_TMP/gh/view-main.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a worker's pinned line with a failing check is denied" deny "$out"
  echo '{"headRefName":"feat/x","headRefOid":"abc1234def00","baseRefName":"main","isCrossRepository":false,"statusCheckRollup":[{"conclusion":"","status":"IN_PROGRESS"}]}' > "$MG_TMP/gh/view-main.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a worker's pinned line with a check still running is denied" deny "$out"
  _mg_reset
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":false},"nodes":[{"isResolved":true},{"isResolved":false}]}}}}}' > "$MG_TMP/gh/threads.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a worker's pinned line with an unresolved thread is denied" deny "$out"
  _mg_reset
  echo '{"source_branch":"other","sha":"abc1234def00","target_branch":"main","source_project_id":9,"target_project_id":9}' > "$MG_TMP/gl/view.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab MR whose source branch is another branch is denied" deny "$out"
  _mg_reset; echo '{"detailed_merge_status":"ci_still_running"}' > "$MG_TMP/gl/status.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab MR that is not mergeable is denied" deny "$out"
  _mg_reset; echo '[{"notes":[{"resolvable":true,"resolved":false}]}]' > "$MG_TMP/gl/discussions.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab MR with an unresolved discussion is denied" deny "$out"
  _mg_reset

  s="$MG_TMP/wsess/$MG_SID"; mkdir -p "$s/subagents/workflows/wf_x"; _mg_worker "$s.jsonl" "$MG_TMP/plan-ceiling.md" 'run the ship flow on the plan note up to the ceiling merge.'
  out="$(_mg_hook "$s/subagents/workflows/wf_x/agent-y.jsonl" "$MG_GH_LINE" agent-y)"
  _mg_check "a worker's workflow agent with the pinned line passes" pass "$out"
  s="$MG_TMP/lsess2"; mkdir -p "$s/subagents/workflows/wf_x"; _mg_user 'ship the thing' > "$s.jsonl"
  out="$(_mg_hook "$s/subagents/workflows/wf_x/agent-y.jsonl" "$MG_GH_LINE" agent-y)"
  _mg_check "a lead's workflow agent with the pinned line is denied" deny "$out"
  out="$(_mg_hook "$w" "$MG_GH_LINE" agent-z)"
  _mg_check "agent_id set with a worker's own transcript_path is judged by that transcript and passes" pass "$out"
  out="$(_mg_hook "$lead" "$MG_GH_LINE" agent-z)"
  _mg_check "agent_id set with a lead's own transcript_path is judged by that transcript and is denied" deny "$out"

  out="$(jq -nc --arg c "$MG_GH_LINE" '{tool_input:{command:$c}}' | PATH="$MG_TMP/nojq" "$(command -v bash)" "$ROOT/merge-guard.sh" 2>/dev/null)"
  _mg_check "with no jq on PATH a merge line is denied" deny "$out"
  out="$(jq -nc --arg c 'gh pr view 5' '{tool_input:{command:$c}}' | PATH="$MG_TMP/nojq" "$(command -v bash)" "$ROOT/merge-guard.sh" 2>/dev/null)"
  _mg_check "with no jq on PATH gh pr view 5 passes" pass "$out"
  out="$(jq -nc --arg c "grep -rn 'gh pr merge' docs" '{tool_input:{command:$c}}' | PATH="$MG_TMP/nojq" "$(command -v bash)" "$ROOT/merge-guard.sh" 2>/dev/null)"
  _mg_check "with no jq on PATH a grep for gh pr merge passes" pass "$out"

  _mg_worker "$MG_TMP/w-mr.jsonl" "$MG_TMP/plan-ceiling.md" 'run the ship flow on the plan note up to the ceiling mr.'
  out="$(_mg_hook "$MG_TMP/w-mr.jsonl" "$MG_GH_LINE")"
  _mg_check "a worker whose prompt reads up to the ceiling mr and whose note holds ceiling merge is denied" deny "$out"
  _mg_report "that denial hands the user the pinned line to run with !" "$([[ "$out" == *"$MG_GH_LINE"* && "$out" == *' ! '* ]] && echo 1 || echo 0)"
  printf -- '---\nceiling: mr\nmerge_authorized: 5\n---\n' > "$MG_TMP/plan-5.md"
  _mg_worker "$MG_TMP/w-5.jsonl" "$MG_TMP/plan-5.md" 'run the ship flow on the plan note up to the ceiling mr.'
  out="$(_mg_hook "$MG_TMP/w-5.jsonl" "$MG_GH_LINE")"
  _mg_check "a worker at ceiling mr whose plan note holds merge_authorized for the line's number is denied" deny "$out"
  _mg_worker "$MG_TMP/w-none.jsonl" none 'run the ship flow on the plan note up to the ceiling merge.'
  out="$(_mg_hook "$MG_TMP/w-none.jsonl" "$MG_GH_LINE")"
  _mg_check "a worker transcript whose first line reads Plan note: none is denied" deny "$out"
  _mg_worker "$MG_TMP/w-gone.jsonl" "$MG_TMP/missing.md" 'run the ship flow on the plan note up to the ceiling mr.'
  out="$(_mg_hook "$MG_TMP/w-gone.jsonl" "$MG_GH_LINE")"
  _mg_check "a worker at ceiling mr whose plan note cannot be read is denied" deny "$out"

  echo '{"headRefName":"feat/x","headRefOid":"abc1234def00","baseRefName":"main","isCrossRepository":false,"statusCheckRollup":[]}' > "$MG_TMP/gh/view-main.json"
  : > "$MG_TMP/gh/sleep-view-main.json"
  t0=$SECONDS; out="$(MERGE_GUARD_READ_SECONDS=1 _mg_hook "$w" "$MG_GH_LINE")"; t1=$SECONDS
  _mg_check "with MERGE_GUARD_READ_SECONDS=1 a stub gh that sleeps 30 s past the bound is denied" deny "$out"
  _mg_report "that denial arrives before the stub finishes sleeping" "$([[ $((t1 - t0)) -lt 20 ]] && echo 1 || echo 0)"
  _mg_reset

  for s in "$lead" "$w"; do
    t="$([[ "$s" == "$lead" ]] && echo lead || echo worker)"
    out="$(_mg_hook "$s" "grep -rn 'gh pr merge.*--match-head-commit' docs")"
    _mg_check "a $t's grep whose pattern holds gh pr merge and --match-head-commit passes" pass "$out"
    out="$(_mg_hook "$s" "git commit -m \"ship: $MG_GH_LINE\"")"
    _mg_check "a $t's git commit whose message holds the pinned line passes" pass "$out"
    out="$(_mg_hook "$s" 'gh pr comment 5 --body "run gh pr merge 5 after review"')"
    _mg_check "a $t's gh pr comment whose text holds gh pr merge passes" pass "$out"
  done
  out="$(_mg_hook "$lead" 'FOO=1 gh pr merge 5 --merge')"
  _mg_check "a lead's FOO=1 gh pr merge is denied" deny "$out"
  out="$(_mg_hook "$w" 'env GH_REPO=x gh pr merge 5 --merge')"
  _mg_check "a worker's env GH_REPO=x gh pr merge is denied" deny "$out"
  out="$(_mg_hook "$lead" "bash -c 'gh pr merge 5 --merge'")"
  _mg_check "a lead's bash -c gh pr merge is denied" deny "$out"
  out="$(_mg_hook "$w" 'gh pr merge 5 --squash --admin')"
  _mg_check "a worker's gh pr merge --squash --admin is denied" deny "$out"
  out="$(_mg_hook "$w" "GH_REPO=x $MG_GH_LINE")"
  _mg_check "a worker's GH_REPO=x prefix on the pinned line is denied" deny "$out"
  out="$(_mg_hook "$w" "echo go; $MG_GH_LINE")"
  _mg_check "a worker's pinned line after a semicolon is denied" deny "$out"

  MG_REPO="$MG_TMP/repob"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a worker's pinned line with no review or receipt comment from the review bot is denied" deny "$out"
  _mg_reviews '[{"state":"COMMENTED","body":"","commit":{"oid":"1111111aaaa0"},"author":{"login":"chatgpt-codex-connector","__typename":"Bot"},"comments":{"nodes":[{"replyTo":null}]}}]'
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a review from the bot on an earlier commit with green checks and no open thread passes" pass "$out"
  _mg_reviews '[{"state":"COMMENTED","body":"","commit":{"oid":"abc1234def00"},"author":{"login":"someone-else","__typename":"Bot"},"comments":{"nodes":[{"replyTo":null}]}}]'
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a review from another account does not count" deny "$out"
  _mg_reviews '[]'
  echo '[{"user":{"login":"chatgpt-codex-connector[bot]","type":"Bot"},"body":"<!-- codex-review-receipt:v1 -->\nReviewed abc1234."}]' > "$MG_TMP/gh/comments.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a receipt comment from the bot that names a commit of the PR passes" pass "$out"
  _mg_reset; : > "$MG_TMP/gh/fail-reviews.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_deny_reason "a failed reviews read is denied as unreadable" "the host read for gh #5 reviews failed or timed out" "$out"
  _mg_reset; : > "$MG_TMP/gh/sleep-view-bot.json"
  out="$(MERGE_GUARD_READ_SECONDS=1 _mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "with MERGE_GUARD_READ_SECONDS=1 a review read that sleeps 30 s is denied" deny "$out"
  _mg_reset
  _mg_reviews '[{"state":"COMMENTED","body":"","commit":{"oid":"9999999aaaa0"},"author":{"login":"chatgpt-codex-connector","__typename":"Bot"},"comments":{"nodes":[{"replyTo":null}]}}]'
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a review from the bot on a commit outside the PR does not count" deny "$out"
  _mg_reviews '[]'
  echo '[{"user":{"login":"chatgpt-codex-connector[bot]","type":"Bot"},"body":"<!-- codex-review-receipt:v1 -->\nReviewing..."}]' > "$MG_TMP/gh/comments.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a comment from the bot that names no commit does not count" deny "$out"
  _mg_reset
  rm "$MG_TMP/repob/CLAUDE.md"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  git -C "$MG_TMP/repob" checkout -q -- CLAUDE.md
  _mg_check "a MR review bot line deleted from the working tree still binds" deny "$out"
  _mg_reset
  MG_REPO="$MG_TMP/repo"
  echo '{"data":{"repository":{"pullRequest":{"reviewThreads":{"pageInfo":{"hasNextPage":true},"nodes":[{"isResolved":true}]}}}}}' > "$MG_TMP/gh/threads.json"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a PR with more than 100 review threads and every listed thread resolved is denied" deny "$out"
  _mg_reset
  MG_REPO="$MG_TMP/repob"

  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab MR with no review proof from the bot is denied" deny "$out"
  echo '[{"notes":[{"resolvable":false,"system":false,"author":{"username":"chatgpt-codex-connector"},"body":"Reviewed abc1234."}]}]' > "$MG_TMP/gl/discussions.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab note from the bot that names a commit of the MR passes" pass "$out"
  echo '[{"notes":[{"resolvable":false,"system":false,"author":{"username":"chatgpt-codex-connector"},"body":"Looks fine."}]}]' > "$MG_TMP/gl/discussions.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab note from the bot that names no commit is denied" deny "$out"
  echo '{"approved_by":[{"user":{"username":"chatgpt-codex-connector"}}]}' > "$MG_TMP/gl/approvals.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab approval from the bot passes" pass "$out"
  echo '{"approved_by":[{"user":{"username":"chatgpt-codex-connector[bot]"}}]}' > "$MG_TMP/gl/approvals.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab approval from the bot's username with [bot] passes" pass "$out"
  _mg_reset
  MG_REPO="$MG_TMP/repo"

  # Every row of the shared review table that the ship runner harness and the watch suite also run, each from a repo whose MR review bot line names the row's asked login.
  local tline rows i name asked want rv
  tline="gh pr merge 5 --merge --match-head-commit $(jq -r .head "$MG_TABLE")"; rows=$(jq '.rows | length' "$MG_TABLE")
  for ((i = 0; i < rows; i++)); do
    name=$(jq -r ".rows[$i].name" "$MG_TABLE"); asked=$(jq -r ".rows[$i].asked" "$MG_TABLE"); want=$(jq -r ".rows[$i].expect" "$MG_TABLE")
    rv="$MG_TMP/rv/$(printf %s "$asked" | cksum | cut -d' ' -f1)"
    [ -d "$rv" ] || _mg_repo "$rv" "MR review bot: $asked" || { echo "FATAL: the review table repo for $asked failed" >&2; return 1; }
    _mg_row "$i" feat/x
    out="$(_mg_hook "$w" "$tline" "" "$rv")"
    _mg_landing "review table: $name" "$want" "$out"
  done
  _mg_reset

  echo '{"source_branch":"feat/x","sha":"fff9999def00","target_branch":"main","source_project_id":9,"target_project_id":9}' > "$MG_TMP/gl/view.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab MR whose head commit does not start with the pinned sha is denied" deny "$out"
  echo '{"source_branch":"feat/x","sha":"abc1234def00","target_branch":"dev","source_project_id":9,"target_project_id":9}' > "$MG_TMP/gl/view.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab MR whose target is not the expected base is denied" deny "$out"
  echo '{"source_branch":"feat/x","sha":"abc1234def00","target_branch":"main","source_project_id":8,"target_project_id":9}' > "$MG_TMP/gl/view.json"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a GitLab fork MR is denied" deny "$out"
  _mg_reset

  local devsid; devsid=$(_mg_id 1010)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key dev --plan dev --note '$MG_TMP/plan-dev.md' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${devsid:0:8} worker-ship-dev $devsid"
  _mg_worker "$MG_TMP/wdev/$devsid.jsonl" "$MG_TMP/plan-dev.md" 'run the ship flow on the plan note up to the ceiling merge.'
  _mg_bases develop
  MG_REPO="$MG_TMP/repod"
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a Base branch: develop line on the default branch and a PR aimed at develop passes" pass "$out"
  out="$(_mg_hook "$MG_TMP/wdev/$devsid.jsonl" "$MG_GH_LINE")"
  _mg_check "a Base branch: develop line and a note holding base_branch: develop with a PR aimed at develop passes" pass "$out"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a Base branch: develop line and a GitLab MR aimed at develop passes" pass "$out"
  _mg_bases main
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  _mg_check "a Base branch: develop line and a PR aimed at main is denied" deny "$out"
  out="$(_mg_hook "$w" "$MG_GL_LINE")"
  _mg_check "a Base branch: develop line and a GitLab MR aimed at main is denied" deny "$out"
  MG_REPO="$MG_TMP/repo"
  _mg_bases develop
  out="$(_mg_hook "$MG_TMP/wdev/$devsid.jsonl" "$MG_GH_LINE")"
  _mg_check "a note holding base_branch: develop with no Base branch: line and a PR aimed at develop passes" pass "$out"
  _mg_bases main
  out="$(_mg_hook "$MG_TMP/wdev/$devsid.jsonl" "$MG_GH_LINE")"
  _mg_check "a note holding base_branch: develop and a PR aimed at main is denied" deny "$out"
  printf 'Base branch: develop\n' > "$MG_TMP/repo/CLAUDE.md"
  _mg_bases develop
  out="$(_mg_hook "$w" "$MG_GH_LINE")"
  rm -f "$MG_TMP/repo/CLAUDE.md"
  _mg_check "a Base branch: develop line only in the working tree and a PR aimed at develop is denied" deny "$out"
  _mg_bases main
  _mg_worker "$MG_TMP/w-dev-gone.jsonl" "$MG_TMP/missing.md" 'run the ship flow on the plan note up to the ceiling merge.'
  out="$(_mg_hook "$MG_TMP/w-dev-gone.jsonl" "$MG_GH_LINE")"
  _mg_check "a worker at ceiling merge whose plan note cannot be read is denied" deny "$out"
  MG_REPO="$MG_TMP/repob"
  _mg_bases develop
  out="$(_mg_hook "$MG_TMP/wdev/$devsid.jsonl" "$MG_GH_LINE")"
  _mg_check "a note that names the base does not drop the review bot requirement" deny "$out"
  MG_REPO="$MG_TMP/repo"
  _mg_reset

  printf '#!/bin/sh\nif [ -f "%s/dated" ]; then echo 1002; else : > "%s/dated"; echo 1000; fi\n' "$MG_TMP" "$MG_TMP" > "$MG_TMP/bin/date"; chmod +x "$MG_TMP/bin/date"
  out="$(MERGE_GUARD_TOTAL_SECONDS=2 _mg_hook "$w" "$MG_GH_LINE")"
  rm -f "$MG_TMP/bin/date" "$MG_TMP/dated"
  _mg_check "a read that starts with the total deadline used up is denied" deny "$out"

  for s in "$lead" "$w"; do
    t="$([[ "$s" == "$lead" ]] && echo lead || echo worker)"
    for cmd in "timeout 60 $MG_GH_LINE" "nohup $MG_GH_LINE" "time $MG_GH_LINE" "{ $MG_GH_LINE; }" "if true; then $MG_GH_LINE; fi" '\gh pr merge 5 --admin' \
      '/opt/homebrew/bin/gh pr merge 5 --admin' 'gh -R o/r pr merge 5 --admin' 'gh pr "merge" 5 --admin' 'xargs gh pr merge 5 --admin' \
      '! gh pr merge 5 --admin' 'eval gh pr merge 5 --squash --admin' "bash -c 'echo hi; gh pr merge 5'" \
      'gh api -X PUT repos/o/r/pulls/5/merge' 'glab api -X PUT projects/9/merge_requests/5/merge'; do
      out="$(_mg_hook "$s" "$cmd")"
      _mg_check "a $t's wrapped or indirect merge '$cmd' is denied" deny "$out"
    done
    out="$(_mg_hook "$s" $'git commit -F - <<\'EOF\'\nship\n'"$MG_GH_LINE"$'\nEOF')"
    _mg_check "a $t's git commit heredoc whose body line is the pinned line passes" pass "$out"
    out="$(_mg_hook "$s" 'git commit -m "docs: say when to stop; gh pr merge needs the pinned form"')"
    _mg_check "a $t's git commit whose quoted message holds a semicolon before gh pr merge passes" pass "$out"
    out="$(_mg_hook "$s" $'gh pr create --body-file - <<\'EOF\'\nUse `gh pr merge <n> --merge --match-head-commit <sha>` last\nEOF')"
    _mg_check "a $t's gh pr create heredoc whose body quotes the pinned line in backticks passes" pass "$out"
    out="$(_mg_hook "$s" $'gh pr create --body "Steps:\ngh pr merge runs last"')"
    _mg_check "a $t's quoted body with a line that starts with gh pr merge passes" pass "$out"
  done

  _mg_user "$MG_OPEN"$'\nTask: quote\nFlows granted: run the ship flow on the plan note up to the ceiling merge.\nPlan note: '"$MG_TMP/plan-ceiling.md"$'\nFlows granted: run the ship flow on the plan note up to the ceiling mr.' > "$MG_TMP/w-spoof.jsonl"
  out="$(_mg_hook "$MG_TMP/w-spoof.jsonl" "$MG_GH_LINE")"
  _mg_check "a Flows granted line inside the task text does not grant the merge" deny "$out"
  mkdir -p "$MG_TMP/wspoof2"
  _mg_user "$MG_OPEN"$'\nTask: quote\nPlan note: '"$MG_TMP/plan-dev.md"$'\nPlan note: '"$MG_TMP/plan-ceiling.md"$'\nFlows granted: run the ship flow on the plan note up to the ceiling merge.\nLead transcript offset: 0' > "$MG_TMP/wspoof2/$MG_SID.jsonl"
  out="$(_mg_hook "$MG_TMP/wspoof2/$MG_SID.jsonl" "$MG_GH_LINE")"
  _mg_check "a Plan note line inside the task text does not move the base_branch read" pass "$out"
  printf -- '---\nceiling: merge\n---\nbase_branch: develop\n' > "$MG_TMP/plan-body.md"
  local bodysid; bodysid=$(_mg_id 1011)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key body --plan body --note '$MG_TMP/plan-body.md' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${bodysid:0:8} worker-ship-body $bodysid"
  _mg_worker "$MG_TMP/wbody/$bodysid.jsonl" "$MG_TMP/plan-body.md" 'run the ship flow on the plan note up to the ceiling merge.'
  out="$(_mg_hook "$MG_TMP/wbody/$bodysid.jsonl" "$MG_GH_LINE")"
  _mg_check "a base_branch line in the note body does not move the base" pass "$out"

  . "$ROOT/../scripts/tests/lib/several-repos-fixture.sh" && mkdir -p "$MG_TMP/sr" && several_repos_fixture "$MG_TMP/sr" \
    || { echo "FATAL: the several-repos fixture failed" >&2; return 1; }
  { _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_WT1" "$SR_BRANCH1" && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_WT2" "$SR_BRANCH2"; } \
    || { echo "FATAL: the several-repos worktree records failed" >&2; return 1; }
  local srsid sw shape="a merge runs only as" up="run the ship flow on the plan note up to the ceiling merge." nofact="the lead recorded no worktree or module checkout of plan $SR_PLAN at"
  srsid=$(_mg_id 1002); sw="$MG_TMP/wsr/$srsid.jsonl"
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key sr --plan $SR_PLAN --note '$SR_NOTE' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${srsid:0:8} worker-ship-sr $srsid"
  _mg_worker "$sw" "$SR_NOTE" "$up"
  _mg_head "$SR_BRANCH1"
  out="$(_mg_hook "$sw" "$MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the plain pinned line from the projects root is denied as no checkout and names the cd form" "$SR_PROJECTS is no checkout, so the checked-out branch could not be read. On a several-repos note the merge runs as cd '<checkout>' && $MG_GH_LINE" "$out"
  out="$(_mg_hook "$sw" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: the cd form naming the first repo's worktree that the exact lead recorded passes from the projects root" pass "$out"
  local srfull srtwin; srfull=$(_mg_id 1006); srtwin="${srfull:0:8}-ffff-4fff-8fff-ffffffffffff"
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key srfull --plan $SR_PLAN --note '$SR_NOTE' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${srfull:0:8} worker-ship-srfull $srfull"
  _mg_worker "$MG_TMP/wsrfull/$srfull.jsonl" "$SR_NOTE" "$up"
  # This grant case runs on a fixed clock, so machine load cannot change its outcome.
  mkdir -p "$MG_TMP/clock" && printf '#!/bin/sh\necho 1000\n' > "$MG_TMP/clock/date"
  printf '#!/bin/sh\n[ "$1" = -e ] && [ "$2" = %s ] || exit 2\nshift 3\nexec "$@"\n' "'alarm shift; exec @ARGV'" > "$MG_TMP/clock/perl"
  chmod +x "$MG_TMP/clock/date" "$MG_TMP/clock/perl"
  out="$(PATH="$MG_TMP/clock:$PATH" _mg_hook "$MG_TMP/wsrfull/$srfull.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: a spawn from the projects root whose STARTED line carries this session's full id grants the cd form" pass "$out"
  _mg_worker "$MG_TMP/wsrtwin/$srtwin.jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wsrtwin/$srtwin.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a full id of another session that shares the first eight characters grants no merge from the projects root" "no worker-spawn.sh --merge call of the lead started this session" "$out"
  _mg_head feat/x
  out="$(_mg_hook "$MG_TMP/wsrfull/$srfull.jsonl" "$MG_GH_LINE" "" "$MG_REPO")"
  _mg_deny_reason "several repos: the full id grant from the projects root stays bounded by that root" "is outside" "$out"
  _mg_head "$SR_BRANCH1"
  _mg_head "$SR_BRANCH2"
  out="$(_mg_hook "$sw" "cd '$SR_WT2' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: the cd form naming the second repo's recorded worktree reads that worktree's branch and passes" pass "$out"
  _mg_head main
  out="$(_mg_hook "$sw" "cd '$SR_MAIN1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming a checkout that the lead recorded nothing for is denied by name" "$nofact $SR_MAIN1" "$out"
  _mg_head "$SR_BRANCH1"
  out="$(_mg_hook "$sw" "cd '$SR_WT1' && $MG_GH_LINE --admin" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form with an extra flag is denied by shape" "$shape" "$out"
  out="$(_mg_hook "$sw" "cd '$SR_WT1' && $MG_GH_LINE; echo done" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form followed by another command is denied by shape" "$shape" "$out"
  out="$(_mg_hook "$sw" "cd '$SR_WT1"$'\n'"' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form whose dir holds a newline is denied by shape" "$shape" "$out"
  local npsid; npsid=$(_mg_id 1007)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key np --note '$SR_NOTE' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${npsid:0:8} worker-ship-np $npsid"
  _mg_worker "$MG_TMP/wnp/$npsid.jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wnp/$npsid.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form whose granting spawn call names no --plan is denied by the plan reason" "names no plan, so the checkout $SR_WT1 cannot be checked" "$out"
  _mg_report "that denial hands the user the cd form to run with !" "$([[ "$out" == *"cd '$SR_WT1' && $MG_GH_LINE yourself with !"* ]] && echo 1 || echo 0)"
  local realgit; realgit=$(command -v git)
  mkdir -p "$MG_TMP/gitfail" "$MG_TMP/gitslow"
  printf '#!/bin/sh\ncase " $* " in *" worktree list "*) exit 1 ;; esac\nexec '\''%s'\'' "$@"\n' "$realgit" > "$MG_TMP/gitfail/git"
  printf '#!/bin/sh\ncase " $* " in *" worktree list "*) sleep 30 ;; esac\nexec '\''%s'\'' "$@"\n' "$realgit" > "$MG_TMP/gitslow/git"
  chmod +x "$MG_TMP/gitfail/git" "$MG_TMP/gitslow/git"
  out="$(PATH="$MG_TMP/gitfail:$PATH" _mg_hook "$sw" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a git worktree list that fails while the record is checked denies the cd form" "a git read failed while the lead's record of $SR_WT1 was checked" "$out"
  out="$(MERGE_GUARD_FACT_SECONDS=1 PATH="$MG_TMP/gitslow:$PATH" _mg_hook "$sw" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: with MERGE_GUARD_FACT_SECONDS=1 a git worktree list that sleeps 30 s denies the cd form" "the read of the lead's record of the checkout $SR_WT1 did not finish in time" "$out"
  t0=$SECONDS; out="$(MERGE_GUARD_READ_SECONDS=3 MERGE_GUARD_FACT_SECONDS=9 PATH="$MG_TMP/gitslow:$PATH" _mg_hook "$sw" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"; t1=$SECONDS
  _mg_deny_reason "several repos: a MERGE_GUARD_FACT_SECONDS above MERGE_GUARD_READ_SECONDS is cut below it, so the sleeping read still denies in time" "did not finish in time" "$out"
  _mg_report "that denial arrives before the uncut bound of 9 s" "$([[ $((t1 - t0)) -lt 9 ]] && echo 1 || echo 0)"

  _mg_worker "$MG_TMP/wsr-nocwd/$MG_SID.jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wsr-nocwd/$MG_SID.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form from a session whose lead spawn named no --cwd and printed no CWD line is denied" "printed no CWD line" "$out"
  local oldsid; oldsid=$(_mg_id 1004)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key old --plan old --note '$SR_NOTE' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "STARTED ${oldsid:0:8} worker-ship-old $oldsid"
  _mg_worker "$MG_TMP/wold/$oldsid.jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wold/$oldsid.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form whose granting spawn named --cwd but printed no CWD line is denied" "printed no CWD line" "$out"
  _mg_head feat/x
  out="$(_mg_hook "$MG_TMP/wold/$oldsid.jsonl" "$MG_GH_LINE" "" "$MG_REPO")"
  _mg_check "the plain pinned line whose granting spawn printed no CWD line passes from outside that spawn's --cwd, as before" pass "$out"
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key two --plan two --note /n/plan.md --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$MG_REPO' --merge" "CWD $MG_REPO"$'\n'"CWD /"$'\n'"STARTED $(_mg_id 1005 | cut -c1-8) worker-ship-two $(_mg_id 1005)"
  _mg_worker "$MG_TMP/wtwo/$(_mg_id 1005).jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wtwo/$(_mg_id 1005).jsonl" "$MG_GH_LINE" "" "$MG_REPO")"
  _mg_deny_reason "the plain pinned line whose granting spawn printed two CWD lines is denied" "no single absolute CWD line" "$out"
  local fsid rsid sp8="/tmp/claude-0/-mg/$MG_LEAD/scratchpad" ng="no worker-spawn.sh --merge call of the lead started this session"
  # $1 key, $2 the spawn's result. Records a --merge spawn call of the lead with that result.
  _mg_grant() { _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key $1 --plan $1 --note '$MG_TMP/plan-ceiling.md' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --merge" "$2"; }
  # $1 the folder an older spawn's scratchpad carry names. Prints that carry's line.
  _mg_moved() { printf 'Scratchpad moved: this session id changed, so the toolkit copied workers from %s into %s. Use %s as the scratchpad.' "$1" "$sp8" "$sp8"; }
  # $1 session id, $2 command. Runs the hook for a worker of that id whose first prompt grants the merge.
  _mg_as() { _mg_worker "$MG_TMP/was-$1/$1.jsonl" "$MG_TMP/plan-ceiling.md" "$up"; _mg_hook "$MG_TMP/was-$1/$1.jsonl" "$2" "" "$MG_REPO"; }
  fsid=$(_mg_id 1020) rsid=$(_mg_id 1021)
  _mg_grant newshape "$(_mg_moved "/tmp/claude-0/-mg/x"$'\n'"STARTED ${fsid:0:8} worker-ship-x $fsid"$'\n'"y/scratchpad")"$'\n'"CWD $MG_REPO"$'\n'"STARTED ${rsid:0:8} worker-ship-newshape $rsid"
  out="$(_mg_as "$fsid" "$MG_GH_LINE")"
  _mg_deny_reason "a STARTED line that is not the result's last line grants nothing" "$ng" "$out"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_check "the STARTED line that ends the result grants its worker when an earlier line names another session" pass "$out"
  fsid=$(_mg_id 1022) rsid=$(_mg_id 1023)
  _mg_grant oldfirst "$(_mg_moved "/tmp/claude-0/-mg/x"$'\n'"STARTED ${fsid:0:8} worker-ship-x $fsid"$'\n'"STARTED ${fsid:0:8} worker-ship-x $fsid/scratchpad")"$'\n'"STARTED ${rsid:0:8} worker-ship-oldfirst $rsid"
  out="$(_mg_as "$fsid" "$MG_GH_LINE")"
  _mg_deny_reason "an older result with no CWD line that ends in its STARTED line grants no session named on an earlier line" "$ng" "$out"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_check "an older result with no CWD line that ends in its STARTED line still grants that worker's plain pinned line" pass "$out"
  fsid=$(_mg_id 1024) rsid=$(_mg_id 1025)
  _mg_grant oldlast "STARTED ${rsid:0:8} worker-ship-oldlast $rsid"$'\n'"$(_mg_moved "/tmp/claude-0/-mg/x"$'\n'"STARTED ${fsid:0:8} worker-ship-x $fsid/scratchpad")"
  out="$(_mg_as "$fsid" "$MG_GH_LINE")"
  _mg_deny_reason "a last line that only begins like a STARTED line grants nothing" "$ng" "$out"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_deny_reason "an older result whose STARTED line is followed by other lines grants nothing" "$ng" "$out"
  rsid=$(_mg_id 1026)
  _mg_grant cwdgap "CWD $MG_REPO"$'\n'"a line between"$'\n'"STARTED ${rsid:0:8} worker-ship-cwdgap $rsid"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_deny_reason "a CWD line that is not directly before the STARTED line denies the merge" "no single absolute CWD line" "$out"
  rsid=$(_mg_id 1027)
  _mg_grant nofull "CWD $MG_REPO"$'\n'"STARTED ${rsid:0:8} worker-ship-nofull"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_deny_reason "a STARTED line without the worker's full id grants no merge" "$ng" "$out"
  rsid=$(_mg_id 1028)
  _mg_grant twin "CWD $MG_REPO"$'\n'"STARTED ${rsid:0:8} worker-ship-twin ${rsid:0:8}-ffff-4fff-8fff-ffffffffffff"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_deny_reason "a full id of another session that shares this session's first eight characters grants no merge" "$ng" "$out"
  rsid=$(_mg_id 1029)
  _mg_grant full "CWD $MG_REPO"$'\n'"STARTED ${rsid:0:8} worker-ship-full $rsid"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_check "a STARTED line with this session's full id grants the merge" pass "$out"
  local olead="$MG_TMP/projects/-mg/$(_mg_id 1099).jsonl"; rsid=$(_mg_id 1030)
  _mg_user 'ship the thing' > "$olead"
  _mg_call "$olead" "bash /x/scripts/worker-spawn.sh --type ship --key olead --plan olead --note /n/plan.md --lead-name lead-other --model opus --effort high --task-file /t/task.md --scratchpad /s/$(_mg_id 1099)/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${rsid:0:8} worker-ship-olead $rsid"
  out="$(_mg_as "$rsid" "$MG_GH_LINE")"
  _mg_deny_reason "a full id that only another lead's transcript records grants no merge" "$ng" "$out"
  local ow="$MG_TMP/outr/.claude/worktrees/$SR_PLAN" pw="${SR_PROJECTS}2/r/.claude/worktrees/$SR_PLAN"
  { _sr_repo "$MG_TMP/outr" "$MG_TMP/sr/origins/outr.git" "feature/$SR_PLAN-outr" "$ow" && _sr_repo "${SR_PROJECTS}2/r" "$MG_TMP/sr/origins/r2.git" "feature/$SR_PLAN-r" "$pw"; } >/dev/null 2>&1 \
    && _mg_rec "$MG_LEAD" "$SR_PLAN" "$ow" "feature/$SR_PLAN-outr" && _mg_rec "$MG_LEAD" "$SR_PLAN" "$pw" "feature/$SR_PLAN-r" \
    || { echo "FATAL: the outside checkout fixture failed" >&2; return 1; }
  out="$(_mg_hook "$sw" "cd '$ow' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming a current record of the exact lead outside the lead spawn's --cwd is denied by the bound" "is outside" "$out"
  out="$(_mg_hook "$sw" "cd '$pw' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a recorded dir whose path only string-prefixes the lead spawn's --cwd is denied" "is outside" "$out"
  _mg_head "$SR_BRANCH1"
  _mg_worker "$MG_TMP/wsr-nogrant/$(_mg_id 1003).jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wsr-nogrant/$(_mg_id 1003).jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form from a session no lead --merge spawn started is denied" "no worker-spawn.sh --merge call of the lead started this session" "$out"
  _mg_worker "$MG_TMP/wsr-mr/$srsid.jsonl" "$SR_NOTE" 'run the ship flow on the plan note up to the ceiling mr.'
  out="$(_mg_hook "$MG_TMP/wsr-mr/$srsid.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form from a session whose first prompt grants the ceiling mr is denied" "reads no 'up to the ceiling merge'" "$out"
  _mg_worker "$MG_TMP/wsr-none/$srsid.jsonl" none "$up"
  out="$(_mg_hook "$MG_TMP/wsr-none/$srsid.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form from a session whose first prompt names no plan note is denied" "names no plan note, so the checkout" "$out"
  echo '{"source_branch":"'"$SR_BRANCH1"'","sha":"abc1234def00","target_branch":"main","source_project_id":9,"target_project_id":9}' > "$MG_TMP/gl/view.json"
  out="$(_mg_hook "$sw" "cd '$SR_WT1' && $MG_GL_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: the cd form with the pinned GitLab line naming a recorded worktree passes" pass "$out"
  local stale="no longer matches the checkout there"
  several_repos_module plain && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" && git -C "$SR_MOD_MAIN" worktree remove "$SR_MOD_WT" && mkdir -p "$SR_MOD_WT" \
    || { echo "FATAL: the plain dir fixture failed" >&2; return 1; }
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming a recorded dir that is no checkout any more is denied as stale" "$stale" "$out"
  several_repos_module oth && _mg_rec "$(_mg_id 1009)" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" || { echo "FATAL: the other session fixture failed" >&2; return 1; }
  _mg_head "$SR_MOD_BRANCH"
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming a worktree whose current record another session wrote is denied" "was written by a session other than the lead" "$out"

  several_repos_module moda && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" || { echo "FATAL: the several-repos module fixture failed" >&2; return 1; }
  _mg_head "$SR_MOD_BRANCH"
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: the cd form naming an external module worktree that the exact lead recorded passes" pass "$out"
  several_repos_module modb || { echo "FATAL: the several-repos module fixture failed" >&2; return 1; }
  _mg_head "$SR_MOD_BRANCH"
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming an external module worktree with no record is denied by name" "$nofact $SR_MOD_WT" "$out"
  local mp="$SR_WT1/vendor/acme/pay" mt="$SR_WT1/vendor/acme/tax" my="$SR_WT1/vendor/acme/mody" mb=feature/mod
  _mg_nested "$mp" "$mb" && _mg_nested "$mt" "$mb" && _mg_nested "$my" "$mb" && _mg_rec "$MG_LEAD" "$SR_PLAN" "$mp" "$mb" acme/pay "$SR_WT1" \
    || { echo "FATAL: the nested module fixture failed" >&2; return 1; }
  _mg_head "$mb"
  out="$(_mg_hook "$sw" "cd '$mp' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: the cd form naming a nested module checkout that the exact lead recorded passes" pass "$out"
  local ri; ri=$(jq '[.rows[].expect] | index("landed")' "$MG_TABLE")
  several_repos_module rvw && printf 'MR review bot: %s\n' "$(jq -r ".rows[$ri].asked" "$MG_TABLE")" > "$SR_MOD_MAIN/CLAUDE.md" \
    && git -C "$SR_MOD_MAIN" add CLAUDE.md && git -C "$SR_MOD_MAIN" -c commit.gpgsign=false -c user.name=t -c user.email=t@t commit -q --no-verify -m bot \
    && git -C "$SR_MOD_MAIN" push -q origin main && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" \
    || { echo "FATAL: the review table several-repos fixture failed" >&2; return 1; }
  _mg_row "$ri" "$SR_MOD_BRANCH"
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && gh pr merge 5 --merge --match-head-commit $(jq -r .head "$MG_TABLE")" "" "$SR_PROJECTS")"
  _mg_landing "several repos: review table on the cd form: $(jq -r ".rows[$ri].name" "$MG_TABLE")" landed "$out"
  _mg_reset
  out="$(_mg_hook "$sw" "cd '$mt' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming a nested module checkout with no record is denied by name" "$nofact $mt" "$out"
  several_repos_module held || { echo "FATAL: the several-repos module fixture failed" >&2; return 1; }
  printf 'Seat: worktree %s, holder lead-other (idle) kept the main checkout\n' "$SR_MOD_WT" >> "$SR_NOTE"
  _mg_head "$SR_MOD_BRANCH"
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a Seat: worktree note line with no record of the lead is denied" "$nofact $SR_MOD_WT" "$out"
  several_repos_module modp && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" || { echo "FATAL: the several-repos module fixture failed" >&2; return 1; }
  out="$(_mg_hook "$sw" "cd '${SR_MOD_WT}2' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a record whose dir only prefixes the cd dir is denied" "$nofact ${SR_MOD_WT}2" "$out"
  several_repos_module modx || { echo "FATAL: the several-repos module fixture failed" >&2; return 1; }
  printf 'Module checkout: vendor/modx at %s on %s\n' "$SR_MOD_WT" "$SR_MOD_BRANCH" >> "$SR_NOTE"
  _mg_head "$SR_MOD_BRANCH"
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a Module checkout note line with no record of the lead is denied" "$nofact $SR_MOD_WT" "$out"
  if _mg_rec "$MG_LEAD" "$SR_PLAN" "$my" "$mb" "acme/mod y" "$SR_WT1"; then echo "FATAL: a package name with a space was recorded" >&2; return 1; fi
  _mg_head "$mb"
  out="$(_mg_hook "$sw" "cd '$my' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a nested checkout whose record was refused for a package name with a space is denied" "$nofact $my" "$out"
  several_repos_module modz || { echo "FATAL: the several-repos module fixture failed" >&2; return 1; }
  awk -v l="Seat: worktree $SR_MOD_WT" 'NR == 2 { print l } { print }' "$SR_NOTE" > "$MG_TMP/sr/plan-fm.md"
  local fmsid; fmsid=$(_mg_id 1008)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key fm --plan $SR_PLAN --note '$MG_TMP/sr/plan-fm.md' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${fmsid:0:8} worker-ship-fm $fmsid"
  _mg_worker "$MG_TMP/wsrfm/$fmsid.jsonl" "$MG_TMP/sr/plan-fm.md" "$up"
  _mg_head "$SR_MOD_BRANCH"
  out="$(_mg_hook "$MG_TMP/wsrfm/$fmsid.jsonl" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a Seat: worktree line inside the note's frontmatter records nothing" "$nofact $SR_MOD_WT" "$out"
  _sr_repo "$SR_PROJECTS/m1" "${SR_PROJECTS%/*}/origins/m1.git" b "$SR_PROJECTS/m1/.claude/worktrees/x" >/dev/null 2>&1 \
    && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_PROJECTS/m1/.claude/worktrees/x" b || { echo "FATAL: the one-character branch fixture failed" >&2; return 1; }
  _mg_head b
  out="$(_mg_hook "$sw" "cd '$SR_PROJECTS/m1/.claude/worktrees/x' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: a recorded external module worktree whose branch is one character passes" pass "$out"
  several_repos_module gone && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" && git -C "$SR_MOD_MAIN" worktree remove "$SR_MOD_WT" \
    || { echo "FATAL: the removed worktree fixture failed" >&2; return 1; }
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form naming a recorded worktree that was removed is denied as stale" "$stale" "$out"
  _mg_head "$SR_BRANCH1"
  out="$(_mg_hook "$sw" "cd '$MG_TMP/outside/lnk/..' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a dir with a .. component is denied as not canonical" "canonical path" "$out"
  several_repos_module lk && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" && mv "$SR_MOD_WT" "$SR_MOD_WT.real" && ln -s "$SR_MOD_WT.real" "$SR_MOD_WT" \
    || { echo "FATAL: the canonical path fixture failed" >&2; return 1; }
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a recorded dir that became a symlink after its record is denied as not canonical" "canonical path" "$out"
  out="$(_mg_hook "$sw" "cd '$SR_MAIN1/./.claude/worktrees/$SR_PLAN' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a dir with a . component is denied as not canonical" "canonical path" "$out"
  out="$(_mg_hook "$sw" "cd '$SR_PROJECTS/gone/..' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a dir with a .. component after a missing folder is denied as not canonical" "canonical path" "$out"
  local nld="$SR_PROJECTS"$'\n'"$SR_PROJECTS" ccd="$SR_PROJECTS/cc"$'\t'"x"
  several_repos_module nl && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" && mkdir -p "${nld%/*}" && mv "$SR_MOD_WT" "$nld" && ln -s "$nld" "$SR_MOD_WT" \
    || { echo "FATAL: the newline checkout fixture failed" >&2; return 1; }
  _mg_head feat/x
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: a recorded dir that became a symlink to a checkout outside the bound whose real path holds a newline is denied" deny "$out"
  several_repos_module cc && _mg_rec "$MG_LEAD" "$SR_PLAN" "$SR_MOD_WT" "$SR_MOD_BRANCH" && mv "$SR_MOD_WT" "$ccd" && ln -s "$ccd" "$SR_MOD_WT" \
    || { echo "FATAL: the control character checkout fixture failed" >&2; return 1; }
  out="$(_mg_hook "$sw" "cd '$SR_MOD_WT' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a recorded dir that became a symlink to a checkout inside the bound whose real path holds a control character is denied" "control character" "$out"
  _mg_head "$SR_BRANCH1"
  out="$(_mg_hook "$sw" "$MG_GH_LINE" "" "$SR_WT1")"
  _mg_check "several repos: the plain pinned line from a checkout inside the spawn's CWD line passes" pass "$out"
  _mg_head feat/x
  out="$(_mg_hook "$sw" "$MG_GH_LINE" "" "$MG_REPO")"
  _mg_deny_reason "several repos: the plain pinned line from a checkout outside the spawn's CWD line is denied and names the cd form" "so a merge cannot run there. A merge in another checkout runs as cd '<checkout>' && $MG_GH_LINE" "$out"

  local srdevsid srdev="$MG_TMP/sr/plan-dev.md" swdev; srdevsid=$(_mg_id 1012); swdev="$MG_TMP/wsrdev/$srdevsid.jsonl"
  awk -v r="repo: $SR_REPO1" '{ print } $0 == r { print "base_branch: develop" }' "$SR_NOTE" > "$srdev"
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key srdev --plan $SR_PLAN --note '$srdev' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${srdevsid:0:8} worker-ship-srdev $srdevsid"
  _mg_worker "$swdev" "$srdev" "$up"
  _mg_head "$SR_BRANCH2" main
  out="$(_mg_hook "$swdev" "cd '$SR_WT2' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: a payments PR on main passes when only the note's repo shop sets base_branch develop" pass "$out"
  _mg_head "$SR_BRANCH2" develop
  out="$(_mg_hook "$swdev" "cd '$SR_WT2' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: a payments PR on develop is denied when only the note's repo shop sets base_branch develop" "expected 'main'" "$out"
  _mg_head "$SR_BRANCH1" develop
  out="$(_mg_hook "$swdev" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "several repos: the shop PR on develop passes because the note's repo shop sets base_branch develop" pass "$out"
  local cnsid; cnsid=$(_mg_id 1013)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key cn --plan $SR_PLAN --note '$srdev' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${cnsid:0:8} worker-ship-cn $cnsid"
  _mg_worker "$MG_TMP/wsrcn/$cnsid.jsonl" "$SR_NOTE" "$up"
  _mg_head "$SR_BRANCH1"
  out="$(_mg_hook "$MG_TMP/wsrcn/$cnsid.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form under a grant whose --note differs from the worker's Plan note line is denied" "is not the --note of the lead's worker-spawn.sh --merge call" "$out"
  cnsid=$(_mg_id 1014)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key cp --plan Bad_Name --note '$SR_NOTE' --lead-name lead-demo --model opus --effort high --task-file /t/task.md --scratchpad /s/$MG_LEAD/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${cnsid:0:8} worker-ship-cp $cnsid"
  _mg_worker "$MG_TMP/wsrcp/$cnsid.jsonl" "$SR_NOTE" "$up"
  out="$(_mg_hook "$MG_TMP/wsrcp/$cnsid.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_deny_reason "several repos: the cd form under a grant whose --plan is no plan name is denied" "for plan Bad_Name could not be read (USAGE" "$out"
  _mg_reset

  # The grant read covers the transcript's first 200 lines and one window on each side of the worker's offset.
  local fill="$MG_TMP/fill" wl wb wsid wsr wout off1 off2 pc="$MG_TMP/plan-ceiling.md" gr="no worker-spawn.sh --merge call of the lead started this session"
  # 512 KiB in 64 lines, so the first 200 lines of the lead transcript stay inside the fixed read.
  yes "$(printf '{"type":"progress","data":"%s"}' "$(head -c 8192 /dev/zero | tr '\0' a)")" | head -n 64 > "$fill"
  wl=$(_mg_id 1040) wsid=$(_mg_id 1041) wsr=$(_mg_id 1042) wout=$(_mg_id 1043); wb="$MG_TMP/projects/-mg/$wl.jsonl"
  _mg_user 'ship the thing' > "$wb"; cat "$fill" "$fill" "$fill" "$fill" "$fill" "$fill" "$fill" >> "$wb"
  _mg_call "$wb" "bash /x/scripts/worker-spawn.sh --type ship --key other --plan other --note '$pc' --scratchpad /s/$wl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED $(_mg_id 1044 | cut -c1-8) worker-ship-other $(_mg_id 1044)"
  _mg_call "$wb" "bash /x/scripts/worker-spawn.sh --type ship --key wsr --plan $SR_PLAN --note '$SR_NOTE' --scratchpad /s/$wl/scratchpad --cwd '$SR_PROJECTS' --merge" "CWD $SR_PROJECTS"$'\n'"STARTED ${wsr:0:8} worker-ship-wsr $wsr"
  _mg_call "$wb" "bash /x/scripts/worker-spawn.sh --type ship --key win --plan win --note '$pc' --scratchpad /s/$wl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${wsid:0:8} worker-ship-win $wsid"
  off1=$(($(wc -c <"$wb") - $(tail -n 1 "$wb" | wc -c)))
  cat "$fill" "$fill" "$fill" "$fill" "$fill" "$fill" "$fill" >> "$wb"; off2=$(wc -c <"$wb" | tr -d ' ')
  cat "$fill" "$fill" "$fill" "$fill" "$fill" >> "$wb"
  _mg_rec "$wl" "$SR_PLAN" "$SR_WT1" "$SR_BRANCH1" || { echo "FATAL: the grant window lead's worktree record failed" >&2; return 1; }
  _mg_head feat/x
  _mg_worker "$MG_TMP/wwin/$wsid.jsonl" "$pc" "$up" "$off1" "$wl"
  out="$(_mg_hook "$MG_TMP/wwin/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant window: a lead transcript larger than three windows whose spawn call sits just before the offset and whose result just after it passes" pass "$out"
  jq -nc '{type:"custom-title",customTitle:"worker-ship-x"}' >> "$wb"
  out="$(_mg_hook "$MG_TMP/wwin/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant window: a customTitle record naming worker- beyond the window leaves the grant passing" pass "$out"
  _mg_worker "$MG_TMP/wout/$wout.jsonl" "$pc" "$up" "$off1" "$wl"
  out="$(_mg_hook "$MG_TMP/wout/$wout.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: an older grant inside the window for another worker id does not match" "$gr" "$out"
  _mg_worker "$MG_TMP/wfar/$wsid.jsonl" "$pc" "$up" "$off2" "$wl"
  out="$(_mg_hook "$MG_TMP/wfar/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a grant call outside the window denies" "$gr" "$out"
  _mg_worker "$MG_TMP/wnooff/$wsid.jsonl" "$pc" "$up" - "$wl"
  out="$(_mg_hook "$MG_TMP/wnooff/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a first prompt with no offset line denies" "holds no lead transcript offset" "$out"
  _mg_worker "$MG_TMP/wbadoff/$wsid.jsonl" "$pc" "$up" "${off1}x" "$wl"
  out="$(_mg_hook "$MG_TMP/wbadoff/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a malformed offset denies" "holds no lead transcript offset" "$out"
  _mg_worker "$MG_TMP/wbigoff/$wsid.jsonl" "$pc" "$up" "$(($(wc -c <"$wb") + 1))" "$wl"
  out="$(_mg_hook "$MG_TMP/wbigoff/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: an offset past the end of the lead transcript denies" "shorter than the offset recorded at spawn" "$out"
  _mg_head "$SR_BRANCH1"
  _mg_worker "$MG_TMP/wwsr/$wsr.jsonl" "$SR_NOTE" "$up" "$off1" "$wl"
  out="$(_mg_hook "$MG_TMP/wwsr/$wsr.jsonl" "cd '$SR_WT1' && $MG_GH_LINE" "" "$SR_PROJECTS")"
  _mg_check "grant window: several repos: a windowed grant whose spawn printed the projects root passes the cd form into a top-level worktree" pass "$out"
  _mg_head feat/x

  local tl tsid fixed="no first user record that ends inside its first 200 lines and the fixed read"; tl=$(_mg_id 1045) tsid=$(_mg_id 1046)
  _mg_user 'ship the thing' > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  jq -nc '{type:"custom-title",customTitle:"worker-ship-x"}' >> "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_worker "$MG_TMP/wtitle/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wtitle/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a customTitle record naming worker- inside the window denies as a worker transcript" "reads as a worker session" "$out"
  tl=$(_mg_id 1047) tsid=$(_mg_id 1048)
  { printf '{"type":"user","message":{"role":"user","content":"'; head -c 2200000 /dev/zero | tr '\0' a; printf '"}}\n'; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wtop/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wtop/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a lead transcript whose first line is larger than the fixed read denies" "$fixed" "$out"
  tl=$(_mg_id 1049) tsid=$(_mg_id 1050)
  mkdir -p "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_worker "$MG_TMP/wunread/$tsid.jsonl" "$pc" "$up" 0 "$tl"
  out="$(_mg_hook "$MG_TMP/wunread/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a lead transcript that cannot be read denies" "the lead's transcript could not be read" "$out"

  local big="$MG_TMP/bigfill"
  # 3.2 MiB in 100 lines, so the first 200 lines of a lead transcript that starts with them pass the fixed read.
  yes "$(printf '{"type":"progress","data":"%s"}' "$(head -c 32768 /dev/zero | tr '\0' a)")" | head -n 100 > "$big"
  tl=$(_mg_id 1053) tsid=$(_mg_id 1054)
  { _mg_user 'ship the thing'; cat "$big"; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wbigtop/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wbigtop/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant window: a lead transcript whose first 200 lines pass the fixed read and whose first user record sits inside it passes" pass "$out"
  tl=$(_mg_id 1055) tsid=$(_mg_id 1056)
  { cat "$big"; _mg_user 'ship the thing'; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wlateuser/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wlateuser/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a lead transcript whose first user record sits past the fixed read denies" "$fixed" "$out"
  tl=$(_mg_id 1066) tsid=$(_mg_id 1067)
  { _mg_user 'ship the thing'; printf '{"type":"progress","data":"'; head -c 3200000 /dev/zero | tr '\0' a; printf '"}\n'; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wbigafter/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wbigafter/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant window: a lead transcript with one record larger than the fixed read after its first user record passes" pass "$out"
  tl=$(_mg_id 1068) tsid=$(_mg_id 1069)
  { head -n 50 "$big"; _mg_user 'ship the thing'; cat "$big"; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wbigbefore/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wbigbefore/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant window: a lead transcript with 1.6 MiB of records before a first user record that ends inside the fixed read passes" pass "$out"
  tl=$(_mg_id 1070) tsid=$(_mg_id 1071)
  { jq -nc '{type:"mode",mode:"normal"}'; printf '{"type":"user","message":{"role":"user","content":"'; head -c 2200000 /dev/zero | tr '\0' a; printf '"}}\n'; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wbiguser/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wbiguser/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a lead transcript whose first user record is larger than the fixed read denies" "$fixed" "$out"
  tl=$(_mg_id 1072) tsid=$(_mg_id 1073)
  { yes '{"type":"mode","mode":"normal"}' | head -n 200; _mg_user 'ship the thing'; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wlateline/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wlateline/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a lead transcript with no user record in its first 200 lines denies" "$fixed" "$out"
  tl=$(_mg_id 1057) tsid=$(_mg_id 1058)
  { _mg_user "$MG_OPEN"; cat "$fill" "$fill" "$fill" "$fill" "$fill"; } > "$MG_TMP/projects/-mg/$tl.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$tl.jsonl" "bash /x/scripts/worker-spawn.sh --type ship --key t --plan t --note '$pc' --scratchpad /s/$tl/scratchpad --merge" "CWD $MG_REPO"$'\n'"STARTED ${tsid:0:8} worker-ship-t $tsid"
  _mg_worker "$MG_TMP/wfartop/$tsid.jsonl" "$pc" "$up" "$(wc -c <"$MG_TMP/projects/-mg/$tl.jsonl" | tr -d ' ')" "$tl"
  out="$(_mg_hook "$MG_TMP/wfartop/$tsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a lead transcript that opens as a worker more than one window before the offset denies as a worker transcript" "reads as a worker session" "$out"
  mkdir -p "$MG_TMP/shorttail"
  printf '#!/bin/sh\ncase "$1 $2" in "-c +"*) "%s" "$@" | head -c 10; exit 0 ;; esac\nexec "%s" "$@"\n' "$(command -v tail)" "$(command -v tail)" > "$MG_TMP/shorttail/tail"
  chmod +x "$MG_TMP/shorttail/tail"
  out="$(PATH="$MG_TMP/shorttail:$PATH" _mg_hook "$MG_TMP/wwin/$wsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant window: a window read that returns fewer bytes than the transcript holds past its start denies" "the lead's transcript could not be read" "$out"

  local nsid nwrong="is not the --note of the lead's worker-spawn.sh --merge call"
  nsid=$(_mg_id 1051)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note '$pc' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wplanb/$nsid.jsonl" "$MG_TMP/plan-dev.md" "$up"
  out="$(_mg_hook "$MG_TMP/wplanb/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant plan: a grant for plan A whose worker's first prompt names plan B's note denies" "$nwrong" "$out"
  nsid=$(_mg_id 1052)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note '$pc' --note '$pc' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wnote2/$nsid.jsonl" "$pc" "$up"
  out="$(_mg_hook "$MG_TMP/wnote2/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant plan: a spawn call with --note given twice denies" "$nwrong" "$out"
  nsid=$(_mg_id 1059)
  mkdir -p "$MG_TMP/home/notes"; cp "$pc" "$MG_TMP/home/notes/plan-ceiling.md"
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note ~/'notes/plan-ceiling.md' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wtilde/$nsid.jsonl" "$MG_TMP/home/notes/plan-ceiling.md" "$up"
  out="$(HOME="$MG_TMP/home" _mg_hook "$MG_TMP/wtilde/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant plan: a spawn call whose --note starts with ~/ matches the expanded Plan note line" pass "$out"
  nsid=$(_mg_id 1060)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note '$pc' --scratchpad /s/$MG_LEAD/scratchpad --merge # --note '$MG_TMP/plan-dev.md'" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wcomment/$nsid.jsonl" "$pc" "$up"
  out="$(_mg_hook "$MG_TMP/wcomment/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant plan: a --note word inside the spawn call's trailing comment is not read as a second --note" pass "$out"
  nsid=$(_mg_id 1061)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note '${MG_TMP%/*}//${MG_TMP##*/}/./plan-ceiling.md' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wnorm/$nsid.jsonl" "$pc" "$up"
  out="$(_mg_hook "$MG_TMP/wnorm/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant plan: a spawn call whose --note holds a double slash and a dot component matches the Plan note line worker-spawn.sh writes" pass "$out"
  nsid=$(_mg_id 1062)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note './plan-ceiling.md' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid" false false "$MG_TMP"
  _mg_worker "$MG_TMP/wrel/$nsid.jsonl" "$pc" "$up"
  out="$(_mg_hook "$MG_TMP/wrel/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_check "grant plan: a relative --note read from the cwd of the lead's call record matches the Plan note line" pass "$out"
  nsid=$(_mg_id 1063)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note 'plan-dev.md' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid" false false "$MG_TMP"
  _mg_worker "$MG_TMP/wrelother/$nsid.jsonl" "$pc" "$up"
  out="$(_mg_hook "$MG_TMP/wrelother/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant plan: a relative --note that names another note denies" "$nwrong" "$out"
  nsid=$(_mg_id 1064)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note 'plan-ceiling.md' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wrelnocwd/$nsid.jsonl" "$pc" "$up"
  out="$(_mg_hook "$MG_TMP/wrelnocwd/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant plan: a relative --note whose call record holds no cwd denies" "records no working directory for that call" "$out"
  nsid=$(_mg_id 1065)
  _mg_call "$lead" "bash /x/scripts/worker-spawn.sh --type ship --key a --plan a --note '$MG_TMP/no-such-folder/plan-ceiling.md' --scratchpad /s/$MG_LEAD/scratchpad --merge" "STARTED ${nsid:0:8} worker-ship-a $nsid"
  _mg_worker "$MG_TMP/wnodir/$nsid.jsonl" "$MG_TMP/no-such-folder/plan-ceiling.md" "$up"
  out="$(_mg_hook "$MG_TMP/wnodir/$nsid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "grant plan: a --note whose folder cannot be entered denies" "could not be read as the path of a note" "$out"
  _mg_reset
  # The real path: the real worker template rendered by the real worker-spawn.sh against the stub claude, read by the real guard.
  # Each ship worker starts in the plan's worktree on feat/x, a linked worktree of the repo the notes name, and merges there.
  _mg_reset; MG_WT="$MG_TMP/mgrepo/.claude/worktrees/mgpath"
  { _mg_repo "$MG_TMP/mgrepo" "" && git -C "$MG_TMP/mgrepo" checkout -q main && git -C "$MG_TMP/mgrepo" worktree add -q "$MG_WT" feat/x; } >/dev/null 2>&1 \
    || { echo "FATAL: the merge-guard worktree fixture failed" >&2; return 1; }
  MG_REPO=$MG_WT
  local nm="$MG_TMP/notes/merge/plan - mgpath.md" nr="$MG_TMP/notes/mr/plan - mgpath.md" rl rw rid
  mkdir -p "${nm%/*}" "${nr%/*}"; printf -- '---\nceiling: merge\nrepo: mgrepo\nbranch: feat/x\n---\n' > "$nm"; printf -- '---\nceiling: mr\nrepo: mgrepo\nbranch: feat/x\n---\n' > "$nr"
  local nogrant="no worker-spawn.sh --merge call of the lead started this session"

  _mg_real 10 "$nm" ship --merge; rl=$RL; rw=$RW; rid=$RWID
  _mg_report "real path spawn: a lead's ship spawn with --merge on a ceiling-merge note prints its CWD and STARTED lines" "$([[ $MG_SPAWN_RC -eq 0 && $MG_SPAWN_OUT == "CWD $MG_WT"$'\n'"STARTED ${rid:0:8} worker-ship-mgpath $rid" ]] && echo 1 || echo 0)"
  _mg_call "$rl" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$rw" "$MG_GH_LINE")"
  _mg_check "real path pass: a lead's ship spawn with --merge grants the ship worker's merge" pass "$out"
  s="${rw%.jsonl}"; mkdir -p "$s/subagents/workflows/wf_x"
  out="$(_mg_hook "$s/subagents/workflows/wf_x/agent-y.jsonl" "$MG_GH_LINE" agent-y)"
  _mg_check "real path pass: that ship worker's workflow agent merges too" pass "$out"
  mkdir -p "$MG_TMP/projects/-mg2"; cp "$rl" "$MG_TMP/projects/-mg2/${rl##*/}"
  out="$(_mg_hook "$rw" "$MG_GH_LINE")"
  rm -f "$MG_TMP/projects/-mg2/${rl##*/}"
  _mg_deny_reason "real path deny: a second copy of the lead transcript under another slug" "more than one transcript carries the session id of the lead" "$out"

  _mg_real 11 "$nm" execute --merge
  _mg_report "real path spawn: a lead's execute spawn with --merge exits 2 and starts nothing" "$([[ $MG_SPAWN_RC -eq 2 && -z $MG_SPAWN_OUT && ! -e $MG_TMP/spawned/prompt ]] && echo 1 || echo 0)"

  _mg_real 34 "$nm" execute
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: an execute worker started on a ceiling-merge note with no flag" "first prompt reads no 'up to the ceiling merge'" "$out"

  RLID=$(_mg_id 12); RL="$MG_TMP/projects/-mg/$RLID.jsonl"; _mg_user "$MG_OPEN" > "$RL"
  _mg_spawn "$RLID" "$nm" ship "$(_mg_id 112)" --merge
  _mg_report "real path spawn: a worker's ship spawn with --merge from its own scratchpad, whose fact record is refused, finds only a lead's fact and starts nothing" "$([[ $MG_SPAWN_RC -eq 19 && $MG_SPAWN_OUT == "REREADY mgpath" && ! -e $MG_TMP/spawned/prompt ]] && echo 1 || echo 0)"
  # The guard holds on its own: a lead transcript that reads as a worker grants nothing, whatever STARTED line it holds.
  _mg_real 35 "$nm" ship --merge
  _mg_user "$MG_OPEN" > "$RL"
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: a worker's own --merge spawn does not grant the worker it starts" "reads as a worker session" "$out"

  _mg_real 13 "$nm" ship --merge
  rid=$(_mg_id 213); _mg_user "$MG_OPEN" > "$MG_TMP/projects/-mg/$rid.jsonl"
  _mg_call "$MG_TMP/projects/-mg/$rid.jsonl" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: a worker's --merge spawn with the lead's scratchpad, recorded in its own transcript" "$nogrant" "$out"

  _mg_real 14 "$nr" ship
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: a lead's ship spawn with no flag on a ceiling-mr note" "first prompt reads no 'up to the ceiling merge'" "$out"

  _mg_real 15 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  rid=$(_mg_id 915); mkdir -p "$MG_TMP/rp15"; cp "$RW" "$MG_TMP/rp15/$rid.jsonl"
  out="$(_mg_hook "$MG_TMP/rp15/$rid.jsonl" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the granted prompt copied under another session id" "$nogrant" "$out"

  _mg_real 16 "$nm" ship --merge
  jq -nc --arg c "$MG_SPAWN_CMD"$'\n'"$MG_SPAWN_OUT" '{type:"user",isMeta:true,origin:{kind:"peer"},message:{role:"user",content:$c}}' >> "$RL"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the --merge command and STARTED only in a peer message" "$nogrant" "$out"

  _mg_real 17 "$nm" ship --merge
  mkdir -p "${RL%.jsonl}/subagents"; _mg_call "${RL%.jsonl}/subagents/agent-x.jsonl" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the spawn recorded only in the lead's subagent file" "$nogrant" "$out"

  _mg_real 18 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT" true
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the spawn recorded in the main file marked isSidechain" "$nogrant" "$out"

  _mg_real 19 "$nm" ship --merge
  _mg_call "$RL" "bash <<'EOS'"$'\n'"$MG_SPAWN_CMD"$'\nEOS' "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the same command inside a bash heredoc" "$nogrant" "$out"

  _mg_real 20 "$nm" execute --seat
  _mg_report "real path spawn: a lead's seat spawn on a ceiling-merge note with no flag prints STARTED" "$([[ $MG_SPAWN_RC -eq 0 && $MG_SPAWN_OUT == "CWD "*$'\n'"STARTED ${RWID:0:8} "* ]] && echo 1 || echo 0)"
  _mg_report "real path spawn: the seat worker's prompt reads no up to the ceiling merge" "$([[ "$(cat "$MG_TMP/spawned/prompt")" != *'up to the ceiling merge'* ]] && echo 1 || echo 0)"
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the seat worker on a ceiling-merge note" "first prompt reads no 'up to the ceiling merge'" "$out"

  local spsh="bash $(cd "$ROOT/.." && pwd)/scripts/worker-spawn.sh"
  # A ship worker's prompt reads the ceiling merge, so cases 22, 23, 25 and 26 record a --main spawn of the closing worker in its place, whose template is the same.
  _mg_real 22 "$nm" ship --merge
  _mg_call "$RL" "$spsh --type ship --key other --merge" "STARTED deadbeef worker-ship-other deadbeef-0000-4000-8000-000000000718"
  _mg_call "$RL" "$spsh --type ship --main --cwd /m" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: a --merge spawn of another worker in the same lead transcript does not grant the --main worker" "$nogrant" "$out"

  _mg_real 23 "$nm" ship --merge
  _mg_call "$RL" "$spsh --type ship --main --lead-name 'a --merge b'" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: --merge inside a quoted value of the --main spawn" "$nogrant" "$out"

  _mg_real 24 "$nm" ship --merge
  _mg_call "$RL" "$spsh --type ship --note \$N --merge" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: a spawn with a variable in an argument" "$nogrant" "$out"

  _mg_real 25 "$nm" ship --merge
  _mg_call "$RL" "$spsh --type ship --main --cwd /m # --merge" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: --merge only in a trailing comment of the --main spawn" "$nogrant" "$out"

  _mg_real 26 "$nm" ship --merge
  _mg_call "$RL" "$spsh --type ship --main --lead-name --merge --cwd /m" "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: --merge as the value of another option of the --main spawn" "$nogrant" "$out"

  _mg_real 27 "$nm" ship --merge
  rm -f "$RL"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the lead transcript is missing" "no readable transcript of the lead" "$out"

  _mg_real 28 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  _mg_user "$(awk -v id="$(_mg_id 999)" 'NR == 1 { print; print "Task: handoff from session id " id "."; next } { print }' "$MG_TMP/spawned/prompt")" > "$RW"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_check "real path pass: a task line that ends in another session id does not move the lead lookup" pass "$out"

  _mg_real 29 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  _mg_user "$(sed '1s/session id [0-9a-f-]*[.]$/session id unknown./' "$MG_TMP/spawned/prompt")" > "$RW"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: the first line names no lead session id" "names no lead session id that is a uuid" "$out"

  _mg_real 40 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  printf '#!/bin/bash\ncase " $* " in *" --arg s "*) exit 2 ;; esac\nexec %s "$@"\n' "$(command -v jq)" > "$MG_TMP/bin/jq"; chmod +x "$MG_TMP/bin/jq"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  rm -f "$MG_TMP/bin/jq"
  _mg_deny_reason "real path deny: jq fails on the lead transcript" "could not be parsed" "$out"

  _mg_real 30 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT" true false
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: only the spawn record marked isSidechain" "$nogrant" "$out"

  _mg_real 31 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT" false true
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_deny_reason "real path deny: only the result record marked isSidechain" "$nogrant" "$out"

  _mg_real 32 "$nm" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD"$'\n' "$MG_SPAWN_OUT"
  out="$(_mg_hook "$RW" "$MG_GH_LINE")"
  _mg_check "real path pass: a spawn command that ends in a newline grants the merge" pass "$out"

  local nb="$MG_TMP/notes/bound/plan - mgpath.md" bd="$MG_TMP/mgrepo/.claude/worktrees/b33"
  mkdir -p "${nb%/*}"; printf -- '---\nceiling: merge\nrepo: mgrepo\nbranch: b33\n---\n' > "$nb"
  git -C "$MG_TMP/mgrepo" worktree add -q -b b33 "$bd" main >/dev/null 2>&1 || { echo "FATAL: the bound worktree fixture failed" >&2; return 1; }
  MG_SPAWN_DIR=$bd MG_SPAWN_BRANCH=b33 _mg_real 33 "$nb" ship --merge
  _mg_call "$RL" "$MG_SPAWN_CMD" "$MG_SPAWN_OUT"
  { _mg_repo "$bd/co" "" && _mg_repo "$MG_TMP/out33/co" ""; } || { echo "FATAL: the bound fixture repos failed" >&2; return 1; }
  _mg_rec "$RLID" mgpath "$bd/co" feat/x vendor/co "$bd" || { echo "FATAL: the bound module record failed" >&2; return 1; }
  out="$(_mg_hook "$RW" "cd '$bd/co' && $MG_GH_LINE" "" "$MG_TMP")"
  _mg_check "real path pass: the cd form naming a recorded checkout under the spawn's printed CWD passes" pass "$out"
  mv "$bd" "$bd.real" && ln -s "$MG_TMP/out33" "$bd"
  out="$(_mg_hook "$RW" "cd '$bd' && $MG_GH_LINE" "" "$MG_TMP")"
  _mg_deny_reason "real path deny: replacing the spawn cwd with a symlink to outside after the spawn does not widen the cd form's bound" "is outside" "$out"
  out="$(_mg_hook "$RW" "$MG_GH_LINE" "" "$bd/co")"
  _mg_deny_reason "real path deny: replacing the spawn cwd with a symlink to outside after the spawn does not widen the plain form's bound" "is outside" "$out"

  # The state file may record a merge permission and is never its source, so the guard still wants the lead's spawn call.
  local sth="$MG_TMP/sthome" stout
  _mg_real 41 "$nm" ship --merge
  stout=$(HOME="$sth" CLAUDE_CONFIG_DIR="$sth/.claude" TOOLKIT_STATE_DIR="$sth/.claude/toolkit" python3 "$ROOT/../scripts/state.py" put --plan mgpath --kind merge-permission-recorded \
    --value '{"worker":"worker-ship-mgpath","ceiling":"merge"}' --writer script --session "$RLID" 2>/dev/null)
  out="$(HOME="$sth" CLAUDE_CONFIG_DIR="$sth/.claude" TOOLKIT_STATE_DIR="$sth/.claude/toolkit" _mg_hook "$RW" "$MG_GH_LINE")"
  [[ $stout == "WROTE "* ]] || out=""
  _mg_deny_reason "state file records a merge permission with no spawn call" "$nogrant" "$out"

  mkdir -p "$MG_TMP/nolib/lib"; cp "$ROOT/merge-guard.sh" "$MG_TMP/nolib/"
  out="$(jq -nc --arg c "$MG_GH_LINE" '{session_id:"mg",tool_name:"Bash",tool_input:{command:$c}}' | PATH="$MG_TMP/bin:$PATH" bash "$MG_TMP/nolib/merge-guard.sh" 2>/dev/null)"
  _mg_deny_reason "a merge-guard copy with no lib/merge-grant.sh denies the merge" "merge-grant.sh could not be read" "$out"

  _mg_spawn "$(_mg_id 21)" "$nm" ship "$(_mg_id 121)"
  _mg_report "real path spawn: a ship spawn with no flag on a ceiling-merge note exits 2, writes no prompt and names --merge" "$([[ $MG_SPAWN_RC -eq 2 && ! -e "$MG_TMP/spawned/prompt" ]] && grep -q -e --merge "$MG_TMP/spawn.err" && echo 1 || echo 0)"

  for f in "$ROOT"/../templates/worker-*.md; do
    _mg_report "$(basename "$f") writes Plan note: and Flows granted: after the Task line" "$(awk '/^Task: /{t=NR} /^Plan note: /{p=NR} /^Flows granted:/{g=NR} END{print (t && p > t && g > p) ? 1 : 0}' "$f")"
  done
  _mg_report "worker-ship.md grants the merge with the words merge-guard reads" "$(grep -q '^Flows granted: .*up to the ceiling {{ceiling}}' "$ROOT/../templates/worker-ship.md" && echo 1 || echo 0)"

  rm -rf "$MG_TMP"
}

if [[ -n "${MG_STANDALONE:-}" ]]; then
  run_merge_guard_checks
  echo
  echo "RESULT: $PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]] || exit 1
fi
