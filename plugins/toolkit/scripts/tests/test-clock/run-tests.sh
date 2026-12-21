#!/usr/bin/env bash
# Behavior suite for lib/test-clock.sh. Every case sources the lib in its own subshell, with TMPDIR set to a folder under mktemp -d.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
LIB="$TOOLKIT/scripts/lib/test-clock.sh"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset TOOLKIT_TEST_CLOCK
mkdir -p "$T/tmp" "$T/other"

N=0 F=""
# folder: a fresh case folder below the temp root, its path in D.
folder() { N=$((N + 1)); D="$T/tmp/c$N"; mkdir -p "$D"; }
# clockfile <content>: a test-clock file holding the content in a fresh case folder, its path in F.
clockfile() { folder; F="$D/test-clock"; printf '%s\n' "$1" > "$F"; }
# lib <temp root> <clock variable or empty> <command...>: sources the lib in a subshell, runs clock_init and the command, stdout in OUT, stderr in $T/err.
lib() {
  local root=$1 var=$2; shift 2
  OUT="$( (
    export TMPDIR="$root"
    if [ -n "$var" ]; then export TOOLKIT_TEST_CLOCK="$var"; fi
    . "$LIB"
    clock_init tc
    "$@"
  ) 2>"$T/err")"
}
mtime() { stat -c %Y "$1" 2>/dev/null || stat -f %m "$1"; }
ms() { perl -MTime::HiRes=time -e 'printf "%d\n", time * 1000'; }
state() { printf '%s|%s' "$CLOCK_FILE" "$(cat "$T/err")"; }
nap_secs() { local s=$SECONDS; nap "$1"; echo $((SECONDS - s)); }
nap_ms() { local a; a=$(ms); nap "$1"; echo $(( $(ms) - a )); }
nap_file() { nap "$1"; cat "$CLOCK_FILE"; }
now_skew() { local d; d=$(date +%s); echo $(( $(now) - d )); }
touch_vs_now() { clock_touch "$1"; echo $(( $(now) - $(mtime "$1") )); }
touch_vs_date() { clock_touch "$1"; echo $(( $(date +%s) - $(mtime "$1") )); }
age_of_plain() { touch "$1"; clock_age "$1"; }

is() { if [ "$OUT" = "$2" ]; then ok "$1"; else no "$1" "got '$OUT', want '$2'"; fi; }
# within <name> <low> <high>: OUT is a whole number from low to high.
within() {
  case $OUT in ''|-|*[!0-9-]*|?*-*) no "$1" "got '$OUT'"; return ;; esac
  if [ "$OUT" -ge "$2" ] && [ "$OUT" -le "$3" ]; then ok "$1"; else no "$1" "got $OUT, want $2 to $3"; fi
}

C="the clock is off when TOOLKIT_TEST_CLOCK is unset"
if suite_case "$C"; then lib "$T/tmp" "" state; is "$C" "|"; fi

C="the clock is off for a file that does not exist"
if suite_case "$C"; then folder; lib "$T/tmp" "$D/test-clock" state; is "$C" "|"; fi

C="the clock is off for a file not named test-clock"
if suite_case "$C"; then folder; printf '0\n' > "$D/clock"; lib "$T/tmp" "$D/clock" state; is "$C" "|"; fi

C="the clock is off for a file outside the temp folder"
if suite_case "$C"; then clockfile 0; lib "$T/other" "$F" state; is "$C" "|"; fi

C="the clock is off for a file directly in the temp root"
if suite_case "$C"; then printf '0\n' > "$T/tmp/test-clock"; lib "$T/tmp" "$T/tmp/test-clock" state; is "$C" "|"; fi

C="the clock is off for a file that holds no whole seconds"
if suite_case "$C"; then clockfile 12a; lib "$T/tmp" "$F" state; is "$C" "|"; fi

C="the clock is off for a test-clock symlink"
if suite_case "$C"; then clockfile 0; mv "$F" "$D/target"; ln -s "$D/target" "$F"; lib "$T/tmp" "$F" state; is "$C" "|"; fi

C="the clock reads a skew with a leading zero as base 10"
if suite_case "$C"; then clockfile 010; lib "$T/tmp" "$F" now_skew; within "$C" 10 11; fi

C="the clock is on for a valid file and says so on its first stderr line"
if suite_case "$C"; then clockfile 0; lib "$T/tmp" "$F" state; is "$C" "$F|tc: on the test clock $F"; fi

C="nap 1 with the clock off sleeps on the real clock for at least 1 s"
if suite_case "$C"; then lib "$T/tmp" "" nap_secs 1; within "$C" 1 30; fi

C="nap 5 on the test clock returns in under 1 s"
if suite_case "$C"; then clockfile 0; lib "$T/tmp" "$F" nap_ms 5; within "$C" 0 999; fi

C="nap 5 on the test clock raises SECONDS by at least 5"
if suite_case "$C"; then clockfile 0; lib "$T/tmp" "$F" nap_secs 5; within "$C" 5 30; fi

C="nap on the test clock writes the new skew to the clock file"
if suite_case "$C"; then clockfile 7; lib "$T/tmp" "$F" nap_file 3; is "$C" 10; fi

C="now on the test clock adds the skew to date +%s"
if suite_case "$C"; then clockfile 100; lib "$T/tmp" "$F" now_skew; within "$C" 100 101; fi

C="clock_touch on the test clock at a skew of 100 stamps within 1 s of now"
if suite_case "$C"; then clockfile 100; lib "$T/tmp" "$F" touch_vs_now "$D/mark"; within "$C" 0 1; fi

C="clock_touch with the clock off stamps within 1 s of date +%s"
if suite_case "$C"; then folder; lib "$T/tmp" "" touch_vs_date "$D/mark"; within "$C" 0 1; fi

C="clock_age on the test clock at a skew of 100 reads a plain touch as at least 100 s old"
if suite_case "$C"; then clockfile 100; lib "$T/tmp" "$F" age_of_plain "$D/mark"; within "$C" 100 101; fi

suite_end
