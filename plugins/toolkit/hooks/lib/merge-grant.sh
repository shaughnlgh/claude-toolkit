# Sourced by merge-guard.sh and worker-spawn-mode.sh: a lead's merge grant (its spawn shape and the read of its transcript) and the heredoc rule both hooks share.
# lead_granted_merge needs session-scratchpad.sh sourced too.
MERGE_SPAWN_RE='^bash +[^ ;&|<>(){}]*/scripts/worker-spawn[.]sh( +[^;&|<>(){}]*)?$'
UUID_RE='^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
# Prints $1 with each quoted span, read left to right as a shell reads it, replaced by Q.
mask_quotes() { sed -E -e "s/'[^']*'|\"[^\"]*\"/Q/g" <<<"$1"; }
# True when $1 holds --merge as a word of its own outside quotes, which is no option's value and no part of a trailing comment.
has_merge_flag() {
  local w skip=0; local -a a
  read -ra a <<<"$(mask_quotes "$1" | sed -E 's/(^| )#.*$//')"
  for w in "${a[@]}"; do
    if [ "$skip" = 1 ]; then skip=0; continue; fi
    case $w in
      --merge) return 0 ;;
      --scratchpad | --type | --key | --plan | --note | --lead-name | --model | --effort | --task-file | --cwd) skip=1 ;;  # the options worker-spawn.sh reads a value for
    esac
  done
  return 1
}
# True when $1 is one plain worker-spawn.sh call that passes --merge as an argument outside quotes.
merge_spawn_call() {
  [[ $1 != *[[:cntrl:]]* && $1 != *[\\\$\`]* ]] || return 1
  [[ $(mask_quotes "$1") =~ $MERGE_SPAWN_RE ]] && has_merge_flag "$1"
}
# Prints the one value of option $2 in the spawn call $1, quotes removed. Fails when the option is absent or given twice.
spawn_value() {
  local rest=$1 w v="" n=0 next=0
  while [[ $rest =~ ^\ *((\'[^\']*\'|\"[^\"]*\"|[^\ \'\"]+)+)(.*)$ ]]; do
    [[ ${BASH_REMATCH[1]} == \#* ]] && break  # a trailing comment, as has_merge_flag reads it
    w=$(sed -E "s/'([^']*)'|\"([^\"]*)\"/\1\2/g" <<<"${BASH_REMATCH[1]}"); rest=${BASH_REMATCH[3]}
    if [ "$next" = 1 ]; then v=$w; n=$((n + 1)); next=0; elif [ "$w" = "$2" ]; then next=1; fi
  done
  [ "$n" = 1 ] && printf '%s\n' "$v"
}
GRANT_WINDOW_BYTES=2097152
GRANT_ROLE_BYTES=2097152
# $1 lead session id, $2 this session id, $3 the lead transcript's byte size that worker-spawn.sh recorded in this session's first prompt, $4 an empty temporary folder that the caller removes. Reads only the transcript's lines up to and including its first user record, within its first TRANSCRIPT_HEAD_LINES lines and GRANT_ROLE_BYTES bytes, and GRANT_WINDOW_BYTES on each side of $3.
# Grants only when the STARTED line carries this session's full id after the worker name. Prints the granting call's CWD line, or CWD - when its result holds a CWD line that is not the one line directly before STARTED or holds a control character, then PLAN and NOTE with that call's --plan and --note values, - for an option absent or given twice, and LEADCWD with the absolute cwd of the call's own transcript record, - when it has none.
# 0 granted, 1 no grant record, 3 no readable lead transcript, 4 the lead transcript reads as a worker, 5 a session id that is no uuid, 6 more than one lead transcript, 7 jq failed on the transcript, 8 an offset that is no whole number, 9 a transcript shorter than the offset, 10 no first user record that ends within the first TRANSCRIPT_HEAD_LINES lines and GRANT_ROLE_BYTES bytes, 11 a failed transcript read.
lead_granted_merge() {
  [[ $1 =~ $UUID_RE && $2 =~ $UUID_RE ]] || return 5
  [[ $3 =~ ^[0-9]{1,18}$ ]] || return 8
  [ -d "$4" ] || return 11
  local f t="" n=0 sz
  for f in "$(projects_root)"/*/"$1.jsonl"; do
    [ -r "$f" ] || continue
    t=$f; n=$((n + 1))
  done
  [ "$n" -gt 0 ] || return 3
  [ "$n" -eq 1 ] || return 6
  sz=$(wc -c <"$t") && sz=${sz//[[:space:]]/} && [[ $sz =~ ^[0-9]+$ ]] || return 11
  ((sz >= 10#$3)) || return 9
  grant_window_read "$2" "$t" "$((10#$3))" "$sz" "$4"
}
# $1 this session id, $2 lead transcript, $3 offset, $4 transcript size at the size read, $5 empty temporary folder. The body of lead_granted_merge, with its return codes.
grant_window_read() {
  local s="${1:0:8}" t=$2 W=$GRANT_WINDOW_BYTES start=0 want win="$5/win" top="$5/top" probe="$5/probe" ids cmds cmd line rest lcwd text
  [ "$3" -le "$W" ] || start=$(($3 - W))
  # Plain file reads, because a head that stops a pipe early would fail its writer with SIGPIPE.
  head -c "$GRANT_ROLE_BYTES" "$t" >"$5/raw" && head -n "$TRANSCRIPT_HEAD_LINES" "$5/raw" >"$5/head" || return 11
  # The top keeps the lines up to and including the first user record, which the worker check reads. A record cut by the byte cap is no JSON.
  jq -r -n -R 'label $u | inputs | ., (select((fromjson? | .type) == "user") | break $u)' "$5/head" >"$top" 2>/dev/null || return 11
  tail -n 1 "$top" | jq -e -R 'fromjson? | .type == "user"' >/dev/null 2>&1 || return 10
  tail -c +$((start + 1)) "$t" | head -c $((2 * W)) >"$win"
  # The window's byte count proves the read, because tail can end on SIGPIPE once head has read enough.
  want=$(($4 - start)); [ "$want" -le $((2 * W)) ] || want=$((2 * W))
  (($(wc -c <"$win") >= want)) || return 11
  cat "$top" "$win" >"$probe" || return 11
  transcript_is_worker "$probe" && return 4
  # Pass 1: tool_result ids whose last non-empty line is this session's STARTED line with its full id, from user records outside a sidechain. worker-spawn.sh prints that line last, and names the worker worker-<type>-<key>. The 8-character prefix only narrows the grep.
  text='.content | if type == "string" then . elif type == "array" then map(.text? // "") | join("\n") else "" end | sub("\n+$"; "") | split("\n")'
  ids=$(grep -F "STARTED $s worker-" "$win" | jq -r -R --arg s "$s" --arg full "$1" 'fromjson?
    | select(.type == "user" and (.isSidechain | not)) | .message.content | arrays | .[]
    | select(.type == "tool_result")
    | select('"$text"' | .[-1] // "" | test("^STARTED " + $s + " worker-[a-z0-9-]+ " + $full + "$"))
    | .tool_use_id' 2>/dev/null) || return 7
  [ -n "$ids" ] || return 1
  # Pass 2: Bash commands of assistant records outside a sidechain whose tool_use id is one of those ids, each after its id, the record's absolute cwd or -, and a tab after each.
  cmds=$(grep -F 'worker-spawn.sh' "$win" | jq -r -R --arg ids "$ids" '($ids | split("\n")) as $ids | fromjson?
    | select(.type == "assistant" and (.isSidechain | not)) | ((.cwd | strings | select(test("^/[^[:cntrl:]]*$"))) // "-") as $w | .message.content | arrays | .[]
    | select(.type == "tool_use" and .name == "Bash" and (.id as $i | any($ids[]; . == $i)))
    | .id as $i | .input.command | strings | sub("\n+$"; "") | select(contains("\n") | not) | $i + "\t" + $w + "\t" + .' 2>/dev/null) || return 7
  while IFS= read -r line; do
    rest=${line#*$'\t'} lcwd=${rest%%$'\t'*}
    cmd=${rest#*$'\t'}
    merge_spawn_call "$cmd" || continue
    # Pass 3: the CWD line of that call's own result, which worker-spawn.sh prints directly before STARTED as the canonical folder it started the worker in. A CWD line anywhere else prints CWD -.
    grep -F "STARTED $s worker-" "$win" | jq -r -R --arg i "${line%%$'\t'*}" 'fromjson?
      | select(.type == "user" and (.isSidechain | not)) | .message.content | arrays | .[]
      | select(.type == "tool_result" and .tool_use_id == $i)
      | '"$text"' | (map(select(startswith("CWD "))) | length) as $n | (.[-2] // "") as $p
      | if $n == 0 then empty elif $n == 1 and ($p | startswith("CWD ")) and ($p | test("[[:cntrl:]]") | not) then $p else "CWD -" end' 2>/dev/null || return 7
    printf 'PLAN %s\nNOTE %s\nLEADCWD %s\n' "$(spawn_value "$cmd" --plan || echo -)" "$(spawn_value "$cmd" --note || echo -)" "$lcwd"
    return 0
  done <<<"$cmds"
  return 1
}
# Strips heredoc bodies, because a quoted body is text. A body fed to a shell (bash, sh, zsh) stays.
strip_heredocs() {
  local line delim="" tabs=0 keep=0 l
  while IFS= read -r line || [ -n "$line" ]; do
    if [ -n "$delim" ]; then
      l=$line; [ "$tabs" = 1 ] && l=${l#"${l%%[!$'\t']*}"}
      [ "$l" = "$delim" ] && delim=""
      [ "$keep" = 1 ] && printf '%s\n' "$line"
      continue
    fi
    printf '%s\n' "$line"
    if [[ $line =~ ^(.*[^<])?'<<'(-?)[[:space:]]*[\'\"]?([A-Za-z_][A-Za-z0-9_]*) ]]; then
      delim=${BASH_REMATCH[3]} tabs=0 keep=0
      [ -z "${BASH_REMATCH[2]}" ] || tabs=1
      [[ ${BASH_REMATCH[1]} =~ (^|[[:space:];\&\|\(])(bash|sh|zsh)([[:space:]]|$) ]] && keep=1
    fi
  done <<<"$1"
}
