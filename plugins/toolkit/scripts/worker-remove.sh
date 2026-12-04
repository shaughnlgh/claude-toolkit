#!/usr/bin/env bash
# Stops and removes one worker session that the lead's scratchpad workers file records. Exit codes in docs/scripts.md.
set -uo pipefail

die() { printf 'error: %s\n' "$1" >&2; exit 2; }
fail() { printf 'error: %s\n' "$1" >&2; exit 3; }
finish() { printf '%s\n' "$2"; exit "$1"; }
USAGE="usage: worker-remove.sh --scratchpad <dir> --id <8-hex id>"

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
[[ $self =~ ^[A-Za-z0-9_-]{1,64}$ ]] || die "bad --scratchpad: its parent is no session id"
[ -z "${CLAUDE_CODE_SESSION_ID:-}" ] || [ "$self" = "$CLAUDE_CODE_SESSION_ID" ] || die "--scratchpad belongs to session $self, not to this session"
[[ $id =~ ^[0-9a-f]{8}$ ]] || die "bad or missing --id: $id. $USAGE"
command -v jq >/dev/null 2>&1 || fail "jq not found"

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
. "$HERE/lib/agents-list.sh" 2>/dev/null || fail "scripts/lib/agents-list.sh not found"
. "$HERE/../hooks/lib/session-scratchpad.sh" 2>/dev/null || fail "hooks/lib/session-scratchpad.sh not found"
W="$scratchpad/$WORKERS_FILE"

# The record check comes before any claude call, so the lead never stops a session it did not start. awk compares as strings, because 1e000000 equals 00000001 as numbers.
line=$(awk -F'\t' -v id="$id" '$1 "" == id "" { print; exit }' "$W" 2>/dev/null)
[ -n "$line" ] || finish 12 "UNKNOWN $id"
IFS=$'\t' read -r _ name _ _ _ owns <<<"$line"
name=$(tr -d '[:cntrl:]' <<<"$name")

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
# Exits 0 when rows $1 hold the id, 1 when they do not, and 3 on a jq error such as a non-object element.
listed() {
  jq -e --arg id "$id" 'any(.[]; .id == $id)' <<<"$1" >/dev/null 2>&1
  case $? in 0) return 0 ;; 1) return 1 ;; *) fail "agents rows hold an element jq cannot read" ;; esac
}

# Drops every line of the id through a temp file in the same directory.
drop_line() {
  local tmp; tmp=$(mktemp "$scratchpad/.workers.XXXXXX") || return 1
  awk -F'\t' -v id="$id" '$1 "" != id ""' "$W" > "$tmp" && mv "$tmp" "$W" || { rm -f "$tmp"; return 1; }
}

rows=$(read_rows) || exit 3
# The row's absence counts only when a second read also lacks it, because one read can miss a live row.
if ! listed "$rows"; then sleep 1; rows=$(read_rows) || exit 3; fi
if listed "$rows"; then
  running=$(jq -r --arg id "$id" 'map(objects | select(.id == $id)) | first | (.pid != null or .state == "working" or .state == "blocked")' <<<"$rows") || fail "cannot read the agents row"
  # A stop that fails on a session that already ended is no failure.
  if ! out=$(claude stop "$id" 2>&1 </dev/null) && [ "$running" = true ]; then
    first=$(head -n 1 <<<"$out" | tr -d '[:cntrl:]')
    finish 11 "REFUSED $name $id ${first:-no output}"
  fi
  if [ "$owns" != owns-worktree:no ]; then finish 10 "STOPPED $name $id owns-worktree"; fi
  out=$(claude rm "$id" 2>&1 </dev/null) || {
    first=$(head -n 1 <<<"$out" | tr -d '[:cntrl:]')
    finish 11 "REFUSED $name $id ${first:-no output}"
  }
fi
workers_locked "$scratchpad" drop_line || fail "cannot write $W"
finish 0 "REMOVED $name $id"
