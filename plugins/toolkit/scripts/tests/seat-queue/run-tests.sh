#!/usr/bin/env bash
# Hermetic behavior suite for seat-queue.sh. Builds a throwaway repo with two linked worktrees
# under .claude/worktrees/, feeds a per-case agents JSON through TOOLKIT_AGENTS_FILE or a stub
# claude on the PATH with a per-round counter, and uses live background pids and an exited pid.
# No network, no real claude binary.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SQ="$HERE/../../seat-queue.sh"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

unset TOOLKIT_TEST_CLOCK
T="$(mktemp -d "${TMPDIR:-/tmp}/seatq.XXXXXX")"
sleep 120 & LIVE=$!
sleep 120 & L2=$!
sleep 120 & L3=$!
sleep 120 & L4=$!
trap '{ kill "$LIVE" "$L2" "$L3" "$L4"; wait "$LIVE" "$L2" "$L3" "$L4"; } 2>/dev/null; rm -rf "$T"' EXIT
sh -c 'exit 0' & DEAD=$!; wait "$DEAD"

MAIN="$T/main"
git -C "$T" init -q -b trunk main
git -C "$MAIN" config user.email t@t.invalid
git -C "$MAIN" config user.name t
git -C "$MAIN" config commit.gpgsign false
git -C "$MAIN" commit -q --allow-empty -m c1 --no-verify >/dev/null
WT="$MAIN/.claude/worktrees/wt"; WT2="$MAIN/.claude/worktrees/wt2"
git -C "$MAIN" worktree add -q -b wt "$WT" >/dev/null 2>&1
git -C "$MAIN" worktree add -q -b wt2 "$WT2" >/dev/null 2>&1
Q="$MAIN/.git/toolkit-seat-queue"

# The stub answers agents.<round>.json, else agents.last.json, from the dir that STUB names.
S="$T/stub"; mkdir -p "$T/bin" "$S"
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
n=$(( $(cat "$STUB/n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STUB/n"
if [ -f "$STUB/agents.$n.json" ]; then cat "$STUB/agents.$n.json"; else cat "$STUB/agents.last.json"; fi
STUB
chmod +x "$T/bin/claude"

export TOOLKIT_AGENTS_FILE="$T/agents.json"
row() { printf '{"pid":%s,"sessionId":"%s","cwd":"%s","name":"session %s","status":"busy","kind":"interactive"}' "$1" "$2" "$3" "$2"; }
agents() { local IFS=,; printf '[%s]' "$*" > "$TOOLKIT_AGENTS_FILE"; }
stub() { local f=$1 IFS=,; shift; printf '[%s]' "$*" > "$S/$f"; }
enter() { mkdir -p "$Q"; if [ -n "${3:-}" ]; then printf 'seated\n' > "$Q/$1-$2"; else : > "$Q/$1-$2"; fi; }
# The suite's test clock: the wall clock plus the skew the queue's skipped waits wrote.
tnow() { local s=0; read -r s 2>/dev/null < "$T/test-clock"; echo $(( $(date +%s) + ${s:-0} )); }
aged() { perl -e '$t = $ARGV[2] - $ARGV[0]; utime $t, $t, $ARGV[1]' -- "$1" "$2" "$(tnow)"; }
# The clock path of a call: the suite's test clock, or with REAL=1 a path that does not exist, so the call runs on the real clock.
clk() { if [ -n "${REAL:-}" ]; then echo "$T/no-clock/test-clock"; else echo "$T/test-clock"; fi; }
# Checks that the first stderr line of a test-clock call is the announce line, then drops it.
announced() {
  [ -z "${REAL:-}" ] || return 0
  local first=""; IFS= read -r first < "$1"
  case $first in "seat-queue: on the test clock "*) tail -n +2 "$1" > "$1.t" && mv "$1.t" "$1" ;; *) no "a test-clock call printed no announce line first: $first" ;; esac
}
q() { OUT="$(TOOLKIT_TEST_CLOCK="$(clk)" bash "$SQ" "$@" 2>"$T/e1")"; RC=$?; announced "$T/e1"; cat "$T/e1" >> "$T/err"; }
qe() { OUT="$(TOOLKIT_TEST_CLOCK="$(clk)" bash "$SQ" "$@" 2>"$T/e")"; RC=$?; announced "$T/e"; }
qs() { OUT="$(env -u TOOLKIT_AGENTS_FILE STUB="$S" PATH="$T/bin:$PATH" TOOLKIT_TEST_CLOCK="$(clk)" bash "$SQ" "$@" 2>"$T/e1")"; RC=$?; announced "$T/e1"; cat "$T/e1" >> "$T/err"; }
reset() { rm -rf "$Q" "$S"; mkdir -p "$S"; echo 0 > "$T/test-clock"; }
names() { ls -1 "$Q" 2>/dev/null | grep -E '^[0-9]{10}-[A-Za-z0-9-]+$' | tr '\n' ' '; }
tagged() { printf '%s\n' "$OUT" | grep -E '^(seated|waiter): ' | awk -F'\t' '{ split($1, a, ":"); printf "%s %s;", a[1], $4 }'; }

reset; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self me
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ] && [ "$(ls -A "$Q" | grep -cE '^[0-9]{10}-me$')" -eq 1 ]; } && ok "1 join on a free seat prints TURN and creates one entry" || no "1 free join (rc=$RC): $OUT [$(ls -A "$Q")]"

[ "$(cat "$Q"/*-me)" = seated ] && ok "2 a TURN join marks its entry seated" || no "2 seated mark: '$(cat "$Q"/*-me)'"

reset; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 1 0" ]; } && ok "3 an unqueued main-checkout holder gives WAIT 0 1 1 0" || no "3 unqueued holder (rc=$RC): $OUT"

reset; enter 1000000000 s2; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 1 0 0 0" ]; } && ok "4 an older waiting entry gives WAIT 1 0 0 0" || no "4 waiter ahead (rc=$RC): $OUT"

reset; enter 1000000000 s2 seated; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 0 0" ]; } && ok "5 a seated entry in a worktree holds the seat" || no "5 seated elsewhere (rc=$RC): $OUT"

reset; enter 9999999999 s2 seated; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 0 0" ]; } && ok "6 a seated entry that sorts after the joiner holds the seat" || no "6 seated later (rc=$RC): $OUT"

reset; enter 1000000000 s1; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 1 1 0 0" ]; } && ok "7 a main-checkout holder with an entry is not unqueued" || no "7 queued holder (rc=$RC): $OUT"

reset; enter 1000000000 me; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
[ "$(names)" = "1000000000-me " ] && ok "8 a second join keeps one entry under its first name" || no "8 rejoin entries: $(names)"

reset; enter 1000000000 s2; touch "$Q/.miss-s2"; aged 60 "$Q/.miss-s2"
agents "$(row "$LIVE" me "$WT")" "$(row "$DEAD" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$OUT" = TURN ] && [ ! -e "$Q/1000000000-s2" ]; } && ok "9 a second miss removes a dead waiter and the join gets TURN" || no "9 dead waiter (rc=$RC): $OUT [$(names)]"

reset; enter 1000000000 s2 seated; agents "$(row "$LIVE" me "$WT")" "$(row "$DEAD" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 0 0" ]; } && ok "10 one missed read keeps a dead seated entry" || no "10 first miss (rc=$RC): $OUT"

aged 60 "$Q/.miss-s2"; q join "$MAIN" --self me
[ "$OUT" = TURN ] && ok "11 a second miss a minute later removes the seated entry" || no "11 second miss (rc=$RC): $OUT"

reset; enter 1000000000 s2; touch "$Q/.miss-s2"; aged 700 "$Q/.miss-s2"
agents "$(row "$LIVE" me "$WT")" "$(row "$DEAD" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 1 0 0 0" ]; } && ok "12 a miss marker older than 10 minutes restarts the count" || no "12 old marker (rc=$RC): $OUT"

reset; enter 1000000000 s2; touch "$Q/.miss-s2"; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s2 "$WT2")"; q join "$MAIN" --self me
[ ! -e "$Q/.miss-s2" ] && ok "13 a live read removes the miss marker" || no "13 marker kept (rc=$RC): $OUT"

reset; enter 1000000000 s2; touch "$Q/.miss-s2"; aged -100000 "$Q/.miss-s2"
agents "$(row "$LIVE" me "$WT")" "$(row "$DEAD" s2 "$WT2")"; q join "$MAIN" --self me
m=$(stat -c %Y "$Q/.miss-s2" 2>/dev/null || stat -f %m "$Q/.miss-s2" 2>/dev/null || echo 0)
{ [ "$RC" -eq 10 ] && [ "$m" -le "$(tnow)" ]; } && ok "13b a miss marker stamped ahead of the clock is stamped again at the current time" || no "13b future marker (rc=$RC): $OUT, mark at $m"

reset; agents "$(row null me "$WT")"; q join "$MAIN" --self me
{ [ "$RC" -eq 2 ] && [ -z "$(names)" ]; } && ok "14 a null-pid self row exits 2 and keeps no entry" || no "14 null pid (rc=$RC): $OUT [$(names)]"

reset; enter 1000000000 s2; agents "$(row "$LIVE" me "$MAIN")" "$(row "$L2" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "15 a main-checkout session gets TURN ahead of an older worktree waiter" || no "15 main ignores order (rc=$RC): $OUT"

reset; enter 1000000000 s1; agents "$(row "$LIVE" me "$MAIN")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
{ [ "$RC" -eq 11 ] && [ "$OUT" = "DEADLOCK s1" ]; } && ok "16 a waiting holder beside a main-checkout session gives DEADLOCK" || no "16 deadlock (rc=$RC): $OUT"

reset; enter 1000000000 s1 seated; agents "$(row "$LIVE" me "$MAIN")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 0 0" ]; } && ok "17 a seated holder beside a main-checkout session gives WAIT" || no "17 seated holder (rc=$RC): $OUT"

reset; enter 1000000000 me seated; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
{ [ -e "$Q/1000000000-me" ] && [ ! -s "$Q/1000000000-me" ]; } && ok "18 a WAIT verdict empties the own seated mark" || no "18 mark kept (rc=$RC): $OUT"

: > "$MAIN/dirty.txt"
reset; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 1 1" ]; } && ok "19 a dirty held main checkout gives WAIT 0 1 1 1" || no "19 dirty held (rc=$RC): $OUT"

reset; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self me
{ [ "$RC" -eq 14 ] && [ "$OUT" = "DIRTY 1" ] && [ "$(cat "$Q"/*-me)" = seated ]; } && ok "20 a dirty free main checkout gives DIRTY 1 and marks the entry seated" || no "20 dirty free (rc=$RC): $OUT [$(cat "$Q"/*-me)]"
rm -f "$MAIN/dirty.txt"

reset; mkdir -p "$Q"; : > "$Q/1000000000-s9.bak"; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self me
{ [ "$OUT" = TURN ] && [ -e "$Q/1000000000-s9.bak" ]; } && ok "21 a file outside the entry pattern is neither counted nor removed" || no "21 stray file (rc=$RC): $OUT"

reset; mkdir -p "$Q/.grant"; touch -t 202001010000 "$Q/.grant"; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self me
{ [ "$OUT" = TURN ] && [ ! -e "$Q/.grant" ]; } && ok "22 a stale grant lock is removed and the join gets TURN" || no "22 stale lock (rc=$RC): $OUT"

reset; mkdir -p "$Q/.grant"; agents "$(row "$LIVE" me "$WT")"
bash "$SQ" join "$MAIN" --self me > "$T/bg.out" 2>>"$T/err" & BG=$!
sleep 2; HELD="$(cat "$T/bg.out")"; rmdir "$Q/.grant"; wait "$BG"
{ [ -z "$HELD" ] && [ "$(cat "$T/bg.out")" = TURN ]; } && ok "23 a join waits for a fresh grant lock, then gets TURN" || no "23 fresh lock: held '$HELD', after '$(cat "$T/bg.out")'"

reset; echo 100 > "$T/test-clock"; mkdir -p "$Q/.grant"; agents "$(row "$LIVE" me "$WT")"
TOOLKIT_TEST_CLOCK="$T/test-clock" bash "$SQ" join "$MAIN" --self me > "$T/bg.out" 2>>"$T/err" & BG=$!
sleep 2; HELD="$(cat "$T/bg.out")"; rmdir "$Q/.grant"; wait "$BG"
{ [ -z "$HELD" ] && [ "$(cat "$T/bg.out")" = TURN ]; } && ok "23b a fresh grant lock still holds a join with the test clock 100 s ahead" || no "23b fresh lock on a skewed clock: held '$HELD', after '$(cat "$T/bg.out")'"

# A stub ls holds a2 between its last listing and its seated write, and a stub date gives both
# joins one epoch, so a1 sorts first and lists while a2 holds a turn it has not marked yet.
R="$T/rbin"; mkdir -p "$R"
printf '#!/usr/bin/env bash\n%s "$@"; rc=$?\nif [ -n "${HOLD:-}" ]; then n=$(( $(cat "$HOLD" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$HOLD"; [ "$n" -ne 3 ] || { : > "$HOLD.held"; sleep 2; }; fi\nexit $rc\n' "$(command -v ls)" > "$R/ls"
printf '#!/usr/bin/env bash\n[ "$*" = +%%s ] && { echo 1000000000; exit 0; }\nexec %s "$@"\n' "$(command -v date)" > "$R/date"
chmod +x "$R/ls" "$R/date"
reset; agents "$(row "$LIVE" a1 "$WT")" "$(row "$L2" a2 "$WT2")"
PATH="$R:$PATH" HOLD="$T/hold" bash "$SQ" join "$MAIN" --self a2 > "$T/c2.out" 2>>"$T/err" & P2=$!
for i in $(seq 50); do [ -e "$T/hold.held" ] && break; sleep 0.1; done
PATH="$R:$PATH" bash "$SQ" join "$MAIN" --self a1 > "$T/c1.out" 2>>"$T/err" & P1=$!
wait "$P1" "$P2"
{ [ -e "$T/hold.held" ] && [ "$(cat "$T/c1.out" "$T/c2.out" | grep -cx TURN)" -eq 1 ] && [ "$(cat "$Q"/1000000000-a1 "$Q"/1000000000-a2 | grep -cx seated)" -eq 1 ]; } && ok "24 a join that lists while another join holds an unmarked turn gets no TURN" || no "24 concurrent: a1 '$(cat "$T/c1.out")' a2 '$(cat "$T/c2.out")'"

reset; enter 1000000000 me seated; enter 1000000001 s2; q leave "$MAIN" --self me
{ [ "$RC" -eq 0 ] && [ "$(names)" = "1000000001-s2 " ]; } && ok "25 leave removes the own entry and keeps the others" || no "25 leave (rc=$RC): $(names)"

reset; enter 1000000000 s1 seated; enter 1000000001 s2; enter 1000000002 s3
agents "$(row "$LIVE" s1 "$WT")" "$(row "$L2" s2 "$WT2")" "$(row "$DEAD" s3 "$WT2")"; q list "$MAIN"
[ "$(tagged)" = "seated s1;waiter s2;" ] && ok "26 list prints live entries in join order with their tags" || no "26 list (rc=$RC): $OUT"

reset; enter 1000000000 s1; agents "$(row "$LIVE" s1 "$MAIN")" "$(row "$L2" s2 "$MAIN")"; q list "$MAIN"
[ "$(printf '%s\n' "$OUT" | grep '^unqueued: ' | cut -f4 | tr '\n' ' ')" = "s2 " ] && ok "27 list prints unqueued only for a holder with no entry" || no "27 unqueued (rc=$RC): $OUT"

reset; enter 1000000000 me; agents "$(row "$LIVE" me "$WT")"; q wait "$MAIN" --self me --interval 1 --bound 5s
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "28 wait prints TURN on the first round" || no "28 wait turn (rc=$RC): $OUT"

reset; enter 1000000000 me; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; START=$SECONDS; REAL=1 q wait "$MAIN" --self me --interval 1 --bound 2s
{ [ "$RC" -eq 12 ] && [ "$OUT" = "BOUND 0 0 1 1 0" ] && ! grep -q 'on the test clock' "$T/e1" && [ $((SECONDS - START)) -ge 2 ]; } \
  && ok "29 wait prints BOUND with the counts of its last WAIT and exits 12 on a held seat on the real clock" || no "29 wait prints BOUND on a held seat on the real clock (rc=$RC, $((SECONDS - START))s): $OUT"

reset; mkdir -p "$Q"; agents "$(row "$LIVE" me "$WT")"; q wait "$MAIN" --self me --interval 1 --bound 5s
{ [ "$RC" -eq 13 ] && [ "$OUT" = LEFT ]; } && ok "30 wait with no own entry prints LEFT" || no "30 no entry (rc=$RC): $OUT"

reset; enter 1000000000 me; agents "$(row "$DEAD" me "$WT")"; q wait "$MAIN" --self me --interval 6 --bound 30s
{ [ "$RC" -eq 13 ] && [ "$OUT" = LEFT ]; } && ok "31 wait with a dead own row across two rounds prints LEFT" || no "31 dead self (rc=$RC): $OUT"

reset; enter 1000000000 me
stub agents.1.json "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; stub agents.last.json "$(row "$LIVE" me "$WT")"
qs wait "$MAIN" --self me --interval 1 --bound 30s
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "32 wait prints TURN after the holder ends between rounds" || no "32 holder ends (rc=$RC): $OUT"

reset; enter 1000000000 me; printf '{}' > "$TOOLKIT_AGENTS_FILE"; qe wait "$MAIN" --self me --interval 1 --bound 30s
{ [ "$RC" -eq 3 ] && [ "$(tail -1 "$T/e")" = "error: the seat check failed five rounds in a row" ]; } && ok "33 wait exits 3 after five failed rounds and ends stderr with its own error line" || no "33 failed rounds (rc=$RC): $OUT [$(tail -1 "$T/e")]"

q bogus "$MAIN" --self me
[ "$RC" -eq 2 ] && ok "34 an unknown subcommand exits 2" || no "34 bogus (rc=$RC): $OUT"

reset; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self 'a/b'
{ [ "$RC" -eq 2 ] && [ -z "$(ls -A "$Q" 2>/dev/null)" ]; } && ok "35 a --self value with a slash exits 2 and writes nothing" || no "35 bad self (rc=$RC): $(ls -A "$Q" 2>/dev/null)"

reset; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" p "$MAIN")"; q join "$MAIN" --self me --lead p
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "36 an unqueued own lead in the main checkout holds no seat and gives TURN" || no "36 own lead (rc=$RC): $OUT [$(names)]"

reset; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q join "$MAIN" --self me --lead x
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 1 0" ]; } && ok "37 a --lead id that holds nothing falls back to the wait" || no "37 unknown lead (rc=$RC): $OUT"

reset; enter 1000000000 p seated; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" p "$MAIN")"; q join "$MAIN" --self me --lead p
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 0 0" ]; } && ok "38 a lead with a seated entry is waited for" || no "38 seated lead (rc=$RC): $OUT"

reset; enter 1000000000 me
stub agents.1.json "$(row "$LIVE" me "$WT")" "$(row "$L2" p "$WT2")" "$(row "$L3" s1 "$MAIN")"
stub agents.last.json "$(row "$LIVE" me "$WT")" "$(row "$L2" p "$MAIN")" "$(row "$L3" s1 "$WT2")"
qs wait "$MAIN" --self me --lead p --interval 1 --bound 30s
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "39 wait gives TURN when the own lead moves into the main checkout" || no "39 own lead moves (rc=$RC): $OUT [$(names)]"

reset; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self me --lead 'a/b'
{ [ "$RC" -eq 2 ] && [ -z "$(ls -A "$Q" 2>/dev/null)" ]; } && ok "40 a --lead value with a slash exits 2 and writes nothing" || no "40 bad lead (rc=$RC): $(ls -A "$Q" 2>/dev/null)"

reset; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" p "$MAIN")"; q join "$MAIN" --self me --parent p
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "41 the pre-1.1 --parent name still names the own lead, which holds no seat" || no "41 parent alias (rc=$RC): $OUT [$(names)]"

reset; enter 1000000000 me seated; agents "$(row "$L2" s1 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 0 0 0" ] && [ -e "$Q/1000000000-me" ]; } && ok "42 a rejoin whose read misses its own row keeps its entry and waits" || no "42 rejoin miss (rc=$RC): $OUT [$(names)]"

reset; enter 1000000000 s2 seated; touch "$Q/.miss-s2"; agents "$(row "$LIVE" me "$WT")" "$(row "$DEAD" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$OUT" = "WAIT 0 1 0 0" ] && [ -e "$Q/1000000000-s2" ]; } && ok "43 a second miss under 5 seconds after the first keeps the seated entry" || no "43 miss floor (rc=$RC): $OUT [$(names)]"

reset; enter 1000000000 s2 seated; touch "$Q/.miss-s2"; aged 60 "$Q/.miss-s2"; agents "$(row "$L3" s3 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 2 ] && [ -e "$Q/1000000000-s2" ]; } && ok "44 a join whose read misses its own row removes no other entry" || no "44 self miss before sweep (rc=$RC): $OUT [$(names)]"

reset; q leave "$MAIN" --self me
[ "$RC" -eq 0 ] && ok "45 leave with no queue directory exits 0 at once" || no "45 leave no queue (rc=$RC): $OUT"

reset; stub agents.1.json; stub agents.last.json "$(row "$LIVE" me "$WT")"; qs join "$MAIN" --self me
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ] && [ "$(cat "$S/n")" -eq 2 ] && [ -n "$(names)" ]; } && ok "46 a first join whose first read misses its own row reads again and gets TURN" || no "46 first-join miss (rc=$RC): $OUT [$(names)] reads $(cat "$S/n")"

reset; stub agents.last.json "$(row "$L2" s1 "$WT2")"; qs join "$MAIN" --self me
{ [ "$RC" -eq 2 ] && [ "$(cat "$S/n")" -eq 2 ] && [ -z "$(names)" ]; } && ok "47 a first join whose two reads miss its own row exits 2 and keeps no entry" || no "47 first-join two misses (rc=$RC): $OUT [$(names)] reads $(cat "$S/n")"

reset; agents "$(row "$LIVE" me "$WT")"; START=$SECONDS; q wait "$MAIN" --self me --interval 1 --bound 30s
{ [ "$RC" -eq 13 ] && [ "$OUT" = LEFT ] && [ $((SECONDS - START)) -lt 5 ]; } && ok "48 wait with no queue directory prints LEFT at once" || no "48 wait no queue (rc=$RC, $((SECONDS - START))s): $OUT"

reset; printf '{}' > "$TOOLKIT_AGENTS_FILE"; qe join "$MAIN" --self me
{ [ "$RC" -eq 2 ] && [ "$(sed -n 1p "$T/e")" = "error: agents source is not a JSON array" ] && [ "$(tail -1 "$T/e")" = "error: the seat check could not run" ]; } && ok "49 a join whose seat check fails exits 2 with the seat-check line, then its own line last" || no "49 join seat failure (rc=$RC): $(tr '\n' '|' < "$T/e")"

reset; printf '{}' > "$TOOLKIT_AGENTS_FILE"; q list "$MAIN"
[ "$RC" -eq 2 ] && ok "50 list on a failed seat check exits 2" || no "50 list seat failure (rc=$RC): $OUT"

mkdir -p "$T/alt/lib"; cp "$SQ" "$T/alt/seat-queue.sh"; cp "$HERE/../../lib/test-clock.sh" "$T/alt/lib/"; printf '#!/usr/bin/env bash\nexit 137\n' > "$T/alt/seat-check.sh"
reset; enter 1000000000 me; enter 1000000001 s1 seated; touch "$Q/.miss-s1"; aged 60 "$Q/.miss-s1"
OUT="$(bash "$T/alt/seat-queue.sh" join "$MAIN" --self me 2>>"$T/err")"; RC=$?
{ [ "$RC" -eq 2 ] && [ -e "$Q/1000000001-s1" ]; } && ok "51 a seat check killed with 137 fails the join and removes no live entry" || no "51 killed seat check (rc=$RC): $OUT [$(names)]"

reset; enter 1000000000 me; enter 1000000001 s2; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s2 "$WT2")"; q join "$MAIN" --self me
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "52 a waiting entry that sorts after the joiner is not ahead of it" || no "52 later waiter (rc=$RC): $OUT"

reset; mkdir -p "$Q/.grant" "$Q/.grant.break"; touch -t 202001010000 "$Q/.grant" "$Q/.grant.break"; agents "$(row "$LIVE" me "$WT")"; q join "$MAIN" --self me
{ [ "$OUT" = TURN ] && [ ! -e "$Q/.grant.break" ]; } && ok "53 an orphaned stale break lock is removed and the join gets TURN" || no "53 stale break (rc=$RC): $OUT"

# A stub ls removes the entry that DROP names on its second call, the verdict's first listing, as another run's leave would.
D="$T/dbin"; mkdir -p "$D"
printf '#!/usr/bin/env bash\nn=$(( $(cat "$DROP.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$DROP.n"\n[ "$n" -ne 2 ] || rm -f "$DROP"\nexec %s "$@"\n' "$(command -v ls)" > "$D/ls"; chmod +x "$D/ls"
reset; enter 1000000000 me; agents "$(row "$LIVE" me "$WT")"
OUT="$(PATH="$D:$PATH" DROP="$Q/1000000000-me" bash "$SQ" join "$MAIN" --self me 2>"$T/e")"; RC=$?
{ [ "$RC" -eq 2 ] && [ "$(tail -1 "$T/e")" = "error: the queue entry for session me was removed before the verdict read it, by a leave or by a sweep after two reads missed its live row" ]; } && ok "54 a rejoin whose entry goes before its verdict lists exits 2 and says the entry was removed" || no "54 rejoin removed (rc=$RC): $(tr '\n' '|' < "$T/e")"

reset; enter 1000000000 me seated; chmod 444 "$Q/1000000000-me"; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; qe join "$MAIN" --self me; chmod 644 "$Q/1000000000-me"
{ [ "$RC" -eq 2 ] && [ "$(tail -1 "$T/e")" = "error: cannot clear the seated mark on $(cd "$Q" && pwd -P)/1000000000-me" ]; } && ok "55 a WAIT verdict that cannot clear its own seated mark exits 2 and names the entry file" || no "55 clear mark failed (rc=$RC): $(tr '\n' '|' < "$T/e")"

# Two main checkouts: a session that left the first queue on a WAIT in the second blocks nobody in the first and keeps waiting in the second.
MAIN2="$T/main2"
git -C "$T" init -q -b trunk main2
git -C "$MAIN2" config user.email t@t.invalid
git -C "$MAIN2" config user.name t
git -C "$MAIN2" config commit.gpgsign false
git -C "$MAIN2" commit -q --allow-empty -m c1 --no-verify >/dev/null
Q2="$MAIN2/.git/toolkit-seat-queue"
reset; rm -rf "$Q2"
agents "$(row "$LIVE" me "$T")" "$(row "$L2" s1 "$MAIN2")" "$(row "$L3" s3 "$T")"
q join "$MAIN" --self me; R1=$RC
q join "$MAIN2" --self me; R2=$RC; O2="$OUT"
q leave "$MAIN" --self me; R3=$RC
q join "$MAIN" --self s3; R4=$RC; O4="$OUT"
{ [ "$R1" -eq 0 ] && [ "$R2" -eq 10 ] && [ "$O2" = "WAIT 0 1 1 0" ] && [ "$R3" -eq 0 ] && [ "$R4" -eq 0 ] && [ "$O4" = TURN ]; } \
  && ok "56 a session that left the first queue on a WAIT in the second leaves a third session a TURN in the first" || no "56 two queues ($R1 $R2 '$O2' $R3 $R4 '$O4')"

stub agents.1.json "$(row "$LIVE" me "$T")" "$(row "$L2" s1 "$MAIN2")" "$(row "$L3" s3 "$T")"
stub agents.last.json "$(row "$LIVE" me "$T")" "$(row "$L3" s3 "$T")"
qs wait "$MAIN2" --self me --interval 1 --bound 30s
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ]; } && ok "57 the session's wait on the second queue prints no LEFT and ends in TURN once the holder leaves" || no "57 wait on the second queue (rc=$RC): $OUT"

reset; rm -rf "$Q2"; mkdir -p "$Q2"; printf 'seated\n' > "$Q2/1000000000-s1"
agents "$(row "$LIVE" me "$T")" "$(row "$L2" s1 "$MAIN2")"
q join "$MAIN" --self me; R1=$RC
q join "$MAIN2" --self me; R2=$RC
q leave "$MAIN" --self me; R3=$RC
stub agents.last.json "$(row "$LIVE" me "$T")" "$(row "$L2" s1 "$MAIN2")"
qs wait "$MAIN2" --self me --interval 600 --bound 60
Q1_ME="$(ls -A "$Q" 2>/dev/null | grep -E '^([0-9]{10}-|[.]miss-)me$')"; Q2_ALL="$(ls -1 "$Q2" | grep -E '^[0-9]{10}-' | tr '\n' ' ')"; BEHIND='^1000000000-s1 [0-9]{10}-me $'
{ [ "$R1" -eq 0 ] && [ "$R2" -eq 10 ] && [ "$R3" -eq 0 ] && [ "$RC" -eq 12 ] && [[ $OUT == "BOUND 60 "* ]] && [ -z "$Q1_ME" ] && [[ $Q2_ALL =~ $BEHIND ]]; } \
  && ok "61 a wait in the second of two queues on the test clock ends BOUND while its holder lives and leaves the first queue as it was" || no "61 a wait in the second of two queues on the test clock ($R1 $R2 $R3 rc=$RC): $OUT [first: $Q1_ME] [second: $Q2_ALL]"

reset; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" p "$WT2")" "$(row "$L3" s1 "$MAIN")"; q join "$MAIN" --self me --lead p
{ [ "$RC" -eq 10 ] && [ "$OUT" = "WAIT 0 1 1 0" ]; } && ok "58 an unqueued session in the main checkout that is not the --lead id still gives WAIT" || no "58 other holder (rc=$RC): $OUT"

reset; enter 1000000000 s1 seated
stub agents.1.json "$(row "$L2" other "$WT2")"
stub agents.last.json "$(row "$LIVE" s1 "$WT")"
qs list "$MAIN"
[ "$(tagged)" = "seated s1;" ] && ok "59 list reads again when a seated entry's live row is missing from the first read" || no "59 list missed row (rc=$RC): $OUT"

reset; enter 1000000000 s1; agents "$(row "$LIVE" s1 "$MAIN")" "$(row "$L2" p "$MAIN")" "$(row "$L3" s2 "$MAIN")"; q list "$MAIN" --lead p
[ "$(printf '%s\n' "$OUT" | grep '^unqueued: ' | cut -f4 | tr '\n' ' ')" = "s2 " ] && ok "60 list with --lead prints no unqueued line for the own lead" || no "60 list own lead (rc=$RC): $OUT"

reset; enter 1000000000 me; agents "$(row "$LIVE" me "$WT")" "$(row "$L2" s1 "$MAIN")"; q wait "$MAIN" --self me --interval 600 --bound 60
{ [ "$RC" -eq 12 ] && [ "$OUT" = "BOUND 60 0 1 1 0" ]; } && ok "62 a held seat with --interval 600 --bound 60 on the test clock ends BOUND and never TURN" || no "62 a held seat with --interval 600 --bound 60 on the test clock ends BOUND and never TURN (rc=$RC): $OUT"

# s2 is live for five rounds, so its first miss falls at round 6 on a clock 600 s ahead, where a mark stamped on the real clock reads 600 s old.
reset; enter 1000000000 me; enter 1000000001 s2 seated
for i in 1 2 3 4 5; do stub "agents.$i.json" "$(row "$LIVE" me "$WT")" "$(row "$L2" s2 "$WT2")"; done
stub agents.last.json "$(row "$LIVE" me "$WT")"
qs wait "$MAIN" --self me --interval 120 --bound 60
{ [ "$RC" -eq 0 ] && [ "$OUT" = TURN ] && [ "$(cat "$S/n")" -ge 7 ]; } && ok "63 a miss marker stamped at a 600 s skew is read on the moved clock" || no "63 a miss marker stamped at a 600 s skew is read on the moved clock (rc=$RC, reads $(cat "$S/n")): $OUT"

echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
