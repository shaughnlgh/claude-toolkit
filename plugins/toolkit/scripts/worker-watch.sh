#!/usr/bin/env bash
# The lead's watch over the worker entries on its lead chain in the state file, read and written through worker-records.py. Exit codes in docs/scripts.md.
set -uo pipefail

die() { printf 'error: %s\n' "$1" >&2; exit 2; }
fail() { printf 'error: %s\n' "$1" >&2; exit 3; }
finish() { printf '%s\n' "$2"; exit "$1"; }
USAGE="usage: worker-watch.sh wait --scratchpad <dir> [--self <sessionId>] [--bound <n>] [--interval <seconds>] [--push-after <seconds>] [--start-grace <seconds>] [--hold <id>]... | name <sessionId>"
UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
# Minutes by default, seconds with a trailing s, as in watch-mr.sh.
to_secs() {
  [[ $2 =~ ^([0-9]+)(s?)$ ]] || die "bad duration: $2"
  local n=$((10#${BASH_REMATCH[1]}))
  [ -n "${BASH_REMATCH[2]}" ] || n=$((n * 60))
  printf -v "$1" '%s' "$n"
}
age() {  # seconds since the mtime of $1, GNU stat first and BSD stat second
  local m; m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1
  echo $(($(date +%s) - m))
}
secs() { [[ $2 =~ ^[0-9]+$ ]] || die "bad $1: $2"; printf '%s' "$((10#$2))"; }

[ $# -ge 1 ] || die "$USAGE"
sub=$1; shift
case $sub in wait | name) ;; *) die "unknown subcommand: $sub. $USAGE" ;; esac
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
. "$HERE/lib/agents-list.sh" 2>/dev/null || fail "scripts/lib/agents-list.sh not found"
. "$HERE/lib/test-clock.sh" 2>/dev/null || fail "scripts/lib/test-clock.sh not found"
clock_init worker-watch
. "$HERE/../hooks/lib/session-scratchpad.sh" 2>/dev/null || fail "hooks/lib/session-scratchpad.sh not found"

# input errors on empty stdin, so a stalled call that printed nothing counts as a failed read.
read_rows() { agents_json --all | jq -cn 'input | if type == "array" then . else error("not an array") end' 2>/dev/null; }
CLEAN='def clean: tostring | gsub("[\t\r\n]"; " ") | .[0:64];
def dash: if . == null or . == "" then "-" else clean end;'
# The sections of one worker-records.py watch-read answer in $wr.
READ='def sect($s; $n): [$wr | split("\n")[] | split("\t") | select(length == $n and .[0] == $s)];
def owned: sect("owned"; 7) | map({short: .[1], name: (.[2] | clean), type: (.[3] | dash), plan: (.[4] | dash), epoch: .[5], sid: .[6]});
def recorded: sect("recorded"; 2) | map({(.[1]): true}) | add // {};
def stored: sect("state"; 8) | map({key: .[1], value: {sig: .[2], since: (.[3] | tonumber? // 0), pushed: (.[4] | tonumber? // 0),
  reset: .[5], unread: (.[6] | tonumber? // 0), shape: (.[7] | tonumber? // 0)}}) | from_entries;
def pending: sect("pending"; 5) | map({sid: .[1], sent: (.[3] | tonumber? // 0), mark: .[4]});
def leadline: sect("lead"; 3) | first // ["lead", "", ""];'
# A row with no pid keeps its state after Claude Code ends an unattached worker, so state is read, never kill -0.
SIG='def sig($id): (map(objects | select(.sessionId == $id)) | first) as $r
  | if $r == null then "gone"
    elif $r.waitingFor == "permission prompt" or $r.waitingFor == "sandbox request" then "permission"
    elif ($r.waitingFor // "") != "" or $r.status == "waiting" or $r.state == "blocked" then "input"
    elif $r.state == "failed" or $r.state == "stopped" then "gone"
    elif $r.state == "working" and $r.status != "idle" then "busy"
    else "idle:" + ($r.state // "-" | clean) end;'

if [ "$sub" = name ]; then
  [ $# -eq 1 ] && [[ $1 =~ ^[A-Za-z0-9-]{1,64}$ ]] || die "bad session id. $USAGE"
  command -v jq >/dev/null 2>&1 || fail "jq not found"
  rows=$(read_rows) || fail "agents source gave no JSON array"
  # The full name, uncut, because a worker sends to it.
  n=$(jq -r --arg s "$1" 'first(.[] | objects | select(.sessionId == $s and .pid != null) | .name // empty | tostring | gsub("[\t\r\n]"; " "))' <<<"$rows")
  [ -n "$n" ] || finish 11 NONE
  finish 0 "name: $n"
fi

scratchpad="" bound="" interval=15 push_after=120 grace=300 holds="" self_sid=""
while [ $# -gt 0 ]; do
  [ $# -ge 2 ] || die "$1 needs a value"
  case $sub:$1 in
    *:--scratchpad) scratchpad=$2 ;;
    wait:--bound) bound=$2 ;;
    wait:--self) [[ $2 =~ $UUID_RE ]] || die "bad --self: $2"; self_sid=$2 ;;
    wait:--interval) interval=$(secs --interval "$2") || exit 2 ;;
    wait:--push-after) push_after=$(secs --push-after "$2") || exit 2 ;;
    wait:--start-grace) grace=$(secs --start-grace "$2") || exit 2 ;;
    wait:--hold) [[ $2 =~ ^[0-9a-f]{8}$ || $2 =~ $UUID_RE ]] || die "bad --hold: $2"; holds+=" $2" ;;
    *) die "unknown option: $1. $USAGE" ;;
  esac
  shift 2
done
[ -d "$scratchpad" ] && [ "$(basename "$scratchpad")" = scratchpad ] || die "bad or missing --scratchpad: $scratchpad. $USAGE"
[ -n "$self_sid" ] || self_sid=$(basename "$(dirname "$scratchpad")")
[[ $self_sid =~ $UUID_RE ]] || die "bad --scratchpad: its parent is no full session id and no --self was given"
[ -z "$bound" ] || to_secs bound_s "$bound"
[ "$interval" -ge 1 ] || interval=1
command -v jq >/dev/null 2>&1 || fail "jq not found"
# No later round can heal or read a worker without python3, so the watch ends at once.
command -v python3 >/dev/null 2>&1 || fail "python3 not found, so worker records are unavailable on this machine"
WR="$HERE/worker-records.py"
CURSOR="$scratchpad/worker-watch.cursor"
PROJECTS=$(projects_root)
# Prints '<resetsAt> <line uuid> <rateLimitType>' when a session's newest assistant line is a usage-limit error, nothing otherwise.
# A line with no resetsAt resets five hours after its timestamp, or five hours after the transcript's mtime when the timestamp is missing or unreadable.
limit_of() {
  [[ $1 =~ ^[A-Za-z0-9-]{1,64}$ ]] || return 0
  local f; for f in "$PROJECTS"/*/"$1".jsonl; do [ -f "$f" ] && break; done
  [ -f "$f" ] || return 0
  local t; t=$(tail -c 65536 "$f") || return 0
  grep -q usage_limit_reached <<<"$t" || return 0
  local mt; mt=$(stat -c %Y "$f" 2>/dev/null || stat -f %m "$f" 2>/dev/null) || mt=$(now)
  jq -Rrn --argjson mt "$mt" '[inputs | fromjson? | objects | select(.type == "assistant")] | last
    | select(. != null and .apiError == "usage_limit_reached")
    | ((.quotaLimits.resetsAt // .apiErrorParams.rate_limit_info.resetsAt
      // ((((.timestamp // "") | sub("[.][0-9]+Z$"; "Z") | fromdateiso8601?) // $mt) + 18000)) | floor | tostring)
      + " " + ((.uuid // .timestamp // "none") | tostring | gsub("[^A-Za-z0-9-]"; ""))
      + " " + ((.quotaLimits.rateLimitType // .apiErrorParams.rate_limit_info.rateLimitType // "none") | tostring | gsub("[^A-Za-z0-9_-]"; ""))' <<<"$t" 2>/dev/null
}
# Turns one '<at> <key> <type>' string into {at, key, type}; an empty key reads as none, so it never matches an empty stored reset.
LIMIT_OBJ='split(" ") | {at: (.[0] | tonumber? // 0), key: (.[1] // "" | if . == "" then "none" else . end), type: (.[2] // "" | if . == "" then "none" else . end)}'

L="$scratchpad/worker-watch.lock"
if ! mkdir "$L" 2>/dev/null; then
  a=$(age "$L/pid" || age "$L") || a=0
  [ "$a" -ge $((3 * interval)) ] || finish 12 RUNNING
  rm -f "$L/pid"; rmdir "$L" 2>/dev/null
  mkdir "$L" 2>/dev/null || finish 12 RUNNING
fi
trap 'rm -f "$L/pid"; rmdir "$L" 2>/dev/null' EXIT
trap 'exit 130' INT TERM HUP
echo $$ > "$L/pid" || fail "cannot write $L/pid"

start=$(now)
held='{}' selfkey="" cursor_warned=""

# Event order within one exit: NEEDS permission 0, NEEDS input 1, PUSH 2, UNREAD 3, SHAPE 4, IDLE 5, NOSTART 6, GONE 7, UNOWNED 8, LIMIT 9.
# A limit counts from its reset time plus a 60 second margin for clock skew. A message reads unread 300 seconds after it was sent.
ROUND="$CLEAN$READ$SIG"'
def ev($r; $i; $line): .ev += [{r: $r, i: $i, line: $line}];
def needs($n; $w; $i): ev(if $n == "permission" then 0 else 1 end; $i; "NEEDS \($w.name) \($w.short) \($n)");
. as $rows | stored as $old | pending as $pend | recorded as $rec | leadline as $ll
| ($self != null and $self.key != $ll[2]) as $selfNew
| reduce (owned | to_entries[]) as $e ({state: {}, ev: [], held: $held, open: false};
    # A gone worker is read again each round, because one read can miss a live row and a stopped worker can restart.
    $e.key as $i | $e.value as $w | $old[$w.sid] as $s
      | ($rows | sig($w.sid)) as $n | ($s.reset // "") as $rs | $limits[$w.sid] as $l
      | {sig: $n, since: $now, pushed: 0, reset: $rs, unread: ($s.unread // 0), shape: ($s.shape // 0)} as $fresh
      | (if $l != null and $l.key != $rs and $l.at + 60 > $now then
          .state[$w.sid] = (if $s.sig == "limit" then $s else $fresh + {sig: "limit"} end)
        elif $l != null and $l.key != $rs then
          .state[$w.sid] = $fresh + {reset: $l.key}
          | ev(9; $i; "LIMIT \($w.name) \($w.short) \($l.at | tostring) \($w.sid)")
        elif $s == null then
          if $n == "busy" or $n == "permission" or $n == "input" then
            .state[$w.sid] = $fresh | if $n == "busy" then . else needs($n; $w; $i) end
          elif $now - (($w.epoch | tonumber?) // $start) >= $grace then
            .state[$w.sid] = $fresh | ev(6; $i; "NOSTART \($w.name) \($w.short)")
          else . end
        elif $s.sig != $n then
          .state[$w.sid] = $fresh
          | if $n == "permission" or $n == "input" then needs($n; $w; $i)
            elif $n | startswith("idle:") then ev(5; $i; "IDLE \($w.name) \($w.short) \($n[5:])")
            elif $n == "gone" and ($s.sig | startswith("idle:") | not) then ev(7; $i; "GONE \($w.name) \($w.short)")
            else . end
        elif ($n == "permission" or $n == "input") and $s.pushed == 0 and $now - $s.since >= $pa then
          .state[$w.sid] = ($s | .pushed = $now) | ev(2; $i; "PUSH \($w.name) \($w.short) \($n) \(($now - $s.since) / 60 | floor)m")
        else .state[$w.sid] = $s end)
      | .state[$w.sid].sig as $k
      | (if $k == "gone" or ($k != null and ($k | startswith("idle:")) and $k == $n) then . else .open = true end)
      | (if .held | has($w.sid) then (if .held[$w.sid] == $n then .open = true else del(.held[$w.sid]) end) else . end)
      # A worker with no stored state yet stays open by the rule above, and its unread messages wait for its first state.
      | .state[$w.sid] as $c
      | if $c == null then . else
          [$pend[] | select(.sid == $w.sid)] as $mine
          | [$mine[] | select(.mark == "ok" and .sent > $c.unread and .sent + 300 <= $now)] as $due
          | reduce $due[] as $m (.; ev(3; $i; "UNREAD \($w.name) \($w.short) \(($now - $m.sent) / 60 | floor)m \($c.sig)"))
          | (if ($due | length) > 0 then .state[$w.sid].unread = ($due | map(.sent) | max) else . end)
          | (if $c.shape == 0 and any($mine[]; .mark == "shape") then .state[$w.sid].shape = $now | ev(4; $i; "SHAPE \($w.name) \($w.short) receipt") else . end)
          | .state[$w.sid].unread as $ut
          | if any($mine[]; .mark == "ok" and .sent > $ut) then .open = true else . end
        end)
# An unowned session counts only at or under the cwd of the lead row, or anywhere when that row has no cwd.
| ([$rows[] | objects | select(.sessionId == $me) | .cwd | strings | select(length > 0)] | first) as $lc
| ($rows | map(objects | select(.kind == "background" and .pid != null and .sessionId != $me
    and (.sessionId | type) == "string" and (.sessionId | test($uuid))
    and ($lc == null or (.cwd | strings | . == $lc or startswith(($lc | rtrimstr("/")) + "/")))
    and ($rec[.sessionId] | not))) | sort_by(.sessionId)) as $u
| ($u | map(.sessionId) | join(",")) as $uids
| if $uids != $ll[1] and ($u | length) > 0
  then ev(8; 0; "UNOWNED \($u | length): \($u | map("\(.name | dash) (\(.sessionId[0:8]))") | join(", "))") else . end
| if $selfNew then ev(9; -1; "LIMIT self - \($self.at | tostring) \($selfId)") else . end
| {events: (.ev | sort_by([.r, .i]) | map(.line)), held, open,
   text: ([owned[] as $w | .state[$w.sid] // empty
       | "state\t\($w.sid)\t\(.sig)\t\(.since)\t\(.pushed)\t\(.reset // "")\t\(.unread)\t\(.shape)"]
     + ["lead\t\($uids)\t\(if $selfNew then $self.key else $ll[2] end)"] | join("\n"))}'

MAX_BAD_ROUNDS=3   # one stalled claude agents call, busy state file or refused watch write must not end the watch
bad=0
pause() { [ -z "$bound" ] || [ $(($(now) - start)) -lt "$bound_s" ] || finish 10 BOUND; nap "$interval"; }
bad_round() {
  bad=$((bad + 1)); [ "$bad" -lt "$MAX_BAD_ROUNDS" ] || fail "$1 in $MAX_BAD_ROUNDS rounds in a row"
  pause
}
while :; do
  touch "$L/pid"
  selfl=null
  l=$(limit_of "$self_sid"); [ -z "$l" ] || selfl=$(jq -cRn "input | $LIMIT_OBJ" <<<"$l") || fail "cannot read the lead's usage limit"
  # While the lead's own limit holds the round reads and stores nothing, so each event fires on the first round after.
  # Before the first read selfkey is empty, which holds the same rounds, because a stored key names a limit whose reset has passed.
  [ "$selfl" = null ] || jq -en --argjson s "$selfl" --arg k "$selfkey" --argjson now "$(now)" '$s.key == $k or $s.at + 60 <= $now' >/dev/null \
    || { pause; continue; }
  rows=$(read_rows) || { bad_round "agents source gave no JSON array"; continue; }
  # The heal reads the same rows, so a worker it records is owned in this round.
  wr=$(printf '%s' "$rows" | python3 -I "$WR" watch-read --lead "$self_sid" --cursor "$CURSOR" --rows - 2>/dev/null); wrc=$?
  first=${wr%%$'\n'*}
  case ${first%% *} in ENV_OLD | CHAIN_BROKEN) fail "$first" ;; esac
  [ "$wrc" -eq 0 ] || { bad_round "worker records gave no reading: ${first:-no output}"; continue; }
  if [ -z "$cursor_warned" ] && grep -qx $'cursor\tunwritable' <<<"$wr"; then
    printf 'warning: %s cannot be written, so each round reads up to 32 MiB of every worker transcript\n' "$CURSOR" >&2; cursor_warned=1
  fi
  selfkey=$(jq -rn --arg wr "$wr" "$READ"'leadline[2]')
  if [ -n "$holds" ]; then
    amb=$(jq -rn --arg wr "$wr" --arg h "$holds" "$CLEAN$READ"'owned as $o | $h | split(" ")[] | select(length > 0) as $x
      | [$o[] | select(.sid == $x or .short == $x) | .sid] | select(length > 1) | "\($x) matches \(join(" "))"' | head -n 1)
    [ -z "$amb" ] || die "ambiguous --hold $amb"
    held=$(jq -cn --arg wr "$wr" --arg h "$holds" "$CLEAN$READ"'owned as $o | stored as $st
      | [$h | split(" ")[] | select(length > 0) as $x | $o[] | select(.sid == $x or .short == $x) | {(.sid): ($st[.sid].sig // "")}] | add // {}') \
      || fail "cannot read the held workers"
    holds=""
  fi
  lim=""
  for wsid in $(jq -rn --arg wr "$wr" "$CLEAN$READ"'owned[] | .sid'); do
    l=$(limit_of "$wsid"); [ -z "$l" ] || lim+="$wsid $l"$'\n'
  done
  limits=$(jq -cRn '[inputs | select(length > 0) | (index(" ")) as $c
    | {(.[:$c]): (.[$c + 1:] | '"$LIMIT_OBJ"')}] | add // {}' <<<"$lim") || fail "cannot read the usage limits"
  # An account-wide five hour limit holds every event: the lead's own, or a worker's of type five_hour or none.
  hold_until=$(jq -n --argjson l "$limits" --argjson s "$selfl" '[($l[] | select(.type == "five_hour" or .type == "none") | .at), ($s | objects | .at)] | max // 0') || fail "cannot read the usage limit hold"
  [ "$(now)" -ge $((hold_until + 60)) ] || { bad=0; pause; continue; }
  res=$(jq -c --arg wr "$wr" --arg me "$self_sid" --argjson held "$held" --arg uuid "$UUID_RE" \
    --argjson limits "$limits" --argjson self "$selfl" --arg selfId "$self_sid" \
    --argjson now "$(now)" --argjson start "$start" --argjson grace "$grace" --argjson pa "$push_after" "$ROUND" <<<"$rows") \
    || fail "the watch round could not read the agents rows"
  text=$(jq -r .text <<<"$res")
  old=$(awk -F'\t' '$1 == "state" || $1 == "lead"' <<<"$wr")
  if [ "$text" != "$old" ]; then
    # The round's events wait for a round whose state is stored, so a skipped write loses none.
    w=$(printf '%s\n' "$text" | python3 -I "$WR" watch-write --lead "$self_sid" 2>/dev/null) || { bad_round "worker records could not store the watch state: ${w%%$'\n'*}"; continue; }
  fi
  bad=0 held=$(jq -c .held <<<"$res")
  out=$(jq -r '.events[]' <<<"$res")
  [ -z "$out" ] || finish 0 "$out"
  [ "$(jq -r .open <<<"$res")" = true ] || finish 11 NONE
  pause
done
