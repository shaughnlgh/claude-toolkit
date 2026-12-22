# Sourced by worker-watch.sh, watch-mr.sh and seat-queue.sh. Always off when the physical folder of this file lies in a plugins/cache install tree. Elsewhere off unless TOOLKIT_TEST_CLOCK names a file, not a symlink, called test-clock, holding whole seconds, in a folder below the temp folder.
# The physical folder of this file, read before a caller can cd, and empty when it cannot be read.
CLOCK_HOME=${BASH_SOURCE[0]:-}
case $CLOCK_HOME in */*) CLOCK_HOME=$(CDPATH='' cd -- "${CLOCK_HOME%/*}/" 2>/dev/null && pwd -P) || CLOCK_HOME="" ;; *) CLOCK_HOME="" ;; esac
CLOCK_FILE="" CLOCK_SKEW=0 SECONDS=0
clock_init() {
  case $CLOCK_HOME in '' | */[Pp][Ll][Uu][Gg][Ii][Nn][Ss]/[Cc][Aa][Cc][Hh][Ee] | */[Pp][Ll][Uu][Gg][Ii][Nn][Ss]/[Cc][Aa][Cc][Hh][Ee]/*) return 0 ;; esac
  local f=${TOOLKIT_TEST_CLOCK:-} v="" root dir
  [ -n "$f" ] && [ -f "$f" ] && [ ! -L "$f" ] && [ "${f##*/}" = test-clock ] || return 0
  read -r v < "$f" 2>/dev/null; [[ $v =~ ^[0-9]+$ ]] || return 0
  root=$(cd "${TMPDIR:-/tmp}" 2>/dev/null && pwd -P) || return 0
  case $f in */*) dir=${f%/*} ;; *) dir=. ;; esac
  dir=$(cd "$dir" 2>/dev/null && pwd -P) || return 0
  case $dir/ in "$root"/?*/) ;; *) return 0 ;; esac
  CLOCK_FILE=$dir/test-clock CLOCK_SKEW=$((10#$v))
  printf '%s: on the test clock %s\n' "$1" "$CLOCK_FILE" >&2
}
now() { echo $(( $(date +%s) + CLOCK_SKEW )); }
nap() {
  [ -n "$CLOCK_FILE" ] || { sleep "$1"; return; }
  CLOCK_SKEW=$((CLOCK_SKEW + $1)); SECONDS=$((SECONDS + $1))
  printf '%s\n' "$CLOCK_SKEW" > "$CLOCK_FILE"
}
# Age and stamp of a mark the script itself ages, on the same clock as now().
clock_age() { local m; m=$(stat -c %Y "$1" 2>/dev/null || stat -f %m "$1" 2>/dev/null) || return 1; echo $(( $(now) - m )); }
clock_touch() {
  [ -n "$CLOCK_FILE" ] || { touch "$1"; return; }
  local n t; n=$(now)
  t=$(date -r "$n" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$n" +%Y%m%d%H%M.%S) && touch -t "$t" "$1"
}
