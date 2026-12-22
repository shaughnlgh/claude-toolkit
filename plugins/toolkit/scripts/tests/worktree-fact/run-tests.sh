#!/usr/bin/env bash
# Behavior suite for worktree-fact.py. Every case runs the script for real against temp git repos and a state folder under mktemp -d,
# with worker-entry and lead-succession rows written through state.py and CLAUDE_CODE_SESSION_ID set per call.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
WF="$TOOLKIT/scripts/worktree-fact.py"
STATE="$TOOLKIT/scripts/state.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$WF"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID TOOLKIT_TEST_SEAMS GIT_DIR GIT_WORK_TREE
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/state" TOOLKIT_PROJECTS_DIR="$T/transcripts" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$CLAUDE_CONFIG_DIR" "$TOOLKIT_PROJECTS_DIR/-work"

L=11111111-1111-4111-8111-111111111111
L0=10101010-1010-4010-8010-101010101010
O=33333333-3333-4333-8333-333333333333
W=a1a1a1a1-0000-4000-8000-000000000001
P=fixture-plan
BR=feature/fixture-plan

N=0
# Starts a case: its own state folder and folder C.
case_() {
  N=$((N + 1)); C="$T/c$N"; mkdir -p "$C"
  export TOOLKIT_STATE_DIR="$C/state"
}
g() { git -c commit.gpgsign=false -c user.name=t -c user.email=t@t.invalid "$@" >/dev/null 2>&1; }
# repo <main>: a main checkout on main with one commit.
repo() { g init -q -b main "$1" && g -C "$1" commit -q --allow-empty --no-verify -m init; }
# wt <main> <name> <branch>: a linked worktree under the repo's .claude/worktrees on a new branch.
wt() { g -C "$1" worktree add -q -b "$3" "$1/.claude/worktrees/$2" main; }
# note <file> <frontmatter lines>: a single-repo plan note.
note() { printf -- '---\ntype: plan\nplan: %s\nstatus: in-progress\n%s---\n# Plan: %s\n' "$P" "$2" "$P" > "$1"; }
pad() { echo "$T/$1/scratchpad"; }
# rec <session> <path> [<branch>]: record as that session from its own scratchpad.
rec() { run env CLAUDE_CODE_SESSION_ID="$1" python3 -I "$WF" record --scratchpad "$(pad "$1")" --plan "$P" --path "$2" --branch "${3:-$BR}"; }
# of_ <note> [args]: read as the lead.
of_() { local n=$1; shift; run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" of --scratchpad "$(pad "$L")" --plan "$P" --note "$n" "$@"; }
st() { python3 -I "$STATE" "$@" >/dev/null 2>&1; }
withdraw() { CLAUDE_CODE_SESSION_ID="$1" st withdraw --writer script --plan "$P" --kind seat-worktree --repo "$2" --reason gone; }
wentry() {
  st put --plan - --kind worker-entry --writer script --session "$2" --value "{\"worker_session\":\"$1\",\"name\":\"worker-ship-p1\",\"type\":\"ship\",\"plan\":\"$P\",\"lead_session\":\"$2\",\"spawned_by\":\"$2\",\"event\":\"spawned\",\"cwd\":\"$T\"}"
}
succ() { st put --plan - --kind lead-succession --writer script --session "$1" --value "{\"session\":\"$1\",\"previous\":\"$2\"}"; }
facts() { python3 -I "$STATE" get --kind seat-worktree --history --format json; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
line_ok() { if [ "$STATUS" = "$2" ] && want_code "${2%% *}"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
# refused <name> <code>: the status code and exit match and no fact was written.
refused() {
  if [ "${STATUS%% *}" = "$2" ] && want_code "$2" && grep -q '"records":\[\]' <<<"$(facts)"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi
}

# Shared fixture: repo shop with the plan worktree on the plan branch and a second worktree on another branch.
M="$T/projects/shop"
WT="$M/.claude/worktrees/$P"
repo "$M" && wt "$M" "$P" "$BR" && wt "$M" other other-branch && g -C "$M" worktree add -q -b outside-branch "$T/outside" main \
  || { echo "FATAL: fixture repo failed" >&2; exit 3; }
NOTE="$T/plan - $P.md"
note "$NOTE" "repo: shop
branch: $BR
"

if suite_case record; then

case_; rec "$L" "$WT"
OUTF="$(facts)"
if [ "$STATUS" = "RECORDED $WT" ] && grep -qF "\"repo\":\"$M\"" <<<"$OUTF" && grep -qF "\\\"worktree\\\":\\\"$WT\\\"" <<<"$OUTF"; then
  ok "record: a linked worktree under .claude/worktrees on the plan's branch is stored with the main checkout as repo and the worktree as value"
else no "record accepts" "$STATUS | $OUTF"; fi
case_; rec "$L" "$M"; refused "record: the main checkout is refused" REFUSED_PATH
case_; rec "$L" "$T/outside" outside-branch; refused "record: a worktree outside .claude/worktrees is refused" REFUSED_PATH
case_; ln -s "$WT" "$M/.claude/worktrees/link-$N"; rec "$L" "$M/.claude/worktrees/link-$N"; refused "record: a symlinked folder is refused" REFUSED_PATH
case_; rec "$L" "$M/.claude/worktrees/missing"; refused "record: a missing folder is refused" REFUSED_PATH
case_; rec "$L" ""; refused "record: an empty --path is refused" REFUSED_PATH
case_; rec "$L" "$M/.claude/worktrees/it's"; refused "record: a path with a single quote is refused" REFUSED_PATH
case_; mkdir -p "$T/plain"; rec "$L" "$T/plain"; refused "record: a folder that is no checkout is refused" REFUSED_PATH
case_; rec "$L" "$M/.claude/worktrees/other"; refused "record: a linked worktree on another branch is refused" WRONG_BRANCH
case_; run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" record --scratchpad "$(pad "$L")" --plan "$P" --plan "$P" --path "$WT" --branch "$BR"
refused "record: a repeated --plan is a usage error" USAGE
case_; run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" record --scratchpad "$(pad "$L")" --plan "$P" --path "$WT"
refused "record: a missing --branch is a usage error" USAGE
case_; run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" record --scratchpad "$(pad "$L")" --plan "$P" --path "x/scripts/worktree-fact.py of y" --branch "$BR"
refused "record: an argument that holds a toolkit script path is refused" USAGE
case_; run env CLAUDE_CODE_SESSION_ID="$O" python3 -I "$WF" record --scratchpad "$(pad "$L")" --plan "$P" --path "$WT" --branch "$BR"
refused "record: a session other than the scratchpad's lead is refused" NOTLEAD

fi

if suite_case of; then

case_; rec "$L" "$WT"; of_ "$NOTE"; line_ok "of: the lead's own fact gives its worktree" "WORKTREE $WT"
case_; succ "$L" "$L0"; rec "$L0" "$WT"; of_ "$NOTE"; line_ok "of: a fact of an earlier id on the lead's chain gives its worktree" "WORKTREE $WT"
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" a "$BR"; rec "$L" "$M2/.claude/worktrees/a"
g -C "$M2" worktree remove "$M2/.claude/worktrees/a"; g -C "$M2" worktree add -q "$M2/.claude/worktrees/b" "$BR"; rec "$L" "$M2/.claude/worktrees/b"
note "$C/note.md" "repo: shop
branch: $BR
"
of_ "$C/note.md"; line_ok "of: a newer fact for a remade worktree replaces the old one" "WORKTREE $M2/.claude/worktrees/b"
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" a "$BR"; rec "$L" "$M2/.claude/worktrees/a"; withdraw "$L" "$M2"
g -C "$M2" worktree remove "$M2/.claude/worktrees/a"; g -C "$M2" worktree add -q "$M2/.claude/worktrees/b" "$BR"; rec "$L" "$M2/.claude/worktrees/b"
note "$C/note.md" "repo: shop
branch: $BR
"
of_ "$C/note.md"; line_ok "of: a fact recorded after the lead withdrew the old one gives the new worktree" "WORKTREE $M2/.claude/worktrees/b"
case_; rec "$L" "$WT"; wentry "$W" "$L"; rec "$W" "$M/.claude/worktrees/other" other-branch
of_ "$NOTE"; line_ok "of: a newer fact a worker session wrote is ignored" "WORKTREE $WT"
case_; rec "$L" "$WT"; wentry "$W" "$L"; withdraw "$W" "$M"
of_ "$NOTE"; line_ok "of: a worker session's withdrawal of the lead's fact is ignored" "WORKTREE $WT"
case_; rec "$L" "$WT"; of_ "$NOTE" --cwd "$T"; line_ok "of: a single-repo note never reads --cwd" "WORKTREE $WT"
case_; rec "$L" "$M/.claude/worktrees/other" other-branch; of_ "$NOTE"; code_ok "of: a chain fact for a worktree on another branch is stale" STALE
case_; rec "$L" "$WT"; note "$C/note.md" "repo: shop
"
of_ "$C/note.md"; code_ok "of: a note with no branch key is stale" STALE
case_; rec "$L" "$WT"; note "$C/note.md" "branch: $BR
"
of_ "$C/note.md"; code_ok "of: a note with no repo key is stale" STALE
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" a "$BR"; rec "$L" "$M2/.claude/worktrees/a"
g -C "$M2" worktree add -q --force "$M2/.claude/worktrees/b" "$BR"
note "$C/note.md" "repo: shop
branch: $BR
"
of_ "$C/note.md"; code_ok "of: a second worktree on the plan's branch added with --force makes the fact stale" STALE
case_; MA="$C/a/shop" MB="$C/b/shop"; repo "$MA" && wt "$MA" x "$BR" && repo "$MB" && wt "$MB" x "$BR"
rec "$L" "$MA/.claude/worktrees/x"; rec "$L" "$MB/.claude/worktrees/x"
of_ "$NOTE"; code_ok "of: chain facts in two main checkouts with the note's repo name are stale" STALE
case_; MX="$C/projects/other"; repo "$MX" && wt "$MX" x "$BR"; rec "$L" "$MX/.claude/worktrees/x"; withdraw "$L" "$MX"; rec "$L" "$WT"
of_ "$NOTE"; line_ok "of: a withdrawn chain fact in a checkout that is not the note's repo leaves the live fact in the note's repo" "WORKTREE $WT"
case_; MX="$C/projects/other"; repo "$MX" && wt "$MX" x "$BR"; rec "$L" "$MX/.claude/worktrees/x"; rec "$L" "$WT"
of_ "$NOTE"; line_ok "of: a live chain fact in a checkout that is not the note's repo leaves the fact in the note's repo" "WORKTREE $WT"
case_; succ "$L" "$L0"; rec "$L" "$WT"; withdraw "$L0" "$M"
of_ "$NOTE"; line_ok "of: an earlier chain session's withdrawal of the lead's fact is ignored" "WORKTREE $WT"
case_; MX="$C/projects/other"; repo "$MX" && wt "$MX" x "$BR"; rec "$L" "$MX/.claude/worktrees/x"
of_ "$NOTE"; code_ok "of: a fact in another repo that alone holds the plan's branch gives no fact" NO_FACT
case "$STATUS" in *"only in $MX, which is not the note's repo shop"*) ok "of: the no-fact line names the checkout that holds the only fact and the note's repo" ;; *) no "of no-fact repo" "$STATUS" ;; esac
case_; succ "$L" "$W"; wentry "$W" "$O"; rec "$W" "$WT"
of_ "$NOTE"; code_ok "of: a fact from a chain session that has a worker entry gives no fact" NO_FACT
case_; succ "$L" "$L0"; printf '%s\n' '{"type":"user","message":{"role":"user","content":"You are the worker session worker-ship-p1."}}' > "$TOOLKIT_PROJECTS_DIR/-work/$L0.jsonl"
rec "$L0" "$WT"; of_ "$NOTE"; rm -f "$TOOLKIT_PROJECTS_DIR/-work/$L0.jsonl"
code_ok "of: a fact from a chain session whose transcript reads as a worker's gives no fact" NO_FACT
case_; wentry "$W" "$L"; rec "$W" "$WT"; of_ "$NOTE"; code_ok "of: only worker-written facts give no fact" NO_FACT
case_; rec "$O" "$WT"; of_ "$NOTE"; code_ok "of: only another lead's fact gives no fact" NO_FACT
case_; rec "$L" "$WT"; withdraw "$L" "$M"; of_ "$NOTE"; code_ok "of: a fact the lead withdrew gives no fact" NO_FACT
case_; of_ "$NOTE"
if [ "${STATUS%% *}" = NO_FACT ] && want_code NO_FACT && [ ! -e "$TOOLKIT_STATE_DIR" ]; then ok "of: a fresh state folder gives no fact and creates nothing"; else no "of fresh" "$STATUS (exit $CODE)"; fi
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" a "$BR"; rec "$L" "$M2/.claude/worktrees/a"; g -C "$M2" worktree remove "$M2/.claude/worktrees/a"
note "$C/note.md" "repo: shop
branch: $BR
"
of_ "$C/note.md"; code_ok "of: a removed worktree folder is stale" STALE
case_; run env CLAUDE_CODE_SESSION_ID="$O" python3 -I "$WF" of --scratchpad "$(pad "$L")" --plan "$P" --note "$NOTE"
code_ok "of: a session other than the scratchpad's lead is refused" NOTLEAD

fi

if suite_case several-repos; then

case_; several_repos_fixture "$C" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" of --scratchpad "$(pad "$L")" --plan "$SR_PLAN" --note "$SR_NOTE" --cwd "$SR_PROJECTS"
line_ok "several-repos: of from a projects root that holds both repos gives the root" "ROOT $SR_PROJECTS"
mkdir -p "$C/root2"; repo "$C/root2/$SR_REPO1"
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" of --scratchpad "$(pad "$L")" --plan "$SR_PLAN" --note "$SR_NOTE" --cwd "$C/root2"
code_ok "several-repos: of from a root that misses one repo is the wrong place" WRONG_PLACE
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" of --scratchpad "$(pad "$L")" --plan "$SR_PLAN" --note "$SR_NOTE" --cwd "$SR_MAIN1"
code_ok "several-repos: of with --cwd inside a checkout is the wrong place" WRONG_PLACE

fi

suite_end
