#!/usr/bin/env bash
# Hermetic suite for the execute-flow section 2a, 2b and 11b command forms and the ship-runner commit stage's staged-removal read.
# Each command is kept as the template text the skill or the runner writes, checked verbatim against its source, filled with fixture
# values and run on fixture repos under mktemp -d. The worktree commands are the run: lines worktree-fact.py ready --repo prints for a
# several-repos note, run in order. Needs git, jq and python3. No network.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SKILL="$HERE/../../../skills/execute-flow/SKILL.md"
SHIP="$HERE/../../../skills/ship-flow/SKILL.md"
GUIDE="$HERE/../../../skills/plan-guide/SKILL.md"
CAP="$HERE/../../slice-capture.py"
WF="$HERE/../../worktree-fact.py"
RUNNER="$HERE/../../../workflows/ship-runner.js"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

T="$(cd "$(mktemp -d -t several.XXXXXX)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
printf '[user]\n\temail = t@t.invalid\n\tname = t\n[commit]\n\tgpgsign = false\n[init]\n\tdefaultBranch = main\n' > "$T/gitconfig"
export GIT_CONFIG_GLOBAL="$T/gitconfig" GIT_CONFIG_NOSYSTEM=1 GIT_CEILING_DIRECTORIES="$T" TOOLKIT_STATE_DIR="$T/state"

# fill: a template, then '<token>=value' pairs, replaced in order.
fill() { python3 -c 'import sys
s = sys.argv[1]
for a in sys.argv[2:]:
    k, v = a.split("=", 1)
    s = s.replace(k, v)
sys.stdout.write(s)' "$@"; }
# runin: run a filled command in a directory, keeping stdout in OUT and the exit code in RC.
runin() { OUT="$(cd "$1" && bash -c "$2" 2>"$T/err")"; RC=$?; }
# rnote <file> <plan> <branch> <repo> <repo> [<frontmatter line>...]: a several-repos note on the two repos with the extra lines.
rnote() {
  local f=$1 plan=$2 branch=$3 a=$4 b=$5
  shift 5
  {
    printf -- '---\nplan: %s\nrepo: %s\nstatus: in-progress\nbranch: %s\n' "$plan" "$a" "$branch"
    [ $# -eq 0 ] || printf '%s\n' "$@"
    printf 'repos:\n  - repo: %s\n  - repo: %s\n---\n# Plan: %s\n' "$a" "$b" "$plan"
  } > "$f"
}
# ready_lines <projects root> <note> <repo>: worktree-fact.py ready --for lead --repo, keeping its lines in READY and its exit in RC.
ready_lines() { READY="$(python3 -I "$WF" ready --for lead --note "$2" --cwd "$1" --repo "$3" 2>"$T/err")"; RC=$?; }
# ready_run: ready_lines, then each run: line it printed, in order, from the projects root. A failed line stops the rest with RC set.
ready_run() {
  local l
  ready_lines "$@"
  [ "$RC" -eq 0 ] || return 0
  while IFS= read -r l; do
    runin "$1" "$l"
    [ "$RC" -eq 0 ] || return 0
  done < <(printf '%s\n' "$READY" | sed -n 's/^run: //p')
}

T_ROOT='git rev-parse --path-format=absolute --git-common-dir'
T_GITDIR="test -d '<projects root>/<repo>/.git'"
IFS= read -r T_LOCK <<'EOF'
jq -r --arg p '<name>' '[.packages[]?, ."packages-dev"[]?] | map(select(.name == $p)) | .[0].source.url // empty' '<cr>composer.lock'
EOF
T_ORIGIN='git remote get-url origin'
T_RULES="find CLAUDE.md AGENTS.md .claude/rules -name '*.md'"
T_HOOKS="jq -c '.hooks // {}'"
T_HEAD='git symbolic-ref --short refs/remotes/origin/HEAD'
T_WRM="git worktree remove '<worktree>'"
IFS= read -r T_BRD <<'EOF'
if ! wt=$(git worktree list --porcelain) || ! gd=$(git rev-parse --git-common-dir) || ! rb=$(find "$gd" -maxdepth 4 -path '*/rebase-*/head-name' -exec cat {} +); then echo 'cleanup guard: the worktree list or the rebase state could not be read'; false; elif grep -qxF 'branch refs/heads/<branch>' <<<"$wt"; then echo 'cleanup guard: <branch> is still checked out'; false; elif grep -qxF 'refs/heads/<branch>' <<<"$rb"; then echo 'cleanup guard: <branch> is being rebased'; false; else git update-ref --no-deref -d 'refs/heads/<branch>' <head sha>; fi
EOF
T_ORDER="runs them in this order, one at a time"
T_BRSHA="git rev-parse 'refs/heads/<branch>'"
T_ANC="git merge-base --is-ancestor <branch sha> <merged sha>"
T_BRC="git config --remove-section 'branch.<branch>'"
T_NOHEAD="hand no local branch delete and no config remove"
T_RDEL="git push --force-with-lease='refs/heads/<branch>:<head sha>' origin --delete '<branch>'"
T_LIST='git worktree list --porcelain'
T_PROBE="cd '<project wt>' && printf '%s\n' '<payload>' | CLAUDE_PROJECT_DIR='<main>' sh -c '<hook command>'"
T_PAYLOAD='{"hook_event_name":"PreToolUse","tool_name":"Edit","tool_input":{"file_path":"<m>/composer.json"}}'
T_MFETCH_BRANCH="git fetch origin '<branch>'"
T_MSWITCH="git switch '<branch>'"
T_MFETCH_BASE="git fetch origin '<base>'"
T_MNEW="git switch --no-track -c '<branch>' 'origin/<base>'"
T_MSETBR="git remote set-branches --add origin '<b>'"
T_STATUS="git -c core.quotePath=false status --porcelain -uall -- ':(exclude,top).claude/worktrees/' ':(exclude,top)<path>/'"
T_REMOVED='git -c core.quotePath=false diff --cached --no-renames --name-only --diff-filter=D'

missing=""
for t in "$T_ROOT" "$T_GITDIR" "$T_LOCK" "$T_ORIGIN" "$T_RULES" "$T_HOOKS" "$T_HEAD" \
  "$T_PROBE" "$T_PAYLOAD" "$T_MFETCH_BRANCH" "$T_MSWITCH" "$T_MFETCH_BASE" "$T_MNEW" "$T_MSETBR" "$T_STATUS"; do
  grep -qF -- "$t" "$SKILL" || missing="$missing [$t]"
done
for t in "$T_WRM" "$T_BRD" "$T_BRC" "$T_NOHEAD" "$T_ORDER" "$T_RDEL"; do  # ship-flow section 9 cleanup commands
  grep -qF -- "$t" "$SHIP" || missing="$missing [$t]"
done
for t in "$T_BRSHA" "$T_ANC"; do  # plan-guide Closing step item 3 head read on a note with no PR or MR
  grep -qF -- "$t" "$GUIDE" || missing="$missing [$t]"
done
grep -qF -- "$T_REMOVED first," "$RUNNER" || missing="$missing [$T_REMOVED]"
[ -z "$missing" ] && ok "every template the suite runs appears verbatim in execute-flow and ship-flow SKILL.md and ship-runner.js" || no "templates missing from their source:$missing"

# origin: seed a work tree with the files a function writes there, commit on main, and keep a bare copy.
origin() {
  local s="$T/seed/$1"; mkdir -p "$s"; git -C "$s" init -q
  "seed_$1" "$s"
  git -C "$s" add -A; git -C "$s" commit -qm c1 --no-verify
  git clone -q --bare "$s" "$T/origins/$1.git"
}
seed_plain() { printf 'one\n' > "$1/README"; }
seed_ship() { seed_plain "$1"; }
seed_tax() { seed_plain "$1"; }
seed_pay() { seed_plain "$1"; }
seed_dev() { seed_plain "$1"; }
seed_beta() { printf 'Beta rules.\n' > "$1/CLAUDE.md"; }
seed_alpha() {
  printf '/vendor/\n' > "$1/.gitignore"
  printf '{"packages":[{"name":"acme/module-ship","source":{"type":"git","url":"%s"}}],"packages-dev":[]}\n' "$T/origins/ship.git" > "$1/composer.lock"
  printf 'Alpha rules.\nSeveral-repos hooks: fixture\nModule checkout path: mods/<repo>\n' > "$1/CLAUDE.md"
  mkdir -p "$1/.claude/rules" "$1/.claude/hooks"
  printf 'Fixture rule.\n' > "$1/.claude/rules/10-fixture.md"
  cat > "$1/.claude/hooks/guard.sh" <<'EOF'
p="$(jq -r '.tool_input.file_path // empty')"
case "$p" in */vendor/*) echo "guard: vendor edit refused" >&2; exit 2;; esac
exit 0
EOF
  printf '%s\n' '{"hooks":{"PreToolUse":[{"matcher":"Edit|Write","hooks":[{"type":"command","command":"sh \"$CLAUDE_PROJECT_DIR/.claude/hooks/guard.sh\""}]}]}}' > "$1/.claude/settings.json"
}
seed_solo() { seed_plain "$1"; }
for o in ship pay tax dev alpha beta solo; do origin "$o"; done
git -C "$T/seed/solo" switch -q -c feat/only-origin
printf 'origin only\n' >> "$T/seed/solo/README"; git -C "$T/seed/solo" commit -qam c2 --no-verify
git -C "$T/seed/pay" switch -q -c feat/fixture-plan
printf 'branch\n' >> "$T/seed/pay/README"; git -C "$T/seed/pay" commit -qam c2 --no-verify
git -C "$T/seed/pay" push -q "$T/origins/pay.git" feat/fixture-plan

R="$T/root"; mkdir -p "$R/mods"
git clone -q "$T/origins/alpha.git" "$R/alpha"
git clone -q "$T/origins/beta.git" "$R/beta"
git clone -q "$T/origins/ship.git" "$R/mods/ship"
PLAN=fixture-plan; BRANCH=feat/fixture-plan

runin "$R" "$T_ROOT"
[ "$RC" -ne 0 ] && ok "the projects root check exits non-zero in a projects root that is no repo" || no "projects root check in root (rc=$RC): $OUT"

runin "$R/alpha" "$T_ROOT"
[ "$RC" -eq 0 ] && ok "the projects root check exits 0 inside a checkout" || no "projects root check in alpha (rc=$RC): $(cat "$T/err")"

runin "$R" "$(fill "$T_GITDIR" "<projects root>=$R" "<repo>=gamma")"
[ "$RC" -ne 0 ] && ok "the .git check fails for a repo the projects root does not hold" || no ".git check for gamma (rc=$RC)"

runin "$R/alpha" "$(fill "$T_LOCK" "<name>=acme/module-ship" "<cr>=")"
[ "$OUT" = "$T/origins/ship.git" ] && ok "the lock read prints the module's source url" || no "lock read (rc=$RC): $OUT $(cat "$T/err")"

runin "$R/mods/ship" "$T_ORIGIN"
[ "$OUT" = "$T/origins/ship.git" ] && ok "the external checkout's origin url equals the lock's source url" || no "origin url: $OUT"

runin "$R/alpha" "$T_RULES"
[ "$(printf '%s\n' "$OUT" | sort)" = "$(printf '%s\n' .claude/rules/10-fixture.md CLAUDE.md)" ] \
  && ok "the rules read lists CLAUDE.md and the rules file with no AGENTS.md" || no "alpha rules: $OUT"

runin "$R/beta" "$T_RULES"
[ "$OUT" = "CLAUDE.md" ] && ok "the rules read in a repo with no rules folder lists only CLAUDE.md" || no "beta rules: $OUT"

runin "$R/alpha" "$T_HOOKS '.claude/settings.json'"
HOOKS="$OUT"
printf '%s' "$HOOKS" | jq -e 'has("PreToolUse")' >/dev/null 2>&1 && ok "the hooks read prints an object with a PreToolUse entry" || no "hooks read (rc=$RC): $HOOKS"

# worktree <repo or package> <main under R>: run the cut case lines ready prints and print the branch line of the new worktree's entry.
rnote "$T/plan-fixture.md" "$PLAN" "$BRANCH" alpha beta modules: '  - name: acme/module-ship' '    path: vendor/acme/module-ship'
worktree() {
  ready_run "$R" "$T/plan-fixture.md" "$1"
  runin "$R/$2" "$T_LIST"
  printf '%s\n' "$OUT" | awk -v w="$R/$2/.claude/worktrees/$PLAN" '$0 == "worktree " w {f=1; next} /^worktree /{f=0} f && /^branch /{print $2}'
}
for pair in alpha:alpha beta:beta acme/module-ship:mods/ship; do
  got="$(worktree "${pair%%:*}" "${pair#*:}")"
  [ "$got" = "refs/heads/$BRANCH" ] && ok "the run: lines of ready --repo ${pair%%:*} give ${pair#*:} a $PLAN worktree on refs/heads/$BRANCH" \
    || no "${pair#*:} worktree branch: $got $(cat "$T/err")"
done

AW="$R/alpha/.claude/worktrees/$PLAN"
PAY="$AW/vendor/acme/module-pay"; TAX="$AW/vendor/acme/module-tax"
git clone -q "$T/origins/pay.git" "$PAY"
git clone -q "$T/origins/tax.git" "$TAX"
HOOK_CMD="$(printf '%s' "$HOOKS" | jq -r '.PreToolUse[0].hooks[0].command')"

probe() { runin "$AW" "$(fill "$T_PROBE" "<payload>=$(fill "$T_PAYLOAD" "<m>=$1")" "<project wt>=$AW" "<main>=$R/alpha" "<hook command>=$HOOK_CMD")"; }
probe "$PAY"
[ "$RC" -eq 2 ] && ok "the edit probe exits 2 for a module path under vendor/" || no "probe under vendor/ (rc=$RC): $(cat "$T/err")"

probe "$AW/src"
[ "$RC" -eq 0 ] && ok "the edit probe exits 0 for a path outside vendor/" || no "probe outside vendor/ (rc=$RC): $(cat "$T/err")"

runin "$TAX" "$(fill "$T_MFETCH_BASE" "<base>=main")"
runin "$TAX" "$(fill "$T_MNEW" "<branch>=$BRANCH" "<base>=main")"
{ [ "$(git -C "$TAX" branch --show-current)" = "$BRANCH" ] && [ "$(git -C "$TAX" rev-parse HEAD)" = "$(git --git-dir="$T/origins/tax.git" rev-parse main)" ]; } \
  && ok "the new-branch module commands put module-tax on $BRANCH at origin's default branch" || no "module-tax branch (rc=$RC): $(cat "$T/err")"

runin "$PAY" "$(fill "$T_MFETCH_BRANCH" "<branch>=$BRANCH")"
runin "$PAY" "$(fill "$T_MSWITCH" "<branch>=$BRANCH")"
{ [ "$(git -C "$PAY" branch --show-current)" = "$BRANCH" ] && [ "$(git -C "$PAY" rev-parse HEAD)" = "$(git --git-dir="$T/origins/pay.git" rev-parse "$BRANCH")" ]; } \
  && ok "the existing-branch module commands put module-pay on the branch origin holds" || no "module-pay branch (rc=$RC): $(cat "$T/err")"

# A single-branch module clone needs the set-branches line before each fetch, and a full clone does not.
SB="$T/single"; mkdir -p "$SB"
git clone -q --single-branch --branch main "$T/origins/pay.git" "$SB/pay"
runin "$SB/pay" "$(fill "$T_MSETBR" "<b>=$BRANCH")"
runin "$SB/pay" "$(fill "$T_MFETCH_BRANCH" "<branch>=$BRANCH")"
runin "$SB/pay" "$(fill "$T_MSWITCH" "<branch>=$BRANCH")"
{ [ "$RC" -eq 0 ] && [ "$(git -C "$SB/pay" branch --show-current)" = "$BRANCH" ] && [ "$(git -C "$SB/pay" rev-parse HEAD)" = "$(git --git-dir="$T/origins/pay.git" rev-parse "$BRANCH")" ]; } \
  && ok "the set-branches, fetch and switch module commands put a single-branch module clone on the branch origin holds" || no "single-branch module branch (rc=$RC): $(cat "$T/err")"
git -C "$T/origins/tax.git" branch release main
git clone -q --single-branch --branch main "$T/origins/tax.git" "$SB/tax"
runin "$SB/tax" "$(fill "$T_MSETBR" "<b>=release")"
runin "$SB/tax" "$(fill "$T_MFETCH_BASE" "<base>=release")"
runin "$SB/tax" "$(fill "$T_MNEW" "<branch>=$BRANCH" "<base>=release")"
{ [ "$RC" -eq 0 ] && [ "$(git -C "$SB/tax" branch --show-current)" = "$BRANCH" ] && [ "$(git -C "$SB/tax" rev-parse HEAD)" = "$(git --git-dir="$T/origins/tax.git" rev-parse release)" ]; } \
  && ok "the set-branches, fetch and new-branch module commands cut a single-branch module clone from the base tip" || no "single-branch module cut (rc=$RC): $(cat "$T/err")"
git clone -q "$T/origins/pay.git" "$SB/full"
runin "$SB/full" "$(fill "$T_MFETCH_BRANCH" "<branch>=$BRANCH")"
runin "$SB/full" "$(fill "$T_MSWITCH" "<branch>=$BRANCH")"
{ [ "$RC" -eq 0 ] && [ "$(git -C "$SB/full" branch --show-current)" = "$BRANCH" ]; } \
  && ok "a full module clone reaches the branch with no set-branches line" || no "full module clone branch (rc=$RC): $(cat "$T/err")"

printf 'alpha-new\n' > "$AW/a.txt"
printf 'pay-change\n' >> "$PAY/README"
printf 'tax-change\n' >> "$TAX/README"
printf 'beta-new\n' > "$R/beta/.claude/worktrees/$PLAN/b.txt"
printf 'ship-new\n' > "$R/mods/ship/.claude/worktrees/$PLAN/s.txt"

runin "$AW" "$(fill "$T_STATUS" "<path>=vendor/acme/module-pay") ':(exclude,top)vendor/acme/module-tax/'"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "?? a.txt" ]; } && ok "the nested-module status read lists no path under either module" || no "status read (rc=$RC): $OUT $(cat "$T/err")"

OUT="$(python3 "$CAP" --scratch "$T/scratch" --base HEAD --root "$R" --repo "$AW" --repo "$PAY" --repo "$TAX" \
  --repo "$R/beta/.claude/worktrees/$PLAN" --repo "$R/mods/ship/.claude/worktrees/$PLAN" 2>"$T/err")"
WANT="['alpha/.claude/worktrees/$PLAN/a.txt', 'alpha/.claude/worktrees/$PLAN/vendor/acme/module-pay/README', 'alpha/.claude/worktrees/$PLAN/vendor/acme/module-tax/README', 'beta/.claude/worktrees/$PLAN/b.txt', 'mods/ship/.claude/worktrees/$PLAN/s.txt']"
[ "$(python3 -c 'import json,sys; print(sorted(json.loads(sys.argv[1])["paths"]))' "$OUT" 2>/dev/null)" = "$WANT" ] \
  && ok "the five-root capture lists each edited path once under its own root's prefix" || no "five-root capture: $OUT $(cat "$T/err")"

# a base branch other than the origin default: origin HEAD is main, develop is one commit ahead.
git -C "$T/seed/dev" switch -q -c develop
printf 'dev\n' >> "$T/seed/dev/README"; git -C "$T/seed/dev" commit -qam c2 --no-verify
git -C "$T/seed/dev" push -q "$T/origins/dev.git" develop
git clone -q "$T/origins/dev.git" "$R/dev"
DEV="$R/dev"
runin "$DEV" "$T_HEAD"
[ "$OUT" = "origin/main" ] && ok "the fixture origin's default branch is main" || no "dev origin head: $OUT"
rnote "$T/plan-based.md" based "" dev beta 'base_branch: develop'
ready_run "$R" "$T/plan-based.md" dev
BW="$DEV/.claude/worktrees/based"
{ [ -n "$(git -C "$BW" rev-parse HEAD)" ] && [ "$(git -C "$BW" rev-parse HEAD)" = "$(git -C "$DEV" rev-parse origin/develop)" ]; } \
  && ok "the run: lines for a named base branch cut the worktree at origin/develop" || no "base worktree head (rc=$RC): $READY $(cat "$T/err")"
git -C "$BW" merge-base --is-ancestor origin/develop HEAD \
  && ok "origin/develop is an ancestor of the base-branch worktree's HEAD" || no "develop ancestor check failed in base worktree"
rnote "$T/plan-host.md" host "" dev beta
ready_run "$R" "$T/plan-host.md" dev
git -C "$DEV/.claude/worktrees/host" merge-base --is-ancestor origin/develop HEAD
[ "$?" -eq 1 ] && ok "a worktree cut from origin/main fails the origin/develop ancestor check" || no "host-default worktree passed the develop ancestor check"

# no command block in sections 2a and 2b may still cut from origin/<default>.
[ "$(awk '/^## 2a\. /{f=1} /^## 3\. /{f=0} f' "$SKILL" | grep -cF "origin/<default>'")" -eq 0 ] \
  && ok "sections 2a and 2b name no origin/<default> start point" || no "origin/<default> start point left in section 2a or 2b"

# Section 11b. Every command is the template text the skill writes, checked verbatim, then filled and run on fixtures.
S11B="$(awk '/^## 11b\. /{f=1} /^## Boundary/{f=0} f' "$SKILL")"
T_IFETCH="cd '<ic>' && git fetch '<wc>' '<module branch>'"
T_ISWITCH="cd '<ic>' && git switch --detach '<module tip>'"
T_IRESTORE_DET="cd '<ic>' && git switch --detach '<sha>'"
T_IRESTORE_BR="cd '<ic>' && git switch '<branch>'"
T_ANC1="git merge-base --is-ancestor '<ic sha>' HEAD"
T_ANC2="git merge-base --is-ancestor '<open base>' '<ic sha>'"
T_SYNC='Seat run module sync: <command>'
T_RESTORE_LINE='Seat run module restore: <command>'
T_RESTORE_CMD="cd '<main>' && <filled restore command>"
T_SEAT_DETACH="cd '<worktree>' && git switch --detach"
T_SEAT_SWITCH="cd '<main>' && git switch '<branch>'"
T_SEAT_RESTORE="cd '<main>' && git switch '<restore point>'"
T_SEAT_WTHEAD="cd '<worktree>' && git rev-parse HEAD"
T_SEAT_REATTACH="cd '<worktree>' && git switch '<branch>'"
IFS= read -r T_LOCKCMP <<'EOF'
jq -rn --argjson m '<modules>' --slurpfile r <(git show '<restore point>:<lock>') --slurpfile b <(git show '<branch>:<lock>') 'def pk: [.packages[]?, ."packages-dev"[]?] | map({key: .name, value: .}) | from_entries; def top: del(.packages, ."packages-dev", ."content-hash", ._readme) | ."stability-flags" |= ((. // {}) | with_entries(select(.key | IN($m[]) | not))); if ($r | length) == 0 or ($b | length) == 0 then "(lock missing)" else ($r[0] | pk) as $p | ($b[0] | pk) as $q | ([$p, $q | keys[]] | unique | map(select(. as $n | $p[$n] != $q[$n] and ($n | IN($m[]) | not)))) + (if ($r[0] | top) != ($b[0] | top) then ["(lock fields)"] else [] end) | .[] end'
EOF
missing=""
for t in "$T_IFETCH" "$T_ISWITCH" "$T_IRESTORE_DET" "$T_IRESTORE_BR" "$T_ANC1" "$T_ANC2" "$T_SYNC" "$T_RESTORE_LINE" "$T_RESTORE_CMD" "$T_LOCKCMP"; do
  grep -qF -- "$t" <<<"$S11B" || missing="$missing [$t]"
done
for t in "$T_SEAT_DETACH" "$T_SEAT_SWITCH" "$T_SEAT_RESTORE" "$T_SEAT_WTHEAD" "$T_SEAT_REATTACH"; do  # section 11 text, which section 11b reuses
  grep -qF -- "$t" "$SKILL" || missing="$missing [$t]"
done
[ -z "$missing" ] && ok "every section 11b template appears verbatim in execute-flow SKILL.md section 11b" || no "section 11b templates missing:$missing"

for t in 'A value that holds a single quote stops' 'either `ls-files` read prints a path' 'Seat run module restored: <ic sha> (by hand)'; do
  grep -qF -- "$t" <<<"$S11B" && ok "section 11b names: $t" || no "section 11b lacks: $t"
done

M="$T/mod"; mkdir -p "$M"; MB=plan/pay
git init -q "$M/seed"
printf 'v0\n' > "$M/seed/file.txt"; git -C "$M/seed" add -A; git -C "$M/seed" commit -qm older --no-verify; git -C "$M/seed" tag v0.9
printf 'v1\n' > "$M/seed/file.txt"; git -C "$M/seed" commit -qam release --no-verify; git -C "$M/seed" tag v1.0
git -C "$M/seed" switch -q -c "$MB"; printf 'plan\n' > "$M/seed/file.txt"; git -C "$M/seed" commit -qam plan --no-verify
WC="$M/wc"; IC="$M/project/vendor/acme/module-payments"
git clone -q "$M/seed" "$WC"; mkdir -p "$M/project/vendor/acme"; git clone -q "$M/seed" "$IC"; git -C "$IC" switch -q --detach v1.0; git -C "$IC" branch -q -D "$MB"
TIP="$(git -C "$WC" rev-parse HEAD)"; TAGSHA="$(git -C "$IC" rev-parse HEAD)"
mswitch() {
  runin "$M" "$(fill "$T_IFETCH" "<ic>=$IC" "<wc>=$WC" "<module branch>=$MB")"
  runin "$M" "$(fill "$T_ISWITCH" "<ic>=$IC" "<module tip>=$TIP")"
}

mswitch
{ [ "$(git -C "$IC" rev-parse HEAD)" = "$TIP" ] && [ -z "$(git -C "$IC" branch --show-current)" ]; } \
  && ok "the module switch puts the installed copy on the working checkout's tip, detached" || no "module switch (rc=$RC): $(cat "$T/err")"
git -C "$IC" show-ref --verify --quiet "refs/heads/$MB"
[ "$?" -ne 0 ] && ok "the module switch creates no local branch in the installed copy" || no "a local branch $MB exists in the installed copy"

printf 'uncommitted\n' >> "$WC/file.txt"; mswitch
! grep -q uncommitted "$IC/file.txt" && ok "an uncommitted change in the working checkout does not reach the installed copy" || no "uncommitted change reached the installed copy"
git -C "$WC" checkout -q -- file.txt

runin "$M" "$(fill "$T_IRESTORE_DET" "<ic>=$IC" "<sha>=$TAGSHA")"
[ "$(git -C "$IC" rev-parse HEAD)" = "$TAGSHA" ] && ok "the detached restore puts the installed copy back on the tag commit" || no "detached restore (rc=$RC): $(cat "$T/err")"

git -C "$IC" switch -q -c ic/work "$TAGSHA"; mswitch
runin "$M" "$(fill "$T_IRESTORE_BR" "<ic>=$IC" "<branch>=ic/work")"
{ [ "$(git -C "$IC" branch --show-current)" = ic/work ] && [ "$(git -C "$IC" rev-parse HEAD)" = "$TAGSHA" ]; } \
  && ok "the branch restore puts the installed copy back on its branch at the recorded sha" || no "branch restore (rc=$RC): $(cat "$T/err")"

git -C "$IC" switch -q --detach v0.9; ICSHA="$(git -C "$IC" rev-parse HEAD)"
runin "$WC" "$(fill "$T_ANC1" "<ic sha>=$ICSHA")"; A1=$RC
runin "$WC" "$(fill "$T_ANC2" "<open base>=$TIP" "<ic sha>=$ICSHA")"; A2=$RC
{ [ "$A1" -eq 0 ] && [ "$A2" -ne 0 ]; } && ok "a copy on an older release passes the first ancestor check and fails the second, so it counts as moved by hand" || no "older release checks ($A1, $A2)"
git -C "$IC" switch -q --detach "$TIP"
runin "$WC" "$(fill "$T_ANC1" "<ic sha>=$TIP")"; A1=$RC
runin "$WC" "$(fill "$T_ANC2" "<open base>=$TIP" "<ic sha>=$TIP")"; A2=$RC
{ [ "$A1" -eq 0 ] && [ "$A2" -eq 0 ]; } && ok "a copy on the working checkout's HEAD passes both ancestor checks" || no "tip checks ($A1, $A2)"

DP="$M/dist/project"; DWC="$M/wc dir \$x"
mkdir -p "$DP/vendor/acme/module-payments" "$M/dist/lock-copy" "$DWC"
printf 'dist-original\n' > "$DP/vendor/acme/module-payments/file.txt"; printf 'dist-original\n' > "$M/dist/lock-copy/file.txt"
printf 'wc-change\n' > "$DWC/file.txt"; printf 'extra\n' > "$DWC/extra.txt"
SYNC_LINE='Seat run module sync: cp -R <source>/. <path>/'
RESTORE_LINE='Seat run module restore: cp -R ../lock-copy/. <path>/'
dfill() { fill "$1" "<source>='$DWC'" "<path>='vendor/acme/module-payments'" "<package>='acme/module-payments'"; }
runin "$M" "cd '$DP' && $(dfill "${SYNC_LINE#"${T_SYNC%<command>}"}")"
{ [ "$RC" -eq 0 ] && [ "$(cat "$DP/vendor/acme/module-payments/file.txt")" = wc-change ] && [ -e "$DP/vendor/acme/module-payments/extra.txt" ]; } \
  && ok "the filled sync command copies a working checkout whose path holds a space and a dollar into the vendor path" || no "dist sync (rc=$RC): $(cat "$T/err")"
runin "$M" "$(fill "$T_RESTORE_CMD" "<main>=$DP" "<filled restore command>=$(dfill "${RESTORE_LINE#"${T_RESTORE_LINE%<command>}"}")")"
{ [ "$RC" -eq 0 ] && [ "$(cat "$DP/vendor/acme/module-payments/file.txt")" = dist-original ]; } \
  && ok "the filled restore command puts the locked copy back" || no "dist restore (rc=$RC): $(cat "$T/err")"

seat_switch() { runin "$R" "$(fill "$T_SEAT_DETACH" "<worktree>=$R/$1/.claude/worktrees/$PLAN")"; runin "$R" "$(fill "$T_SEAT_SWITCH" "<main>=$R/$1" "<branch>=$BRANCH")"; }
seat_restore() {
  local wt="$R/$1/.claude/worktrees/$PLAN" sha
  sha="$(git -C "$wt" rev-parse HEAD)"
  runin "$R" "$(fill "$T_SEAT_RESTORE" "<main>=$R/$1" "<restore point>=main")"
  runin "$R" "$(fill "$T_SEAT_WTHEAD" "<worktree>=$wt")"
  [ "$OUT" = "$sha" ] && runin "$R" "$(fill "$T_SEAT_REATTACH" "<worktree>=$wt" "<branch>=$BRANCH")"
}
seat_switch alpha; seat_switch beta
{ [ "$(git -C "$R/alpha" branch --show-current)" = "$BRANCH" ] && [ "$(git -C "$R/beta" branch --show-current)" = "$BRANCH" ]; } \
  && ok "the switch template runs on two main checkouts in ship order and puts each on the plan branch" || no "seat switch: $(cat "$T/err")"
seat_restore beta; seat_restore alpha
GOT=""; for r in alpha beta; do GOT="$GOT $(git -C "$R/$r" branch --show-current):$(git -C "$R/$r" status --porcelain -- ':(exclude,top).claude/worktrees/' | wc -l | tr -d ' '):$(git -C "$R/$r/.claude/worktrees/$PLAN" branch --show-current)"; done
[ "$GOT" = " main:0:$BRANCH main:0:$BRANCH" ] && ok "the restore template in reverse order puts each main checkout back on its first branch, clean, with the worktree reattached" || no "seat restore:$GOT $(cat "$T/err")"

L="$M/lockrepo"; git init -q "$L"
lockjson() { printf '{"_readme":["x"],"content-hash":"%s","packages":[{"name":"acme/module-payments","version":"%s"},{"name":"acme/other","version":"%s"}],"packages-dev":[],"stability-flags":{"acme/module-payments":%s}}\n' "$3" "$1" "$2" "$4"; }
printf 'r\n' > "$L/README"; git -C "$L" add -A; git -C "$L" commit -qm c0 --no-verify; C0="$(git -C "$L" rev-parse HEAD)"
lockjson 1.0 1.0 h1 20 > "$L/composer.lock"; git -C "$L" add -A; git -C "$L" commit -qm c1 --no-verify; git -C "$L" branch -q base
git -C "$L" switch -q -c plan; lockjson 1.1 1.0 h2 0 > "$L/composer.lock"; git -C "$L" commit -qam c2 --no-verify
git -C "$L" switch -q -c plan2 base; lockjson 1.1 1.1 h2 0 > "$L/composer.lock"; git -C "$L" commit -qam c3 --no-verify
git -C "$L" switch -q -c plan3 base; lockjson 1.0 1.0 h1 20 | sed 's/"packages-dev"/"minimum-stability":"dev","packages-dev"/' > "$L/composer.lock"; git -C "$L" commit -qam c4 --no-verify
lockcmp() { runin "$L" "$(fill "$T_LOCKCMP" "<modules>=[\"acme/module-payments\"]" "<restore point>=$1" "<branch>=$2" "<lock>=composer.lock")"; }
lockcmp base plan
{ [ "$RC" -eq 0 ] && [ -z "$OUT" ]; } && ok "the lock comparison prints nothing when only the module entry, content-hash and the module's stability flag differ" || no "lock comparison, module only (rc=$RC): $OUT $(cat "$T/err")"
lockcmp base plan2
[ "$OUT" = "acme/other" ] && ok "the lock comparison names a second package that differs" || no "lock comparison, second package (rc=$RC): $OUT $(cat "$T/err")"
lockcmp base plan3
[ "$OUT" = "(lock fields)" ] && ok "the lock comparison prints (lock fields) when a top-level lock field other than the hash differs" || no "lock comparison, top-level field (rc=$RC): $OUT $(cat "$T/err")"
lockcmp "$C0" plan
[ "$OUT" = "(lock missing)" ] && ok "the lock comparison prints (lock missing) when one side has no lock" || no "lock comparison, missing (rc=$RC): $OUT $(cat "$T/err")"

printf 'seat\n' > "$R/alpha/seat.txt"
BASE_A="$(git -C "$R/alpha" rev-parse HEAD)"; BASE_P="$(git -C "$PAY" rev-parse 'HEAD~1')"
OUT="$(python3 "$CAP" --scratch "$T/scratch11b" --base HEAD --root "$R" --repo "$R/alpha" --repo "$PAY" --repo-base "$R/alpha=$BASE_A" --repo-base "$PAY=$BASE_P" 2>"$T/err")"
WANT="['alpha/.claude/worktrees/$PLAN/vendor/acme/module-pay/README', 'alpha/seat.txt']"
{ [ "$(python3 -c 'import json,sys; print(sorted(json.loads(sys.argv[1])["paths"]))' "$OUT" 2>/dev/null)" = "$WANT" ] \
  && [ "$(grep -c '^+++ b/alpha/.claude/worktrees/' "$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["diffPath"])' "$OUT")")" -eq 1 ]; } \
  && ok "a capture with one --repo-base per root lists a nested working checkout's files only under its own prefix" || no "seat capture: $OUT $(cat "$T/err")"

# The lead's worktree commands on a single repo with a bare origin: the cut case, the first case, a refused second checkout, and the closing cleanup.
git clone -q "$T/origins/solo.git" "$R/solo"
SOLO="$R/solo"; SW="$SOLO/.claude/worktrees"
ORIGIN_MAIN="$(git --git-dir="$T/origins/solo.git" rev-parse main)"
solo_state() { printf '%s:%s' "$(git -C "$SOLO" branch --show-current)" "$(git -C "$SOLO" status --porcelain -- ':(exclude,top).claude/worktrees/')"; }
SOLO_BEFORE="$(solo_state)"
rnote "$T/plan-cut.md" cut "" solo beta
ready_run "$R" "$T/plan-cut.md" solo
{ [ "$(git -C "$SW/cut" branch --show-current)" = worktree-cut ] && [ "$(git -C "$SW/cut" rev-parse HEAD)" = "$ORIGIN_MAIN" ]; } \
  && ok "the cut case puts the worktree on worktree-<name> at the origin default branch's sha" || no "cut worktree (rc=$RC): $READY $(cat "$T/err")"
git -C "$SOLO" rev-parse --verify -q refs/heads/worktree-cut >/dev/null 2>&1 \
  && ! git -C "$SOLO" rev-parse --abbrev-ref 'worktree-cut@{upstream}' >/dev/null 2>&1 \
  && ok "the cut case's new branch has no upstream" || no "the cut branch has an upstream"
[ "$SOLO_BEFORE" = "$(solo_state)" ] \
  && ok "the main checkout's branch and status are unchanged after the add" || no "main checkout changed after the add"

# The branch reaches origin after the clone, so only the fetch can give the clone its remote-tracking ref.
git -C "$T/seed/solo" push -q "$T/origins/solo.git" feat/only-origin
git -C "$SOLO" rev-parse --verify -q refs/remotes/origin/feat/only-origin >/dev/null 2>&1 && no "the clone already holds origin/feat/only-origin before the fetch" || ok "the clone holds no origin/feat/only-origin before the first case's fetch"
rnote "$T/plan-first.md" first feat/only-origin solo beta
ready_run "$R" "$T/plan-first.md" solo
{ [ "$(git -C "$SW/first" branch --show-current)" = feat/only-origin ] && [ "$(git -C "$SW/first" rev-parse HEAD)" = "$(git --git-dir="$T/origins/solo.git" rev-parse feat/only-origin)" ]; } \
  && ok "the first case puts a branch that exists only on origin in the worktree at the origin sha" || no "first-case worktree (rc=$RC): $READY $(cat "$T/err")"

rnote "$T/plan-twice.md" twice main solo beta
ready_lines "$R" "$T/plan-twice.md" solo
{ [ "$RC" -ne 0 ] && [ "${READY%% *}" = BRANCH_IN_MAIN ] && [ ! -e "$SW/twice" ]; } \
  && ok "ready for the branch the main checkout sits on refuses with BRANCH_IN_MAIN and creates no directory" || no "second checkout of main (rc=$RC): $READY"

printf 'cut work\n' > "$SW/cut/cut.txt"; git -C "$SW/cut" add -A; git -C "$SW/cut" commit -qm cut --no-verify
git -C "$SOLO" merge -q --ff-only worktree-cut
CUT_HEAD="$(git -C "$SOLO" rev-parse worktree-cut)"
# A branch pushed with -u carries a config section, which the handed config remove deletes.
git -C "$SOLO" config branch.worktree-cut.remote origin && git -C "$SOLO" config branch.worktree-cut.merge refs/heads/worktree-cut
runin "$SOLO" "$(fill "$T_ANC" "<branch sha>=$CUT_HEAD" "<merged sha>=$(git -C "$SOLO" rev-parse main)")"
[ "$RC" -eq 0 ] && ok "the ancestry check exits 0 for a branch whose tip the merged commit holds" || no "ancestry of a merged branch (rc=$RC)"
runin "$SOLO" "$(fill "$T_ANC" "<branch sha>=$(git -C "$SOLO" rev-parse feat/only-origin)" "<merged sha>=$(git -C "$SOLO" rev-parse main)")"
[ "$RC" -eq 1 ] && ok "the ancestry check exits 1 for a branch whose tip the merged commit does not hold" || no "ancestry of an unmerged branch (rc=$RC)"
AHEAD="$(git -C "$SOLO" commit-tree -p main -m ahead "main^{tree}")"
runin "$SOLO" "$(fill "$T_ANC" "<branch sha>=$AHEAD" "<merged sha>=$(git -C "$SOLO" rev-parse main)")"
[ "$RC" -eq 1 ] && ok "the ancestry check exits 1 for a branch tip one commit ahead of the merged commit" || no "ancestry of a branch ahead of the merge (rc=$RC)"
runin "$SOLO" "$(fill "$T_BRD" "<branch>=feat/only-origin" "<head sha>=$(git -C "$SOLO" rev-parse feat/only-origin)")"
{ [ "$RC" -ne 0 ] && [ "$OUT" = "cleanup guard: feat/only-origin is still checked out" ] && [ -n "$(git -C "$SOLO" branch --list feat/only-origin)" ]; } \
  && ok "the guarded ref delete refuses a branch checked out in a worktree and keeps it" || no "guard on a checked-out branch (rc=$RC): $OUT"
mkdir -p "$T/norepo"
runin "$T/norepo" "$(fill "$T_BRD" "<branch>=worktree-cut" "<head sha>=$CUT_HEAD")"
{ [ "$RC" -ne 0 ] && [ "$OUT" = "cleanup guard: the worktree list or the rebase state could not be read" ] && [ -n "$(git -C "$SOLO" branch --list worktree-cut)" ]; } \
  && ok "the guarded ref delete refuses when the worktree list or the rebase state cannot be read" || no "guard on a failed worktree list (rc=$RC): $OUT"
runin "$SOLO" "$(fill "$T_WRM" "<worktree>=$SW/cut")"; RM1=$RC
runin "$SOLO" "$(fill "$T_BRD" "<branch>=worktree-cut" "<head sha>=$(git -C "$SOLO" rev-parse main~1)")"
{ [ "$RC" -ne 0 ] && grep -qF "but expected $(git -C "$SOLO" rev-parse main~1)" "$T/err" && [ -n "$(git -C "$SOLO" branch --list worktree-cut)" ]; } \
  && ok "the handed ref delete with a sha the branch is not at exits non-zero, names the expected sha, and keeps the branch" || no "ref delete at a wrong sha (rc=$RC): $(cat "$T/err")"
runin "$SOLO" "$(fill "$T_BRD" "<branch>=worktree-cut" "<head sha>=$CUT_HEAD")"; RM2=$RC
runin "$SOLO" "$(fill "$T_BRC" "<branch>=worktree-cut")"; RM3=$RC
{ [ "$RM1" -eq 0 ] && [ "$RM2" -eq 0 ] && [ "$RM3" -eq 0 ] && [ ! -e "$SW/cut" ] && [ -z "$(git -C "$SOLO" branch --list worktree-cut)" ] && ! git -C "$SOLO" config --get-regexp '^branch\.worktree-cut\.' >/dev/null; } \
  && ok "the cleanup commands from the main checkout exit 0 and leave no worktree, no branch and no branch config once the commit is merged" || no "cleanup (rc=$RM1, $RM2, $RM3)"
git -C "$SOLO" branch sym-target main && git -C "$SOLO" symbolic-ref refs/heads/alias refs/heads/sym-target
runin "$SOLO" "$(fill "$T_BRD" "<branch>=alias" "<head sha>=$(git -C "$SOLO" rev-parse sym-target)")"
{ [ "$RC" -eq 0 ] && [ -n "$(git -C "$SOLO" branch --list sym-target)" ] && [ -z "$(git -C "$SOLO" for-each-ref refs/heads/alias)" ]; } \
  && ok "the guarded ref delete on a symbolic ref removes the symbolic ref and keeps the branch it points at" || no "symbolic ref delete (rc=$RC): $(cat "$T/err")"
runin "$SOLO" "$(fill "$T_BRC" "<branch>=worktree-cut")"
{ [ "$RC" -eq 128 ] && grep -qF "no such section" "$T/err"; } \
  && ok "the handed config remove on a branch with no config section exits 128 with no such section" || no "config remove with no section (rc=$RC): $(cat "$T/err")"

printf 'unsaved\n' > "$SW/first/unsaved.txt"
runin "$SOLO" "$(fill "$T_WRM" "<worktree>=$SW/first")"
{ [ "$RC" -ne 0 ] && [ -e "$SW/first/unsaved.txt" ]; } \
  && ok "git worktree remove on a worktree with an uncommitted file exits non-zero and keeps the file" || no "worktree remove over an uncommitted file (rc=$RC)"

# The base warning read on the shared fixture: shop's origin default is stale and develop is newer, payments' default is its newest branch.
. "$HERE/../lib/several-repos-fixture.sh"
mkdir -p "$T/sr"; several_repos_fixture "$T/sr" || no "the several-repos fixture did not build"
GIT_COMMITTER_DATE='2020-01-01T00:00:00' git -C "$SR_MAIN1" commit -q --allow-empty --no-verify -m stale && git -C "$SR_MAIN1" push -q origin main
git -C "$SR_MAIN1" switch -q -c develop && git -C "$SR_MAIN1" commit -q --allow-empty --no-verify -m fresh && git -C "$SR_MAIN1" push -q origin develop && git -C "$SR_MAIN1" switch -q main
git -C "$SR_MAIN1" fetch -q origin
rnote "$T/sr/plan-warn.md" warn "" "$SR_REPO1" "$SR_REPO2"
warn() { ready_lines "$SR_PROJECTS" "$T/sr/plan-warn.md" "$1"; WARN="$(printf '%s\n' "$READY" | sed -n 's/^warning: //p')"; }
warn "$SR_REPO1"
{ [ "$RC" -eq 0 ] && [[ "$WARN" == "cut from origin/main, whose tip is "*" years ago, while origin/develop is newer ("* ]]; } \
  && ok "the base warning names the stale default branch with its tip age and the newer origin branch" || no "base warning on a stale default (rc=$RC): $READY $(cat "$T/err")"
warn "$SR_REPO2"
{ [ "$RC" -eq 0 ] && [[ "$WARN" == "cut from origin/main, whose tip is "* ]] && [[ "$WARN" != *" is newer "* ]]; } \
  && ok "the base warning names no newer branch when the default branch is the newest" || no "base warning on a fresh default (rc=$RC): $READY $(cat "$T/err")"
git -C "$SR_MAIN2" push -q origin main:aaa && git -C "$SR_MAIN2" fetch -q origin
warn "$SR_REPO2"
{ [ "$RC" -eq 0 ] && [[ "$WARN" == "cut from origin/main, whose tip is "* ]] && [[ "$WARN" != *" is newer "* ]]; } \
  && ok "a branch at the default branch's commit that sorts first names no newer branch in the base warning" || no "base warning with a branch at the default's tip (rc=$RC): $READY $(cat "$T/err")"

# The handed remote delete names the sha it read, filled and run from each repo's own main checkout, each repo with its own bare origin.
rdel() { runin "$1" "$(fill "$T_RDEL" "<branch>=$2" "<head sha>=$3")"; }
lsr() { LS="$(git -C "$1" ls-remote --heads origin "$2" 2>"$T/lserr")"; LSRC=$?; }
for i in 1 2; do
  m="$SR_MAIN1"; w="$SR_WT1"; b="$SR_BRANCH1"
  [ "$i" -eq 2 ] && m="$SR_MAIN2" w="$SR_WT2" b="$SR_BRANCH2"
  git -C "$w" commit -q --allow-empty --no-verify -m plan && git -C "$w" push -q origin "$b"
  lsr "$m" "$b"; read_sha="${LS%%[[:space:]]*}"
  rdel "$m" "$b" "$read_sha"
  lsr "$m" "$b"
  { [ -n "$read_sha" ] && [ "$RC" -eq 0 ] && [ "$LSRC" -eq 0 ] && [ -z "$LS" ]; } \
    && ok "the handed remote delete from the ${m##*/} main checkout deletes an unchanged branch tip and ls-remote prints nothing" || no "remote delete of an unchanged tip in ${m##*/} (rc=$RC, ls-remote rc=$LSRC): $LS $(cat "$T/err")"
done
git -C "$SR_WT1" commit -q --allow-empty --no-verify -m first && git -C "$SR_WT1" push -q origin "$SR_BRANCH1"
lsr "$SR_MAIN1" "$SR_BRANCH1"; read_sha="${LS%%[[:space:]]*}"
git -C "$SR_WT1" commit -q --allow-empty --no-verify -m later && git -C "$SR_WT1" push -q origin "$SR_BRANCH1"
new_sha="$(git -C "$SR_WT1" rev-parse HEAD)"
rdel "$SR_MAIN1" "$SR_BRANCH1" "$read_sha"
lsr "$SR_MAIN1" "$SR_BRANCH1"
{ [ -n "$read_sha" ] && [ "$read_sha" != "$new_sha" ] && [ "$RC" -ne 0 ] && [ "${LS%%[[:space:]]*}" = "$new_sha" ]; } \
  && ok "the handed remote delete refuses a branch tip pushed after the read and the branch stays at the new sha" || no "remote delete of a moved tip (rc=$RC): $LS $(cat "$T/err")"
rdel "$SR_MAIN2" "$SR_BRANCH2" "$(git -C "$SR_WT2" rev-parse HEAD)"
{ [ "$RC" -ne 0 ] && grep -qF 'remote ref does not exist' "$T/err"; } \
  && ok "the handed remote delete of a branch already gone exits non-zero with remote ref does not exist" || no "remote delete of a gone branch (rc=$RC): $(cat "$T/err")"

# The commit stage's staged-removal read and existence tests, applied to the plan paths as the runner's brief says.
CS="$T/commitstage"; git init -q "$CS"
printf 'a\n' > "$CS/a.txt"; printf 'c\n' > "$CS/c.txt"; printf 's\n' > "$CS/sp ace.txt"; printf 'e\n' > "$CS/café.txt"
git -C "$CS" add -A && git -C "$CS" commit -qm base --no-verify
git -C "$CS" mv a.txt b.txt && git -C "$CS" rm -q c.txt && printf 'new c\n' > "$CS/c.txt" \
  && git -C "$CS" mv 'sp ace.txt' 'sp ace2.txt' && git -C "$CS" rm -q café.txt
runin "$CS" "$T_REMOVED"
{ [ "$RC" -eq 0 ] && [ "$(printf '%s\n' "$OUT" | LC_ALL=C sort | tr '\n' '|')" = "$(printf '%s\n' a.txt c.txt café.txt 'sp ace.txt' | LC_ALL=C sort | tr '\n' '|')" ]; } \
  && ok "the staged-removal read lists a git mv source, a removed then recreated path, a spaced name and a non-ASCII name unquoted" || no "staged-removal read (rc=$RC): $OUT $(cat "$T/err")"
keep=()
for p in a.txt b.txt c.txt 'sp ace.txt' 'sp ace2.txt' café.txt; do
  if grep -qxF -- "$p" <<<"$OUT" && ! (cd "$CS" && test -e "$p") && ! (cd "$CS" && test -L "$p"); then continue; fi
  keep+=("$p")
done
git -C "$CS" add -- "${keep[@]}" 2>"$T/err"; RC=$?
git -C "$CS" commit -qm slice --no-verify >/dev/null 2>&1
{ [ "$RC" -eq 0 ] && [ -z "$(git -C "$CS" status --porcelain -uall)" ] && [ "$(git -C "$CS" show HEAD:c.txt 2>/dev/null)" = 'new c' ]; } \
  && ok "git add of every plan path but the listed ones no file sits at exits 0, commits the recreated file and leaves a clean tree" || no "commit-stage add (rc=$RC, kept: ${keep[*]}): $(cat "$T/err") $(git -C "$CS" status --porcelain -uall)"

echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
