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
# $1 lead session id, $2 this session id. Grants only when the STARTED line carries this session's full id after the worker name. Prints the granting call's CWD line, or CWD - when its result holds a CWD line that is not the one line directly before STARTED or holds a control character. 0 granted, 1 no grant record, 3 no readable lead transcript, 4 the lead transcript reads as a worker, 5 a session id that is no uuid, 6 more than one lead transcript, 7 jq failed on the transcript.
lead_granted_merge() {
  [[ $1 =~ $UUID_RE && $2 =~ $UUID_RE ]] || return 5
  local f t="" n=0 s="${2:0:8}" ids cmds cmd line text
  for f in "$(projects_root)"/*/"$1.jsonl"; do
    [ -r "$f" ] || continue
    t=$f; n=$((n + 1))
  done
  [ "$n" -gt 0 ] || return 3
  [ "$n" -eq 1 ] || return 6
  transcript_is_worker "$t" && return 4
  # Pass 1: tool_result ids whose last non-empty line is this session's STARTED line with its full id, from user records outside a sidechain. worker-spawn.sh prints that line last, and names the worker worker-<type>-<key>. The 8-character prefix only narrows the grep.
  text='.content | if type == "string" then . elif type == "array" then map(.text? // "") | join("\n") else "" end | sub("\n+$"; "") | split("\n")'
  ids=$(grep -F "STARTED $s worker-" "$t" | jq -r -R --arg s "$s" --arg full "$2" 'fromjson?
    | select(.type == "user" and (.isSidechain | not)) | .message.content | arrays | .[]
    | select(.type == "tool_result")
    | select('"$text"' | .[-1] // "" | test("^STARTED " + $s + " worker-[a-z0-9-]+ " + $full + "$"))
    | .tool_use_id' 2>/dev/null) || return 7
  [ -n "$ids" ] || return 1
  # Pass 2: Bash commands of assistant records outside a sidechain whose tool_use id is one of those ids, each after its id and a tab.
  cmds=$(grep -F 'worker-spawn.sh' "$t" | jq -r -R --arg ids "$ids" '($ids | split("\n")) as $ids | fromjson?
    | select(.type == "assistant" and (.isSidechain | not)) | .message.content | arrays | .[]
    | select(.type == "tool_use" and .name == "Bash" and (.id as $i | any($ids[]; . == $i)))
    | .id as $i | .input.command | strings | sub("\n+$"; "") | select(contains("\n") | not) | $i + "\t" + .' 2>/dev/null) || return 7
  while IFS= read -r line; do
    cmd=${line#*$'\t'}
    merge_spawn_call "$cmd" || continue
    # Pass 3: the CWD line of that call's own result, which worker-spawn.sh prints directly before STARTED as the canonical folder it started the worker in. A CWD line anywhere else prints CWD -.
    grep -F "STARTED $s worker-" "$t" | jq -r -R --arg i "${line%%$'\t'*}" 'fromjson?
      | select(.type == "user" and (.isSidechain | not)) | .message.content | arrays | .[]
      | select(.type == "tool_result" and .tool_use_id == $i)
      | '"$text"' | (map(select(startswith("CWD "))) | length) as $n | (.[-2] // "") as $p
      | if $n == 0 then empty elif $n == 1 and ($p | startswith("CWD ")) and ($p | test("[[:cntrl:]]") | not) then $p else "CWD -" end' 2>/dev/null || return 7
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
