#!/usr/bin/env bash
# Behavior suite for compact-state.py. Every case runs the script for real against fixture git repos and a scratchpad at
# <tmp>/pads/<n>/<session id>/scratchpad, with HOME and TOOLKIT_STATE_DIR in temporary folders.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
CS="$TOOLKIT/scripts/compact-state.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
SUITE_SCRIPT="$CS"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_COMMON_DIR
export HOME="$T/home" TOOLKIT_STATE_DIR="$T/state" GIT_CONFIG_NOSYSTEM=1
mkdir -p "$HOME" "$TOOLKIT_STATE_DIR"

A=aaaaaaaa-1111-4111-8111-111111111111
B=bbbbbbbb-2222-4222-8222-222222222222
N=0 PAD="" R=""

# pad: a fresh scratchpad named for session A, with no run options cache.
pad() { N=$((N + 1)); PAD="$T/pads/$N/$A/scratchpad"; mkdir -p "$PAD"; }
# repo <name>: a fresh repo at <tmp>/r<n>/<name> on branch main with one committed file, base.txt, in R.
repo() {
  N=$((N + 1)); R="$T/r$N/$1"; mkdir -p "$R"
  git -C "$R" init -q -b main && printf 'base\n' > "$R/base.txt" && git -C "$R" add base.txt \
    && git -C "$R" -c user.name=t -c user.email=t@example.invalid commit -q -m base
}
cs() { run env CLAUDE_CODE_SESSION_ID="$A" python3 -I "$CS" header --scratchpad "$PAD" "$@"; }
body() { printf '%s\n' "$OUT" | tail -n +2; }
line_of() { printf '%s\n' "$OUT" | grep -E "^$1" | head -n 1; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }
used_of() { printf '%s\n' "$STATUS" | awk '{ print $2 }'; }
left_of() { printf '%s\n' "$STATUS" | awk '{ print $5 }'; }
# long <n>: a name of n letters.
long() { printf '%*s' "$1" '' | tr ' ' x; }

if suite_case outcomes; then
run python3 -I "$CS" --outcomes
check "outcomes: --outcomes lists every code of header with its exit" "$OUT" "header STATE 0
header USAGE 2
header ENV 3
header OVER_CAP 10
header ENV_OLD 18"
fi

if suite_case ceiling; then
repo alpha; pad; cs --repo "$R"
code_ok "ceiling: a clean repo prints STATE" STATE
check "ceiling: no run options cache prints git ceiling: unasked" "$(line_of 'git ceiling:')" "git ceiling: unasked"
pad; printf 'plan: example\nceiling: mr\n' > "$PAD/flow-run-options"; cs --repo "$R"
check "ceiling: a cache for plan example with ceiling mr prints mr for plan example" "$(line_of 'git ceiling:')" "git ceiling: mr for plan example"
pad; printf 'plan: ../Example\nceiling: merge\n' > "$PAD/flow-run-options"; cs --repo "$R"
check "ceiling: a first line with an unsafe slug prints unset for the ceiling and the plan" "$(line_of 'git ceiling:')" "git ceiling: <unset> for plan <unset>"
pad; printf 'ceiling: merge\n' > "$PAD/flow-run-options"; cs --repo "$R"
check "ceiling: a cache with no plan line prints unset for the ceiling and the plan" "$(line_of 'git ceiling:')" "git ceiling: <unset> for plan <unset>"
pad; printf 'plan: example\nceiling: push\n' > "$PAD/flow-run-options"; cs --repo "$R"
check "ceiling: a ceiling outside none, mr and merge prints unset for the plan's ceiling" "$(line_of 'git ceiling:')" "git ceiling: <unset> for plan example"
pad; printf 'plan: example\nnits: fix\n' > "$PAD/flow-run-options"; cs --repo "$R"
check "ceiling: a cache with no ceiling line prints unset for the plan's ceiling" "$(line_of 'git ceiling:')" "git ceiling: <unset> for plan example"
fi

if suite_case uncommitted; then
repo alpha; pad
printf 'changed\n' > "$R/base.txt"; mkdir -p "$R/sub" "$R/.claude/worktrees/wt"; printf 'n\n' > "$R/sub/new.txt"; printf 'w\n' > "$R/.claude/worktrees/wt/x.txt"
cs --repo "$R" --note "/vault/plan - example.md"
code_ok "uncommitted: a dirty repo prints STATE" STATE
check "uncommitted: the header names the repo, branch, note and one bullet per path, and leaves out the worktrees folder" "$(body)" "# Compact handoff
repo: alpha ($R)
branch: main
plan note: /vault/plan - example.md
git ceiling: unasked
open:
- uncommitted: base.txt
- uncommitted: sub/new.txt"
check "uncommitted: the used count is the byte size of the header lines" "$(used_of)" "$(body | wc -c | tr -d ' ')"
repo alpha; pad; git -C "$R" mv base.txt moved.txt; cs --repo "$R"
check "uncommitted: a renamed path prints its new path only" "$(body | grep '^- ')" "- uncommitted: moved.txt"
repo alpha; pad; cs --repo "$R"
check "uncommitted: a clean repo prints no bullet and plan note none" "$(body | tail -n 3)" "plan note: none
git ceiling: unasked
open:"
cs --repo "$R" --note -
check "uncommitted: --note - prints plan note none" "$(line_of 'plan note:')" "plan note: none"
fi

if suite_case worktree; then
repo alpha; pad; git -C "$R" worktree add -q -b feat "$R/.claude/worktrees/feat"; cs --repo "$R/.claude/worktrees/feat"
check "worktree: a linked worktree prints its main checkout's folder name, its own root and its branch" "$(line_of 'repo:') $(line_of 'branch:')" "repo: alpha ($R/.claude/worktrees/feat) branch: feat"
fi

if suite_case grouping; then
repo alpha; pad
for d in 1 2 3 4; do mkdir -p "$R/dir$d"; i=0; while [ "$i" -lt 100 ]; do : > "$R/dir$d/file-$i-$(long 60)"; i=$((i + 1)); done; done
cs --repo "$R"
code_ok "grouping: 400 long paths print STATE" STATE
check "grouping: 400 long paths group into one bullet per folder" "$(body | grep '^- ' | LC_ALL=C sort)" "- uncommitted: dir1/ (100 paths)
- uncommitted: dir2/ (100 paths)
- uncommitted: dir3/ (100 paths)
- uncommitted: dir4/ (100 paths)"
check "grouping: the used bytes plus the reserve stay within the cap" "$(( $(used_of) + 1000 <= 3000 ))" "1"
check "grouping: the status line's two numbers add to the cap" "$(( $(used_of) + $(left_of) ))" "3000"
repo alpha; pad
for t in t1 t2; do i=0; while [ "$i" -lt 40 ]; do mkdir -p "$R/$t/sub-$i-$(long 60)"; : > "$R/$t/sub-$i-$(long 60)/f"; i=$((i + 1)); done; done
cs --repo "$R"
check "grouping: paths in too many folders group into one bullet per top folder" "$(body | grep '^- ' | LC_ALL=C sort)" "- uncommitted: t1/ (40 paths)
- uncommitted: t2/ (40 paths)"
repo alpha; pad
i=0; while [ "$i" -lt 60 ]; do mkdir -p "$R/top-$i-$(long 50)"; : > "$R/top-$i-$(long 50)/f"; i=$((i + 1)); done
cs --repo "$R"
check "grouping: paths in too many top folders print one count bullet" "$(body | grep '^- ')" "- uncommitted: 60 paths in 60 top folders"
check "grouping: that header's two numbers add to the cap" "$(( $(used_of) + $(left_of) ))" "3000"
fi

if suite_case several; then
repo alpha; A1="$R"; repo beta; B1="$R"; pad
printf 'a\n' > "$A1/a.txt"; printf 'b\n' > "$B1/b.txt"
cs --repo "$A1" --repo "$B1"
code_ok "several: two repos print STATE" STATE
check "several: the header names both repos with their branches" "$(body | grep -E '^(repo|branch):')" "repo: alpha ($A1)
branch: main
repo: beta ($B1)
branch: main"
check "several: each bullet takes its repo's name as a prefix" "$(body | grep '^- ')" "- uncommitted: alpha/a.txt
- uncommitted: beta/b.txt"
fi

if suite_case outside; then
pad; mkdir -p "$T/plain"; cs --repo "$T/plain"
code_ok "outside: a folder outside git prints STATE" STATE
check "outside: a folder outside git prints repo none and branch none" "$(line_of 'repo:') $(line_of 'branch:')" "repo: none branch: none"
pad; cs --repo "$T/missing"
code_ok "outside: a repo path that is not a folder is USAGE" USAGE
mkdir -p "$T/broken/sub"; printf 'gitdir: %s\n' "$T/no-such-gitdir" > "$T/broken/.git"; : > "$T/broken/sub/a.txt"; pad; cs --repo "$T/broken/sub"
code_ok "outside: a folder under a .git entry that git cannot read is ENV" ENV
fi

if suite_case scratchpad; then
repo alpha; mkdir -p "$T/loose/scratchpad"; PAD="$T/loose/scratchpad"; cs --repo "$R"
code_ok "scratchpad: a scratchpad not inside a folder named for a session id is USAGE" USAGE
mkdir -p "$T/pads/x/$A/notes"; PAD="$T/pads/x/$A/notes"; cs --repo "$R"
code_ok "scratchpad: a folder not named scratchpad is USAGE" USAGE
mkdir -p "$T/pads/y/$B/scratchpad"; PAD="$T/pads/y/$B/scratchpad"; cs --repo "$R"
code_ok "scratchpad: another session's scratchpad is USAGE" USAGE
pad; printf 'plan: example\nceiling: mr\n' > "$PAD/flow-run-options"; printf 'x\n' > "$R/dirty.txt"
before="$(ls -lAR "$PAD")"; cs --repo "$R"
check "scratchpad: the scratchpad listing is unchanged after a call" "$(ls -lAR "$PAD")" "$before"
fi

if suite_case note; then
repo alpha; pad; cs --repo "$R" --note "$(printf 'one\ntwo')"
code_ok "note: a note path with a line break is USAGE" USAGE
cs --repo "$R" --note "$(printf 'one\ttwo')"
code_ok "note: a note path with a control character is USAGE" USAGE
cs --repo "$R" --note "/vault/$(long 2100).md"
code_ok "note: a header over the cap less the reserve before any bullet is OVER_CAP" OVER_CAP
check "note: OVER_CAP prints its status line only" "$(body)" ""
repo alpha; pad; cs --repo "$R"; fill=$((1994 - $(used_of))); printf 'x\n' > "$R/a.txt"
cs --repo "$R" --note "/$(long $((fill - 1)))"
code_ok "note: a header that leaves too few bytes for any grouping of one path is OVER_CAP" OVER_CAP
has "note: that OVER_CAP names the paths that do not fit" "$STATUS" "uncommitted paths do not fit"
fi

suite_end
