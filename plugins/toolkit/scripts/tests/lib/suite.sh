#!/usr/bin/env bash
# Shared helpers for new script suites, bash 3.2 compatible. A suite sources this file, sets SUITE_SCRIPT, runs its cases and ends with suite_end.

SUITE_PASS=0
SUITE_FAIL=0
SUITE_SKIP=0
SUITE_SCRIPT="${SUITE_SCRIPT:-}"
_SUITE_OUTCOMES_OF=""
_SUITE_OUTCOMES=""
SUITE_ONLY=""
_SUITE_MATCHED=0

# Reads the suite's own arguments: none, or --only <pattern>.
suite_args() {
  if [ $# -eq 0 ]; then return 0; fi
  if [ $# -eq 2 ] && [ "$1" = --only ] && [ -n "$2" ]; then SUITE_ONLY=$2; return 0; fi
  echo "usage: ${0##*/} [--only <pattern>]" >&2; exit 2
}

# Succeeds when the named case runs: always without --only, else when the name holds the pattern as literal text, never as a glob.
suite_case() {
  [ -z "$SUITE_ONLY" ] && return 0
  case $1 in *"$SUITE_ONLY"*) _SUITE_MATCHED=$((_SUITE_MATCHED + 1)); return 0 ;; esac
  return 1
}

# Prints a FAIL line and returns 1 when --only matched no case.
suite_only_check() {
  if [ -z "$SUITE_ONLY" ] || [ "$_SUITE_MATCHED" -gt 0 ]; then return 0; fi
  printf 'FAIL --only %s matched no case\n' "$SUITE_ONLY"; return 1
}

# Makes a fresh temporary folder in SUITE_TMP that the shell removes on exit.
suite_tmp() {
  SUITE_TMP="$(mktemp -d -t suite.XXXXXX)" || { echo "FATAL: mktemp failed" >&2; exit 3; }
  trap 'rm -rf "$SUITE_TMP"' EXIT
}

ok() { printf 'ok %s\n' "$1"; SUITE_PASS=$((SUITE_PASS + 1)); }
no() { printf 'FAIL %s: %s\n' "$1" "${2:-}"; SUITE_FAIL=$((SUITE_FAIL + 1)); }
skip() { printf 'SKIP %s: %s\n' "$1" "${2:-}"; SUITE_SKIP=$((SUITE_SKIP + 1)); }

# Runs a command and sets OUT to its stdout, STATUS to the first line and CODE to the exit.
run() {
  OUT="$("$@")"
  CODE=$?
  STATUS="${OUT%%$'\n'*}"
}

# Succeeds when CODE is the exit that SUITE_SCRIPT lists for the outcome code on --outcomes.
want_code() {
  local exit_for
  if [ "$_SUITE_OUTCOMES_OF" != "$SUITE_SCRIPT" ]; then
    case "$SUITE_SCRIPT" in
      *.py) _SUITE_OUTCOMES="$(python3 -I "$SUITE_SCRIPT" --outcomes)" ;;
      *) _SUITE_OUTCOMES="$(bash "$SUITE_SCRIPT" --outcomes)" ;;
    esac || { echo "FATAL: $SUITE_SCRIPT --outcomes failed" >&2; exit 3; }
    _SUITE_OUTCOMES_OF="$SUITE_SCRIPT"
  fi
  exit_for="$(printf '%s\n' "$_SUITE_OUTCOMES" | awk -v c="$1" '$2 == c { print $3; exit }')"
  [ -n "$exit_for" ] && [ "${CODE:-}" = "$exit_for" ]
}

# Polls for a file every 0.1 s and fails after the given number of tries.
wait_for() {
  local i=0
  while [ "$i" -lt "$2" ]; do
    [ -e "$1" ] && return 0
    sleep 0.1
    i=$((i + 1))
  done
  return 1
}

# Prints the RESULT line that verify.sh's suite_pass reads, and exits 1 on any failure.
suite_end() {
  suite_only_check || SUITE_FAIL=$((SUITE_FAIL + 1))
  echo "RESULT: $SUITE_PASS passed, $SUITE_FAIL failed, $SUITE_SKIP skipped"
  [ "$SUITE_FAIL" -eq 0 ] || exit 1
  exit 0
}
