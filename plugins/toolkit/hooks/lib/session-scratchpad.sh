# Sourced by session-start.sh, agent-model.sh, worker-spawn-mode.sh, worker-spawn.sh, worker-watch.sh and worker-remove.sh: the one definition of where Claude Code keeps a session's scratchpad.
# Prints each scratchpad directory of session id $1, one per line, and nothing for an id that is not a plain id.
session_scratchpads() {
  case "$1" in ''|*[!A-Za-z0-9_-]*) return 0 ;; esac
  local d
  for d in /tmp/claude-"$(id -u)"/*/"$1"/scratchpad; do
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
# Prints the newest plan-guide run options cache of session id $1. The one place the cache file name lives.
session_run_options_file() { session_scratch_file "$1" flow-run-options; }
# The worker session scratch file names, shared by the worker-spawn-mode.sh hook, worker-spawn.sh, worker-watch.sh, worker-remove.sh and session-start.sh.
WORKER_SPAWN_MODE_FILE=worker-spawn-mode
WORKERS_FILE=workers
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
