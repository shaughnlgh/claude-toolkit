#!/usr/bin/env bash
# Stops and removes one worker session that a worker entry on the lead's chain in the state file records. Exit codes in docs/scripts.md.
set -uo pipefail

die() { printf 'error: %s\n' "$1" >&2; exit 2; }
fail() { printf 'error: %s\n' "$1" >&2; exit 3; }
finish() { printf '%s\n' "$2"; exit "$1"; }
USAGE="usage: worker-remove.sh --scratchpad <dir> --id <8-hex id or full session id>"
UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'

scratchpad="" id=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value"
  case $1 in
    --scratchpad) scratchpad=$2 ;;
    --id) id=$2 ;;
    *) die "unknown option: $1. $USAGE" ;;
  esac
  shift 2
done
[ -d "$scratchpad" ] && [ "$(basename "$scratchpad")" = scratchpad ] || die "bad or missing --scratchpad: $scratchpad. $USAGE"
self=$(basename "$(dirname "$scratchpad")")
[[ $self =~ $UUID_RE ]] || die "bad --scratchpad: its parent folder is not the lead's full session id"
[ -n "${CLAUDE_CODE_SESSION_ID:-}" ] || die "--scratchpad belongs to session $self, and this call carries no CLAUDE_CODE_SESSION_ID, run it from that session"
[ "$self" = "$CLAUDE_CODE_SESSION_ID" ] || die "--scratchpad belongs to session $self, not to this session"
[[ $id =~ ^[0-9a-f]{8}$ || $id =~ $UUID_RE ]] || die "bad or missing --id: $id. $USAGE"
command -v jq >/dev/null 2>&1 || fail "jq not found"
command -v python3 >/dev/null 2>&1 || fail "python3 not found, so worker records are unavailable on this machine"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
. "$HERE/lib/agents-list.sh" 2>/dev/null || fail "scripts/lib/agents-list.sh not found"
WR="$HERE/worker-records.py"

# The entry check comes before any claude call, so the lead never stops a session it did not start.
res=$(python3 -I "$WR" resolve --scratchpad "$scratchpad" --id "$id" --format json 2>/dev/null)
outcome=$(jq -r '.outcome // empty' <<<"$res" 2>/dev/null)
detail=$(jq -r '.detail // empty' <<<"$res" 2>/dev/null)
case $outcome in
  RESOLVED) ;;
  UNKNOWN) finish 12 "UNKNOWN $id" ;;
  NOT_OWNED) finish 13 "NOTOWNED $id ${detail##* }" ;;
  AMBIGUOUS) die "ambiguous --id: $detail" ;;
  *) fail "worker-records.py resolve gave ${outcome:-no outcome}: $detail" ;;
esac
wid=$(jq -r '.records[0].worker_session' <<<"$res") name=$(jq -r '.records[0].name' <<<"$res")
[[ $wid =~ $UUID_RE ]] || fail "worker-records.py resolve gave no full session id"
short=${wid:0:8}

# Prints the agents rows as one JSON array, after up to three reads.
read_rows() {
  local try rows
  for try in 1 2 3; do   # a single claude agents call can stall past its 3 s cap
    # input errors on empty stdin, so a stalled call that printed nothing counts as a failed read.
    rows=$(agents_json --all </dev/null | jq -cn 'input | if type == "array" then . else error("not an array") end' 2>/dev/null) && { printf '%s\n' "$rows"; return 0; }
    [ "$try" -eq 3 ] || sleep 1
  done
  fail "agents source gave no JSON array in 3 reads"
}
# Exits 0 when rows $1 hold the worker's session, 1 when they do not, and 3 on a jq error such as a non-object element.
listed() {
  jq -e --arg sid "$wid" 'any(.[]; .sessionId == $sid)' <<<"$1" >/dev/null 2>&1
  case $? in 0) return 0 ;; 1) return 1 ;; *) fail "agents rows hold an element jq cannot read" ;; esac
}

rows=$(read_rows) || exit 3
# The row's absence counts only when a second read also lacks it, because one read can miss a live row.
if ! listed "$rows"; then sleep 1; rows=$(read_rows) || exit 3; fi
if listed "$rows"; then
  row=$(jq -c --arg sid "$wid" 'map(objects | select(.sessionId == $sid)) | first' <<<"$rows") || fail "cannot read the agents row"
  rid=$(jq -r '.id // empty' <<<"$row")
  [[ $rid =~ ^[0-9a-f]{8}$ ]] || fail "the agents row of $short has no 8-hex id"
  running=$(jq -r '.pid != null or .state == "working" or .state == "blocked"' <<<"$row")
  # A stop that fails on a session that already ended is no failure.
  if ! out=$(claude stop "$rid" 2>&1 </dev/null) && [ "$running" = true ]; then
    first=$(head -n 1 <<<"$out" | tr -d '[:cntrl:]')
    finish 11 "REFUSED $name $short ${first:-no output}"
  fi
  out=$(claude rm "$rid" 2>&1 </dev/null) || {
    first=$(head -n 1 <<<"$out" | tr -d '[:cntrl:]')
    finish 11 "REFUSED $name $short ${first:-no output}"
  }
fi
# A rerun after UNRECORDED finds the row gone and records the removal with no claude call.
python3 -I "$WR" removed --scratchpad "$scratchpad" --worker "$wid" --format json >/dev/null 2>&1 || finish 14 "UNRECORDED $name $short"
finish 0 "REMOVED $name $short"
