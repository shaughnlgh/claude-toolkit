#!/usr/bin/env bash
# Test-only probe: runs `claude rm` on stand-in background sessions in linked worktrees of the repo it sits in and prints what it took.
# Starts real sessions and costs model usage, so run it by hand, never from verify.sh. Exit codes are in usage().
set -uo pipefail

usage() {
  cat >&2 <<'EOF'
usage: probe.sh --root <dir> --model <model> --effort <low|medium|high|xhigh|max>
  --root must not exist yet and must sit inside the repo the run sits in, which the user trusts. --model and --effort have no default.
  Each case is a linked worktree of that repo at <root>/<case>. Each case prints PASS, REFUSES, OCCUPIED or STOP.
  Exit 0 all PASS, 1 any STOP, 2 usage error, 3 claude --bg refused the cwd as untrusted,
  4 any REFUSES with no STOP, 5 OCCUPIED with no STOP or REFUSES.
EOF
  exit 2
}
die() { printf 'error: %s\n' "$1" >&2; exit 2; }

root="" model="" effort=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || usage
  case $1 in
    --root) root=$2 ;;
    --model) model=$2 ;;
    --effort) effort=$2 ;;
    *) usage ;;
  esac
  shift 2
done
[ -n "$root" ] && [ -n "$model" ] && [ -n "$effort" ] || usage
[[ $effort =~ ^(low|medium|high|xhigh|max)$ ]] || die "bad --effort: $effort"
[ ! -e "$root" ] || die "--root exists: $root"
parent=$(cd "$(dirname "$root")" 2>/dev/null && pwd -P) || die "--root has no parent directory"
root="$parent/$(basename "$root")"
for tool in claude jq git; do command -v "$tool" >/dev/null 2>&1 || die "$tool not found"; done
REPOROOT=$(git rev-parse --show-toplevel 2>/dev/null) || die "not inside a git repo"
REPOROOT=$(cd "$REPOROOT" && pwd -P)
case $root in "$REPOROOT"/*) ;; *) die "--root must sit inside $REPOROOT" ;; esac
PROBE_BR=rm-probe-e-unpushed
git rev-parse --verify -q "refs/heads/$PROBE_BR" >/dev/null && die "branch $PROBE_BR already exists"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
SEAT="$HERE/../../seat-check.sh"
. "$HERE/../../lib/agents-list.sh" 2>/dev/null || die "scripts/lib/agents-list.sh not found"

LEFT="" MADE_WT=() MADE_BR=() STOPPED=0 REFUSED=0 OCCUPIED=0

cleanup() {
  local rc=$? id wt br
  trap - EXIT
  for id in $LEFT; do printf 'row left behind: claude rm %s\n' "$id"; done
  for wt in ${MADE_WT[@]+"${MADE_WT[@]}"}; do git -C "$REPOROOT" worktree remove --force "$wt" >/dev/null 2>&1; done
  for br in ${MADE_BR[@]+"${MADE_BR[@]}"}; do git -C "$REPOROOT" branch -D "$br" >/dev/null 2>&1; done
  git -C "$REPOROOT" worktree prune >/dev/null 2>&1
  rmdir "$root" 2>/dev/null
  exit "$rc"
}
trap cleanup EXIT
trap 'exit 130' INT TERM

read_rows() {  # input errors on empty stdin, so a stalled call counts as a failed read
  local i r
  for i in 1 2 3; do
    r=$(agents_json --all | jq -cn 'input | if type == "array" then . else error("not an array") end' 2>/dev/null) && { printf '%s' "$r"; return 0; }
    sleep 1
  done
  return 1
}

wait_idle() {  # $1 id. Two idle reads in a row, polled every 5 s for at most 180 s.
  local waited=0 seen=0 rows
  while [ "$waited" -lt 180 ]; do
    sleep 5; waited=$((waited + 5))
    rows=$(read_rows) || continue
    if jq -e --arg id "$1" 'any(.[]; .id == $id and .status == "idle")' <<<"$rows" >/dev/null; then
      seen=$((seen + 1)); [ "$seen" -ge 2 ] && return 0
    else
      seen=0
    fi
  done
  return 1
}

start_session() {  # $1 case, $2 cwd. Sets ID. Exits 3 when claude --bg refuses the cwd as untrusted.
  local out rc
  ID=""
  out=$(cd "$2" && claude --bg -n "rm-probe-$1" --model "$model" --effort "$effort" "Reply with the single word ready." 2>&1); rc=$?
  if [ "$rc" -ne 0 ]; then
    if grep -qi trust <<<"$out"; then printf '%s\n' "$(grep -i trust <<<"$out" | head -1)"; exit 3; fi
    LAST="claude --bg exited $rc: $(grep -v '^Starting background service' <<<"$out" | head -1)"
    return 1
  fi
  # The start line reads "backgrounded · <id> · <name>".
  ID=$(tr -s ' \t' '\n\n' <<<"$out" | grep -m1 -xE '[0-9a-f]{8}')
  [ -n "$ID" ] || { LAST="claude --bg printed no 8-hex id"; return 1; }
}

lost() {  # $1 case. Prints each thing that rm took and must not have.
  [ -d "$WT" ] || printf 'directory '
  grep -qxF "worktree $WT" <<<"$(git -C "$REPOROOT" worktree list --porcelain)" || printf 'worktree-entry '
  [ -z "$BR" ] || git -C "$REPOROOT" rev-parse --verify -q "refs/heads/$BR" >/dev/null 2>&1 || printf 'branch '
  case $1 in
    b-dirty)
      grep -q rm-probe-changed "$WT/$TRK" 2>/dev/null || printf 'modified-file '
      [ -f "$WT/untracked.txt" ] || printf 'untracked-file ' ;;
    e-unpushed) git -C "$REPOROOT" merge-base --is-ancestor "$SHA" "refs/heads/$BR" 2>/dev/null || printf 'commit ' ;;
  esac
}

regular_tracked_file() {  # $1 worktree. Prints the first tracked path that is a regular file and not a symlink.
  local p
  while IFS= read -r -d '' p; do
    if [ -f "$1/$p" ] && [ ! -L "$1/$p" ]; then printf '%s' "$p"; return 0; fi
  done < <(git -C "$1" ls-files -z)
  return 1
}

stop_case() { printf 'STOP %s %s\n' "$1" "$2"; STOPPED=1; }

run_case() {  # $1 case: a-clean, b-dirty or e-unpushed
  local c=$1 rows out rc first present gone occ occ_out src read_ok i
  WT="$root/$c" BR="" SHA="" TRK="" LAST=""
  if [ "$c" = e-unpushed ]; then
    BR=$PROBE_BR
    git -C "$REPOROOT" worktree add -q --no-track -b "$BR" "$WT" HEAD \
      || { stop_case "$c" "worktree setup failed, nothing lost"; return; }
    MADE_BR+=("$BR")
  else
    git -C "$REPOROOT" worktree add -q --detach "$WT" HEAD \
      || { stop_case "$c" "worktree setup failed, nothing lost"; return; }
  fi
  MADE_WT+=("$WT")
  start_session "$c" "$WT" || { stop_case "$c" "$LAST, nothing lost"; return; }
  LEFT+=" $ID"
  wait_idle "$ID" || { claude stop "$ID" >/dev/null 2>&1; stop_case "$c" "session $ID never read idle in 180 s, nothing lost"; return; }
  case $c in
    b-dirty)
      TRK=$(regular_tracked_file "$WT") || { claude stop "$ID" >/dev/null 2>&1; die "no tracked regular file, not a symlink, in $WT to modify for $c"; }
      printf 'rm-probe-changed\n' >> "$WT/$TRK"; printf 'x\n' > "$WT/untracked.txt" ;;
    e-unpushed)
      git -C "$WT" -c user.email=probe@example.invalid -c user.name=probe -c commit.gpgsign=false \
        commit -q --no-verify --allow-empty -m rm-probe-e \
        && SHA=$(git -C "$WT" rev-parse HEAD) \
        || { claude stop "$ID" >/dev/null 2>&1; stop_case "$c" "probe commit failed, nothing lost"; return; }
      printf 'commit %s\n' "$SHA" ;;
  esac
  claude stop "$ID" >/dev/null 2>&1 || { stop_case "$c" "claude stop $ID failed, so the session still runs"; return; }
  if [ "$c" = a-clean ]; then
    occ="" read_ok=0
    for i in 1 2 3 4 5; do
      occ_out=$(bash "$SEAT" "$REPOROOT" --worktree "$WT" 2>&1); src=$?  # exit 0 free and 10 held both print occupants, any other exit read nothing
      if [ "$src" -eq 0 ] || [ "$src" -eq 10 ]; then
        read_ok=1; occ=$(grep -m1 '^occupant:' <<<"$occ_out")
        [ -z "$occ" ] && break
      fi
      sleep 2
    done
    [ "$read_ok" -eq 1 ] || { stop_case "$c" "seat-check exited $src and never read the occupants of $WT: $(head -1 <<<"$occ_out")"; return; }
    [ -z "$occ" ] || { printf 'OCCUPIED %s %s\n' "$c" "$occ"; OCCUPIED=1; }
  fi
  out=$(claude rm "$ID" 2>&1); rc=$?
  first=$(head -1 <<<"$out")
  rows=$(read_rows) || { stop_case "$c" "agents list unreadable after rm of $ID"; return; }
  present=1; jq -e --arg id "$ID" 'any(.[]; .id == $id)' <<<"$rows" >/dev/null || present=0
  gone=$(lost "$c")
  if [ -n "$gone" ]; then stop_case "$c" "rm of $ID (exit $rc) lost: $gone"
  elif [ "$rc" -eq 0 ] && [ "$present" -eq 0 ]; then printf 'PASS %s row removed, work kept\n' "$c"
  elif [ "$rc" -ne 0 ] && [ "$present" -eq 1 ]; then printf 'REFUSES %s %s\n' "$c" "$first"; REFUSED=1
  else stop_case "$c" "rm of $ID is inconsistent: exit $rc, row present $present"
  fi
  [ "$present" -eq 1 ] || LEFT=${LEFT/ $ID/}
}

for c in a-clean b-dirty e-unpushed; do run_case "$c"; done

out=$(claude rm 00000000 2>&1); rc=$?
if [ "$rc" -ne 0 ] && grep -qi 'no session matching' <<<"$out"; then printf 'PASS d-unknown exit %s %s\n' "$rc" "$(head -1 <<<"$out")"
else stop_case d-unknown "rm of an unknown id exited $rc: $(head -1 <<<"$out")"; fi

[ "$STOPPED" -eq 0 ] || exit 1
[ "$REFUSED" -eq 0 ] || exit 4
[ "$OCCUPIED" -eq 0 ] || exit 5
exit 0
