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
# Copies of the lib and of watch-mr.sh in a plugin install folder, behind a symlinked folder, and in a checkout, plus a gh that always fails.
INST="$T/inst/.claude/plugins/cache/mkt/toolkit/1.0.0"
mkdir -p "$INST/scripts/lib" "$T/checkout/scripts/lib" "$T/bin"
for d in "$INST/scripts" "$T/checkout/scripts"; do cp "$LIB" "$d/lib/test-clock.sh"; cp "$TOOLKIT/scripts/watch-mr.sh" "$d/watch-mr.sh"; done
ln -s "$INST" "$T/link"
UPPER="$T/inst2/.claude/PLUGINS/CACHE/mkt/toolkit/1.0.0/scripts/lib"; mkdir -p "$UPPER"; cp "$LIB" "$UPPER/test-clock.sh"
printf '#!/bin/sh\nexit 1\n' > "$T/bin/gh"; chmod +x "$T/bin/gh"

N=0 F=""
# folder: a fresh case folder below the temp root, its path in D.
folder() { N=$((N + 1)); D="$T/tmp/c$N"; mkdir -p "$D"; }
# clockfile <content>: a test-clock file holding the content in a fresh case folder, its path in F.
clockfile() { folder; F="$D/test-clock"; printf '%s\n' "$1" > "$F"; }
# libcopy <lib file> <temp root> <clock variable or empty> <command...>: sources that lib file in a subshell, runs clock_init and the command, stdout in OUT, stderr in $T/err.
libcopy() {
  local src=$1 root=$2 var=$3; shift 3
  OUT="$( (
    export TMPDIR="$root"
    if [ -n "$var" ]; then export TOOLKIT_TEST_CLOCK="$var"; fi
    . "$src"
    clock_init tc
    "$@"
  ) 2>"$T/err")"
}
# lib <temp root> <clock variable or empty> <command...>: libcopy on the lib itself.
lib() { libcopy "$LIB" "$@"; }
# bare <folder> <clock variable>: sources test-clock.sh by its bare file name from that folder and prints state.
bare() { OUT="$( (cd "$1" && export TMPDIR="$T/tmp" TOOLKIT_TEST_CLOCK="$2" && . test-clock.sh && clock_init tc && state) 2>"$T/err")"; }
# watch <watch-mr.sh copy>: runs it against the always failing gh with the clock file F, a 1 s bound and a 1 s interval, stderr in $T/err.
watch() { TMPDIR="$T/tmp" TOOLKIT_TEST_CLOCK="$F" PATH="$T/bin:$PATH" "$BASH" "$1" github o/r 7 pipeline --sha 1111111 --bound 1s --interval 1 >/dev/null 2>"$T/err"; }
# kept: the count of announce lines on stderr and the clock file content, joined by a bar.
kept() { OUT="$(grep -c 'on the test clock' "$T/err")|$(cat "$F")"; }
first_err() { OUT="$(head -n 1 "$T/err")"; }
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

C="the clock stays off and silent for a lib copy under a plugin install folder"
if suite_case "$C"; then clockfile 0; libcopy "$INST/scripts/lib/test-clock.sh" "$T/tmp" "$F" state; is "$C" "|"; fi

C="the clock stays off for a lib copy reached through a symlinked folder that resolves into a plugin install folder"
if suite_case "$C"; then clockfile 0; libcopy "$T/link/scripts/lib/test-clock.sh" "$T/tmp" "$F" state; is "$C" "|"; fi

C="the clock stays off and silent for a lib copy under a plugin install folder spelled in upper case"
if suite_case "$C"; then clockfile 0; libcopy "$UPPER/test-clock.sh" "$T/tmp" "$F" state; is "$C" "|"; fi

C="sourcing the lib resets a SECONDS imported from the environment"
if suite_case "$C"; then OUT="$(env SECONDS=100000 "$BASH" -c '. "$1"; echo "$SECONDS"' _ "$LIB")"; within "$C" 0 1; fi

C="the clock is on for a lib copy outside a plugin install folder"
if suite_case "$C"; then clockfile 0; libcopy "$T/checkout/scripts/lib/test-clock.sh" "$T/tmp" "$F" state; is "$C" "$F|tc: on the test clock $F"; fi

C="the clock stays off when the lib is sourced by a bare file name"
if suite_case "$C"; then clockfile 0; bare "$T/checkout/scripts/lib" "$F"; is "$C" "|"; fi

C="watch-mr under a plugin install folder keeps the real clock and leaves the clock file alone"
if suite_case "$C"; then clockfile 0; watch "$INST/scripts/watch-mr.sh"; kept; is "$C" "0|0"; fi

C="watch-mr under a plugin install folder run by a relative path keeps the real clock"
if suite_case "$C"; then clockfile 0; (cd "$INST/scripts" && watch watch-mr.sh); kept; is "$C" "0|0"; fi

C="watch-mr outside a plugin install folder takes the clock and says so on its first stderr line"
if suite_case "$C"; then clockfile 0; watch "$T/checkout/scripts/watch-mr.sh"; first_err; is "$C" "watch-mr: on the test clock $F"; fi

suite_end
