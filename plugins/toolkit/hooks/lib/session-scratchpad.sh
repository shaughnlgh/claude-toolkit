# Sourced by session-start.sh, agent-model.sh, merge-guard.sh, merge-grant.sh, worker-spawn-mode.sh, worker-spawn.sh, worker-watch.sh, lead-flow-guard.sh and the worker records real-use check: the one definition of where Claude Code keeps a session's scratchpad.
# Prints the folder that holds every session's scratchpad slug folders.
scratchpad_root() { printf '/tmp/claude-%s\n' "$(id -u)"; }
# Prints each scratchpad directory of session id $1, one per line, and nothing for an id that is not a plain id.
session_scratchpads() {
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  local d
  for d in "$(scratchpad_root)"/*/"$1"/scratchpad; do
    [ -d "$d" ] && printf '%s\n' "$d"
  done
  return 0
}
# Prints the newest <scratchpad>/$2 of session id $1, because two slug directories can hold one session.
session_scratch_file() {
  local d best=""
  while IFS= read -r d; do
    [ -f "$d/$2" ] || continue
    if [ -z "$best" ] || [ "$d/$2" -nt "$best" ]; then best="$d/$2"; fi
  done < <(session_scratchpads "$1")
  [ -n "$best" ] && printf '%s\n' "$best"
  return 0
}
# The scratch file names, shared by the worker-spawn-mode.sh hook, worker-spawn.sh, agent-model.sh and session-start.sh. The one place each name lives.
WORKER_SPAWN_MODE_FILE=worker-spawn-mode
RUN_OPTIONS_FILE=flow-run-options
# Prints the newest plan-guide run options cache of session id $1.
session_run_options_file() { session_scratch_file "$1" "$RUN_OPTIONS_FILE"; }
# Prints the folder that holds Claude Code's transcript folders, one per project slug.
projects_root() { printf '%s\n' "${TOOLKIT_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"; }
# The transcript lines that the worker check reads its first user record from. merge-grant.sh builds its probe's top from the same count.
TRANSCRIPT_HEAD_LINES=200
# True when transcript $1 belongs to a worker session: its template line opens its first user record, or worker-spawn.sh named it worker-. A line that is not JSON is skipped.
transcript_is_worker() {
  [ -f "$1" ] || return 1
  head -n "$TRANSCRIPT_HEAD_LINES" "$1" | jq -e -n -R '[inputs | fromjson? | select(.type == "user")] | first // {} | ((.message.content | if type == "string" then . elif type == "array" then (map(select(.type == "text") | .text) | first // "") else "" end) | startswith("You are the worker session"))' >/dev/null 2>&1 && return 0
  grep -o '"customTitle":"[^"]*"' "$1" 2>/dev/null | tail -n 1 | grep -q '"customTitle":"worker-'
}
# Prints the sorted message uuids of transcript $1, which a fork, resume or compact keeps.
transcript_uuids() { grep -oE '"uuid":"[0-9a-f-]{36}"' "$1" 2>/dev/null | sort -u; }
# True when the uuid list $1 and transcript $2 share a message uuid.
uuids_in_transcript() {
  [ -f "$2" ] || return 1
  # head ends comm early, and the substitution hides the SIGPIPE status that a caller's pipefail would read.
  [ -n "$(comm -12 <(printf '%s\n' "$1") <(transcript_uuids "$2") | head -n 1)" ]
}
# Prints the flow-run-options file name when dir $1 holds that file and dir $2 lacks it.
carry_missing() {
  if [ -f "$1/$RUN_OPTIONS_FILE" ] && ! [ -f "$2/$RUN_OPTIONS_FILE" ]; then printf '%s\n' "$RUN_OPTIONS_FILE"; fi
  return 0
}
# Copies the flow-run-options file that scratchpad $1 lacks from the latest earlier session that transcript $2 descends from, and prints one line saying what it did. Candidates are the sibling session folders of $1 whose names hold only letters, digits, _ and -.
lead_records_carry() {
  local own=$1 t=$2 sid base d cid pos best="" bestpos=-1 cands=() mine=""
  sid=$(basename "$(dirname "$own")"); base=$(dirname "$(dirname "$own")")
  case "$sid" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  [ -f "$t" ] || return 0
  [ -f "$own/$RUN_OPTIONS_FILE" ] && return 0
  for d in "$base"/*/scratchpad; do
    cid=$(basename "$(dirname "$d")"); [ "$cid" = "$sid" ] && continue
    case "$cid" in ''|*[!A-Za-z0-9_-]*) continue ;; esac
    [ -n "$(carry_missing "$d" "$own")" ] && cands+=("$d")
  done
  [ ${#cands[@]} -gt 0 ] || return 0
  transcript_is_worker "$t" && return 0
  mine=$(transcript_uuids "$t")
  for d in "${cands[@]}"; do
    cid=$(basename "$(dirname "$d")")
    pos=$(grep -boF "$d" "$t" | tail -n 1 | cut -d: -f1)
    [ -n "$pos" ] && [ "$pos" -gt "$bestpos" ] || continue
    uuids_in_transcript "$mine" "$(dirname "$t")/$cid.jsonl" && { best=$d; bestpos=$pos; }
  done
  [ -n "$best" ] || return 0
  mkdir -p "$own" || { printf 'Scratchpad carry failed: could not create %s, so nothing was copied from %s.\n' "$own" "$best"; return 0; }
  cp -p "$best/$RUN_OPTIONS_FILE" "$own/$RUN_OPTIONS_FILE" || { printf 'Scratchpad carry failed: could not copy %s from %s into %s.\n' "$RUN_OPTIONS_FILE" "$best" "$own"; return 0; }
  printf 'Scratchpad moved: this session id changed, so the toolkit copied %s from %s into %s. Use %s as the scratchpad.\n' "$RUN_OPTIONS_FILE" "$best" "$own" "$own"
}
