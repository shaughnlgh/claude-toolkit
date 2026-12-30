#!/usr/bin/env bash
# Behavior suite for ship-opening.py. Every case runs the script for real on fixture repos under a temporary HOME, with recording
# gh, glab and git stubs first on PATH and a state folder under the suite folder. No network.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
OPEN="$TOOLKIT/scripts/ship-opening.py"
NREC="$TOOLKIT/scripts/note-record.py"
WTF="$TOOLKIT/scripts/worktree-fact.py"
STATE="$TOOLKIT/scripts/state.py"
OBSERVE="$TOOLKIT/scripts/lib/observe.py"
STUBS="$HERE/stubs"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$OPEN"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
REAL_GIT="$(command -v git)"
unset CLAUDE_CONFIG_DIR GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_PARAMETERS GIT_CONFIG_GLOBAL TOOLKIT_OPENING_TEST_CALL
export HOME="$T/home" TOOLKIT_STATE_DIR="$T/unused-state" SUITE_REAL_GIT="$REAL_GIT"
mkdir -p "$HOME/.claude" "$T/vault"
printf '{"vault_path": "%s"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
printf '[user]\n\temail = t@t.invalid\n\tname = t\n[commit]\n\tgpgsign = false\n[tag]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' > "$HOME/.gitconfig"
LOG="$T/calls.log"
: > "$LOG"
N=0

# Fixture state: F folder, M main checkout, B bare origin, W plan worktree, BR plan branch, PLAN slug, NOTE, SD state folder,
# LSR the bare repo the git stub serves ls-remote from, CWD where the opening runs.
F="" M="" B="" W="" BR="" PLAN="" NOTE="" SD="" LSR="" CWD=""
# Note fields: NS status, NR route, NB branch, NC ceiling, NX extra frontmatter lines, SESS sessions entries, SEATS body lines.
# A single-repo note's worktree is the seat-worktree fact in SD, which seat, seatfx and noseat set.
NS="" NR="" NB="" NC="" NX="" SESS="" SEATS=""

st() { env TOOLKIT_STATE_DIR="$SD" python3 -I "$STATE" "$@"; }
entry() { printf '  - id: %s\n    name: %s\n    summary: %s\n' "$1" "$2" "$3"; }
defaults() {
  NS=in-progress NR=plan NB="$BR" NC=merge NX="" SEATS=""
  SESS="$(entry s-one worker-execute-a 'execute-flow finished: ok')"
}
writenote() {
  {
    printf -- '---\nplan: %s\nrepo: app\nstatus: %s\nroute: %s\nbranch: %s\nceiling: %s\n' "$PLAN" "$NS" "$NR" "$NB" "$NC"
    [ -z "$NX" ] || printf '%s\n' "$NX"
    printf 'sessions:\n%s\n---\n# Plan: %s\n\n## Plan Changes During Execution\n\n%s\n' "$SESS" "$PLAN" "$SEATS"
  } > "$NOTE"
}
# L is the fixture session that readies each worktree, with its own scratchpad.
L="$(python3 -I -c 'import uuid; print(uuid.uuid4())')"
mkdir -p "$T/s/$L/scratchpad"
# seat <path> [branch]: the seat-worktree fact for PLAN, recorded through worktree-fact.py record as session L.
seat() {
  local out
  out="$(env CLAUDE_CODE_SESSION_ID="$L" TOOLKIT_STATE_DIR="$SD" python3 -I "$WTF" record --scratchpad "$T/s/$L/scratchpad" --plan "$PLAN" \
    --path "$1" --branch "${2:-$BR}" 2>&1)"
  case "$out" in RECORDED*) ;; *) echo "FATAL: seat record of $1 printed: $out" >&2; exit 3 ;; esac
}
# seatfx <path>: a seat-worktree fact that record refuses, put through state.py's put in process as record does.
seatfx() {
  env CLAUDE_CODE_SESSION_ID="$L" TOOLKIT_STATE_DIR="$SD" python3 -I -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("st", sys.argv[1]); st = importlib.util.module_from_spec(s); s.loader.exec_module(st)
st.put([{"plan": sys.argv[2], "repo": sys.argv[3], "kind": "seat-worktree", "value": {"worktree": sys.argv[4]}}], "script", "", st.BUSY_MS)' \
    "$STATE" "$PLAN" "$M" "$1" || { echo "FATAL: seatfx of $1 failed" >&2; exit 3; }
}
# noseat: withdraws the plan's seat-worktree fact, so the note has no recorded worktree.
noseat() {
  env CLAUDE_CODE_SESSION_ID="$L" TOOLKIT_STATE_DIR="$SD" python3 -I "$STATE" withdraw --writer script --plan "$PLAN" --kind seat-worktree \
    --repo "$M" --reason 'suite case' >/dev/null || { echo "FATAL: noseat failed" >&2; exit 3; }
}
# fo <code> [session]: the flow-outcome put that plan-guide's session rule makes.
fo() { st put --writer script ${2:+--session "$2"} --plan "$PLAN" --kind flow-outcome --value "{\"code\":\"$1\"}" >/dev/null; }
# sc <main> <name> <sha> and pms <main> <name> <sha> <state>: section 8's ship-commit and ship-post-merge-state lines.
sc() { printf '{"plan":"%s","kind":"ship-commit","repo":"%s","value":{"name":"%s","sha":"%s"}}\n' "$PLAN" "$1" "$2" "$3" | st put --writer script --stdin >/dev/null; }
pms() {
  printf '{"plan":"%s","kind":"ship-post-merge-state","repo":"%s","value":{"sha":"%s","name":"%s","state":"%s"}}\n' "$PLAN" "$1" "$3" "$2" "$4" \
    | st put --writer script --stdin >/dev/null
}
# pr open|merged [sha] [branch] [head]: the PR or MR the host stubs report for a branch, with headRefOid when a head is given.
pr() {
  local f head=""
  f="$F/pr/$(printf '%s' "${3:-$BR}" | tr '/' '_')"
  [ -z "${4:-}" ] || head=",\"headRefOid\":\"$4\""
  case $1 in
    open) printf '{"number":7,"url":"https://github.com/o/app/pull/7","state":"OPEN","mergeCommit":null%s}\n' "$head" > "$f" ;;
    merged) printf '{"number":7,"url":"https://github.com/o/app/pull/7","state":"MERGED","mergeCommit":{"oid":"%s"}%s}\n' "$2" "$head" > "$f" ;;
  esac
}
# mr opened|merged <sha> <branch> [head]: the MR list the glab stub reports for a branch, with the MR sha when a head is given.
mr() {
  local head=""
  [ -z "${4:-}" ] || head=",\"sha\":\"$4\""
  printf '[{"iid":3,"web_url":"https://gitlab.example/g/r/-/merge_requests/3","state":"%s","merge_commit_sha":"%s"%s}]\n' "$1" "$2" "$head" \
    > "$F/pr/$(printf '%s' "$3" | tr '/' '_')"
}

# mk [branch]: a single-repo fixture. Main checkout M (repo app) on main with a bare origin B, the plan worktree W on BR with one
# pushed commit, origin then set to a github.com URL that the git stub serves from B, the note and a matching flow-outcome fact.
mk() {
  N=$((N + 1))
  F="$T/f$N" PLAN="plan-$N" BR="${1:-feature/x}"
  M="$F/app" B="$F/origin.git" SD="$F/state" NOTE="$F/vault/plan - plan-$N.md"
  W="$M/.claude/worktrees/$PLAN" LSR="$F/origin.git" CWD="$M/.claude/worktrees/$PLAN"
  mkdir -p "$F/pr" "$F/vault"
  {
    git init -q -b main "$M" && git init -q --bare -b main "$B" \
      && printf 'Review statuses: ci/build\n' > "$M/CLAUDE.md" && git -C "$M" add CLAUDE.md && git -C "$M" commit -q --no-verify -m init \
      && git -C "$M" remote add origin "$B" && git -C "$M" push -q origin main && git -C "$M" remote set-head origin main \
      && git -C "$M" worktree add -q -b "$BR" "$W" main \
      && printf 'one\n' > "$W/f.txt" && git -C "$W" add f.txt && git -C "$W" commit -q --no-verify -m one \
      && git -C "$W" push -q origin "$BR" && git -C "$M" remote set-url origin https://github.com/o/app.git
  } >/dev/null 2>&1 || { echo "FATAL: fixture $N failed" >&2; exit 3; }
  defaults
  writenote
  fo execute-finished s-one
  seat "$W"
}
# merged_fixture: mk, then the PR merged at MS, the head of main, with the remote branch still at the worktree head.
merged_fixture() { mk "$@"; MS="$(git -C "$M" rev-parse main)"; pr merged "$MS"; }

# op <ask> [args]: runs the opening in CWD on NOTE, in JSON form unless FMT is text. Sets OUT, CODE and OC, the outcome code.
# Every call logs its git, gh and glab calls to LOG.
FMT=json
op() {
  local ask=$1
  shift
  OUT="$(cd "$CWD" && env PATH="$STUBS:$PATH" TOOLKIT_STATE_DIR="$SD" TEST_FX="$F" TEST_LSREMOTE_DIR="$LSR" TEST_LOG="$LOG" \
    python3 -I "$OPEN" open --note "$NOTE" --ask "$ask" --format "$FMT" "$@" 2>"$T/err")"
  CODE=$?
  OC="$(jf 'd["outcome"]')"
}
# jf <expr>: evaluates a Python expression over the JSON in OUT, bound to d. Prints JSON for lists, dicts, booleans and None.
jf() {
  python3 -I -c 'import json,sys
try:
    d = json.loads(sys.argv[2])
except ValueError:
    print("<no json>")
    sys.exit()
try:
    r = eval(sys.argv[1])
except Exception as e:
    r = "<%s>" % type(e).__name__
print(json.dumps(r) if isinstance(r, (dict, list, bool)) or r is None else r)' "$1" "$OUT"
}
# ex <CODE> <name> <ask> [args]: passes when the opening prints the code with the exit --outcomes lists for it.
ex() {
  local want=$1 name=$2
  shift 2
  op "$@"
  if [ "$OC" = "$want" ] && want_code "$want"; then ok "$name"; else no "$name" "$OC (exit $CODE) $(jf 'd.get("detail")')"; fi
}
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }
detail() { jf 'd["detail"]'; }
rec() { jf "d['records'][${2:-0}]['$1']"; }
# nrec <summary>: note-record.py record on NOTE as session s-new, under a HOME whose vault config roots at the note's folder.
nrec() {
  mkdir -p "$F/nr-home/.claude"
  printf '{"vault_path": "%s", "root_folder": "."}\n' "$F/vault" > "$F/nr-home/.claude/toolkit-vault.json"
  env -u CLAUDE_CODE_SESSION_ID HOME="$F/nr-home" TOOLKIT_STATE_DIR="$SD" python3 -I "$NREC" record --note "$NOTE" --plan "$PLAN" \
    --summary "$1" --session s-new
}
# main_on_branch: removes the plan worktree and puts the main checkout on the plan branch.
main_on_branch() { git -C "$M" worktree remove --force "$W" && git -C "$M" switch -q "$BR" && CWD="$M"; }
# allowed <table> <tool> <args...>: prints True when observe.py's matcher takes the call, against READS or STATE_GIT_READS.
allowed() {
  python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("observe", sys.argv[1])
m = importlib.util.module_from_spec(s)
s.loader.exec_module(m)
print(m.allowed(sys.argv[3], tuple(sys.argv[4:]), None if sys.argv[2] == "READS" else m.STATE_GIT_READS))' "$OBSERVE" "$@"
}
# snap: a sha256 of every file under the fixture's git dirs and the note, then git status of each checkout.
snap() {
  python3 -I -c 'import hashlib,os,sys
out = []
for top in sys.argv[1:]:
    paths = [top] if os.path.isfile(top) else sorted(os.path.join(d, n) for d, _, fs in os.walk(top) for n in fs)
    out += ["%s %s" % (p, hashlib.sha256(open(p, "rb").read()).hexdigest()) for p in paths]
print("\n".join(out))' "$M/.git" "$B" "$NOTE"
  GIT_OPTIONAL_LOCKS=0 git -C "$M" status --porcelain
  GIT_OPTIONAL_LOCKS=0 git -C "$W" status --porcelain
}

# gate:
mk
for s in planning approved review blocked abandoned; do
  NS=$s
  writenote
  ex REFUSED_STATUS "gate: status $s refuses" ship
done
mk
pr open
NS=completed
writenote
ex REFUSED_STATUS "gate: a completed note with an open PR refuses" ship
mk
NB=""
writenote
ex NO_BRANCH "gate: a blank branch refuses" ship
NB=feature/none
writenote
ex NO_BRANCH "gate: a branch that exists nowhere refuses with NO_BRANCH under a recorded worktree" ship
seatfx "$M/.claude/worktrees/gone"
ex NO_BRANCH "gate: a branch that exists nowhere refuses with NO_BRANCH under a gone recorded worktree" ship
noseat
ex NO_WORKTREE "gate: a branch that exists nowhere with no worktree fact refuses at the seat check first" ship
seat "$W"
NB='a;b'
writenote
ex BAD_VALUE "gate: branch a;b refuses by the ref-name pattern" ship
has "gate: the pattern refusal names the value" "$(detail)" 'a;b'
NB='a..b'
writenote
ex BAD_VALUE "gate: branch a..b refuses by git check-ref-format" ship
has "gate: the check-ref-format refusal names the value" "$(detail)" 'a..b'
NB="$BR"
for pair in 'execute-flow run started|execute-started' 'execute-flow blocked: tests fail|execute-blocked' \
  'execute-flow adjudicating: 2 findings|execute-adjudicating' 'seat-run started|seat-started' 'seat-run blocked: seat busy|seat-blocked'; do
  SESS="$(entry s-one worker-execute-a "${pair%%|*}")"
  writenote
  fo "${pair##*|}" s-one
  ex EXECUTE_OWNS "gate: summary '${pair%%|*}' on a plan route belongs to the execute flow" ship
done
SESS="$(entry s-one worker-execute-a 'execute-flow stopped: two findings')"
writenote
fo execute-stopped s-one
ex NOT_READY "gate: summary 'execute-flow stopped:' is not ready" ship
SESS="$(entry s-one worker-execute-a 'built the slice by hand')"
writenote
fo execute-finished s-one
ex OPENED "gate: a free summary on a plan route routes on an accepted fact" ship
SESS="$(entry s-one worker-execute-a 'execute-flow finished: ok'; entry s-two worker-ship-b 'worker-ship-b: in progress')"
writenote
fo execute-finished s-one
ex OPENED "gate: a placeholder-last note passes on the entry before it" ship
P0=$PLAN
PLAN=Bad_Slug
writenote
PLAN=$P0
ex BAD_VALUE "gate: a bad plan slug refuses" ship
has "gate: the slug refusal names the value" "$(detail)" 'Bad_Slug'
printf -- '---\nplan: %s\nstatus: in-progress\n\tbranch: x\n---\n' "$PLAN" > "$NOTE"
ex NOTE_UNREADABLE "gate: a malformed frontmatter refuses" ship
NOTE="$F/vault/plan - missing.md"
ex NOTE_UNREADABLE "gate: a missing note refuses" ship
mk
for pair in 'execute-flow finished: seat fix|execute-finished-seat-fix|OPENED' 'execute-flow finished:|execute-finished|OPENED' \
  'seat-run finished:|seat-finished|OPENED' 'direct-route finished: seat fix|direct-finished-seat-fix|OPENED' \
  'direct-route finished:|direct-finished|OPENED' 'ship-flow stopped: at commit|ship-stopped-at-commit|OPENED' 'ship-flow stopped:|ship-stopped|OPENED' \
  'ship-flow finished: closing cleanup|ship-finished-cleanup|OPENED' 'ship-flow finished:|ship-finished|OPENED' \
  'execute-flow run started|execute-started|EXECUTE_OWNS' 'execute-flow blocked:|execute-blocked|EXECUTE_OWNS' \
  'execute-flow adjudicating:|execute-adjudicating|EXECUTE_OWNS' 'seat-run started|seat-started|EXECUTE_OWNS' \
  'seat-run blocked:|seat-blocked|EXECUTE_OWNS' 'execute-flow stopped:|execute-stopped|NOT_READY'; do
  code="${pair#*|}"
  SESS="$(entry s-one worker-execute-a "${pair%%|*} x")"
  writenote
  fo "${code%|*}" s-one
  ex "${pair##*|}" "gate: the flow outcome ${code%|*} gives ${pair##*|}" ship
done

# summary check:
mk
ex OPENED "summary check: a matching pair passes" ship
check "summary check: flowOutcome is the fact's code" "$(jf 'd["flowOutcome"]')" execute-finished
mk
SD="$F/state-empty"
ex FACT_MISSING "summary check: a released-version finished summary with no fact refuses" ship
has "summary check: FACT_MISSING names the older version" "$(detail)" 'older toolkit version'
has "summary check: FACT_MISSING names the other machine" "$(detail)" 'another machine'
has "summary check: FACT_MISSING names the skipped record" "$(detail)" 'without note-record.py record'
check "summary check: FACT_MISSING carries no record command" "$(jf 'd.get("recordCommand")')" null
fo execute-finished s-one
seat "$W"
ex OPENED "summary check: after the fact is recorded, FACT_MISSING gives way to OPENED" ship
mk
SD="$F/state-new" NX="updated: 2026-01-01"
SESS="$(entry s-old lead-a 'plan approved by the lead')"
writenote
check "summary check: note-record.py records the run start on the released-shape note" "$(nrec 'execute-flow run started' | cut -d' ' -f1-2)" "RECORDED execute-started"
check "summary check: note-record.py records the run finish on the released-shape note" "$(nrec 'execute-flow finished: done' | cut -d' ' -f1-2)" "RECORDED execute-finished"
seat "$W"
ex OPENED "summary check: a note approved on the released version and recorded through note-record.py opens" ship
mk
fo execute-started s-one
ex SUMMARY_DIFFERS "summary check: a summary ahead of the fact refuses" ship
has "summary check: SUMMARY_DIFFERS names both codes" "$(detail)" 'execute-finished execute-started'
mk
fo execute-blocked s-one
ex SUMMARY_DIFFERS "summary check: a fact ahead of a summary a person edited refuses" ship
fo execute-finished s-one
ex OPENED "summary check: after a later fact that matches the summary, the opening opens" ship
mk
SESS="$(entry s-one worker-execute-a 'execute-flow blocked: tests fail')"
writenote
ex SUMMARY_DIFFERS "summary check: a stale execute-finished fact after a later blocked summary refuses" ship
mk
fo ship-stopped s-ship
ex SUMMARY_DIFFERS "summary check: a ship-stopped fact newer than an execute-flow finished summary refuses" ship
SESS="$(entry s-one worker-execute-a 'ship-flow stopped: the session died')"
writenote
ex OPENED "summary check: after the summary is rewritten to the fact's code, the opening opens" ship
mk
fo execute-finished s-other
ex OPENED "summary check: a matching code from another session opens, because the gate reads codes" ship
mk
SESS="$(entry s-one worker-execute-a 'ship-flow stopped: resumed'; entry s-two worker-execute-b 'execute-flow finished: ok')"
writenote
fo execute-finished s-two
fo ship-stopped s-one
ex SUMMARY_DIFFERS "summary check: a resumed session that updated its earlier entry in place refuses" ship
SESS="$(entry s-one worker-execute-a 'ship-flow stopped: resumed'; entry s-two worker-execute-b 'ship-flow stopped: resumed')"
writenote
ex OPENED "summary check: after the rewrite of the last entry, the opening opens" ship
mk
SESS="$(entry s-one worker-execute-a 'execute-flow finished: ok'; entry s-two worker-ship-b 'worker-ship-b: in progress')"
writenote
fo execute-started s-one
ex SUMMARY_DIFFERS "summary check: a placeholder-last note checks the entry before it" ship

# closing owed:
for r in execute direct-drive direct-chain; do
  mk
  SD="$F/state-empty" NR=$r
  writenote
  ex CLOSING_OWED "closing owed: a note on route $r with no fact" ship
done
has "closing owed: with no fact the detail names the no-fact causes" "$(detail)" 'another machine'
mk
NR=direct-drive
SESS="$(entry s-one worker-execute-a 'seat-run blocked: seat busy')"
writenote
fo seat-blocked s-one
ex CLOSING_OWED "closing owed: a seat-blocked fact on a direct note" ship
NR=plan
writenote
ex EXECUTE_OWNS "closing owed: the same seat-blocked fact on a plan route belongs to the execute flow" ship
mk
NR=execute
SESS="$(entry s-one worker-execute-a 'direct-route finished: built')"
writenote
fo execute-started s-one
ex CLOSING_OWED "closing owed: the route check comes before the summary check on a route: execute note" ship
mk
fo execute-started s-one
NR=direct-chain
SESS="$(entry s-one worker-execute-a 'built the slice')"
writenote
ex CLOSING_OWED "closing owed: an execute-started fact on a direct note" ship
fo direct-finished s-one
SESS="$(entry s-one worker-execute-a 'direct-route finished: built')"
writenote
ex OPENED "closing owed: a route: direct-chain note with a direct-finished fact opens" ship

# worktree:
mk
ex OPENED "worktree: a recorded worktree git shows on the plan branch goes on" ship
check "worktree: the root is the recorded worktree" "$(rec root)" "$W"
check "worktree: the record's worktree is the recorded worktree" "$(rec worktree)" "$W"
noseat
ex SEAT_DIFFERS "worktree: a worktree on the branch with no worktree fact refuses" ship
mk
git -C "$M" worktree add -q -b other "$M/.claude/worktrees/other" main
seat "$M/.claude/worktrees/other" other
ex SEAT_DIFFERS "worktree: a fact naming a worktree on another branch refuses" ship
has "worktree: SEAT_DIFFERS names the recorded root" "$(detail)" "$M/.claude/worktrees/other"
has "worktree: SEAT_DIFFERS names where git shows the branch" "$(detail)" "$W"
seat "$W"
ex OPENED "worktree: a newer fact for the same plan and repo wins" ship
check "worktree: that run roots at the newer fact's path" "$(rec root)" "$W"
mkdir -p "$M/.claude/worktrees/plain"
seatfx "$M/.claude/worktrees/plain"
ex SEAT_DIFFERS "worktree: a fact naming a directory that is no listed worktree refuses" ship
seatfx "$F/elsewhere"
ex BAD_VALUE "worktree: a fact path outside .claude/worktrees refuses" ship
has "worktree: the seat path refusal names the path" "$(detail)" "$F/elsewhere"
mk
git -C "$M" worktree remove --force "$W"
CWD="$M"
ex NO_WORKTREE "worktree: a gone recorded worktree with the branch checked out nowhere refuses" ship
has "worktree: NO_WORKTREE names the fact state" "$(detail)" 'the recorded worktree is gone'
check "worktree: a fact whose folder is gone roots at the main checkout" "$(rec root)" "$M"
has "worktree: NO_WORKTREE names the git state" "$(detail)" 'nowhere'
has "worktree: NO_WORKTREE says to make a worktree by Readying the worktree" "$(detail)" 'Readying the worktree'
git -C "$M" worktree add -q "$F/outside" "$BR"
noseat
ex SEAT_DIFFERS "worktree: a worktree git shows on the branch outside .claude/worktrees refuses" ship
has "worktree: that refusal names the path" "$(detail)" "$F/outside"
mk
rm -rf "$M/.claude/worktrees/$PLAN"
CWD="$M"
ex NO_WORKTREE "worktree: a prunable entry counts as no worktree" ship
mk
env CLAUDE_CODE_SESSION_ID=66666666-6666-4666-8666-666666666666 TOOLKIT_STATE_DIR="$SD" python3 -I "$STATE" withdraw --writer script --plan "$PLAN" \
  --kind seat-worktree --repo "$M" --reason 'suite case' >/dev/null
ex OPENED "worktree: a withdrawal from a session that did not write the fact leaves it standing" ship
mk
main_on_branch
noseat
ex NO_WORKTREE "worktree: the main checkout on the branch with no worktree fact refuses a ship" ship
SEATS="Seat: worktree $W"
writenote
ex NO_WORKTREE "worktree: a single-repo note with a Seat line and no worktree fact refuses a ship" ship
has "worktree: that refusal names the missing worktree fact" "$(detail)" 'no worktree fact is recorded'
SEATS=""
writenote
seatfx "$W"
ex OPENED "worktree: the main checkout on the branch with a gone recorded worktree goes on" ship
check "worktree: that run roots at the main checkout" "$(rec root)" "$M"
check "worktree: that record carries no worktree" "$(rec worktree)" ""
MS="$(git -C "$M" rev-parse main)"
pr merged "$MS"
pms "$M" app "$MS" red
noseat
ex NO_WORKTREE "worktree: the main checkout with no worktree fact refuses a release-only ask" ship
ex OPENED "worktree: the closing cleanup with no worktree fact goes on from main" cleanup
check "worktree: that cleanup roots at the main checkout" "$(rec root)" "$M"
seatfx "$W"
ex OPENED "worktree: a release-only ask whose fact names a gone directory goes on" ship
check "worktree: that release-only run roots at the main checkout" "$(rec root)/$(rec startAt)" "$M/release"
mk
git -C "$W" switch -q --detach
ex NO_WORKTREE "worktree: a recorded worktree on a detached HEAD refuses a ship" ship
MS="$(git -C "$M" rev-parse main)"
pr merged "$MS"
ex OPENED "worktree: a single-repo closing cleanup goes on from a detached recorded worktree" cleanup
check "worktree: that cleanup roots at the fact's path" "$(rec root)" "$W"
check "worktree: that cleanup's worktree is the fact's path" "$(rec worktree)" "$W"
pms "$M" app "$MS" red
ex OPENED "worktree: a release-only ask goes on from a detached recorded worktree" ship
check "worktree: that release-only run roots at the fact's path" "$(rec root)/$(rec startAt)" "$W/release"

# start:
mk
printf 'two\n' > "$W/f.txt"
printf 'f.txt\n' > "$F/paths"
op ship --paths-file "$F/paths"
check "start: rule 1, a dirty staging path starts at commit" "$(rec startAt)" commit
ex USAGE "start: a paths file that does not exist refuses" ship --paths-file "$F/no-such-file"
git -C "$W" checkout -q -- f.txt
for name in 'q"x.txt' 'arrow -> x.txt' 'back\slash.txt' "$(printf 'tab\tx.txt')"; do
  printf 'new\n' > "$W/$name"
  printf '%s\n' "$name" > "$F/paths"
  op ship --paths-file "$F/paths"
  check "start: rule 1, a dirty staging path named [$name] starts at commit" "$(rec startAt)" commit
  rm -f "$W/$name"
done
printf 'two\n' > "$W/f.txt"
git -C "$W" commit -q -am two
op ship
check "start: rule 2, a head the remote does not hold starts at push" "$(rec startAt)" push
check "start: the record carries head" "$(rec head)" "$(git -C "$W" rev-parse HEAD)"
check "start: the record carries branch" "$(rec branch)" "$BR"
mk
op ship
check "start: rule 3, no PR starts at mr" "$(rec startAt)" mr
check "start: no ship-commit fact gives an empty recordedSha" "$(rec recordedSha)" ""
check "start: neither a note key nor a Base branch line leaves baseBranch unset" "$(rec baseBranch)" null
check "start: reviewStatuses come from the origin copy" "$(rec reviewStatuses)" '["ci/build"]'
check "start: a repo with no CI path reads noCiConfig true" "$(rec noCiConfig)" true
pr open
op ship
check "start: rule 4, an open PR starts at merge" "$(rec startAt)" merge
sc "$M" app 0123456789abcdef0123456789abcdef01234567
op ship
check "start: a ship-commit fact sets recordedSha" "$(rec recordedSha)" 0123456789abcdef0123456789abcdef01234567
NX="base_branch: develop"
writenote
op ship
check "start: the note's base_branch with no Base branch line gives the note key" "$(rec baseBranch)" develop
has "start: a base branch origin does not hold names the unread Review statuses in dropped" "$(rec dropped)" 'reviewStatuses unread, origin/develop'
NX=""
writenote
printf 'Base branch: release-line\n' >> "$M/CLAUDE.md"
op ship
check "start: a Base branch line with no note key gives that line" "$(rec baseBranch)" release-line
printf 'Review statuses: ci/build\n' > "$M/CLAUDE.md"
printf 'Review statuses: ci/worktree-only\n' > "$W/CLAUDE.md"
op ship
check "start: a Review statuses line in the worktree copy only does not reach reviewStatuses" "$(rec reviewStatuses)" '["ci/build"]'
: > "$W/.travis.yml"
op ship
check "start: a repo whose only CI file is .travis.yml reads noCiConfig false" "$(rec noCiConfig)" false
check "start: a repo with no tag reads tagName v0.1.0" "$(rec tagName)" v0.1.0
git -C "$M" tag v1.9.0 main && git -C "$M" tag v1.10.0 main && git -C "$M" push -q "$B" v1.9.0 v1.10.0 2>/dev/null
op ship
check "start: tagName raises the patch of the highest version, v1.10.0 above v1.9.0" "$(rec tagName)" v1.10.1
mk
mkdir -p "$W/.github/workflows" "$W/scripts" "$W/tools"
: > "$W/scripts/a.sh"
: > "$W/scripts/b.sh"
: > "$W/tools/c.py"
: > "$W/verify.sh"
wf() { printf '%s\njobs:\n  t:\n    runs-on: x\n    steps:\n      - run: echo\n' "$1" > "$W/.github/workflows/ci.yml"; git -C "$W" add .github && git -C "$W" commit -q -m wf; }
wf 'on: pull_request'
op ship
check "start: a slice workflow with no push trigger reads noPostMergeCi true" "$(rec noPostMergeCi)" true
wf 'on: push'
op ship
check "start: a slice workflow on: push reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf 'on: [push, pull_request]'
op ship
check "start: a slice workflow on a list holding push reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf 'on:\n  push:\n    branches: [main]')"
op ship
check "start: a slice workflow with a block push key reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf 'on:\n- push')"
op ship
check "start: a slice workflow with push in a list at the key's indent reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf 'on:\n  "push":\n    branches: [main]')"
op ship
check "start: a slice workflow with a double-quoted block push key reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf "on:\n  'push':\n    branches: [main]")"
op ship
check "start: a slice workflow with a single-quoted block push key reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf 'on:\n  - "push"')"
op ship
check "start: a slice workflow with a double-quoted push list item reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf "on:\n  - 'push'")"
op ship
check "start: a slice workflow with a single-quoted push list item reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf 'on: "push"'
op ship
check "start: a slice workflow on a double-quoted push reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "on: ['push', pull_request]"
op ship
check "start: a slice workflow on a flow list holding a single-quoted push reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf 'on: [\n    pull_request,\n  ]')"
op ship
check "start: a slice workflow whose on value the reader cannot classify reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf "on:\n  \"pull_request\":\n  'workflow_dispatch':")"
op ship
check "start: a slice workflow with quoted block event keys and no push reads noPostMergeCi true" "$(rec noPostMergeCi)" true
wf "$(printf 'on:\n  -\n    push')"
op ship
check "start: a slice workflow with a push list item whose dash stands alone reads noPostMergeCi false" "$(rec noPostMergeCi)" false
wf "$(printf 'on:\n  pull_request:\n    paths:\n      - src/**')"
op ship
check "start: a slice workflow with a nested filter list under a non-push event reads noPostMergeCi true" "$(rec noPostMergeCi)" true
printf 'on:\n  push:\n    tags: [v*]\njobs:\n  t:\n    steps:\n      - run: |\n          ./scripts/a.sh && FOO=1 python3 tools/c.py\n          source scripts/b.sh\n' > "$W/.github/workflows/ci.yml"
printf 'test:\n  script:\n  - bash -o pipefail ./verify.sh\n' > "$W/.gitlab-ci.yml"
op ship
check "start: ciScripts holds every repo file a CI step runs" "$(rec ciScripts)" '["scripts/a.sh", "tools/c.py", "scripts/b.sh", "verify.sh"]'
check "start: tagTrigger names the first tags line" "$(rec tagTrigger)" '.github/workflows/ci.yml:3'
mk
printf 'Review statuses: ci/build\nMR review comment: @codex review\nMR review bot: bad bot!\n' > "$M/CLAUDE.md"
op ship
check "start: an MR review bot failing its pattern leaves reviewBot unset" "$(rec reviewBot)" null
check "start: dropped names that bot value" "$(rec dropped)" '["reviewBot bad bot!"]'
check "start: a valid MR review comment on GitHub sets reviewComment" "$(rec reviewComment)" '@codex review'
printf 'Review statuses: ci/build\nMR review bot: review-app[bot]\n' > "$M/CLAUDE.md"
op ship
check "start: a valid MR review bot sets reviewBot" "$(rec reviewBot)" 'review-app[bot]'
mkdir -p "$W/.github"
printf 'Template body\n' > "$W/.github/pull_request_template.md"
printf '.github/pull_request_template.md\n' > "$F/paths"
op ship --paths-file "$F/paths"
check "start: a template only in the staging list is the template" "$(rec template)" .github/pull_request_template.md
check "start: that template's text is the working copy" "$(rec templateText)" 'Template body'
mk
printf 'Review statuses: ci/build\nMR review comment: @codex review\n' > "$M/CLAUDE.md"
NX="review_comment: @codex security review"
writenote
op ship
check "start: the note's review_comment replaces the MR review comment line" "$(rec reviewComment)" '@codex security review'
git -C "$M" remote set-url origin "$B"
op ship
check "start: review_comment on a GitLab repo lands in dropped" "$(rec reviewComment)/$(rec dropped)" 'null/["reviewComment @codex security review"]'
mk
pr open
printf 'two\n' > "$W/f.txt"
git -C "$W" commit -q -am two
op ship
check "start: a local head one commit ahead of origin with an open PR starts at push" "$(rec startAt)" push
check "start: that record's head is the local commit" "$(rec head)" "$(git -C "$W" rev-parse HEAD)"

# record commits:
mk
op ship
check "record commits: no ship-commit fact gives an empty recordCommits" "$(rec recordCommits)" '[]'
sc "$M" app 1111111111111111111111111111111111111111
sc "$M" app 2222222222222222222222222222222222222222
op ship
check "record commits: two ship-commit facts give both shas oldest first" "$(rec recordCommits)" '["1111111111111111111111111111111111111111", "2222222222222222222222222222222222222222"]'
check "record commits: recordedSha stays the latest fact" "$(rec recordedSha)" 2222222222222222222222222222222222222222
st withdraw --writer script --plan "$PLAN" --kind ship-commit --key app --repo "$M" --reason test >/dev/null
op ship
check "record commits: a withdrawn second fact leaves only the first sha" "$(rec recordCommits)" '["1111111111111111111111111111111111111111"]'
check "record commits: a withdrawn latest fact gives an empty recordedSha" "$(rec recordedSha)" ""
check "record commits: the matcher takes the ship-commit history read" \
  "$(allowed READS state get --plan "$PLAN" --kind ship-commit --key app --repo "$M" --history --format json)" True
check "record commits: the matcher takes the gh PR read with headRefOid" \
  "$(allowed READS gh pr view "$BR" --json number,url,state,mergeCommit,headRefOid)" True
mk
NX="public_text: strict"
writenote
op ship
check "record commits: public_text strict sets publicText" "$(rec publicText)" strict
NX="public_text: loose"
writenote
ex BAD_VALUE "record commits: public_text loose stops" ship
has "record commits: that stop names the value" "$(detail)" 'public_text loose is not strict'
NX=$'public_text:\n  - strict'
writenote
ex BAD_VALUE "record commits: public_text written as a list stops" ship
mk
sc "$M" app 1111111111111111111111111111111111111111
sc "$M" app 2222222222222222222222222222222222222222
sc "$M" app 1111111111111111111111111111111111111111
st withdraw --writer script --plan "$PLAN" --kind ship-commit --key app --repo "$M" --reason test >/dev/null
op ship
check "record commits: a withdrawal also drops every earlier row of the same sha" "$(rec recordCommits)" '["2222222222222222222222222222222222222222"]'
mk
printf 'Review statuses: ci/build\nMR review comment: @codex review\nMR review bot: review-app[bot]\n' > "$M/CLAUDE.md"
NX="review_comment: @codex ..review"
writenote
op ship
check "start: a note review_comment that holds .. lands in dropped and the repo's MR review comment line stays" "$(rec reviewComment)/$(rec dropped)" '@codex review/["reviewComment @codex ..review"]'
NX="review_comment: @codex security review (auth)"
writenote
op ship
check "start: a note review_comment failing its pattern lands in dropped and the repo's MR review comment line stays" "$(rec reviewComment)/$(rec dropped)" '@codex review/["reviewComment @codex security review (auth)"]'

# rule 5:
merged_fixture
pms "$M" app "$MS" green
ex ALREADY_MERGED "rule 5: a green fact gives ALREADY_MERGED" ship
pms "$M" app "$MS" red
ex OPENED "rule 5: a red fact opens" ship
check "rule 5: a red fact starts at release" "$(rec startAt)" release
pms "$M" app "$MS" pending
op ship
check "rule 5: a pending fact starts at release" "$(rec startAt)" release
pms "$M" app "$MS" unread
op ship
check "rule 5: an unread fact starts at release" "$(rec startAt)" release
merged_fixture
pms "$M" app "$MS" unread
pms "$M" app "$MS" green
ex ALREADY_MERGED "rule 5: a later green fact after an unread fact on the same sha gives ALREADY_MERGED" ship
merged_fixture
NX="tag_merge: false"
writenote
ex ALREADY_MERGED "rule 5: no fact gives ALREADY_MERGED" ship
NX=""
writenote
ex ALREADY_MERGED "rule 5: tag_merge absent with no tag on the merge sha gives ALREADY_MERGED" ship
NX="tag_merge: true"
writenote
op ship
check "rule 5: no tag on the merge sha under tag_merge true starts at release" "$(rec startAt)" release
git -C "$M" tag v1.2.0 "$MS" && git -C "$M" push -q "$B" v1.2.0 2>/dev/null
echo fail > "$F/release"
ex HOST_READ_FAILED "rule 5: a release view failure refuses" ship
echo found > "$F/release"
ex ALREADY_MERGED "rule 5: a tag with its release entry and no fact gives ALREADY_MERGED" ship
check "rule 5: the merge sha's tag names the tag" "$(rec tagName)" v1.2.0
rm -f "$F/release"
op ship
check "rule 5: a carried tag with no release entry starts at release" "$(rec startAt)" release
echo found > "$F/release"
NX=""
writenote
op cleanup
check "rule 5: the cleanup ask on a merged note starts at release" "$(rec startAt)" release
printf 'two\n' > "$W/f.txt"
printf 'f.txt\n' > "$F/paths"
op cleanup --paths-file "$F/paths"
check "rule 5: a dirty tree never reroutes the cleanup" "$(rec startAt)" release
NC=mr
writenote
pms "$M" app "$MS" red
ex ALREADY_MERGED "rule 5: a merged note under ceiling mr gives ALREADY_MERGED" ship
merged_fixture
NX="tag_merge: true"
writenote
git -C "$M" tag -a v2.0.0 -m two "$MS" && git -C "$M" push -q "$B" v2.0.0 2>/dev/null
echo found > "$F/release"
ex ALREADY_MERGED "rule 5: an annotated tag that peels to the merge sha counts as carried" ship
check "rule 5: the annotated tag names the tag" "$(rec tagName)" v2.0.0
merged_fixture
pms "$M" app "$MS" green
NS=completed
writenote
ex ALREADY_MERGED "rule 5: a completed merged note with a green fact gives ALREADY_MERGED, not REFUSED_STATUS" ship
mk
pr open
ex NOT_MERGED "rule 5: the cleanup ask on an open PR refuses" cleanup
merged_fixture
git -C "$M" worktree remove --force "$W" && git -C "$M" branch -q -D "$BR" && git -C "$B" update-ref -d "refs/heads/$BR"
CWD="$M"
ex ALREADY_MERGED "rule 5: a merged note whose local branch and worktree are gone gives ALREADY_MERGED" ship
op cleanup
check "rule 5: a missing worktree never reroutes the cleanup" "$(rec startAt)" release
merged_fixture
git -C "$M" worktree remove --force "$W"
CWD="$M"
ex NO_WORKTREE "rule 5: a merged note whose worktree is gone and whose remote branch is kept stops at NO_WORKTREE" ship
check "rule 5: that ship ask starts at push, because rule 2 compares the remote branch with the main checkout's HEAD" "$(rec startAt)" push
op cleanup
check "rule 5: the closing cleanup on that note starts at release" "$OC/$(rec startAt)" OPENED/release
merged_fixture
git -C "$M" worktree remove --force "$W" && git -C "$M" branch -q -D "$BR"
CWD="$M"
ex NO_BRANCH "rule 5: a merged note whose worktree and local branch are gone and whose remote branch is kept stops at NO_BRANCH" ship
merged_fixture
git -C "$M" worktree remove --force "$W"
CWD="$M"
NS=completed
writenote
ex REFUSED_STATUS "rule 5: a completed one-repo note whose worktree is gone and whose remote branch is kept stops at REFUSED_STATUS before NO_WORKTREE" ship
check "rule 5: that completed note with no worktree starts at push" "$(rec startAt)" push
merged_fixture
git -C "$M" worktree remove --force "$W" && git -C "$M" branch -q -D "$BR"
CWD="$M"
NS=completed
writenote
ex REFUSED_STATUS "rule 5: a completed one-repo note whose worktree and local branch are gone stops at REFUSED_STATUS before NO_BRANCH" ship
check "rule 5: that completed note with no worktree or local branch starts at push" "$(rec startAt)" push
merged_fixture
pr merged "$MS" "$BR" "$(git -C "$W" rev-parse HEAD)"
git -C "$M" worktree remove --force "$W" && git -C "$M" branch -q -D "$BR"
CWD="$M"
NS=completed
writenote
ex ALREADY_MERGED "rule 5: a completed note whose PR head is the kept remote branch routes by rule 5, not REFUSED_STATUS" ship
merged_fixture
H="$(git -C "$W" rev-parse HEAD)"
printf 'later\n' > "$W/f.txt"
git -C "$W" commit -q -am later && git -C "$W" push -q "$B" "$BR" 2>/dev/null
pr merged "$MS" "$BR" "$H"
git -C "$M" worktree remove --force "$W" && git -C "$M" branch -q -D "$BR"
CWD="$M"
NS=completed
writenote
ex REFUSED_STATUS "rule 5: a merged PR whose remote branch moved past the PR head stops a completed note" ship
check "rule 5: that remote past the PR head starts at push" "$(rec startAt)" push
merged_fixture
pr merged "$MS" "$BR" "$(git -C "$W" rev-parse HEAD)"
printf 'later\n' > "$W/f.txt"
git -C "$W" commit -q -am later
op ship
check "rule 5: a merged PR whose remote branch is kept at the PR head and whose worktree holds a new commit starts at push" "$(rec startAt)" push
mk
git -C "$M" remote set-url origin "$B"
MS="$(git -C "$M" rev-parse main)"
mr merged "$MS" "$BR" "$(git -C "$W" rev-parse HEAD)"
git -C "$M" worktree remove --force "$W" && git -C "$M" branch -q -D "$BR"
CWD="$M"
NS=completed
writenote
ex ALREADY_MERGED "rule 5: a merged GitLab MR whose sha is the kept remote branch routes by rule 5" ship

# handoff:
mk
git -C "$M" symbolic-ref -d refs/remotes/origin/HEAD
refs_before="$(git -C "$M" for-each-ref; git -C "$M" symbolic-ref -q refs/remotes/origin/HEAD)"
ex HANDOFF_SET_HEAD "handoff: origin/HEAD unset refuses" ship
check "handoff: the handoff line names the root" "$(jf 'd["handoff"]')" "! cd '$W' && git remote set-head origin --auto"
check "handoff: refs stay unchanged" "$(git -C "$M" for-each-ref; git -C "$M" symbolic-ref -q refs/remotes/origin/HEAD)" "$refs_before"
git -C "$M" symbolic-ref refs/remotes/origin/HEAD 'refs/remotes/origin/ma+in'
ex BAD_VALUE "handoff: a default branch failing the pattern refuses" ship
has "handoff: that refusal names the default branch" "$(detail)" 'ma+in'
git -C "$M" symbolic-ref refs/remotes/origin/HEAD "refs/remotes/origin/$BR"
ex REFUSED_BRANCH "handoff: the branch equal to the default branch refuses" ship
git -C "$M" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
NX="base_branch: ba+se"
writenote
ex BAD_VALUE "handoff: a base branch failing the pattern refuses" ship
has "handoff: that refusal names the base branch" "$(detail)" 'ba+se'
NX="base_branch: $BR"
writenote
ex REFUSED_BRANCH "handoff: the branch equal to baseBranch refuses" ship
mk
NB=main
seatfx "$M/.claude/worktrees/gone"
writenote
CWD="$M"
ex REFUSED_BRANCH "handoff: the branch main refuses" ship
mk master
ex REFUSED_BRANCH "handoff: the branch master refuses" ship
has "handoff: REFUSED_BRANCH names the branch" "$(detail)" master

# read-only:
mk
before="$(snap)"
ex OPENED "read-only: an opening run before the hash check" ship
check "read-only: git dirs, the note and git status are identical after an OPENED run" "$(snap)" "$before"
noseat
before="$(snap)"
ex SEAT_DIFFERS "read-only: a refusing run before the hash check" ship
check "read-only: git dirs, the note and git status are identical after a refusal" "$(snap)" "$before"
seat "$W"
op ship
plain="$OUT"
N=$((N + 1))
git init -q "$T/other-$N"
export GIT_DIR="$T/other-$N/.git"
op ship
unset GIT_DIR
check "read-only: GIT_DIR set to another repo gives the same output" "$OUT" "$plain"
export TOOLKIT_OPENING_TEST_CALL='git push origin x'
ex CALL_REFUSED "read-only: a call outside the read list prints CALL_REFUSED" ship
unset TOOLKIT_OPENING_TEST_CALL
if git -C "$B" rev-parse -q --verify refs/heads/x >/dev/null || grep -q "	push	" "$LOG"; then no "read-only: the refused push never runs"; else ok "read-only: the refused push never runs"; fi
OUT="$(cd "$CWD" && env -u TOOLKIT_STATE_DIR PATH="$STUBS:$PATH" TEST_FX="$F" TEST_LSREMOTE_DIR="$LSR" TEST_LOG="$LOG" \
  TOOLKIT_OPENING_TEST_CALL='git push origin x' python3 -I "$OPEN" open --note "$NOTE" --ask ship --format json 2>"$T/err")"
lacks "read-only: with TOOLKIT_STATE_DIR unset the test call seam stays off" "$(jf 'd["outcome"]')" CALL_REFUSED
mk
git -C "$M" remote set-url origin ssh://example.invalid/o/app.git
export GIT_SSH_COMMAND="touch $F/ssh-ran; false"
op ship
unset GIT_SSH_COMMAND
if [ -e "$F/ssh-ran" ]; then ok "read-only: an inherited GIT_SSH_COMMAND reaches the opening's ls-remote"; else no "read-only: an inherited GIT_SSH_COMMAND reaches the opening's ls-remote" "$OC $(detail)"; fi
check "read-only: the matcher refuses git push against READS" "$(allowed READS git push origin x)" False
check "read-only: the matcher refuses git push against STATE_GIT_READS" "$(allowed STATE git push origin x)" False
check "read-only: the matcher refuses git config core.worktree x against STATE_GIT_READS" "$(allowed STATE git config core.worktree x)" False
check "read-only: the matcher refuses gh pr merge against READS" "$(allowed READS gh pr merge 1)" False
check "read-only: the matcher refuses a branch slot value that begins with a dash" "$(allowed READS git check-ref-format --branch -x)" False
check "read-only: the matcher takes a listed read" "$(allowed READS git check-ref-format --branch feature/x)" True

# token:
mk
git -C "$M" remote set-url origin 'https://u:SECRET@github.com/o/r.git'
op ship
check "token: a token origin still opens" "$OC" OPENED
lacks "token: no token in JSON stdout or stderr" "$OUT$(cat "$T/err")" SECRET
check "token: the repo header drops the user and token part" "$(rec repoHeader)" github.com/o/r
FMT=text
op ship
FMT=json
lacks "token: no token in text stdout or stderr" "$OUT$(cat "$T/err")" SECRET
git -C "$M" remote set-url origin 'https://u:SECRET@127.0.0.1:9/x.git'
ex HOST_READ_FAILED "token: an unreachable token origin refuses" ship
lacks "token: no token in that refusal" "$OUT$(cat "$T/err")" SECRET
mk
mkdir -p "$W/.github"
printf 'Contact a@b.c: before review\n' > "$W/.github/pull_request_template.md"
git -C "$W" add .github && git -C "$W" commit -q -m template
op ship
check "token: a PR template holding a@b.c: comes back byte-identical" \
  "$(jf "d['records'][0]['templateText'] == open('$W/.github/pull_request_template.md', encoding='utf-8').read()")" true

# several repos:
# srx: a several-repos fixture from several-repos-fixture.sh, shop on a github.com origin served from its bare repo, payments on a
# local path origin that reads as gitlab, each main checkout with its own Base branch line, a note with the gate fields, and each
# repo's worktree fact recorded as session L. SR_NX holds extra frontmatter lines for the note and SR_BODY its body lines.
srx() {
  N=$((N + 1))
  F="$T/f$N"
  mkdir -p "$F/pr"
  several_repos_fixture "$F" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }
  PLAN=$SR_PLAN SD="$F/state" NOTE="$SR_NOTE" CWD="$SR_PROJECTS" LSR="$F/origins/$SR_REPO1.git"
  {
    git -C "$SR_WT1" push -q origin "$SR_BRANCH1" && git -C "$SR_MAIN1" remote set-url origin "https://github.com/o/$SR_REPO1.git"
  } >/dev/null 2>&1 || { echo "FATAL: several-repos fixture push failed" >&2; exit 3; }
  printf 'Base branch: main\n' > "$SR_MAIN1/CLAUDE.md"
  printf 'Base branch: develop\n' > "$SR_MAIN2/CLAUDE.md"
  SR_MODS="" SR_BODY=""
  TOOLKIT_STATE_DIR="$SD" several_repos_facts "$L" "$T/s/$L/scratchpad" || { echo "FATAL: several-repos facts failed" >&2; exit 3; }
  srnote
  fo execute-finished s-one
}
# srnofact <main> [kind] [key]: withdraws that main checkout's fact of the kind, seat-worktree by default, as session L.
srnofact() {
  env CLAUDE_CODE_SESSION_ID="$L" TOOLKIT_STATE_DIR="$SD" python3 -I "$STATE" withdraw --writer script --plan "$PLAN" --kind "${2:-seat-worktree}" \
    --repo "$1" ${3:+--key "$3"} --reason 'suite case' >/dev/null || { echo "FATAL: srnofact of $1 failed" >&2; exit 3; }
}
srnote() {
  {
    printf -- '---\nplan: %s\nrepo: %s\nstatus: %s\nroute: plan\nceiling: merge\nbranch: %s\n' "$SR_PLAN" "$SR_REPO1" "${SR_STATUS:-in-progress}" "${SR_TOP_BRANCH:-}"
    [ -z "${SR_NX:-}" ] || printf '%s\n' "$SR_NX"
    if [ -n "$SR_MODS" ]; then
      printf 'repos:\nmodules:\n%s\n' "$SR_MODS"
    else
      printf 'repos:\n  - repo: %s\n    branch: %s\n    mr:\n  - repo: %s\n    branch: %s\n    mr:\n' "$SR_REPO1" "$SR_BRANCH1" "$SR_REPO2" "$SR_BRANCH2"
    fi
    printf 'sessions:\n%s\n---\n# Plan: %s\n\n## Plan Changes During Execution\n\n%s\n' "$(entry s-one worker-execute-a "${SR_SUMMARY:-execute-flow finished: ok}")" \
      "$SR_PLAN" "$SR_BODY"
  } > "$SR_NOTE"
}
SR_TOP_BRANCH=""
srx
ex OPENED "several repos: a run from the projects root opens" ship
check "several repos: two blocks in ship order" "$(jf '[r["name"] for r in d["records"]]')" '["shop", "payments"]'
check "several repos: each block has its own root" "$(jf '[r["root"] for r in d["records"]]')" "[\"$SR_WT1\", \"$SR_WT2\"]"
check "several repos: each block reads its own host" "$(jf '[r["host"] for r in d["records"]]')" '["github", "gitlab"]'
check "several repos: each block reads its own default branch" "$(jf '[r["defaultBranch"] for r in d["records"]]')" '["main", "main"]'
check "several repos: each block reads its own Base branch line" "$(jf '[r["baseBranch"] for r in d["records"]]')" '["main", "develop"]'
check "several repos: each block has its own startAt" "$(jf '[r["startAt"] for r in d["records"]]')" '["mr", "push"]'
check "several repos: repoRoot is the projects root" "$(jf 'd["repoRoot"]')" "$SR_PROJECTS"
check "several repos: several is true" "$(jf 'd["several"]')" true
lacks "several repos: per-repo worktree facts open the note with no NO_WORKTREE" "$OUT" NO_WORKTREE
check "several repos: that run's state folder holds only the two recorded seat-worktree facts" \
  "$(st get --plan "$SR_PLAN" --kind seat-worktree --format json | python3 -I -c 'import json,sys; print(len(json.load(sys.stdin)["records"]))')" 2
SR_BODY="Seat: worktree $SR_MAIN1/.claude/worktrees/other"
srnote
op ship
check "several repos: a Seat: worktree note line naming another folder is ignored and the root is the fact" "$OC/$(rec root 0)" "OPENED/$SR_WT1"
SR_BODY=""
SR_SUMMARY='ship-flow stopped: at commit (shop)'
srnote
fo ship-stopped-at-commit s-one
ex OPENED "several repos: an at-commit summary naming a repo and its ship-stopped-at-commit fact agree and open" ship
SR_SUMMARY=""
srnote
fo execute-finished s-one
CWD="$SR_MAIN1"
ex WRONG_PLACE "several repos: a run from inside a checkout refuses" ship
CWD="$SR_PROJECTS"
mv "$SR_MAIN2" "$SR_MAIN2.away"
ex WRONG_PLACE "several repos: a missing repo directory refuses" ship
mv "$SR_MAIN2.away" "$SR_MAIN2"
MS1="$(git -C "$SR_MAIN1" rev-parse main)"
pr merged "$MS1" "$SR_BRANCH1"
ex OPENED "several repos: a merged repo does not stop the other" ship
check "several repos: a merged repo gets merged true" "$(rec merged 0)" true
git -C "$SR_MAIN1" worktree remove --force "$SR_WT1" && git -C "$SR_MAIN1" branch -q -D "$SR_BRANCH1" \
  && git -C "$F/origins/$SR_REPO1.git" update-ref -d "refs/heads/$SR_BRANCH1"
git -C "$SR_WT2" push -q origin "$SR_BRANCH2" 2>/dev/null
mr opened "$(git -C "$SR_WT2" rev-parse HEAD)" "$SR_BRANCH2"
ex OPENED "several repos: after pass 2 merged the first repo and removed its worktree and branch, the call opens" ship
check "several repos: the first repo's result is merged" "$(rec result 0)/$(rec merged 0)" merged/true
check "several repos: the second repo starts at merge" "$(rec startAt 1)" merge
printf 'more\n' > "$SR_WT2/g.txt"
git -C "$SR_WT2" add g.txt && git -C "$SR_WT2" commit -q -m more
ex OPENED "several repos: a later ask after a partial pass 2 opens" ship
check "several repos: after the partial pass 2 the first repo stays merged" "$(rec result 0)" merged
check "several repos: after the partial pass 2 the second repo resumes at push" "$(rec startAt 1)" push
SR_STATUS=completed
srnote
ex REFUSED_STATUS "several repos: a completed note with a repo at push refuses" ship
git -C "$SR_MAIN2" symbolic-ref -d refs/remotes/origin/HEAD
ex HANDOFF_SET_HEAD "several repos: a completed note keeps a repo's own refusal" ship
git -C "$SR_MAIN2" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/main
git -C "$SR_WT2" push -q origin "$SR_BRANCH2" 2>/dev/null
MS2="$(git -C "$SR_WT2" rev-parse HEAD)"
mr merged "$MS2" "$SR_BRANCH2"
pms "$SR_MAIN2" "$SR_REPO2" "$MS2" red
ex OPENED "several repos: a completed note with one repo merged and one at release opens" ship
check "several repos: that ask holds the merged repo and the release" "$(rec result 0)/$(rec startAt 1)" merged/release
SR_STATUS=""
srx
git -C "$SR_MAIN2" worktree remove --force "$SR_WT2" && git -C "$SR_MAIN2" switch -q "$SR_BRANCH2" || { echo "FATAL: several-repos switch failed" >&2; exit 3; }
srnofact "$SR_MAIN2"
ex NO_WORKTREE "several repos: a repo with no worktree fact and its branch in the main checkout refuses" ship
has "several repos: that NO_WORKTREE names the repo and the missing fact" "$(detail)" "$SR_REPO2: no worktree fact is recorded for this repo"
has "several repos: that NO_WORKTREE routes to worktree-fact.py ready --repo" "$(detail)" 'worktree-fact.py ready --repo'
SR_BODY="Seat: worktree $SR_WT2"
srnote
ex NO_WORKTREE "several repos: a Seat: worktree note line with no worktree fact is ignored" ship
SR_BODY=""
srx
printf 'Base branch: main\n' > "$SR_MAIN2/CLAUDE.md"
op ship
check "several repos: a GitLab repo with no CI path reads noCiConfig true" "$(rec noCiConfig 1)" true
printf '{"id":1,"ci_config_path":"ci/pipeline.yml"}\n' > "$F/glproject"
op ship
check "several repos: a GitLab ci_config_path reads noCiConfig and noPostMergeCi false" "$(rec noCiConfig 1)/$(rec noPostMergeCi 1)" false/false
printf 'MR review comment: @codex review\n' >> "$SR_MAIN2/CLAUDE.md"
op ship
check "several repos: an MR review comment on GitLab is dropped" "$(rec reviewComment 1)/$(rec dropped 1)" 'null/["reviewComment @codex review"]'
srx
sc "$SR_MAIN1" "$SR_REPO1" aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
sc "$SR_MAIN2" "$SR_REPO2" bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
sc "$SR_MAIN1" "$SR_REPO1" cccccccccccccccccccccccccccccccccccccccc
op ship
check "several repos: each record lists only its own repo's record commits" "$(jf '[r["recordCommits"] for r in d["records"]]')" '[["aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa", "cccccccccccccccccccccccccccccccccccccccc"], ["bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb"]]'
printf 'Base branch: main\nMR review comment: @codex review\n' > "$SR_MAIN1/CLAUDE.md"
printf 'Base branch: develop\nMR review comment: @team review\n' > "$SR_MAIN2/CLAUDE.md"
SR_NX="$(printf 'review_comment: @codex security review\npublic_text: strict')"
srnote
op ship
check "several repos: review_comment replaces the note's own repo's line" "$(rec reviewComment 0)" '@codex security review'
has "several repos: the other repo keeps its own MR review comment line" "$(rec dropped 1)" '"reviewComment @team review"'
check "several repos: public_text strict sets publicText on every record" "$(jf '[r["publicText"] for r in d["records"]]')" '["strict", "strict"]'
SR_NX="public_text: loose"
srnote
ex BAD_VALUE "several repos: public_text loose stops" ship
SR_NX=""
srx
git -C "$SR_WT2" push -q origin "$SR_BRANCH2" 2>/dev/null
pr open "" "$SR_BRANCH1"
mr opened "$(git -C "$SR_WT2" rev-parse HEAD)" "$SR_BRANCH2"
printf 'held\n' > "$SR_WT1/held.txt"
git -C "$SR_WT1" add held.txt && git -C "$SR_WT1" commit -q -m held
ex OPENED "several repos: a read relaunch state opens" ship
check "several repos: the repo one commit ahead of origin starts at push at its local commit" "$(rec startAt 0)/$(rec head 0)" "push/$(git -C "$SR_WT1" rev-parse HEAD)"
check "several repos: the repo whose origin sits at its local head starts at merge" "$(rec startAt 1)" merge
srx
pr merged "$(git -C "$SR_MAIN1" rev-parse main)" "$SR_BRANCH1" "$(git -C "$SR_WT1" rev-parse HEAD)"
git -C "$SR_MAIN1" worktree remove --force "$SR_WT1" && git -C "$SR_MAIN1" branch -q -D "$SR_BRANCH1"
git -C "$SR_WT2" push -q origin "$SR_BRANCH2" 2>/dev/null
mr opened "$(git -C "$SR_WT2" rev-parse HEAD)" "$SR_BRANCH2"
ex OPENED "several repos: a merged repo whose remote branch is kept at the PR head opens with no NO_BRANCH stop" ship
check "several repos: that kept-remote repo's result is merged and the other starts at merge" "$(rec result 0)/$(rec startAt 1)" merged/merge

# modules:
# mdx [nested|external]: a several-repos fixture whose note ships shop with one module acme/pay. A nested module is a checkout at
# <shop worktree>/vendor/acme/pay on MB with its module checkout fact. An external module is the checkout <projects>/pay with a plan
# worktree and its worktree fact, named by the Module checkout path line and shop's composer.lock.
mdx() {
  srx
  P="$SR_MAIN1" PW="$SR_WT1" MP="$SR_WT1/vendor/acme/pay" MB="feature/mod" SR_TOP_BRANCH="$SR_BRANCH1"
  if [ "$1" = nested ]; then
    {
      git init -q -b main "$MP" && git init -q --bare -b main "$F/origins/pay.git" && git -C "$MP" commit -q --allow-empty -m init \
        && git -C "$MP" remote add origin "$F/origins/pay.git" && git -C "$MP" push -q origin main && git -C "$MP" remote set-head origin main \
        && git -C "$MP" switch -q -c "$MB"
    } >/dev/null 2>&1 || { echo "FATAL: nested module fixture failed" >&2; exit 3; }
    modfact
  else
    several_repos_module pay || { echo "FATAL: external module fixture failed" >&2; exit 3; }
    MB="$SR_MOD_BRANCH" MW="$SR_MOD_WT" C="$SR_MOD_MAIN"
    seat "$MW" "$MB"
    printf 'Module checkout path: <repo>\n' > "$P/CLAUDE.md"
    lock "$F/origins/pay.git" > "$P/composer.lock"
  fi
  modnote acme/pay vendor/acme/pay
}
# modfact: the nested module's checkout fact, recorded through worktree-fact.py record --module as session L.
modfact() {
  local out
  out="$(env CLAUDE_CODE_SESSION_ID="$L" TOOLKIT_STATE_DIR="$SD" python3 -I "$WTF" record --module acme/pay --within "$PW" \
    --scratchpad "$T/s/$L/scratchpad" --plan "$PLAN" --path "$MP" --branch "$MB" 2>&1)"
  case "$out" in RECORDED*) ;; *) echo "FATAL: module record of $MP printed: $out" >&2; exit 3 ;; esac
}
lock() { printf '{"packages":[{"name":"acme/pay","source":{"type":"git","url":"%s"}}]}\n' "$1"; }
modnote() {
  SR_MODS="$(printf '  - name: %s\n    path: %s\n    branch: %s' "$1" "$2" "$MB")"
  srnote
}
mdx nested
M="$SR_MAIN1"
seatfx "$SR_MAIN1/elsewhere"
ex BAD_VALUE "modules: a project seat path failing the seat path rule refuses with its own reason" ship
has "modules: that refusal names the seat path" "$(detail)" "$SR_MAIN1/elsewhere"
seat "$SR_WT1" "$SR_BRANCH1"
printf 'Base branch: mod-base\n' > "$MP/CLAUDE.md"
ex OPENED "modules: a nested module on its branch opens" ship
check "modules: the nested module's root is the worktree plus its path" "$(rec root 0)" "$MP"
check "modules: the nested module's baseBranch comes from its own CLAUDE.md" "$(rec baseBranch 0)" mod-base
check "modules: the project block stops at mr" "$(rec stopsAtMr 1)" true
check "modules: a project with only nested modules has the project worktree as repoRoot" "$(jf 'd["repoRoot"]')" "$PW"
printf 'new\n' > "$MP/new.txt"
printf 'vendor/acme/pay/new.txt\n' > "$F/paths"
op ship --paths-file "$F/paths"
check "modules: a dirty staging path under a nested module starts that module at commit" "$(rec startAt 0)" commit
check "modules: that path does not start the project at commit" "$(rec startAt 1)" mr
srnofact "$P" module-checkout acme/pay
ex REFUSED_MODULE "modules: a nested module with no module checkout fact refuses" ship
has "modules: that refusal names the package" "$(detail)" 'acme/pay: the module checkout fact names no checkout'
MS3="$(git -C "$MP" rev-parse HEAD)"
mr merged "$MS3" "$MB"
pms "$P" acme/pay "$MS3" red
ex OPENED "modules: a merged nested module with no module checkout fact that starts at release opens" ship
check "modules: that nested module starts at release" "$(rec startAt 0)" release
rm -f "$F/pr/$(printf '%s' "$MB" | tr '/' '_')"
modfact
git -C "$MP" switch -q main
ex REFUSED_MODULE "modules: a nested module on the wrong branch refuses" ship
git -C "$MP" switch -q "$MB"
mv "$MP" "$F/pay-away"
ex REFUSED_MODULE "modules: a nested module with no checkout refuses" ship
ln -s "$F/pay-away" "$MP"
ex REFUSED_MODULE "modules: a symlinked module path leaving the worktree refuses" ship
rm "$MP"
mv "$F/pay-away" "$MP"
modnote acme/pay vendor/../vendor/acme/pay
ex BAD_VALUE "modules: a .. module path refuses" ship
has "modules: that refusal names the path" "$(detail)" 'vendor/../vendor/acme/pay'
modnote Acme/Pay vendor/Acme/Pay
ex BAD_VALUE "modules: a module name failing the section 2b pattern refuses" ship
has "modules: that refusal names the module" "$(detail)" 'Acme/Pay'
modnote acme/pay vendor/acme/pay
printf 'Module checkout path: modules/fixed\n' > "$P/CLAUDE.md"
ex BAD_VALUE "modules: a Module checkout path template with no <repo> token refuses" ship
has "modules: that refusal names the template" "$(detail)" 'modules/fixed'
rm "$P/CLAUDE.md"
sc "$P" acme/pay 0123456789abcdef0123456789abcdef01234567
git -C "$P" worktree remove --force "$PW" >/dev/null 2>&1 || rm -rf "$SR_WT1"
git -C "$P" worktree prune
op ship
has "modules: a nested module's ship-commit fact reads back after the project worktree is gone" \
  "$(st get --plan "$PLAN" --kind ship-commit --key acme/pay --repo "$P")" 0123456789abcdef0123456789abcdef01234567
check "modules: the opening after the project worktree is gone refuses for the missing checkout" "$OC" REFUSED_MODULE
has "modules: that refusal names the missing checkout" "$(detail)" 'acme/pay'
mdx external
ex OPENED "modules: an external module whose origin equals the lock url opens" ship
check "modules: the external module's root is its worktree" "$(rec root 0)" "$MW"
lock "https://example.invalid/other/pay.git" > "$PW/composer.lock"
op ship
check "modules: a worktree composer.lock naming another url is ignored" "$OC/$(rec root 0)" "OPENED/$MW"
lock "https://u:SECRET@github.com/o/pay.git" > "$P/composer.lock"
ex REFUSED_MODULE "modules: an origin differing from the lock url refuses" ship
lacks "token: a lock url with a token leaves no token" "$OUT$(cat "$T/err")" SECRET
rm "$P/composer.lock"
ex LOCK_UNREADABLE "modules: a missing lock refuses" ship
printf '{not json\n' > "$P/composer.lock"
ex LOCK_UNREADABLE "modules: a malformed lock refuses" ship
lock "$F/origins/pay.git" > "$P/composer.lock"
git -C "$C" worktree add -q -b other "$C/.claude/worktrees/other" main
seat "$C/.claude/worktrees/other" other
ex REFUSED_MODULE "modules: an external module whose checkout's worktree fact names another folder refuses" ship
has "modules: that refusal names the package and the other folder" "$(detail)" "acme/pay: the worktree fact of $C names $C/.claude/worktrees/other"
seat "$MW" "$MB"
git -C "$C" worktree remove --force "$MW"
ex REFUSED_MODULE "modules: an external module with no worktree on its branch refuses" ship
has "modules: that refusal names the module checkout" "$(detail)" "$C"
has "modules: that refusal names the module branch" "$(detail)" "$MB"
mr merged "$(git -C "$C" rev-parse main)" "$MB"
ex OPENED "several repos: an external module merged with its worktree removed does not stop the project" ship
check "several repos: that module gets merged true" "$(rec result 0)/$(rec merged 0)" merged/true
check "several repos: that module's host is read from its checkout" "$(rec repoHeader 0)" "$F/origins/pay"

# fresh machine:
mk
SD="$F/never-made"
ex FACT_MISSING "fresh machine: a state folder that does not exist gives FACT_MISSING" ship
if [ -e "$SD" ]; then no "fresh machine: the opening creates no state folder"; else ok "fresh machine: the opening creates no state folder"; fi
fo execute-finished s-one
seat "$W"
ex OPENED "fresh machine: after the record of the matching code the opening opens" ship

# copy:
mk
C1="$T/tree1" C2="$T/tree2"
mkdir -p "$C1" "$C2"
cp -R "$TOOLKIT/scripts" "$TOOLKIT/hooks" "$TOOLKIT/skills" "$C1/"
COPY_LIST="$(python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("opening", sys.argv[1])
m = importlib.util.module_from_spec(s)
s.loader.exec_module(m)
print("\n".join(m.COPY_SET))' "$C1/scripts/ship-opening.py")"
bad=""
while IFS= read -r rel; do
  mkdir -p "$(dirname "$C2/$rel")" && cp "$C1/$rel" "$C2/$rel"
  [ "$(shasum -a 256 "$C1/$rel" | cut -c1-12)" = "$(shasum -a 256 "$C2/$rel" | cut -c1-12)" ] || bad="$bad $rel"
done <<EOF
$COPY_LIST
EOF
check "copy: every COPY_SET file copies with a matching 12-character hash" "$bad/$(printf '%s\n' "$COPY_LIST" | wc -l | tr -d ' ')" "/9"
rm -rf "$T/tree1"
# Section 8's note write runs vault-fs.sh from the copy, under a vault config with a root folder.
VH="$T/vfs-home" VV="$T/vfs-vault"
mkdir -p "$VH/.claude" "$VV/AI/Projects/app"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$VV" > "$VH/.claude/toolkit-vault.json"
printf 'note\n' > "$VV/AI/Projects/app/n.md"
vfs() { env HOME="$VH" bash "$C2/scripts/vault-fs.sh" "$@" >/dev/null 2>&1; echo $?; }
check "copy: vault-fs.sh cp through the copy copies a note after the source tree is gone" "$(vfs cp Projects/app/n.md Projects/app/n.tmp.md)/$(cat "$VV/AI/Projects/app/n.tmp.md" 2>/dev/null)" 0/note
printf 'changed\n' > "$VV/AI/Projects/app/n.tmp.md"
check "copy: vault-fs.sh mv through the copy moves the changed copy over the note" "$(vfs mv Projects/app/n.tmp.md Projects/app/n.md)/$(cat "$VV/AI/Projects/app/n.md")/$([ -e "$VV/AI/Projects/app/n.tmp.md" ] && echo left)" 0/changed/
check "copy: vault-fs.sh rm through the copy removes a note" "$(vfs rm Projects/app/n.md)/$([ -e "$VV/AI/Projects/app/n.md" ] && echo left)" 0/
OPEN0="$OPEN" OPEN="$C2/scripts/ship-opening.py"
op ship
OPEN="$OPEN0" copy_out="$OUT"
check "copy: open through the copy prints OPENED after the source tree is gone" "$OC" OPENED
op ship
check "copy: open through the copy prints what the plugin-root run prints" "$copy_out" "$OUT"
CST="$C2/scripts/state.py"
put_out="$(printf '{"plan":"%s","kind":"ship-commit","repo":"%s","value":{"name":"app","sha":"%s"}}\n{"plan":"%s","kind":"ship-post-merge-state","repo":"%s","value":{"sha":"%s","name":"app","state":"green"}}\n' \
  "$PLAN" "$M" 0123456789abcdef0123456789abcdef01234567 "$PLAN" "$M" 0123456789abcdef0123456789abcdef01234567 \
  | env TOOLKIT_STATE_DIR="$SD" python3 -I "$CST" put --writer script --stdin)"
check "copy: section 8's ship-commit and ship-post-merge-state lines put through the copy" "${put_out%% *}" WROTE
lacks "copy: with the vault config present the put through the copy prints no ENV" "$put_out" ENV
put_out="$(env TOOLKIT_STATE_DIR="$SD" python3 -I "$CST" put --writer script --session s-one --plan "$PLAN" --kind flow-outcome --value '{"code":"ship-finished"}')"
check "copy: the flow-outcome put through the copy" "${put_out%% *}" WROTE
got="$(env TOOLKIT_STATE_DIR="$SD" python3 -I "$CST" get --plan "$PLAN" --kind ship-commit --key app --repo "$M" --format json)"
has "copy: a get with --repo through the copy reads the value back" "$got" '"outcome":"READ"'
has "copy: that get holds the sha" "$got" 0123456789abcdef0123456789abcdef01234567
python3 -I "$C2/scripts/validate-plan.py" "$TOOLKIT/scripts/tests/validate-plan/fixtures/2026-01-01-example-feature/plan - example-feature.md" >/dev/null 2>&1
check "copy: validate-plan.py through the copy passes a fixture note" "$?" 0
check "copy: ship-opening.py --outcomes through the copy prints its lines" \
  "$(python3 -I "$C2/scripts/ship-opening.py" --outcomes | head -1)" "open OPENED 0"
check "copy: the plan-guide table in the copy equals FLOW_OUTCOMES in the copied state.py" "$(python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("state", sys.argv[1])
m = importlib.util.module_from_spec(s)
s.loader.exec_module(m)
rows, inside = [], False
for line in open(sys.argv[2], encoding="utf-8"):
    cells = [c.strip().strip("`").strip() for c in line.strip().strip("|").split("|")]
    if cells == ["Summary prefix", "Code"]:
        inside = True
        continue
    if inside and not line.startswith("|"):
        break
    if inside and not set(cells[0]) <= set("-: "):
        rows.append(tuple(cells))
print(rows == list(m.FLOW_OUTCOMES) and len(rows) > 0)' "$CST" "$C2/skills/plan-guide/SKILL.md")" True

# held:
mk
HELD='- Finding held: src/a.py: Null widget [important, score 0.7, final 0.7, bar 0.6] (step back)'
SEATS="$HELD"
writenote
ex HELD_OPEN "held: a note with an open held finding refuses with HELD_OPEN" ship
has "held: the HELD_OPEN detail names the held key" "$(detail)" "1 held findings are open on the note: src/a.py: Null widget"
SEATS="$HELD
- Finding for the PR: src/a.py: Null widget [important, score 0.7, ruled by lead abcd1234 on wf_run1]"
writenote
ex OPENED "held: a note whose held finding is settled for the PR opens" ship

# carried validation:
# cv <lines> [ask]: rewrites the single-repo note with the given lines, then runs the opening.
cv() { SEATS="$1"; writenote; op "${2:-ship}"; }
cc() { jf "(d['records'][${2:-0}]['carriedCheck'] or {}).get('$1')"; }
FPR='- Finding for the PR: src/a.py: Null widget [important, score 0.7, final 0.7]: crashes on null'
FXA='- Carried fix: aaaaaaa for src/a.py: Null widget'
VFT='- Finding for the PR: src/a.py: Carried validation failed on aaaaaaa [validation, score 1, final 1]: steps 2: the suite failed'
FXB='- Carried fix: bbbbbbb for src/a.py: Carried validation failed on aaaaaaa'
FA2='- Carried validation: aaaaaaa failed: 2, not rerun: 1'
mk
cv ""
check "carried validation: a note with no carried line keeps stopsAtMrReasons empty and carriedCheck null" "$(rec stopsAtMr)/$(rec stopsAtMrReasons)/$(rec carriedCheck)" 'false/[]/null'
cv "$FPR"
check "carried validation: a Finding for the PR line with no later Carried fix line stops at mr" "$(rec stopsAtMr)/$(rec stopsAtMrReasons)" 'true/["carried-validation"]'
cv "$FPR
$FXA"
check "carried validation: rerun on any ask: a Carried fix line with no later Carried validation line stops at mr" "$(rec stopsAtMr)/$(rec stopsAtMrReasons)" 'true/["carried-validation"]'
check "carried validation: rerun on any ask: carriedCheck names that fix" "$(rec carriedCheck)" '{"sha": "aaaaaaa", "since": "aaaaaaa", "status": "none", "fixOwed": true}'
cv "$FPR
$FXA
- Carried validation: aaaaaaa passed: 1, 2, not rerun: none"
check "carried validation: a passed line lifts the cap and leaves carriedCheck null" "$(rec stopsAtMr)/$(rec stopsAtMrReasons)/$(rec carriedCheck)" 'false/[]/null'
cv "$FPR
$FXA
$FA2"
check "carried validation: a failed line keeps the cap with status failed and fixOwed true" "$(rec stopsAtMr)/$(cc status)/$(cc fixOwed)" true/failed/true
cv "$FPR
$FXA
- Carried validation: aaaaaaa passed: 1, 2, not rerun: none
$FA2"
check "carried validation: a later failed line after a passed line keeps the cap" "$(rec stopsAtMr)/$(cc sha)/$(cc status)" true/aaaaaaa/failed
cv "$FPR
$FXA
- Carried validation: aaaaaaa looked fine"
check "carried validation: a malformed Carried validation line keeps the cap with status none" "$(rec stopsAtMr)/$(cc sha)/$(cc status)" true/aaaaaaa/none
cv "$FPR
$FXA
$FA2
$VFT"
check "carried validation: fix exit: a failed line and its Carried validation failed on finding with no later fix keep the cap with fixOwed false" \
  "$(rec stopsAtMr)/$(cc sha)/$(cc fixOwed)" true/aaaaaaa/false
cv "$FPR
$FXA
$FA2
$VFT
$FXB"
check "carried validation: fix exit: a later Carried fix line for that finding sets carriedCheck to the new sha since the failed sha" \
  "$(rec stopsAtMr)/$(cc sha)/$(cc since)" true/bbbbbbb/aaaaaaa
cv "$FPR
$FXA
$FA2
$VFT
$FXB
- Carried validation: bbbbbbb passed: 1, 2, not rerun: none"
check "carried validation: fix exit: a passed line for the new sha lifts the cap" "$(rec stopsAtMr)/$(rec carriedCheck)" false/null
cv "$FPR
$FXA
$FA2
$VFT
$FXB
- Carried validation: bbbbbbb failed: 2, not rerun: 1"
check "carried validation: fix exit: a second failed line keeps the cap with fixOwed false" "$(rec stopsAtMr)/$(cc status)/$(cc fixOwed)" true/failed/false
cv "$FPR
$FXA
$FA2
$VFT
$FXB
- Carried validation: bbbbbbb passed: 1, 2, not rerun: none
- Finding for the PR: src/b.py: Other widget [important, score 0.7, final 0.7]: breaks
- Carried fix: ccccccc for src/b.py: Other widget
- Carried validation: ccccccc failed: 2, not rerun: 1"
check "carried validation: fix exit: a later carried fix that fails once after a settled failure chain keeps fixOwed true" "$(cc sha)/$(cc status)/$(cc fixOwed)" ccccccc/failed/true
cv "$FPR
$FXA
- Carried validation: aaaaaaa failed: 2, 3, not rerun: 1
- Validation step accepted: 2 (the host was down)
- Validation step accepted: 3 (the host was down)"
check "carried validation: user exit: a Validation step accepted line for each failed step lifts the cap" "$(rec stopsAtMr)/$(rec carriedCheck)" false/null
cv "$FPR
$FXA
- Carried validation: aaaaaaa failed: 2, 3, not rerun: 1
- Validation step accepted: 2 (the host was down)"
check "carried validation: user exit: an accepted line for only some failed steps keeps the cap" "$(rec stopsAtMr)/$(cc sha)" true/aaaaaaa
cv "$FPR
$FXA
$FA2
- Finding did not matter: src/a.py: Null widget"
check "carried validation: no third exit: a Finding did not matter line for the failed key keeps the cap" "$(rec stopsAtMr)/$(cc sha)" true/aaaaaaa
cv "$FPR
$FXA
- Carried validation: ccccccc passed: 1, 2, not rerun: none"
check "carried validation: no third exit: a passed line that names another sha keeps the cap" "$(rec stopsAtMr)/$(cc sha)" true/aaaaaaa
merged_fixture
cv "$FPR
$FXA" cleanup
check "carried validation: the closing cleanup ask sets no carried-validation reason" "$(rec stopsAtMrReasons)/$(rec carriedCheck)" '[]/null'
srx
PFX1="${SR_WT1#"$SR_PROJECTS"/}/"
SR_BASE_BODY="$SR_BODY"
SR_BODY="$SR_BASE_BODY
- Finding for the PR: ${PFX1}src/a.py: Null widget [important, score 0.7, final 0.7]: crashes on null
- shop: Carried fix: aaaaaaa for src/a.py: Null widget"
srnote
op ship
check "carried validation: a several-repos note stops every record at mr" "$(jf '[r["stopsAtMr"] for r in d["records"]]')" '[true, true]'
check "carried validation: several repos: carriedCheck reads only the lines of the record's own name" "$(cc sha 0)/$(rec carriedCheck 1)" aaaaaaa/null
SR_BODY="$SR_BODY
- shop: Carried validation: aaaaaaa passed: 1, not rerun: none"
srnote
op ship
check "carried validation: several repos: a prefixed Carried fix and a later prefixed passed line lift the cap on every record" \
  "$(jf '[r["stopsAtMrReasons"] for r in d["records"]]')" '[[], []]'
SR_BODY="$SR_BASE_BODY
- Finding for the PR: ${PFX1}src/a.py: Null widget [important, score 0.7, final 0.7]: crashes on null
- shop: Carried fix: aaaaaaa for src/a.py: Null widget
- shop: Carried validation: aaaaaaa failed: 2, not rerun: none
- Validation step accepted: 2 (the host was down)"
srnote
op ship
check "carried validation: several repos: a prefixed failed line and the user's accepted line lift the cap on every record" \
  "$(jf '[r["stopsAtMrReasons"] for r in d["records"]]')" '[[], []]'
SR_BODY="$SR_BASE_BODY
- Finding for the PR: ${PFX1}src/a.py: Null widget [important, score 0.7, final 0.7]: crashes on null
- other: Carried fix: aaaaaaa for src/a.py: Null widget"
srnote
op ship
check "carried validation: several repos: a Carried fix line under an unknown name matches no key and keeps the cap" \
  "$(jf '[r["stopsAtMr"] for r in d["records"]]')" '[true, true]'
PFX2="${SR_WT2#"$SR_PROJECTS"/}/"
SR_BODY="$SR_BASE_BODY
- Finding for the PR: ${PFX1}src/a.py: Null widget [important, score 0.7, final 0.7]: crashes on null
- shop: Carried fix: aaaaaaa for src/a.py: Null widget
- shop: Carried validation: aaaaaaa failed: 2, not rerun: none
- Finding for the PR: ${PFX1}src/a.py: Carried validation failed on aaaaaaa [validation, score 1, final 1]: steps 2: the suite failed
- Finding for the PR: ${PFX2}src/b.py: Other widget [important, score 0.7, final 0.7]: breaks
- payments: Carried fix: ccccccc for src/b.py: Other widget
- payments: Carried validation: ccccccc failed: 1, not rerun: none"
srnote
op ship
check "carried validation: several repos: one repo's failure-fix finding leaves another repo's fixOwed true" "$(cc fixOwed 0)/$(cc fixOwed 1)" false/true
mdx nested
SR_BODY="- shop: Carried fix: aaaaaaa for src/a.py: Null widget"
srnote
op ship
check "carried validation: a note with modules and an unsettled carried fix lists both reasons" "$(rec stopsAtMrReasons 1)" '["modules", "carried-validation"]'

# form:
mk
op ship --bogus
check "form: an unknown flag gives USAGE" "$OC/$CODE" USAGE/2
op ship
check "form: the JSON record holds every field" "$(jf 'sorted(set(["name", "result", "root", "main", "worktree", "branch", "head", "host", "repoHeader", "remotePath", "defaultBranch", "baseBranch", "reviewer", "reviewComment", "reviewBot", "reviewStatuses", "noCiConfig", "noPostMergeCi", "ciScripts", "template", "templateText", "tagTrigger", "startAt", "mr", "mergedSha", "tagName", "recordedSha", "merged", "stopsAtMr", "paths", "dropped", "stopsAtMrReasons", "carriedCheck", "recordCommits", "publicText"]) - set(d["records"][0]))')" '[]'
check "form: the JSON top level holds every field" "$(jf 'sorted(set(["outcome", "exit", "detail", "records", "planName", "several", "repoName", "repoRoot", "flowOutcome"]) - set(d))')" '[]'
check "form: the record's head is a full sha" "$(jf 'len(d["records"][0]["head"]) == 40')" true
FMT=text
op ship
FMT=json
check "form: the text form prints the status line and one tab-separated line per record" \
  "$(printf '%s\n' "$OUT" | awk -F '\t' 'NR == 1 { s = $1 } NR == 2 { n = NF } END { print s, n, NR }')" "OPENED 1 repo opened 35 2"
outcomes="$(python3 -I "$OPEN" --outcomes)"
check "form: every --outcomes line reads open <CODE> <exit>" "$(printf '%s\n' "$outcomes" | grep -cvE '^open [A-Z_]+ [0-9]+$')" 0
check "form: --outcomes lists every code" "$(printf '%s\n' "$outcomes" | wc -l | tr -d ' ')" 26
has "form: --outcomes lists SUMMARY_DIFFERS" "$outcomes" "open SUMMARY_DIFFERS 34"
lacks "form: --outcomes lists no SUMMARY_UNKNOWN" "$outcomes" "SUMMARY_UNKNOWN"
lacks "form: --outcomes lists no FACT_MISMATCH" "$outcomes" "FACT_MISMATCH"
has "form: --outcomes lists HELD_OPEN" "$outcomes" "open HELD_OPEN 33"
echo '[]' > "$F/pr/$(printf '%s' "$BR" | tr '/' '_')"
ex ENV "form: a gh stub printing a JSON list gives ENV" ship
lacks "form: that ENV prints no traceback" "$(cat "$T/err")" Traceback
if command -v python3.8 >/dev/null 2>&1; then
  check "form: --outcomes runs on python3.8" "$(python3.8 -I "$OPEN" --outcomes | head -1)" "open OPENED 0"
  check "form: open on python3.8 prints ENV_OLD" "$(python3.8 -I "$OPEN" open --note "$NOTE" --ask ship | cut -d' ' -f1)" ENV_OLD
else
  skip "form: --outcomes on python3.8" "no python3.8"
  skip "form: open on python3.8" "no python3.8"
fi

# read-only: the log of every opening call in this suite, held to the read lists.
counts="$(python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("observe", sys.argv[1])
m = importlib.util.module_from_spec(s)
s.loader.exec_module(m)
n = {"marked": 0, "marked_bad": 0, "state_git": 0, "state_git_bad": 0, "host_unmarked": 0}
for line in open(sys.argv[2], encoding="utf-8"):
    marker, tool, *args = line.rstrip("\n").split("\t")
    args = tuple(args)
    if marker == "opening":
        n["marked"] += 1
        if tool == "git":
            if args[:1] != ("-C",) or args[2:2 + len(m.GIT_OPTS)] != m.GIT_OPTS:
                n["marked_bad"] += 1
                continue
            args = args[2 + len(m.GIT_OPTS):]
        n["marked_bad"] += not m.allowed(tool, args)
    elif tool == "git":
        n["state_git"] += 1
        n["state_git_bad"] += not m.allowed("git", args, m.STATE_GIT_READS)
    else:
        n["host_unmarked"] += 1
print(" ".join("%s=%d" % kv for kv in n.items()))' "$OBSERVE" "$LOG")"
lacks "read-only: the log holds marked opening calls" "$counts" "marked=0 "
has "read-only: every marked git, gh and glab call matches READS" "$counts" "marked_bad=0"
lacks "read-only: the log holds the state child's git calls" "$counts" "state_git=0 "
has "read-only: every unmarked git call matches STATE_GIT_READS" "$counts" "state_git_bad=0"
has "read-only: no gh or glab call is unmarked" "$counts" "host_unmarked=0"

suite_end

