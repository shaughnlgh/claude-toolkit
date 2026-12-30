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

# Ready fixture: plain sessions A and B, the seat check's own id S, a vault config under $HOME/.claude that sets both keys,
# and agents files for a free seat and the seat check's exit 2.
A=22222222-2222-4222-8222-222222222222
B=44444444-4444-4444-8444-444444444444
S=55555555-5555-4555-8555-555555555555
VAULT="$T/vault"
mkdir -p "$VAULT/p" "$HOME/.claude"
printf '{"vault_path": "%s", "root_folder": "p"}\n' "$VAULT" > "$HOME/.claude/toolkit-vault.json"
printf '[]\n' > "$T/agents-free"; printf 'not json\n' > "$T/agents-error"
# plain: repo shop in the case folder with no origin. Sets MR, the plan name RP and its worktree path WTR.
plain() {
  MR="$C/p/shop" RP="rp-$N"; WTR="$MR/.claude/worktrees/$RP"
  repo "$MR" || { echo "FATAL: ready fixture repo failed" >&2; exit 3; }
}
# orepo: plain, plus a bare origin with main pushed and origin/HEAD set.
orepo() {
  plain && g init -q --bare -b main "$C/origin.git" && g -C "$MR" remote add origin "$C/origin.git" && g -C "$MR" push -q origin main \
    && g -C "$MR" remote set-head origin --auto || { echo "FATAL: ready fixture origin failed" >&2; exit 3; }
}
# rnote <frontmatter lines> [<plan>]: the case's plan note in the vault for repo shop, its plan key RP unless given. Sets RN.
rnote() {
  mkdir -p "$VAULT/p/c$N"; RN="$VAULT/p/c$N/plan - $RP.md"
  printf -- '---\ntype: plan\nplan: %s\nstatus: in-progress\nrepo: shop\n%s---\n# Plan: %s\n' "${2:-$RP}" "$1" "$RP" > "$RN"
}
# rd <args>: ready on RN with --cwd AT, else MR, and the agents file AG, else an empty list.
rd() { run env TOOLKIT_AGENTS_FILE="${AG:-$T/agents-free}" python3 -I "$WF" ready --note "$RN" --cwd "${AT:-$MR}" "$@"; }
# held: an agents file in which this suite's own live process holds MR.
held() { printf '[{"pid": %s, "sessionId": "%s", "cwd": "%s", "name": "worker-other", "status": "busy", "kind": "bg"}]\n' "$$" "$O" "$MR" > "$C/agents"; }
# r <command>: the run: record that runs the command in MR.
r() { printf "run: cd '%s' && %s" "$MR" "$1"; }
runall() { sed -n 's/^run: //p' <<<"$OUT" | bash >/dev/null 2>&1; }
# ready_ok <name> <code> [<line>...]: the code and its exit match and each line is printed whole.
ready_ok() {
  local n=$1 c=$2 l miss=""; shift 2
  for l in "$@"; do grep -qxF -- "$l" <<<"$OUT" || miss="$miss [$l]"; done
  if [ "${STATUS%% *}" = "$c" ] && want_code "$c" && [ -z "$miss" ]; then ok "$n"; else no "$n" "missing$miss in: $OUT (exit $CODE)"; fi
}
# no_lines <name> <code>: the code and its exit match and no run: or install: line is printed.
no_lines() {
  if [ "${STATUS%% *}" = "$2" ] && want_code "$2" && ! grep -qE '^(run|install): ' <<<"$OUT"; then ok "$1"; else no "$1" "$OUT (exit $CODE)"; fi
}
# snap [<folder>]: whether WTR and the folder exist, branch feat/r, the note's sha256, MR's worktree list and the state folder listing.
snap() {
  local d; for d in "$WTR" "$@"; do [ -e "$d" ] && echo "here $d" || echo "gone $d"; done
  git -C "$MR" branch --list feat/r 2>/dev/null; shasum -a 256 "$RN"; git -C "$MR" worktree list --porcelain
  find "$TOOLKIT_STATE_DIR" 2>/dev/null || echo "no state folder"
}
# stopped <name> <code> <before> [<folder>]: no_lines holds and snap matches the one taken before the call.
stopped() {
  if [ "${STATUS%% *}" = "$2" ] && want_code "$2" && ! grep -qE '^(run|install): ' <<<"$OUT" && [ "$(snap ${4+"$4"})" = "$3" ]; then ok "$1"
  else no "$1" "$OUT (exit $CODE)"; fi
}
# inv <name> <status> <before> <records>: the status line and its exit match, snap matches the one taken before the call,
# and the checkout:, local:, commits:, commit:, unlisted: and detached records are exactly the records given, in order.
inv() {
  local got; got="$(grep -E '^(checkout|local|commits|commit|unlisted|detached|detached-commits|detached-commit|detached-unlisted): ' <<<"$OUT")"
  if [ "$STATUS" = "$2" ] && want_code "${2%% *}" && [ "$got" = "$4" ] && [ "$(snap)" = "$3" ]; then ok "$1"; else no "$1" "$OUT (exit $CODE)"; fi
}
# ahead <count>: branch feat/r off main in MR with that many empty commits named r 1 to r <count>, and MR back on main.
ahead() {
  local i=1; g -C "$MR" switch -q -c feat/r || return 1
  while [ "$i" -le "$1" ]; do g -C "$MR" commit -q --allow-empty --no-verify -m "r $i" || return 1; i=$((i + 1)); done
  g -C "$MR" switch -q main
}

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
case_; wentry "$W" "$L"; rec "$W" "$WT"; refused "record: a session with a worker entry is refused and writes nothing" WORKER_SESSION
case_; printf '%s\n' '{"type":"user","message":{"role":"user","content":"You are the worker session worker-ship-p1."}}' > "$TOOLKIT_PROJECTS_DIR/-work/$L0.jsonl"
rec "$L0" "$WT"; rm -f "$TOOLKIT_PROJECTS_DIR/-work/$L0.jsonl"
refused "record: a session whose transcript reads as a worker's is refused" WORKER_SESSION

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
case_; rec "$L" "$WT"; rec "$W" "$M/.claude/worktrees/other" other-branch
code_ok "of: the later worker's fact is recorded before its worker entry exists" RECORDED; wentry "$W" "$L"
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
case_; succ "$L" "$W"; rec "$W" "$WT"; code_ok "of: the chain worker's fact is recorded before its worker entry exists" RECORDED; wentry "$W" "$O"
of_ "$NOTE"; code_ok "of: a fact from a chain session that has a worker entry gives no fact" NO_FACT
case_; succ "$L" "$L0"; rec "$L0" "$WT"; code_ok "of: the chain session's fact is recorded before its worker transcript exists" RECORDED
printf '%s\n' '{"type":"user","message":{"role":"user","content":"You are the worker session worker-ship-p1."}}' > "$TOOLKIT_PROJECTS_DIR/-work/$L0.jsonl"
of_ "$NOTE"; rm -f "$TOOLKIT_PROJECTS_DIR/-work/$L0.jsonl"
code_ok "of: a fact from a chain session whose transcript reads as a worker's gives no fact" NO_FACT
case_; rec "$W" "$WT"; code_ok "of: the worker's fact is recorded before its worker entry exists" RECORDED; wentry "$W" "$L"
of_ "$NOTE"; code_ok "of: only worker-written facts give no fact" NO_FACT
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
case_; rec "$L" "$WT"; run env CLAUDE_CODE_SESSION_ID="$O" python3 -I "$WF" of --lead "$L" --plan "$P" --note "$NOTE"
line_ok "of: --lead from another session reads the lead chain's fact" "WORKTREE $WT"
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" "$P" "worktree-$P"; rec "$L" "$M2/.claude/worktrees/$P" "worktree-$P"
note "$C/note.md" "repo: shop
"
of_ "$C/note.md"; line_ok "of: a blank note branch reads a fact on worktree-<plan>" "WORKTREE $M2/.claude/worktrees/$P"
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" a "$BR"; rec "$L" "$M2/.claude/worktrees/a"
g -C "$M2/.claude/worktrees/a" switch -q --detach; g -C "$M2" switch -q "$BR"
note "$C/note.md" "repo: shop
branch: $BR
"
of_ "$C/note.md"; code_ok "of: a worktree a seat run detached is stale without --detached" STALE
of_ "$C/note.md" --detached; line_ok "of: --detached reads a worktree a seat run detached while the main checkout holds the branch" "WORKTREE $M2/.claude/worktrees/a"
g -C "$M2" switch -q main; of_ "$C/note.md" --detached
line_ok "of: --detached reads a detached worktree while the branch sits in no worktree" "WORKTREE $M2/.claude/worktrees/a"
case_; M2="$C/projects/shop"; repo "$M2" && wt "$M2" a "$BR"; g -C "$M2/.claude/worktrees/a" switch -q --detach; g -C "$M2" switch -q "$BR"
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$WF" record --scratchpad "$(pad "$L")" --plan "$P" --path "$M2/.claude/worktrees/a" --branch "$BR" --detached
line_ok "record: --detached records a detached worktree while the main checkout holds the branch" "RECORDED $M2/.claude/worktrees/a"

fi

if suite_case ready; then

case_; orepo; g -C "$MR" push -q origin main:refs/heads/feat/r; rnote "branch: feat/r
"; rd --for lead
ready_ok "ready: a branch on origin with no folder gives ADD with the fetch and the tracking add of that branch" ADD "branch: feat/r" \
  "$(r "git fetch origin 'feat/r'")" "$(r "git worktree add --track -b 'feat/r' '$WTR' 'origin/feat/r'")"
if ! grep -q 'set-branches' <<<"$OUT"; then ok "ready: a full clone prints no set-branches line"; else no "ready full clone set-branches" "$OUT"; fi
case_; orepo; rnote ""; rd --for lead
ready_ok "ready: no branch gives ADD that cuts worktree-<plan> from the default branch" ADD "branch: worktree-$RP" \
  "$(r "git fetch origin 'main'")" "$(r "git worktree add --no-track -b 'worktree-$RP' '$WTR' 'origin/main'")"
if grep -q '^warning: cut from origin/main' <<<"$OUT"; then ok "ready: a cut from the default branch prints a warning record"; else no "ready warning" "$OUT"; fi
case_; orepo; rnote "base_branch: main
"; rd --for lead
if [ "${STATUS%% *}" = ADD ] && ! grep -q '^warning: ' <<<"$OUT"; then ok "ready: a named base branch prints no warning record"; else no "ready named base" "$OUT"; fi
case_; orepo; wt "$MR" "$RP" feat/r; rnote "branch: feat/r
"; rd --for lead; ready_ok "ready: a folder on the plan's branch gives REUSE" REUSE "branch: feat/r"
case_; orepo; rnote ""; rd --for lead; runall; rd --for lead
ready_ok "ready: a blank branch gives REUSE on worktree-<plan> after its run: lines ran" REUSE "branch: worktree-$RP"
case_; orepo; wt "$MR" "$RP" other-b; rnote "branch: feat/r
"; rd --for lead; code_ok "ready: a folder on another branch is not owned" NOT_OWNED
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; rnote "branch: feat/r
"; rd --for lead; code_ok "ready: a detached folder is not owned" NOT_OWNED
case_; orepo; wt "$MR" "$RP" "worktree-$RP"; rnote ""; mkdir -p "$VAULT/p/c$N-dup"; cp "$RN" "$VAULT/p/c$N-dup/"
rd --for lead; code_ok "ready: two plan notes in the vault for a blank branch give MANY_PLANS" MANY_PLANS
case_; orepo; wt "$MR" "$RP" "worktree-$RP"; rnote ""; mkdir -p "$C/home/.claude"; printf '{bad\n' > "$C/home/.claude/toolkit-vault.json"
HOME="$C/home" rd --for lead; code_ok "ready: a blank branch with a malformed vault config and no --vault-root gives NO_VAULT" NO_VAULT
case_; orepo; g -C "$MR" switch -q -c feat/r; rnote "branch: feat/r
"; rd --for lead
ready_ok "ready: the plan branch in the main checkout gives BRANCH_IN_MAIN with its switch line" BRANCH_IN_MAIN "$(r "git switch 'main'")"
case_; orepo; g -C "$MR" remote set-head origin -d; rnote ""; rd --for lead
ready_ok "ready: a failed symbolic-ref with no named base gives SET_HEAD with its set-head line" SET_HEAD "$(r "git remote set-head origin --auto")"
case_; plain; g -C "$MR" switch -q -c topic; rnote ""; rd --for lead
no_lines "ready: no origin with the main checkout on another branch gives NO_START" NO_START
case_; orepo; wt "$MR" x xb; rnote ""; AT="$MR/.claude/worktrees/x" rd --for lead
line_ok "ready: a linked-worktree cwd gives IN_WORKTREE naming the main checkout" "IN_WORKTREE $MR"
case_; orepo; rnote "branch: feat..r
"; rd --for lead; no_lines "ready: a bad ref gives BAD_REF" BAD_REF
case_; orepo; rnote "branch: it's
"; rd --for lead; no_lines "ready: a branch holding a single quote gives BAD_REF and prints no run: line" BAD_REF
case_; orepo; g -C "$MR" push -q origin main:refs/heads/feat/r; printf 'Worktree install: make deps <worktree>\n' > "$MR/CLAUDE.md"
: > "$MR/package-lock.json"; rnote "branch: feat/r
"; rd --for lead; ready_ok "ready: a Worktree install: line wins over the lockfile defaults" ADD "install: make deps .claude/worktrees/$RP"
case_; orepo; rnote ""; rd --for lead; ready_ok "ready: no lockfile gives install none" ADD "install: none"

# sclone: MR as a single-branch clone of main from a source whose branches feat-x and release only origin holds.
sclone() {
  MR="$C/p/shop" RP="rp-$N"; WTR="$MR/.claude/worktrees/$RP"
  repo "$C/src" && g -C "$C/src" branch feat-x && g -C "$C/src" branch release && g clone -q --single-branch --branch main "$C/src" "$MR" \
    || { echo "FATAL: single-branch fixture failed" >&2; exit 3; }
}
FETCHED='+refs/heads/main:refs/remotes/origin/main'
ALLRUN=""
case_; sclone; rnote "branch: feat-x
"; rd --for lead; ALLRUN="$ALLRUN$OUT"$'\n'
ready_ok "ready: a single-branch clone prints the set-branches line before the fetch of an origin-only branch" ADD \
  "$(r "git remote set-branches --add origin 'feat-x'")" "$(r "git fetch origin 'feat-x'")" "$(r "git worktree add --track -b 'feat-x' '$WTR' 'origin/feat-x'")"
if [ "$(grep -n '^run: ' <<<"$OUT" | head -1)" = "$(grep -n -xF -- "$(r "git remote set-branches --add origin 'feat-x'")" <<<"$OUT")" ]; then
  ok "ready: the set-branches line is the first run: line"; else no "ready set-branches order" "$OUT"; fi
runall
[ "$(git -C "$WTR" branch --show-current 2>&1)" = feat-x ] && ok "ready: the single-branch clone's run: lines leave a worktree on feat-x" \
  || no "ready single-branch worktree" "$(git -C "$WTR" branch --show-current 2>&1)"
[ "$(git -C "$MR" config --get-all remote.origin.fetch)" = "$FETCHED"$'\n''+refs/heads/feat-x:refs/remotes/origin/feat-x' ] \
  && ok "ready: the set-branches line keeps the old fetch line and adds one" || no "ready fetch config" "$(git -C "$MR" config --get-all remote.origin.fetch)"
case_; sclone; g -C "$MR" config --add remote.origin.fetch '+refs/heads/feat-x:refs/remotes/origin/feat-x'; rnote "branch: feat-x
"; rd --for lead; ALLRUN="$ALLRUN$OUT"$'\n'
if [ "${STATUS%% *}" = ADD ] && ! grep -q 'set-branches' <<<"$OUT" && grep -qxF -- "$(r "git fetch origin 'feat-x'")" <<<"$OUT"; then
  ok "ready: a single-branch clone whose fetch config names the branch prints no set-branches line"; else no "ready covered branch" "$OUT"; fi
case_; sclone; g -C "$MR" config --add remote.origin.fetch 'garbage'; rnote "branch: feat-x
"; rd --for lead
if [ "${STATUS%% *}" = FETCH_CONFIG ] && want_code FETCH_CONFIG && grep -q 'garbage' <<<"$STATUS" && ! grep -qE '^(run|install): ' <<<"$OUT"; then
  ok "ready: a fetch config line that is no refspec gives FETCH_CONFIG naming it"; else no "ready FETCH_CONFIG" "$OUT (exit $CODE)"; fi
case_; sclone; g -C "$MR" config --add remote.origin.fetch '^refs/heads/dependabot/*'; g -C "$MR" config --add remote.origin.fetch 'refs/heads/main'
rnote "branch: feat-x
"; rd --for lead
if [ "${STATUS%% *}" = ADD ] && grep -qxF -- "$(r "git remote set-branches --add origin 'feat-x'")" <<<"$OUT"; then
  ok "ready: a negative refspec of another branch and a refspec with no destination give no FETCH_CONFIG and leave the branch uncovered"; else no "ready negative and colon-less refspecs" "$OUT (exit $CODE)"; fi
case_; sclone; g -C "$MR" config --add remote.origin.fetch '^refs/heads/feat-*'; rnote "branch: feat-x
"; rd --for lead
if [ "${STATUS%% *}" = FETCH_CONFIG ] && grep -qF 'excludes refs/heads/feat-x' <<<"$STATUS" && ! grep -qE '^(run|install): ' <<<"$OUT"; then
  ok "ready: a negative refspec that matches the branch gives FETCH_CONFIG naming the excluded ref"; else no "ready excluded branch" "$OUT (exit $CODE)"; fi
case_; sclone; rnote "base_branch: release
"; rd --for lead; ALLRUN="$ALLRUN$OUT"$'\n'
ready_ok "ready: a single-branch clone with a blank branch and an origin-only base prints its set-branches line and cuts from it" ADD \
  "$(r "git remote set-branches --add origin 'release'")" "$(r "git fetch origin 'release'")" \
  "$(r "git worktree add --no-track -b 'worktree-$RP' '$WTR' 'origin/release'")"
runall
[ "$(git -C "$WTR" rev-parse HEAD 2>&1)" = "$(git -C "$C/src" rev-parse release)" ] && ok "ready: the cut from the origin-only base runs and starts at its tip" \
  || no "ready origin-only base cut" "$(git -C "$WTR" rev-parse HEAD 2>&1)"
case_; orepo; rnote "branch: feat/r
"; g -C "$MR" push -q origin main:refs/heads/feat/r; rd --for lead; ALLRUN="$ALLRUN$OUT"$'\n'
RUNL="$(grep -E '^run: ' <<<"$ALLRUN")"
if ! grep -qE -- '--force|\+refs/' <<<"$RUNL"; then ok "ready: no printed run: line holds a + refspec or --force"; else no "ready force refspec" "$ALLRUN"; fi
case_; plain; g -C "$MR" branch rel; g -C "$MR" switch -q -c topic; g -C "$MR" commit -q --allow-empty --no-verify -m t; rnote "base_branch: rel
"; rd --for lead
ready_ok "ready: no origin and a named local base cuts from that base" ADD "$(r "git worktree add -b 'worktree-$RP' '$WTR' 'rel'")"
runall
[ "$(git -C "$WTR" rev-parse HEAD 2>&1)" = "$(git -C "$MR" rev-parse rel)" ] && ok "ready: the no-origin cut starts at the named base's tip" \
  || no "ready no-origin base tip" "$(git -C "$WTR" rev-parse HEAD 2>&1)"
case_; plain; rnote "base_branch: rel
"; rd --for lead; no_lines "ready: no origin and a named base with no local branch gives BAD_REF" BAD_REF

case_; orepo; g -C "$MR" remote set-url origin "$C/missing"; rnote "branch: feat/r
"; rd --for lead; no_lines "ready: an origin URL at a missing path gives READ_FAILED" READ_FAILED
case_; orepo; RN="$C/missing.md"; rd --for lead; no_lines "ready: a note path that does not exist gives USAGE" USAGE

case_; orepo; rnote "" "../x"; rd --for lead; no_lines "ready: a note plan of ../x gives REFUSED_PATH" REFUSED_PATH
case_; orepo; rnote "" 'a$(id)'; rd --for lead; no_lines "ready: a note plan holding \$( gives REFUSED_PATH" REFUSED_PATH
case_; orepo; rnote "" "a b"; rd --for lead; no_lines "ready: a note plan holding a space gives REFUSED_PATH" REFUSED_PATH
case_; orepo; rnote ""; rd --for lead --path "$C/elsewhere"; no_lines "ready: a --path outside the main checkout's .claude/worktrees gives REFUSED_PATH" REFUSED_PATH

case_; orepo; wt "$MR" "$RP" feat/r; : > "$MR/package-lock.json"; rnote "branch: feat/r
"
cd "$WTR" && run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$WF" ready --for run --run fresh --self "$S" --cwd "$MR" --path "$WTR" --note "$RN"
cd "$T" || exit 3
ready_ok "ready: a re-entry from inside the owned worktree gives REUSE and the install record" REUSE "install: npm ci" "branch: feat/r"

case_; orepo; rnote "branch: feat/r
"; rd --for run --run fresh --self "$S"
ready_ok "ready run: free, clean, from approved, on the default branch gives ADD that cuts the note's branch" ADD "seat: free" "dirty: 0" "branch: feat/r" \
  "$(r "git worktree add --no-track -b 'feat/r' '$WTR' 'origin/main'")"
case_; orepo; g -C "$MR" push -q origin main:refs/heads/develop; g -C "$MR" switch -q -c topic; rnote "base_branch: develop
"; rd --for run --run fresh --self "$S"
ready_ok "ready run: a named base on a free, clean main checkout on a branch other than the note's gives ADD" ADD \
  "$(r "git worktree add --no-track -b 'worktree-$RP' '$WTR' 'origin/develop'")"
case_; orepo; g -C "$MR" switch -q -c feat/r; rnote "branch: feat/r
"; rd --for run --run fresh --self "$S"; line_ok "ready run: free, clean, from approved, on the plan branch gives MAIN" "MAIN $MR"
case_; orepo; g -C "$MR" switch -q -c topic; rnote ""; rd --for run --run fresh --self "$S"
line_ok "ready run: free, clean, from approved, on another branch with a blank branch and no named base gives MAIN" "MAIN $MR"
case_; orepo; g -C "$MR" switch -q -c topic; rnote "branch: feat/r
"; rd --for run --run fresh --self "$S"
ready_ok "ready run: free, clean, from approved, on another branch with a plan branch that exists nowhere gives ADD that cuts that branch" ADD \
  "branch: feat/r" "$(r "git worktree add --no-track -b 'feat/r' '$WTR' 'origin/main'")"
case_; orepo; rnote "branch: feat/r
"; rd --for run --run rerun --self "$S"; line_ok "ready run: free, clean, rerun gives MAIN" "MAIN $MR"
case_; orepo; rnote "branch: feat/r
"; AG="$T/agents-error" rd --for run --run fresh --self "$S"
ready_ok "ready run: a seat check exit 2 gives MAIN with the dirty count unknown" MAIN "seat: error" "dirty: unknown"
if grep -q '^error: ' <<<"$OUT"; then ok "ready run: a failed seat check prints its cause as an error record"; else no "ready seat error cause" "$OUT"; fi
case_; orepo; g -C "$MR" switch -q -c topic; : > "$MR/d.txt"; rnote ""; rd --for run --run fresh --self "$S"
ready_ok "ready run: free, dirty, from approved gives ADD" ADD "seat: free" "dirty: 1"
case_; orepo; : > "$MR/d.txt"; rnote "branch: feat/r
"; rd --for run --run rerun --self "$S"; line_ok "ready run: free, dirty, rerun gives MAIN" "MAIN $MR"
case_; orepo; held; rnote "branch: feat/r
"; AG="$C/agents" rd --for run --run rerun --self "$S"; ready_ok "ready run: held, clean gives ADD" ADD "seat: held" "dirty: 0"
case_; orepo; held; g -C "$MR" switch -q -c topic; : > "$MR/d.txt"; rnote ""; AG="$C/agents" rd --for run --run fresh --self "$S"
ready_ok "ready run: held, dirty, from approved gives ADD" ADD "seat: held" "dirty: 1"
case_; orepo; held; : > "$MR/d.txt"; rnote "branch: feat/r
"; AG="$C/agents" rd --for run --run rerun --self "$S"; no_lines "ready run: held, dirty, rerun gives HELD_DIRTY" HELD_DIRTY

case_; orepo; g -C "$MR" push -q origin main:refs/heads/develop; g -C "$MR" remote set-head origin develop; g -C "$MR" switch -q -c develop; rnote ""
rd --for run --run fresh --self "$S"
ready_ok "ready run: free, clean, from approved, on an origin/HEAD branch other than main gives ADD" ADD "default: develop"
case_; orepo; g -C "$MR" switch -q --detach; rnote ""; rd --for run --run fresh --self "$S"
code_ok "ready run: free, clean, from approved, on a detached main checkout gives ADD" ADD
case_; orepo; : > "$MR/d.txt"; printf '[{"pid": %s, "sessionId": "%s", "cwd": "%s", "name": "worker-self", "status": "busy", "kind": "bg"}]\n' "$$" "$S" "$MR" > "$C/agents"
rnote "branch: feat/r
"; AG="$C/agents" rd --for run --run rerun --self "$S"
ready_ok "ready run: --self keeps the caller out of the holders, so its own dirty rerun gives MAIN" MAIN "seat: free" "dirty: 1"
case_; orepo; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; rd --for lead
if [ "${STATUS%% *}" = ADD ] && grep -qxF -- "$(r "git worktree add '$WTR' 'feat/r'")" <<<"$OUT" && ! grep -q 'git fetch' <<<"$OUT"; then
  ok "ready: a local branch that origin lacks gives ADD of that branch with no fetch line"
else no "ready local branch" "$OUT"; fi
case_; orepo; rnote "base_branch: it's
"; rd --for lead; no_lines "ready: a note base branch holding a single quote gives BAD_REF and prints no run: line" BAD_REF
case_; orepo; printf "Base branch: it's\n" > "$MR/CLAUDE.md"; rnote ""; rd --for lead
no_lines "ready: a CLAUDE.md base branch holding a single quote gives BAD_REF and prints no run: line" BAD_REF
case_; RP="rp-$N"; MR="$C/it's/shop"; repo "$MR"; rnote ""; rd --for lead
no_lines "ready: a main checkout path holding a single quote gives USAGE and prints no run: line" USAGE
case_; orepo; repo "$C/p/other"; rnote ""; AT="$C/p/other" rd --for lead; no_lines "ready: a checkout that is not the note's repo gives WRONG_REPO" WRONG_REPO
case_; orepo; rnote ""; AT="$C" rd --for lead; no_lines "ready: a folder that is no checkout gives WRONG_REPO" WRONG_REPO
case_; orepo; g -C "$MR" worktree add -q -b feat/r "$C/outside" main; rnote "branch: feat/r
"; rd --for lead
if [ "${STATUS%% *}" = BRANCH_ELSEWHERE ] && want_code BRANCH_ELSEWHERE && grep -qxF "worktree: $C/outside" <<<"$OUT" && ! grep -q '^run: ' <<<"$OUT"; then
  ok "ready: the plan branch in a linked worktree outside .claude/worktrees gives BRANCH_ELSEWHERE with that worktree as a record and no run: line"
else no "ready branch elsewhere" "$OUT (exit $CODE)"; fi
case_; orepo; g -C "$MR" worktree add -q -b feat/r "$MR/.claude/worktrees/scratch-wt" main; rnote "branch: feat/r
"; rd --for lead
line_ok "ready: the plan branch in a linked worktree under .claude/worktrees with another folder name gives REUSE of that worktree" "REUSE $MR/.claude/worktrees/scratch-wt"
case_; orepo; held; g -C "$MR" worktree add -q -b feat/r "$MR/.claude/worktrees/scratch-wt" main; rnote "branch: feat/r
"; AG="$C/agents" rd --for run --run rerun --self "$S"
ready_ok "ready run: a held rerun finds the adopted worktree under another folder name as REUSE" REUSE "REUSE $MR/.claude/worktrees/scratch-wt" "branch: feat/r"
case_; plain; g -C "$MR" switch -q -c feat/r; rnote "branch: feat/r
"; rd --for lead
ready_ok "ready: with no origin the plan branch in the main checkout gives BRANCH_IN_MAIN with a switch to the local main" BRANCH_IN_MAIN "$(r "git switch 'main'")"
case_; plain; g -C "$MR" switch -q -c feat/r; g -C "$MR" branch -m main trunk; rnote "branch: feat/r
"; rd --for lead; no_lines "ready: the plan branch in the main checkout with no base, main or master gives BRANCH_IN_MAIN and no run: line" BRANCH_IN_MAIN
case_; orepo; g -C "$MR" push -q origin main:refs/heads/develop; g -C "$MR" switch -q -c feat/r; rnote "branch: feat/r
base_branch: develop
"; rd --for lead
ready_ok "ready: the plan branch in the main checkout with a named base gives BRANCH_IN_MAIN with a switch to that base" BRANCH_IN_MAIN "$(r "git switch 'develop'")"
case_; orepo; repo "$C/p/other" && wt "$C/p/other" x xb; rnote ""; AT="$C/p/other/.claude/worktrees/x" rd --for lead
no_lines "ready: a linked worktree of a checkout that is not the note's repo gives WRONG_REPO" WRONG_REPO
case_; orepo; wt "$MR" x "worktree-$RP"; rnote ""; rd --for lead --path "$MR/.claude/worktrees/x"
code_ok "ready: a blank branch with a folder not named for the plan is not owned" NOT_OWNED
case_; orepo; wt "$MR" "$RP" "worktree-$RP"; rnote ""; mv "$RN" "$C/"; RN="$C/plan - $RP.md"; rd --for lead
code_ok "ready: a blank branch whose plan note is not in the vault is not owned" NOT_OWNED
case_; orepo; wt "$MR" "$RP" "worktree-$RP"; rnote ""; mkdir -p "$VAULT/p/c$N-locked"; chmod 000 "$VAULT/p/c$N-locked"; rd --for lead; chmod 755 "$VAULT/p/c$N-locked"
no_lines "ready: a vault folder that cannot be read gives NO_VAULT" NO_VAULT
case_; orepo; rnote ""; rd --for lead --format json
if [ "$CODE" = 0 ] && grep -qF "{\"name\":\"branch\",\"value\":\"worktree-$RP\"}" <<<"$OUT"; then ok "ready: --format json carries the records"; else no "ready json records" "$OUT"; fi
case_; orepo; rnote ""; rd --for lead --self "$S"; no_lines "ready: --self with --for lead is a usage error" USAGE
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; rnote "branch: feat/r
"; rd --for lead --detached; ready_ok "ready: --detached takes a detached plan folder while the branch sits in no worktree" REUSE "branch: feat/r"
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; g -C "$MR" switch -q -c feat/r; rnote "branch: feat/r
"; rd --for run --run rerun --self "$S" --detached
ready_ok "ready: --detached takes a detached plan folder while the main checkout sits on the branch" REUSE "branch: feat/r"
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; wt "$MR" y feat/r; rnote "branch: feat/r
"; rd --for lead --detached; code_ok "ready: --detached refuses a detached plan folder while another worktree holds the branch" NOT_OWNED
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; wt "$MR" x1 feat/r; g -C "$MR" worktree add -q --force "$MR/.claude/worktrees/x2" feat/r
rnote "branch: feat/r
"; rd --for lead --detached
case "$STATUS" in "NOT_OWNED $WTR holds no branch, and "*"more than one worktree"*) want_code NOT_OWNED && ok "ready: --detached on a branch git shows in two worktrees gives NOT_OWNED that names the cause" || no "ready detached many" "$STATUS (exit $CODE)" ;;
  *) no "ready detached many" "$STATUS (exit $CODE)" ;; esac
# A git shim that fails the second worktree list call, the branch read inside the --detached check, and runs the real git otherwise.
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; rnote "branch: feat/r
"; REALGIT="$(command -v git)"; mkdir -p "$C/bin"
cat > "$C/bin/git" <<EOF
#!/bin/bash
case " \$* " in *" worktree list "*) echo x >> '$C/lists'
  [ "\$(wc -l < '$C/lists')" -eq 2 ] && { echo "fatal: cannot list worktrees" >&2; exit 128; } ;; esac
exec '$REALGIT' "\$@"
EOF
chmod +x "$C/bin/git"; PATH="$C/bin:$PATH" rd --for lead --detached
case "$STATUS" in "READ_FAILED git worktree list failed in "*) no_lines "ready: --detached gives READ_FAILED when the worktree list read for the branch fails" READ_FAILED ;;
  *) no "ready: --detached gives READ_FAILED when the worktree list read for the branch fails" "$STATUS (exit $CODE)" ;; esac

case_; orepo; g -C "$MR" worktree add -q -b feat/r "$WTR" main; rnote "branch: feat/r
"; REALGIT="$(command -v git)"; mkdir -p "$C/bin"
cat > "$C/bin/git" <<EOF
#!/bin/bash
case " \$* " in *" worktree list "*) echo "fatal: cannot list worktrees" >&2; exit 128 ;; esac
exec '$REALGIT' "\$@"
EOF
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
stopped "ready close: a failed worktree list read stops with READ_FAILED and changes nothing" READ_FAILED "$before"
case_; orepo; g -C "$MR" worktree add -q -b feat/r "$C/outside" main; rnote "branch: feat/r
"; before="$(snap "$C/outside")"; rd --for close
stopped "ready close: the plan branch in a worktree outside .claude/worktrees stops with BRANCH_ELSEWHERE and changes nothing" BRANCH_ELSEWHERE "$before" "$C/outside"
case_; orepo; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; rd --for close
if [ "$STATUS" = "NO_LINKED_WORKTREE $WTR" ] && want_code NO_LINKED_WORKTREE && grep -qxF "branch: feat/r" <<<"$OUT" && ! grep -qE '^(run|install): ' <<<"$OUT"; then
  ok "ready close: a plan branch that no linked worktree holds gives NO_LINKED_WORKTREE with its branch record and no run: or install: line"
else no "ready close: a plan branch that no linked worktree holds gives NO_LINKED_WORKTREE with its branch record and no run: or install: line" "$OUT (exit $CODE)"; fi
case_; orepo; mkdir -p "$WTR"; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; before="$(snap)"; rd --for close
stopped "ready close: a folder at the plan path that is no linked worktree stops with NOT_OWNED and changes nothing" NOT_OWNED "$before"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$MR/.claude/worktrees/other-name" feat/r; rnote "branch: feat/r
"; before="$(snap "$MR/.claude/worktrees/other-name")"; rd --for close
case "$STATUS" in "NOT_OWNED $MR/.claude/worktrees/other-name "*)
  stopped "ready close: a detached worktree at the plan branch's commit under another folder name stops with NOT_OWNED naming it and changes nothing" NOT_OWNED "$before" "$MR/.claude/worktrees/other-name" ;;
  *) no "ready close: a detached worktree at the plan branch's commit under another folder name stops with NOT_OWNED naming it and changes nothing" "$OUT (exit $CODE)" ;; esac
# A git shim that fails the second worktree list call, the close's own read after the adoption read, and runs the real git otherwise.
case_; orepo; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; REALGIT="$(command -v git)"; mkdir -p "$C/bin"
cat > "$C/bin/git" <<EOF
#!/bin/bash
case " \$* " in *" worktree list "*) echo x >> '$C/lists'
  [ "\$(wc -l < '$C/lists')" -eq 2 ] && { echo "fatal: cannot list worktrees" >&2; exit 128; } ;; esac
exec '$REALGIT' "\$@"
EOF
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
case "$STATUS $(wc -l < "$C/lists" | tr -d ' ')" in "READ_FAILED git worktree list exited 128: "*" 2")
  stopped "ready close: the close's own failed worktree list read stops with READ_FAILED and changes nothing" READ_FAILED "$before" ;;
  *) no "ready close: the close's own failed worktree list read stops with READ_FAILED and changes nothing" "$OUT (exit $CODE)" ;; esac
case_; orepo; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; REALGIT="$(command -v git)"; mkdir -p "$C/bin"
cat > "$C/bin/git" <<EOF
#!/bin/bash
case " \$* " in *" show-ref --verify --hash refs/heads/feat/r "*) echo "fatal: bad object" >&2; exit 128 ;; esac
exec '$REALGIT' "\$@"
EOF
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
case "$STATUS" in "READ_FAILED git show-ref exited 128: fatal: bad object")
  stopped "ready close: a failed local branch tip read stops with READ_FAILED and changes nothing" READ_FAILED "$before" ;;
  *) no "ready close: a failed local branch tip read stops with READ_FAILED and changes nothing" "$OUT (exit $CODE)" ;; esac
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; rnote "branch: feat/r
"; rd --for close; ready_ok "ready close: a detached plan folder reads as REUSE with no --detached flag" REUSE "REUSE $WTR" "branch: feat/r"
case_; orepo; rnote "branch: feat/r
"; rd --for close
if [ "$STATUS" = "NO_LINKED_WORKTREE $WTR" ] && want_code NO_LINKED_WORKTREE && grep -qxF "branch: feat/r" <<<"$OUT" && ! grep -qE '^(run|install): ' <<<"$OUT"; then
  ok "ready close: a plan branch that never existed locally, with no worktree, gives NO_LINKED_WORKTREE with its branch record"
else no "ready close: a plan branch that never existed locally, with no worktree, gives NO_LINKED_WORKTREE with its branch record" "$OUT (exit $CODE)"; fi
case_; orepo; g -C "$MR" worktree add -q --detach "$MR/.claude/worktrees/other-name" main; g -C "$MR" branch feat/r
g -C "$MR/.claude/worktrees/other-name" commit -q --allow-empty --no-verify -m ahead; g -C "$MR" branch -f feat/r "$(git -C "$MR/.claude/worktrees/other-name" rev-parse HEAD)"
g -C "$MR/.claude/worktrees/other-name" switch -q --detach main; rnote "branch: feat/r
"; rd --for close
if [ "$STATUS" = "NO_LINKED_WORKTREE $WTR" ] && want_code NO_LINKED_WORKTREE && [ "$(git -C "$MR" rev-parse feat/r)" != "$(git -C "$MR" rev-parse main)" ]; then
  ok "ready close: a detached worktree under another folder name off the plan branch's tip gives NO_LINKED_WORKTREE"
else no "ready close: a detached worktree under another folder name off the plan branch's tip gives NO_LINKED_WORKTREE" "$OUT (exit $CODE)"; fi
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$C/outside" feat/r; rnote "branch: feat/r
"; rd --for close; line_ok "ready close: a detached worktree at the plan branch's tip outside .claude/worktrees gives NO_LINKED_WORKTREE" "NO_LINKED_WORKTREE $WTR"
case_; orepo; g -C "$MR" switch -q -c feat/r; rnote "branch: feat/r
"; rd --for close
if [ "$STATUS" = "NO_LINKED_WORKTREE $WTR" ] && want_code NO_LINKED_WORKTREE && grep -qxF "branch: feat/r" <<<"$OUT" && grep -qxF "checkout: $MR" <<<"$OUT" \
  && ! grep -qE '^(run|install): ' <<<"$OUT" && ! grep -qF BRANCH_IN_MAIN <<<"$OUT"; then
  ok "ready close: the main checkout on the plan branch gives NO_LINKED_WORKTREE with branch and checkout records and no BRANCH_IN_MAIN"
else no "ready close: the main checkout on the plan branch gives NO_LINKED_WORKTREE with branch and checkout records and no BRANCH_IN_MAIN" "$OUT (exit $CODE)"; fi
case_; orepo; g -C "$MR" switch -q -c feat/r; g -C "$MR" worktree add -q --detach "$MR/.claude/worktrees/other-name" feat/r; rnote "branch: feat/r
"; before="$(snap "$MR/.claude/worktrees/other-name")"; rd --for close
case "$STATUS" in "NOT_OWNED $MR/.claude/worktrees/other-name "*)
  stopped "ready close: the main checkout on the plan branch and a detached worktree at its tip stops with NOT_OWNED naming that worktree" NOT_OWNED "$before" "$MR/.claude/worktrees/other-name" ;;
  *) no "ready close: the main checkout on the plan branch and a detached worktree at its tip stops with NOT_OWNED naming that worktree" "$OUT (exit $CODE)" ;; esac
# listshim <stdout>: plan branch feat/r and a git shim in C whose worktree list read exits 0 with that stdout, the real git otherwise.
listshim() {
  orepo; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; mkdir -p "$C/bin"; printf '#!/bin/bash\ncase " $* " in *" worktree list "*) printf %%s %q; exit 0 ;; esac\nexec %q "$@"\n' "$1" "$(command -v git)" > "$C/bin/git"
  chmod +x "$C/bin/git"
}
case_; listshim ""; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
stopped "ready close: a worktree list read that prints nothing stops with READ_FAILED and changes nothing" READ_FAILED "$before"
case_; listshim "garbage line"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
stopped "ready close: a worktree list read that prints no main checkout block stops with READ_FAILED and changes nothing" READ_FAILED "$before"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$MR/.claude/worktrees/other-name" feat/r; rnote "branch: feat/r
"; [ -f "$MR/.git/refs/heads/feat/r" ] || { echo "FATAL: feat/r is no loose ref" >&2; exit 3; }
echo garbage > "$MR/.git/refs/heads/feat/r"; before="$(snap "$MR/.claude/worktrees/other-name")"; rd --for close
stopped "ready close: a broken local plan branch ref stops with READ_FAILED and changes nothing" READ_FAILED "$before" "$MR/.claude/worktrees/other-name"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; g -C "$MR" switch -q feat/r; rnote "branch: feat/r
"; rd --for close
ready_ok "ready close: a detached plan folder while the main checkout holds the plan branch gives REUSE with branch and checkout records" REUSE "REUSE $WTR" \
  "branch: feat/r" "checkout: $MR"
case_; orepo; ahead 1; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a local plan branch no worktree or checkout holds lists its tip and the commit origin/main lacks" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip r 1"
case_; orepo; ahead 1; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; mkdir -p "$C/bin"
printf '#!/bin/bash\ncase " $* " in *" log "*) echo "fatal: log refused" >&2; exit 128 ;; esac\nexec %q "$@"\n' "$(command -v git)" > "$C/bin/git"
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
inv "ready close: a failed log read keeps the lane and records the commits as unread with its exit and error" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, git log exited 128: fatal: log refused"
case_; orepo; rnote "branch: feat/r
"; before="$(snap)"; rd --for close
inv "ready close: a plan branch that never existed locally records local: absent and no commits" "NO_LINKED_WORKTREE $WTR" "$before" "local: absent"
case_; orepo; g -C "$MR" switch -q -c feat/r; g -C "$MR" commit -q --allow-empty --no-verify -m "r main"; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: the main checkout on the plan branch keeps its checkout record and lists the commit origin/main lacks" "NO_LINKED_WORKTREE $WTR" "$before" \
  "checkout: $MR
local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip r main"
case_; orepo; g -C "$MR" worktree add -q -b feat/r "$WTR" main; g -C "$WTR" commit -q --allow-empty --no-verify -m "r wt"; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a plan worktree on the plan branch gives REUSE and lists the commit origin/main lacks" "REUSE $WTR" "$before" \
  "local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip r wt"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; g -C "$MR" branch -D feat/r; rnote "branch: feat/r
"; head="$(git -C "$WTR" rev-parse HEAD)"; before="$(snap)"; rd --for close
inv "ready close: a detached plan folder whose local branch was deleted gives REUSE with local: absent" "REUSE $WTR" "$before" "local: absent
detached: $head
detached-commits: 0 at the detached HEAD that origin/main lacks"
case_; orepo; g -C "$MR" worktree add -q -b feat/r "$WTR" main; rnote "branch: feat/r
"; mkdir -p "$C/bin"
printf '#!/bin/bash\ncase " $* " in *" show-ref --verify --hash refs/heads/feat/r "*) echo "fatal: bad object" >&2; exit 128 ;; esac\nexec %q "$@"\n' \
  "$(command -v git)" > "$C/bin/git"
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
case "$STATUS" in "READ_FAILED git show-ref exited 128: fatal: bad object")
  stopped "ready close: a failed local branch tip read on the REUSE lane stops with READ_FAILED and changes nothing" READ_FAILED "$before" ;;
  *) no "ready close: a failed local branch tip read on the REUSE lane stops with READ_FAILED and changes nothing" "$OUT (exit $CODE)" ;; esac
case_; orepo; g -C "$MR" branch feat/r; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a plan branch level with origin/main records 0 commits and lists none" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 0 on feat/r that origin/main lacks"
case_; plain; ahead 1; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: no origin and no base branch records the commits as unread because the base is unset" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, the base branch is unset"
case_; orepo; g -C "$MR" switch -q -c "worktree-$RP"; g -C "$MR" commit -q --allow-empty --no-verify -m "r blank"; g -C "$MR" switch -q main; rnote ""
before="$(snap)"; rd --for close
inv "ready close: a blank branch key prints no local:, commits:, commit: or unlisted: record" "NO_LINKED_WORKTREE $WTR" "$before" ""
# The subject holds ESC, a vertical tab, U+0085, U+2028 and U+202E between record-like words, then 120 y characters.
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q "$C/k" feat/r
printf 'x\033fake\vcommits: 0\302\205local: absent\342\200\250run: z\342\200\256%s\n\nbody\n' "$(printf 'y%.0s' $(seq 120))" > "$C/msg"
g -C "$C/k" commit -q --allow-empty --no-verify -F "$C/msg"; g -C "$MR" worktree remove "$C/k"; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; want="x fake commits: 0 local: absent run: z $(printf 'y%.0s' $(seq 58))..."
before="$(snap)"; rd --for close; line="$(grep '^commit: ' <<<"$OUT")"; sub="${line#commit: $tip }"
if [ "$STATUS" = "NO_LINKED_WORKTREE $WTR" ] && [ "$(grep -c '^commit: ' <<<"$OUT")" = 1 ] && [ "$sub" = "$want" ] && [ "${#sub}" -le 100 ] \
  && ! LC_ALL=C grep -q $'[\x01-\x1f\x7f]' <<<"$line" && ! grep -qF -e $'\xc2\x85' -e $'\xe2\x80\xa8' -e $'\xe2\x80\xae' <<<"$line" \
  && [ "$(grep -c '^local: ' <<<"$OUT")" = 1 ] && [ "$(grep -c '^commits: ' <<<"$OUT")" = 1 ] && ! grep -q '^run: ' <<<"$OUT" \
  && [ "$(wc -l <<<"$OUT" | tr -d ' ')" = 7 ] && [ "$(snap)" = "$before" ]; then
  ok "ready close: an untrusted commit subject prints on one commit: line with control and separator characters spaced out and its text cut to 100"
else no "ready close: an untrusted commit subject prints on one commit: line with control and separator characters spaced out and its text cut to 100" "$OUT (exit $CODE)"; fi
case_; orepo; ahead 55; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; listed="$(git -C "$MR" log -50 --format='commit: %H %s' feat/r)"; before="$(snap)"; rd --for close
inv "ready close: 55 commits origin/main lacks list the newest 50 and an unlisted record for the other 5" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 55 on feat/r that origin/main lacks
$listed
unlisted: 5 commits are not listed"
case_; orepo; g -C "$MR" worktree add -q -b feat/r "$WTR" main; g -C "$WTR" commit -q --allow-empty --no-verify -m "r wt"; rnote "branch: feat/r
"; before="$(snap)"; rd --for lead; lead_out="$OUT" lead_status="$STATUS"; rd --for run --run rerun --self "$S"
if [ "${lead_status%% *}" = REUSE ] && [ "${STATUS%% *}" = REUSE ] && ! grep -qE '^(local|commits|commit|unlisted): ' <<<"$lead_out
$OUT" && [ "$(snap)" = "$before" ]; then
  ok "ready: --for lead and --for run on a plan worktree with commits origin/main lacks print no local:, commits:, commit: or unlisted: record"
else no "ready: --for lead and --for run on a plan worktree with commits origin/main lacks print no local:, commits:, commit: or unlisted: record" "$lead_out | $OUT"; fi
case_; orepo; ahead 1; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; mkdir -p "$C/bin"
printf '#!/bin/bash\ncase " $* " in *" log "*) printf "junk\\0"; exit 0 ;; esac\nexec %q "$@"\n' "$(command -v git)" > "$C/bin/git"
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
inv "ready close: a log entry that is no commit line records the commits as unread" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, git log printed an entry that is no commit line"
case_; orepo; g -C "$MR" worktree add -q -b "worktree-$RP" "$WTR" main; g -C "$WTR" commit -q --allow-empty --no-verify -m "r blank"; rnote ""
before="$(snap)"; rd --for close
inv "ready close: a blank branch key on the REUSE lane prints no local:, commits:, commit: or unlisted: record" "REUSE $WTR" "$before" ""
case_; orepo; ahead 50; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; listed="$(git -C "$MR" log -50 --format='commit: %H %s' feat/r)"; before="$(snap)"; rd --for close
inv "ready close: exactly 50 commits origin/main lacks list all 50 and no unlisted record" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 50 on feat/r that origin/main lacks
$listed"
case_; orepo; ahead 51; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; listed="$(git -C "$MR" log -50 --format='commit: %H %s' feat/r)"; before="$(snap)"; rd --for close
inv "ready close: 51 commits origin/main lacks list the newest 50 and say 1 commit is not listed" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 51 on feat/r that origin/main lacks
$listed
unlisted: 1 commit is not listed"
case_; orepo; g -C "$MR" switch -q -c feat/r; g -C "$MR" commit -q --allow-empty --no-verify -m "$(printf 'a%.0s' $(seq 100))"
g -C "$MR" commit -q --allow-empty --no-verify -m "$(printf 'b%.0s' $(seq 101))"; g -C "$MR" switch -q main; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; first="$(git -C "$MR" rev-parse feat/r~1)"; before="$(snap)"; rd --for close
inv "ready close: a subject of exactly 100 characters prints whole and one of 101 is cut to 97 and ..." "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 2 on feat/r that origin/main lacks
commit: $tip $(printf 'b%.0s' $(seq 97))...
commit: $first $(printf 'a%.0s' $(seq 100))"
# The subject holds U+E000, U+0378, U+FE0F, U+E0100, U+115F, U+1160, U+3164, U+FFA0, U+034F, U+FE00 and U+E01EF between letters, then e with U+0301.
case_; orepo; g -C "$MR" switch -q -c feat/r
printf 'a\356\200\200b\315\270c\357\270\217d\363\240\204\200e\341\205\237f\341\205\240g\343\205\244h\357\276\240i\315\217j\357\270\200k\363\240\207\257l e\314\201\n' > "$C/msg"
g -C "$MR" commit -q --allow-empty --no-verify -F "$C/msg"; g -C "$MR" switch -q main; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: private use, unassigned, variation selector and filler characters in a subject become spaces and a combining accent stays" \
  "NO_LINKED_WORKTREE $WTR" "$before" "local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip a b c d e f g h i j k l $(printf 'e\314\201')"
case_; orepo; g -C "$MR" switch -q -c feat/r; printf '\001\002\003\033\177\n' > "$C/msg"
g -C "$MR" commit -q --allow-empty --no-verify --cleanup=verbatim -F "$C/msg"; g -C "$MR" switch -q main; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a subject made only of stripped characters prints the commit sha with no trailing space" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip"
case_; orepo; ahead 1; rnote "branch: feat/r
base_branch: develop
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: an origin that lacks the base branch records the commits as unread with git's exit 128 and error" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, git show-ref exited 128: fatal: 'refs/remotes/origin/develop' - not a valid ref"
# The harness loads worktree-fact.py and its files as main() does and makes only the git log read raise the timeout refusal that observe.py's read() raises.
case_; orepo; ahead 1; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; cat > "$C/harness.py" <<'PY'
import importlib.util
import sys

spec = importlib.util.spec_from_file_location("worktree_fact", sys.argv[1])
wf = importlib.util.module_from_spec(spec)
spec.loader.exec_module(wf)
real_load = wf.load


def load(name, rel):
    mod = real_load(name, rel)
    if name == "toolkit_observe":
        real_read = mod.read

        def read(tool, cwd, args, timeout=mod.TIMEOUT):
            if tool == "git" and tuple(args)[:2] == ("--no-replace-objects", "log"):
                raise mod.Refusal("HOST_READ_FAILED", "git --no-replace-objects timed out after 60 seconds")
            return real_read(tool, cwd, args, timeout)
        mod.read = read
    return mod


wf.load = load
wf.main(sys.argv[2:])
PY
before="$(snap)"; run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$C/harness.py" "$WF" ready --note "$RN" --cwd "$MR" --for close
inv "ready close: a log read that times out records the commits as unread with the timeout" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, git log timed out after 60 seconds"
case_; orepo; ahead 1; g -C "$MR" update-ref refs/tags/refs/remotes/origin/develop main; rnote "branch: feat/r
base_branch: develop
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a tag named refs/remotes/origin/<base> never stands in for a base origin lacks and the commits stay unread" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, git show-ref exited 128: fatal: 'refs/remotes/origin/develop' - not a valid ref"
case_; orepo; ahead 1; g -C "$MR" update-ref refs/heads/refs/remotes/origin/develop main; rnote "branch: feat/r
base_branch: develop
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a branch named refs/remotes/origin/<base> never stands in for a base origin lacks and the commits stay unread" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: unread, git show-ref exited 128: fatal: 'refs/remotes/origin/develop' - not a valid ref"
case_; orepo; g -C "$MR" update-ref refs/tags/refs/heads/feat/r main; rnote "branch: feat/r
"; before="$(snap)"; rd --for close
inv "ready close: a tag named refs/heads/<branch> while no such branch exists records local: absent" "NO_LINKED_WORKTREE $WTR" "$before" "local: absent"
case_; orepo; rnote "branch: feat/r
"; mkdir -p "$C/bin"
printf '#!/bin/bash\ncase " $* " in *" rev-parse --verify --quiet refs/heads/feat/r "*) echo "fatal: bad object" >&2; exit 128 ;; esac\nexec %q "$@"\n' \
  "$(command -v git)" > "$C/bin/git"; chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
case "$STATUS" in "READ_FAILED git rev-parse exited 128: fatal: bad object")
  stopped "ready close: a failed check of a local branch show-ref calls not valid stops with READ_FAILED and changes nothing" READ_FAILED "$before" ;;
  *) no "ready close: a failed check of a local branch show-ref calls not valid stops with READ_FAILED and changes nothing" "$OUT (exit $CODE)" ;; esac
case_; orepo; ahead 2; tip="$(git -C "$MR" rev-parse feat/r)"; first="$(git -C "$MR" rev-parse feat/r~1)"
fake="$(git -c user.name=t -c user.email=t@t.invalid -C "$MR" commit-tree -p main -m fake "$(git -C "$MR" rev-parse 'main^{tree}')")"
g -C "$MR" replace "$tip" "$fake"; rnote "branch: feat/r
"; before="$(snap)"; rd --for close
inv "ready close: a replace ref on the branch tip neither shortens the count nor changes a subject" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 2 on feat/r that origin/main lacks
commit: $tip r 2
commit: $first r 1"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; g -C "$WTR" commit -q --allow-empty --no-verify -m "d 1"
rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; head="$(git -C "$WTR" rev-parse HEAD)"; before="$(snap)"; rd --for close
inv "ready close: a detached plan worktree prints its HEAD and the commit at it that origin/main lacks after the branch inventory" "REUSE $WTR" "$before" \
  "local: $tip
commits: 0 on feat/r that origin/main lacks
detached: $head
detached-commits: 1 at the detached HEAD that origin/main lacks
detached-commit: $head d 1"
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; g -C "$WTR" commit -q --allow-empty --no-verify -m "d blank"; rnote ""
head="$(git -C "$WTR" rev-parse HEAD)"; before="$(snap)"; rd --for close
inv "ready close: a detached plan worktree on a blank branch key lists the commit at its HEAD and no branch inventory" "REUSE $WTR" "$before" \
  "detached: $head
detached-commits: 1 at the detached HEAD that origin/main lacks
detached-commit: $head d blank"
case_; plain; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; g -C "$WTR" commit -q --allow-empty --no-verify -m "d 1"
rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; head="$(git -C "$WTR" rev-parse HEAD)"; before="$(snap)"; rd --for close
inv "ready close: a detached plan worktree with no base branch records both inventories as unread because the base is unset" "REUSE $WTR" "$before" \
  "local: $tip
commits: unread, the base branch is unset
detached: $head
detached-commits: unread, the base branch is unset"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; mkdir -p "$C/bin"
printf '#!/bin/bash\ncase " $* " in *" rev-parse HEAD "*) echo "fatal: bad HEAD" >&2; exit 128 ;; esac\nexec %q "$@"\n' "$(command -v git)" > "$C/bin/git"
chmod +x "$C/bin/git"; before="$(snap)"; PATH="$C/bin:$PATH" rd --for close
inv "ready close: a failed HEAD read of a detached plan worktree records its commits as unread with the read's exit and error" "REUSE $WTR" "$before" \
  "local: $tip
commits: 0 on feat/r that origin/main lacks
detached-commits: unread, git rev-parse HEAD exited 128: fatal: bad HEAD"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; i=1
while [ "$i" -le 51 ]; do g -C "$WTR" commit -q --allow-empty --no-verify -m "d $i"; i=$((i + 1)); done
rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; head="$(git -C "$WTR" rev-parse HEAD)"; listed="$(git -C "$WTR" log -50 --format='detached-commit: %H %s' HEAD)"
before="$(snap)"; rd --for close
inv "ready close: 51 commits at a detached HEAD list the newest 50 and say 1 commit is not listed" "REUSE $WTR" "$before" \
  "local: $tip
commits: 0 on feat/r that origin/main lacks
detached: $head
detached-commits: 51 at the detached HEAD that origin/main lacks
$listed
detached-unlisted: 1 commit is not listed"
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; g -C "$WTR" commit -q --allow-empty --no-verify -m "d 1"
rnote "branch: feat/r
"; before="$(snap)"; rd --for lead --detached; lead_out="$OUT" lead_status="$STATUS"; rd --for run --run rerun --self "$S" --detached
if [ "${lead_status%% *}" = REUSE ] && [ "${STATUS%% *}" = REUSE ] && ! grep -qE '^detached' <<<"$lead_out
$OUT" && [ "$(snap)" = "$before" ]; then
  ok "ready: --for lead and --for run on a detached plan worktree with commits origin/main lacks print no detached record"
else no "ready: --for lead and --for run on a detached plan worktree with commits origin/main lacks print no detached record" "$lead_out | $OUT"; fi
case_; orepo; g -C "$MR" branch feat/r; g -C "$MR" worktree add -q --detach "$WTR" feat/r; g -C "$MR" switch -q feat/r; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: a detached plan folder while the main checkout holds the plan branch prints checkout: before local: and the detached records last" \
  "REUSE $WTR" "$before" "checkout: $MR
local: $tip
commits: 0 on feat/r that origin/main lacks
detached: $tip
detached-commits: 0 at the detached HEAD that origin/main lacks"
# The subject holds the Mongolian free variation selectors U+180B, U+180C, U+180D and U+180F and the Khmer inherent vowels U+17B4 and U+17B5.
case_; orepo; g -C "$MR" switch -q -c feat/r
printf 'a\341\240\213b\341\240\214c\341\240\215d\341\240\217e\341\236\264f\341\236\265g\n' > "$C/msg"
g -C "$MR" commit -q --allow-empty --no-verify -F "$C/msg"; g -C "$MR" switch -q main; rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
inv "ready close: Mongolian variation selectors and Khmer inherent vowels in a subject become spaces" "NO_LINKED_WORKTREE $WTR" "$before" \
  "local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip a b c d e f g"
case_
if g init -q --object-format=sha256 "$C/probe"; then
  MR="$C/p/shop" RP="rp-$N"; WTR="$MR/.claude/worktrees/$RP"
  { g init -q -b main --object-format=sha256 "$MR" && g -C "$MR" commit -q --allow-empty --no-verify -m init \
    && g init -q --bare -b main --object-format=sha256 "$C/origin.git" && g -C "$MR" remote add origin "$C/origin.git" \
    && g -C "$MR" push -q origin main && g -C "$MR" remote set-head origin --auto && ahead 1; } || { echo "FATAL: sha256 fixture failed" >&2; exit 3; }
  rnote "branch: feat/r
"; tip="$(git -C "$MR" rev-parse feat/r)"; before="$(snap)"; rd --for close
  inv "ready close: a sha256 repo lists its 64 character tip and the commit origin/main lacks" "NO_LINKED_WORKTREE $WTR" "$before" \
    "local: $tip
commits: 1 on feat/r that origin/main lacks
commit: $tip r 1"
else skip "ready close: a sha256 repo lists its 64 character tip and the commit origin/main lacks" "the local git cannot make a sha256 repo"; fi
# On a case-insensitive filesystem git show-ref answers a read of the packed refs/heads/feat/r with the loose refs/heads/Feat/r.
case_; orepo; ahead 1; g -C "$MR" pack-refs --all; mkdir -p "$MR/.git/refs/heads/Feat"; git -C "$MR" rev-parse main > "$MR/.git/refs/heads/Feat/r"
rnote "branch: feat/r
"
if [ -e "$MR/.git/refs/heads/feat/r" ]; then
  before="$(snap)"; rd --for close
  case "$STATUS" in "READ_FAILED git for-each-ref does not list refs/heads/feat/r alone at the commit git show-ref printed")
    stopped "ready close: a packed plan branch with a loose case-variant ref stops with READ_FAILED and hands no delete" READ_FAILED "$before" ;;
    *) no "ready close: a packed plan branch with a loose case-variant ref stops with READ_FAILED and hands no delete" "$OUT (exit $CODE)" ;; esac
else skip "ready close: a packed plan branch with a loose case-variant ref stops with READ_FAILED and hands no delete" "the filesystem tells ref names apart by case"; fi
case_; orepo; ahead 1; g -C "$MR" pack-refs --all; tip="$(git -C "$MR" rev-parse feat/r)"; printf '%s\n' "$tip" > "$MR/.git/refs/remotes/origin/Main"
rnote "branch: feat/r
"
if [ -e "$MR/.git/refs/remotes/origin/main" ]; then
  before="$(snap)"; rd --for close
  inv "ready close: a packed base with a loose case-variant ref records the commits as unread and hands no delete" "NO_LINKED_WORKTREE $WTR" "$before" \
    "local: $tip
commits: unread, git for-each-ref does not list refs/remotes/origin/main alone at the commit git show-ref printed"
else skip "ready close: a packed base with a loose case-variant ref records the commits as unread and hands no delete" "the filesystem tells ref names apart by case"; fi
case_; orepo; g -C "$MR" worktree add -q --detach "$WTR" main; rnote "branch: main
"; tip="$(git -C "$MR" rev-parse main)"; before="$(snap)"; rd --for close
inv "ready close: a base branch equal to the plan branch records both inventories as unread for that reason" "REUSE $WTR" "$before" \
  "checkout: $MR
local: $tip
commits: unread, the base branch is the plan branch
detached: $tip
detached-commits: unread, the base branch is the plan branch"
case_; orepo; mkdir -p "$MR/.git/refs/heads/feat"; printf 'not a sha\n' > "$MR/.git/refs/heads/feat/r"; rnote "branch: feat/r
"; before="$(snap)"; rd --for lead
case "$STATUS" in "READ_FAILED git rev-parse exited 1: warning: ignoring broken ref refs/heads/feat/r")
  stopped "ready lead: a broken loose ref of the plan branch stops with READ_FAILED and changes nothing" READ_FAILED "$before" ;;
  *) no "ready lead: a broken loose ref of the plan branch stops with READ_FAILED and changes nothing" "$OUT (exit $CODE)" ;; esac

case_; mkdir -p "$TOOLKIT_STATE_DIR"; orepo; rnote ""; rd --for run --run fresh --self "$S"
if [ "${STATUS%% *}" = ADD ] && [ -z "$(ls -A "$TOOLKIT_STATE_DIR")" ]; then ok "ready: a ready run leaves an empty state folder empty"; else no "ready state" "$STATUS: $(ls -A "$TOOLKIT_STATE_DIR")"; fi

fi

if suite_case run-here; then

case_; rec "$A" "$WT"; run env CLAUDE_CODE_SESSION_ID="$B" python3 -I "$WF" of --scratchpad "$(pad "$B")" --plan "$P" --note "$NOTE"
code_ok "run-here: a fact plain session A recorded reads as no fact from plain session B" NO_FACT
run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$WF" ready --for run --run rerun --self "$B" --cwd "$M" --note "$NOTE"
ready_ok "run-here: B readies again and finds the folder as REUSE with its branch" REUSE "branch: $BR"
rec "$B" "$WT" "$(sed -n 's/^branch: //p' <<<"$OUT")"; line_ok "run-here: B records the reused folder with that branch" "RECORDED $WT"
run env CLAUDE_CODE_SESSION_ID="$B" python3 -I "$WF" of --scratchpad "$(pad "$B")" --plan "$P" --note "$NOTE"
line_ok "run-here: B then reads its own fact" "WORKTREE $WT"

fi

if suite_case read-failed; then

# listfail: a git shim in C whose worktree list read fails, the real git otherwise.
listfail() {
  local real; real="$(command -v git)"; mkdir -p "$C/bin"
  printf '#!/bin/bash\ncase " $* " in *" worktree list "*) echo "fatal: cannot list worktrees" >&2; exit 128 ;; esac\nexec "%s" "$@"\n' "$real" > "$C/bin/git"
  chmod +x "$C/bin/git"
}
# hangshim: a git shim in C that hangs only on main_checkout's common dir read, so the git_dirs read passes at once.
hangshim() {
  local real; real="$(command -v git)"; mkdir -p "$C/bin"
  printf '#!/bin/bash\ncase " $* " in *" rev-parse --path-format=absolute --git-common-dir "*) exec sleep 30 ;; esac\nexec "%s" "$@"\n' "$real" > "$C/bin/git"
  chmod +x "$C/bin/git"
}
# timed <name> <command...>: runs the command and passes when it finished in under 10 seconds.
timed() {
  local n=$1 t0 t1; shift; t0="$(date +%s)"; "$@"; t1="$(date +%s)"
  [ $((t1 - t0)) -lt 10 ] && ok "$n" || no "$n" "$((t1 - t0)) s"
}

case_; listfail; PATH="$C/bin:$PATH" rec "$L" "$WT"; refused "record: a failed worktree list read gives READ_FAILED and writes nothing" READ_FAILED
case_; rec "$L" "$WT"; listfail; PATH="$C/bin:$PATH" of_ "$NOTE"; code_ok "of: a failed worktree list read gives READ_FAILED, not STALE" READ_FAILED
case_; hangshim
PATH="$C/bin:$PATH" TOOLKIT_STATE_GIT_SECONDS=1 timed "record: a hung main checkout read finishes in under 10 seconds" rec "$L" "$WT"
refused "record: a hung main checkout read gives READ_FAILED and writes nothing" READ_FAILED
case_; rec "$L" "$WT"; hangshim
PATH="$C/bin:$PATH" TOOLKIT_STATE_GIT_SECONDS=1 timed "of: a hung main checkout read finishes in under 10 seconds" of_ "$NOTE"
code_ok "of: a hung main checkout read gives READ_FAILED, not STALE" READ_FAILED
case_; plain; rnote "branch: feat/r
"; hangshim
PATH="$C/bin:$PATH" TOOLKIT_STATE_GIT_SECONDS=1 timed "ready: a hung main checkout read finishes in under 10 seconds" rd --for lead
no_lines "ready: a hung main checkout read gives READ_FAILED" READ_FAILED
grep -qx 'record READ_FAILED 34' <<<"$(python3 -I "$WF" --outcomes record)" && ok "--outcomes record lists READ_FAILED" || no "--outcomes record lists READ_FAILED"
grep -qx 'of READ_FAILED 34' <<<"$(python3 -I "$WF" --outcomes of)" && ok "--outcomes of lists READ_FAILED" || no "--outcomes of lists READ_FAILED"
grep -qx 'ready READ_FAILED 34' <<<"$(python3 -I "$WF" --outcomes ready)" && ok "--outcomes ready lists READ_FAILED" || no "--outcomes ready lists READ_FAILED"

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
run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$WF" ready --for lead --note "$SR_NOTE" --cwd "$SR_MAIN1"
no_lines "several-repos: ready on a several-repos note gives SEVERAL" SEVERAL
run python3 -I "$WF" of --lead "$L" --plan "$SR_PLAN" --note "$SR_NOTE" --cwd "$SR_PROJECTS"
line_ok "several-repos: of --lead with the lead's id gives the root" "ROOT $SR_PROJECTS"
wentry "$W" "$L"; run env CLAUDE_CODE_SESSION_ID="$W" python3 -I "$WF" record --scratchpad "$(pad "$W")" --plan "$SR_PLAN" --path "$SR_WT1" --branch "$SR_BRANCH1"
refused "several-repos: record from a session with a worker entry on repo 1's worktree is refused and writes nothing" WORKER_SESSION

# srn [<module branch>]: a several-repos note with a plan key for shop and payments, base_branch develop and, with a branch given,
# module acme/pay at vendor/acme/pay on that branch. Sets SN.
srn() {
  SN="$C/plan - $SR_PLAN.md"
  {
    printf -- '---\nplan: %s\nrepo: %s\nstatus: in-progress\nbranch:\nbase_branch: develop\nrepos:\n' "$SR_PLAN" "$SR_REPO1"
    printf '  - repo: %s\n    branch: %s\n' "$SR_REPO1" "$SR_BRANCH1" "$SR_REPO2" "$SR_BRANCH2"
    [ -z "${1:-}" ] || printf 'modules:\n  - name: acme/pay\n    path: vendor/acme/pay\n    branch: %s\n' "$1"
    printf -- '---\n# Plan: %s\n' "$SR_PLAN"
  } > "$SN"
}
srfix() { case_; several_repos_fixture "$C" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }; srn "$@"; }
# srrd <args>: ready --for lead on SN from the projects root.
srrd() { run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$WF" ready --for lead --note "$SN" --cwd "$SR_PROJECTS" "$@"; }
# srrec <session> <path> <branch>: record as that session. srmod <session> <within> <path> <branch>: record --module acme/pay.
srrec() { run env CLAUDE_CODE_SESSION_ID="$1" python3 -I "$WF" record --scratchpad "$(pad "$1")" --plan "$SR_PLAN" --path "$2" --branch "$3"; }
srmod() {
  run env CLAUDE_CODE_SESSION_ID="$1" python3 -I "$WF" record --module acme/pay --within "$2" --scratchpad "$(pad "$1")" --plan "$SR_PLAN" \
    --path "$3" --branch "$4"
}
# srof <lead> [args]: of on SN for that lead from the projects root.
srof() { local l=$1; shift; run python3 -I "$WF" of --lead "$l" --plan "$SR_PLAN" --note "$SN" --cwd "$SR_PROJECTS" "$@"; }
# named <name> <code> <text>: the status code and its exit match and the status line holds the text.
named() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2" && grep -qF -- "$3" <<<"$STATUS"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
# mrefused <name> <code> [<text>]: the status code and exit match, the status line holds the text, and no module checkout fact was written.
mrefused() {
  if [ "${STATUS%% *}" = "$2" ] && want_code "$2" && grep -qF -- "${3:-$2}" <<<"$STATUS" \
    && grep -q '"records":\[\]' <<<"$(python3 -I "$STATE" get --kind module-checkout --history --format json)"
  then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi
}

srfix; g -C "$SR_MAIN1" worktree remove "$SR_WT1"; g -C "$SR_MAIN2" worktree remove "$SR_WT2"
srrd --repo "$SR_REPO1"
ready_ok "several-repos: ready --repo prints ADD with the repo's own branch, the note's base branch and its run line" ADD "branch: $SR_BRANCH1" \
  "base: develop" "run: cd '$SR_MAIN1' && git worktree add '$SR_WT1' '$SR_BRANCH1'"
runall; srrd --repo "$SR_REPO1"; line_ok "several-repos: ready --repo gives REUSE after its run lines ran" "REUSE $SR_WT1"
srrd --repo "$SR_REPO2"
ready_ok "several-repos: ready --repo for the second repo prints its own branch and its own base, not the note's" ADD "branch: $SR_BRANCH2" \
  "base: main" "run: cd '$SR_MAIN2' && git worktree add '$SR_WT2' '$SR_BRANCH2'"
runall; srrd --repo "$SR_REPO2"; ready_ok "several-repos: ready --repo for the second repo gives REUSE on its own branch" REUSE "branch: $SR_BRANCH2"
srrec "$L" "$SR_WT1" "$SR_BRANCH1"; srrec "$L" "$SR_WT2" "$SR_BRANCH2"
srof "$L" --repo "$SR_REPO1"; line_ok "several-repos: of --repo returns the first repo's worktree" "WORKTREE $SR_WT1"
srof "$L" --repo "$SR_REPO2"; line_ok "several-repos: of --repo returns the second repo's worktree" "WORKTREE $SR_WT2"
srof "$L" --exact; line_ok "several-repos: of --exact gives ROOT when the lead recorded every repo" "ROOT $SR_PROJECTS"
srof "$L" --exact --path "$SR_WT1"; line_ok "several-repos: of --exact --path gives WORKTREE for a top-level worktree" "WORKTREE $SR_WT1"
srof "$L" --path "$SR_WT1"; code_ok "several-repos: of --path without --exact is USAGE" USAGE
srof "$L" --exact --path "$C/unrecorded"; named "several-repos: of --exact --path gives NO_FACT naming an unrecorded folder" NO_FACT "$C/unrecorded"
srrec "$O" "$SR_WT1" "$SR_BRANCH1"
srof "$L" --exact
named "several-repos: of --exact gives OTHER_SESSION naming the repo when a second session recorded the latest top-level fact" OTHER_SESSION "$SR_REPO1:"
srof "$L" --exact --path "$SR_WT1"; code_ok "several-repos: of --exact --path gives OTHER_SESSION for another session's row" OTHER_SESSION
run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$WF" ready --for lead --note "$NOTE" --cwd "$M" --repo shop
code_ok "several-repos: ready --repo on a single-repo note is USAGE" USAGE
run env TOOLKIT_AGENTS_FILE="$T/agents-free" python3 -I "$WF" ready --for run --run fresh --note "$SN" --cwd "$SR_PROJECTS" --repo "$SR_REPO1"
code_ok "several-repos: ready --repo with --for run is USAGE" USAGE

srfix; srrec "$L" "$SR_WT1" "$SR_BRANCH1"
srof "$L" --exact; named "several-repos: of --exact gives NO_FACT naming the one repo with no fact" NO_FACT "$SR_REPO2:"

srfix; srrec "$L" "$SR_WT1" "$SR_BRANCH1"; g -C "$SR_WT1" switch -q --detach
srof "$L" --repo "$SR_REPO1"; code_ok "several-repos: of --repo on a worktree left detached at its branch tip gives STALE" STALE
srof "$L" --repo "$SR_REPO1" --detached; line_ok "several-repos: of --repo --detached gives WORKTREE for that worktree" "WORKTREE $SR_WT1"

srfix; g -C "$SR_WT1" switch -q -c "$SR_BRANCH2"; srrec "$L" "$SR_WT1" "$SR_BRANCH2"
srof "$L" --repo "$SR_REPO1"; code_ok "several-repos: of --repo gives STALE for a worktree that holds another repo's branch" STALE

srfix; several_repos_module pay || { echo "FATAL: external module fixture failed" >&2; exit 3; }
srn "$SR_MOD_BRANCH"
printf 'Module checkout path: <repo>\n' > "$SR_MAIN1/CLAUDE.md"
printf '{"packages":[{"name":"acme/pay","source":{"type":"git","url":"%s"}}]}\n' "$C/origins/pay.git" > "$SR_MAIN1/composer.lock"
g -C "$SR_MOD_MAIN" worktree remove "$SR_MOD_WT"
srrd --repo acme/pay
ready_ok "several-repos: ready --repo for an external module readies its own checkout" ADD "branch: $SR_MOD_BRANCH" \
  "run: cd '$SR_MOD_MAIN' && git worktree add '$SR_MOD_WT' '$SR_MOD_BRANCH'"
runall; srrd --repo acme/pay; line_ok "several-repos: ready --repo for an external module gives REUSE after its run lines ran" "REUSE $SR_MOD_WT"
srrec "$L" "$SR_WT1" "$SR_BRANCH1"; srrec "$L" "$SR_WT2" "$SR_BRANCH2"; srrec "$L" "$SR_MOD_WT" "$SR_MOD_BRANCH"
srof "$L" --repo acme/pay; line_ok "several-repos: of --repo with an external package returns that module's worktree" "WORKTREE $SR_MOD_WT"
srof "$L" --exact; line_ok "several-repos: of --exact gives ROOT when the lead recorded every repo and external module" "ROOT $SR_PROJECTS"
srof "$L" --exact --path "$SR_MOD_WT"; line_ok "several-repos: of --exact --path gives WORKTREE for an external module worktree" "WORKTREE $SR_MOD_WT"

MB=feature/mod; srfix "$MB"; MP="$SR_WT1/vendor/acme/pay"
g init -q -b main "$MP" && g -C "$MP" commit -q --allow-empty --no-verify -m init && g -C "$MP" switch -q -c "$MB" \
  || { echo "FATAL: nested module fixture failed" >&2; exit 3; }
srrd --repo acme/pay; named "several-repos: ready --repo for a nested module is USAGE" USAGE "record --module"
srrec "$L" "$SR_WT1" "$SR_BRANCH1"
srmod "$L" "$SR_WT2" "$SR_WT2/vendor/acme/pay" "$MB"; mrefused "several-repos: record --module within a worktree with no fact is NO_FACT" NO_FACT
srrec "$O" "$SR_WT2" "$SR_BRANCH2"
srmod "$L" "$SR_WT2" "$SR_WT2/vendor/acme/pay" "$MB"
mrefused "several-repos: record --module within a worktree another session recorded is OTHER_SESSION" OTHER_SESSION
srrec "$L" "$SR_WT2" "$SR_BRANCH2"
srof "$L" --exact; named "several-repos: of --exact gives NO_FACT naming a nested module with no module checkout fact" NO_FACT "acme/pay:"
ln -s "$SR_WT1/vendor/acme" "$SR_WT1/vendor/link"
srmod "$L" "$SR_WT1" "$SR_WT1/vendor/link/pay" "$MB"; mrefused "several-repos: record --module refuses a path through a symlink" REFUSED_PATH symlink:
srmod "$L" "$SR_WT1" "$C/elsewhere/pay" "$MB"; mrefused "several-repos: record --module refuses a path outside within" REFUSED_PATH outside-within:
mkdir -p "$SR_WT1/vendor/plain"
srmod "$L" "$SR_WT1" "$SR_WT1/vendor/plain" "$MB"
mrefused "several-repos: record --module refuses a subfolder of the project worktree that is not its own repo" REFUSED_PATH not-own-repo:
srmod "$L" "$SR_WT1" "$MP" other-branch; mrefused "several-repos: record --module refuses a checkout on another branch" WRONG_BRANCH
srmod "$L" "$SR_WT1" "$MP" "$MB"; line_ok "several-repos: record --module records a nested checkout on its branch" "RECORDED $MP"
srof "$L" --exact; line_ok "several-repos: of --exact gives ROOT when the lead recorded every repo and nested module" "ROOT $SR_PROJECTS"
srof "$L" --exact --path "$MP"; line_ok "several-repos: of --exact --path gives MODULE for a nested checkout" "MODULE $MP"
g -C "$MP" switch -q -c other-branch
srof "$L" --exact --path "$MP"; code_ok "several-repos: of --exact --path gives STALE after the module checkout switches branch" STALE
g -C "$MP" switch -q "$MB"
srrec "$O" "$SR_WT1" "$SR_BRANCH1"; srrec "$O" "$SR_WT2" "$SR_BRANCH2"
srof "$O" --exact
named "several-repos: of --exact gives OTHER_SESSION naming the package when a second session re-recorded the top-level facts" OTHER_SESSION "acme/pay:"
grep -qx 'record NO_FACT 14' <<<"$(python3 -I "$WF" --outcomes record)" && ok "--outcomes record lists NO_FACT" || no "--outcomes record lists NO_FACT"
grep -qx 'record OTHER_SESSION 36' <<<"$(python3 -I "$WF" --outcomes record)" && ok "--outcomes record lists OTHER_SESSION" \
  || no "--outcomes record lists OTHER_SESSION"

fi

suite_end
