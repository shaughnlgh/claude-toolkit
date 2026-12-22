# Sourced after lib/test-clock.sh, because limit_of reads its now(). Reads a usage limit from a session transcript.
# limit_of <sid> <projects root> prints '<resetsAt> <line uuid> <rateLimitType>' when the session's newest assistant line is a usage-limit error, nothing otherwise.
# A line with no resetsAt resets five hours after its timestamp, or five hours after the transcript's mtime when the timestamp is missing or unreadable.
limit_of() {
  [[ $1 =~ ^[A-Za-z0-9-]{1,64}$ ]] || return 0
  local f; for f in "$2"/*/"$1".jsonl; do [ -f "$f" ] && break; done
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
