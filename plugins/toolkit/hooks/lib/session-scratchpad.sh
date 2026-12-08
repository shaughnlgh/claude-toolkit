# Sourced by session-start.sh, agent-model.sh, merge-guard.sh, merge-grant.sh, worker-spawn-mode.sh, worker-spawn.sh, worker-watch.sh, worker-remove.sh and lead-flow-guard.sh: the one definition of where Claude Code keeps a session's scratchpad.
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
# The scratch file names, shared by the worker-spawn-mode.sh hook, worker-spawn.sh, worker-watch.sh, worker-remove.sh and session-start.sh. The one place each name lives.
WORKER_SPAWN_MODE_FILE=worker-spawn-mode
WORKERS_FILE=workers
RUN_OPTIONS_FILE=flow-run-options
# Prints the newest plan-guide run options cache of session id $1.
session_run_options_file() { session_scratch_file "$1" "$RUN_OPTIONS_FILE"; }
# Prints the folder that holds Claude Code's transcript folders, one per project slug.
projects_root() { printf '%s\n' "${TOOLKIT_PROJECTS_DIR:-${CLAUDE_CONFIG_DIR:-$HOME/.claude}/projects}"; }
# Prints the newest workers file of session id $1.
session_workers_file() { session_scratch_file "$1" "$WORKERS_FILE"; }
# Runs "$@" under the mkdir lock of the workers file in scratchpad $1, so an append and a rewrite never overlap. A lock older than 10 s is broken, and a younger one still held after 5 s is left alone and the command runs anyway.
workers_locked() {
  local l="$1/workers.lock" i held="" rc m; shift
  for i in $(seq 25); do
    mkdir "$l" 2>/dev/null && { held=1; break; }
    m=$(stat -c %Y "$l" 2>/dev/null || stat -f %m "$l" 2>/dev/null) && [ $(($(date +%s) - m)) -ge 10 ] && rmdir "$l" 2>/dev/null
    sleep 0.2
  done
  [ -z "$held" ] || trap 'rmdir "$l" 2>/dev/null; exit 130' INT TERM HUP
  "$@"; rc=$?
  [ -z "$held" ] || { trap - INT TERM HUP; rmdir "$l" 2>/dev/null; }
  return "$rc"
}
# True when transcript $1 belongs to a worker session: its template line opens its first user record, or worker-spawn.sh named it worker-. A line that is not JSON is skipped.
transcript_is_worker() {
  [ -f "$1" ] || return 1
  head -n 200 "$1" | jq -e -n -R '[inputs | fromjson? | select(.type == "user")] | first // {} | ((.message.content | if type == "string" then . elif type == "array" then (map(select(.type == "text") | .text) | first // "") else "" end) | startswith("You are the worker session"))' >/dev/null 2>&1 && return 0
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
# Prints the records of the lead that dir $1 holds and dir $2 lacks, one file name per line.
carry_missing() {
  local f
  for f in "$WORKERS_FILE" "$RUN_OPTIONS_FILE"; do
    if [ -f "$1/$f" ] && ! [ -f "$2/$f" ]; then printf '%s\n' "$f"; fi
  done
  return 0
}
# Copies the workers and flow-run-options files that scratchpad $1 lacks from the latest earlier session that transcript $2 descends from, and prints one line saying what it did. Candidates are the sibling session folders of $1 whose names hold only letters, digits, _ and -.
lead_records_carry() {
  local own=$1 t=$2 sid base d cid pos best="" bestpos=-1 f copied="" cands=() mine=""
  sid=$(basename "$(dirname "$own")"); base=$(dirname "$(dirname "$own")")
  case "$sid" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  [ -f "$t" ] || return 0
  [ -f "$own/$WORKERS_FILE" ] && [ -f "$own/$RUN_OPTIONS_FILE" ] && return 0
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
  for f in $(carry_missing "$best" "$own"); do
    cp -p "$best/$f" "$own/$f" && copied+="${copied:+ and }$f" || printf 'Scratchpad carry failed: could not copy %s from %s into %s.\n' "$f" "$best" "$own"
  done
  [ -z "$copied" ] || printf 'Scratchpad moved: this session id changed, so the toolkit copied %s from %s into %s. Use %s as the scratchpad.\n' "$copied" "$best" "$own" "$own"
}
