#!/usr/bin/env bash
# Hermetic behavior suite for worker-remove.sh. A stub claude first on PATH logs each call's argv and answers
# agents --json --all from $CASE/agents (or $CASE/agents.<n> on the nth call), stop with $CASE/stop.out and $CASE/stop.rc,
# and rm with $CASE/rm.out and $CASE/rm.rc. It saves the stdin each stop and rm call gets in $CASE/stdin.<command>.
set -uo pipefail
unset CLAUDE_CODE_SESSION_ID

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
REMOVE="$TOOLKIT/scripts/worker-remove.sh"
WATCH="$TOOLKIT/scripts/worker-watch.sh"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

T="$(cd "$(mktemp -d -t wremove.XXXXXX)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"
SP="$T/lead-sid-1/scratchpad"; mkdir -p "$SP"

cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CASE/log"
case $1 in
  agents) n=$(grep -c '^agents ' "$CASE/log"); if [ -f "$CASE/agents.$n" ]; then cat "$CASE/agents.$n"; else cat "$CASE/agents"; fi ;;
  stop) cat > "$CASE/stdin.stop"; { [ ! -f "$CASE/stop.out" ] || cat "$CASE/stop.out" >&2; }; exit "$(cat "$CASE/stop.rc" 2>/dev/null || echo 0)" ;;
  rm) cat > "$CASE/stdin.rm"; cat "$CASE/rm.out" 2>/dev/null; exit "$(cat "$CASE/rm.rc" 2>/dev/null || echo 0)" ;;
  *) exit 1 ;;
esac
STUB
chmod +x "$T/bin/claude"
export PATH="$T/bin:$PATH"

A=a1a1a1a1 B=b2b2b2b2
N=0
case_() {
  N=$((N + 1)); export CASE="$T/case.$N"; mkdir -p "$CASE"
  rm -f "$SP/workers" "$SP/worker-watch.state"; echo '[]' > "$CASE/agents"
}
# $1 id, $2 "old" for a line with no owns-worktree:no field
worker() {
  printf '%s\tworker-execute-%s\texecute\tp-%s\t1700000000' "$1" "$1" "$1" >> "$SP/workers"
  if [ "${2:-}" = old ]; then printf '\n' >> "$SP/workers"; else printf '\towns-worktree:no\n' >> "$SP/workers"; fi
}
live() { printf '[{"id":"%s","name":"worker-execute-%s","state":"idle","status":"idle"}]\n' "$1" "$1" > "$CASE/agents"; }
running() { printf '[{"id":"%s","name":"worker-execute-%s","state":"working","status":"busy","pid":4242}]\n' "$1" "$1" > "$CASE/agents"; }
remove() { OUT="$(bash "$REMOVE" "$@" 2>"$CASE/err" </dev/null)"; RC=$?; ERR="$(cat "$CASE/err")"; }
calls() { grep -v '^agents ' "$CASE/log" 2>/dev/null; }
agentcalls() { grep '^agents ' "$CASE/log" 2>/dev/null; }
rows() { cut -f1 "$SP/workers" | tr '\n' ' '; }
watch() { OUT="$(TOOLKIT_AGENTS_FILE="$CASE/agents" bash "$WATCH" wait --scratchpad "$SP" --interval 1 --bound 2s 2>&1)"; }

case_; worker "$A"; worker "$B"; live "$A"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$A $A" ]; } && ok "a recorded new-kind worker prints REMOVED and exits 0" || no "removed (rc=$RC): $OUT $ERR"
[ "$(calls)" = "stop $A"$'\n'"rm $A" ] && ok "it runs claude stop then claude rm with the id and no other argument" || no "calls: $(calls)"
[ "$(rows)" = "$B " ] && ok "it drops only the removed worker's line from the workers file" || no "rows: $(rows)"
[ -z "$(ls -A "$SP" | grep '^\.workers\.')" ] && ok "the atomic rewrite leaves no temp file behind" || no "temp file left in the scratchpad"

case_; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$B"
{ [ "$RC" -eq 12 ] && [ "$OUT" = "UNKNOWN $B" ]; } && ok "an id the workers file does not record prints UNKNOWN and exits 12" || no "unknown (rc=$RC): $OUT $ERR"
[ ! -e "$CASE/log" ] && ok "an unknown id runs no claude command at all" || no "log: $(cat "$CASE/log")"

case_; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 12 ] && [ ! -e "$CASE/log" ]; } && ok "a scratchpad with no workers file records nothing, so no claude command runs" || no "no workers file (rc=$RC): $OUT"

case_; worker "$A"; worker "$B"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$A $A" ]; } && ok "a worker with no row in the agents list counts as removed" || no "gone (rc=$RC): $OUT $ERR"
[ -z "$(calls)" ] && ok "a worker that is already gone gets no stop and no rm" || no "calls: $(calls)"
[ "$(rows)" = "$B " ] && ok "a worker that is already gone has its line dropped" || no "rows: $(rows)"

case_; worker "$A"; live "$A"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$(calls)" = "stop $A"$'\n'"rm $A" ]; } && ok "a failed stop does not block the rm" || no "stop failed (rc=$RC): $OUT $(calls)"

case_; worker "$A"; live "$A"; printf 'cannot remove: unpushed commits\nsecond line\n' > "$CASE/rm.out"; echo 1 > "$CASE/rm.rc"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$A $A cannot remove: unpushed commits" ]; } && ok "a refused rm prints REFUSED with rm's first line and exits 11" || no "refused (rc=$RC): $OUT"
[ "$(rows)" = "$A " ] && ok "a refused rm keeps the worker's line" || no "rows: $(rows)"

case_; worker "$A" old; live "$A"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 10 ] && [ "$OUT" = "STOPPED worker-execute-$A $A owns-worktree" ]; } && ok "an old-kind worker prints STOPPED owns-worktree and exits 10" || no "old kind (rc=$RC): $OUT $ERR"
[ "$(calls)" = "stop $A" ] && ok "an old-kind worker gets only claude stop" || no "calls: $(calls)"
[ "$(rows)" = "$A " ] && ok "an old-kind worker keeps its line" || no "rows: $(rows)"

case_; worker "$A"; rm -f "$CASE/agents"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 3 ] && [ -z "$OUT" ] && [ -z "$(calls)" ] && [ "$(rows)" = "$A " ]; } && ok "a failed agents read exits 3 with no stop, no rm and the line kept" || no "read failure (rc=$RC): $OUT $(calls)"

case_; worker "$A" old; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 10 ] && [ "$(calls)" = "stop $A" ] && [ "$(rows)" = "$A $A " ]; } && ok "the first line of an id decides the kind" || no "duplicate (rc=$RC): $OUT $(rows)"

case_; worker "$A"; live "$A"
for bad in xyz A1A1A1A1 a1a1a1a10 a1a1a1a; do
  remove --scratchpad "$SP" --id "$bad"
  { [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a bad id $bad exits 2 with no claude command" || no "bad id $bad (rc=$RC)"
done
remove --scratchpad "$SP"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a missing --id exits 2" || no "missing id (rc=$RC)"
remove --scratchpad "$T/nowhere/scratchpad" --id "$A"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a missing scratchpad exits 2" || no "missing scratchpad (rc=$RC)"
remove --scratchpad "$SP" --id "$A" --force-remove-worktree yes
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a force option is refused with exit 2" || no "force option (rc=$RC)"
remove --id "$A"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a missing --scratchpad exits 2" || no "no scratchpad option (rc=$RC)"

case_; worker "$A" old; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$A $A" ] && [ -z "$(calls)" ] && [ -z "$(rows)" ]; } && ok "an old-kind worker that is already gone counts as removed, runs no stop and loses its line" || no "old gone (rc=$RC): $OUT $(calls) $(rows)"

case_; worker "$A"; running "$A"; printf 'cannot stop: busy\nsecond line\n' > "$CASE/stop.out"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$A $A cannot stop: busy" ]; } && ok "a failed stop on a running new-kind worker prints REFUSED with stop's first line and exits 11" || no "stop refused (rc=$RC): $OUT"
[ "$(calls)" = "stop $A" ] && ok "a failed stop on a running worker runs no rm" || no "calls: $(calls)"
[ "$(rows)" = "$A " ] && ok "a failed stop on a running worker keeps its line" || no "rows: $(rows)"

case_; worker "$A"; printf '[{"id":"%s","name":"worker-execute-%s","state":"idle","status":"idle","pid":4242}]\n' "$A" "$A" > "$CASE/agents"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$A $A no output" ] && [ "$(calls)" = "stop $A" ] && [ "$(rows)" = "$A " ]; } && ok "a failed stop on an idle row with a pid prints REFUSED and runs no rm" || no "idle pid (rc=$RC): $OUT $(calls)"

case_; worker "$A" old; running "$A"; echo 1 > "$CASE/stop.rc"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 11 ] && [ "$OUT" = "REFUSED worker-execute-$A $A no output" ] && [ "$(calls)" = "stop $A" ] && [ "$(rows)" = "$A " ]; } && ok "a failed stop on a running old-kind worker prints REFUSED, not STOPPED, and keeps its line" || no "old stop refused (rc=$RC): $OUT $(calls)"

case_; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$A"
[ "$(agentcalls | head -n 1)" = "agents --json --all" ] && ok "the agents read passes --json --all" || no "agents argv: $(agentcalls)"

case_; worker "$A"; remove --scratchpad "$SP" --id "$A"
[ "$(agentcalls | wc -l | tr -d ' ')" -eq 2 ] && ok "an id absent from the first read is read once more before it counts as gone" || no "agents calls: $(agentcalls)"

case_; worker "$A"; echo '[]' > "$CASE/agents.1"; live "$A"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$(calls)" = "stop $A"$'\n'"rm $A" ]; } && ok "a live row that the first read missed and the second shows is stopped and removed" || no "second read (rc=$RC): $OUT $(calls)"

case_; worker "$A"; echo '["x"]' > "$CASE/agents"; remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 3 ] && [ -z "$OUT" ] && [ -z "$(calls)" ] && [ "$(rows)" = "$A " ]; } && ok "an agents array with a non-object element exits 3 with no claude call and the line kept" || no "bad element (rc=$RC): $OUT $(calls)"

case_; worker 00000001; live 00000001; remove --scratchpad "$SP" --id 1e000000
{ [ "$RC" -eq 12 ] && [ "$OUT" = "UNKNOWN 1e000000" ] && [ ! -e "$CASE/log" ] && [ "$(rows)" = "00000001 " ]; } && ok "an exponent-shaped id does not match a numerically equal recorded id" || no "numeric id (rc=$RC): $OUT"

case_; worker "$A"; live "$A"; printf 'leak' | bash "$REMOVE" --scratchpad "$SP" --id "$A" >/dev/null 2>&1
{ [ ! -s "$CASE/stdin.stop" ] && [ ! -s "$CASE/stdin.rm" ]; } && ok "claude stop and claude rm get no stdin from the caller" || no "stdin leaked: $(cat "$CASE/stdin.stop" "$CASE/stdin.rm" 2>/dev/null)"

case_; worker "$A"; live "$A"; CLAUDE_CODE_SESSION_ID=lead-sid-1 remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "REMOVED worker-execute-$A $A" ]; } && ok "a scratchpad of the calling session is accepted" || no "own session (rc=$RC): $OUT $ERR"
case_; worker "$A"; live "$A"; CLAUDE_CODE_SESSION_ID=other-sid remove --scratchpad "$SP" --id "$A"
{ [ "$RC" -eq 2 ] && [ -z "$OUT" ] && [ ! -e "$CASE/log" ] && [ "$(rows)" = "$A " ] && [ -n "$ERR" ] && [ "$(wc -l <<<"$ERR" | tr -d ' ')" -eq 1 ]; } && ok "a scratchpad of another session exits 2 with one line and no claude command" || no "other session (rc=$RC): $OUT $ERR"
case_; worker "$A"; live "$A"; CLAUDE_CODE_SESSION_ID= remove --scratchpad "$SP" --id "$A"
[ "$RC" -eq 0 ] && ok "an empty session id leaves the scratchpad unbound" || no "empty session id (rc=$RC): $OUT $ERR"

case_; worker "$A"; live "$A"
mkdir -p "$T/lead-sid-1/notpad" "$T/bad.sid/scratchpad" "$T/ok_sid/scratchpad"
remove --scratchpad "$T/lead-sid-1/notpad" --id "$A"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a directory not named scratchpad exits 2" || no "notpad (rc=$RC): $OUT"
remove --scratchpad "$T/bad.sid/scratchpad" --id "$A"
{ [ "$RC" -eq 2 ] && [ ! -e "$CASE/log" ]; } && ok "a scratchpad whose parent is no session id exits 2" || no "bad parent (rc=$RC): $OUT"
remove --scratchpad "$T/ok_sid/scratchpad" --id "$A"
[ "$RC" -eq 12 ] && ok "a session id with an underscore is accepted like the shared lib accepts it" || no "underscore parent (rc=$RC): $OUT $ERR"

case_; printf '%s\tworker-\033[31mx\rend\texecute\tp\t1700000000\towns-worktree:no\n' "$A" > "$SP/workers"; live "$A"; printf 'bad \033[1mnews\rhere\n' > "$CASE/rm.out"; echo 1 > "$CASE/rm.rc"; remove --scratchpad "$SP" --id "$A"
[ "$OUT" = "REFUSED worker-[31mxend $A bad [1mnewshere" ] && ok "control characters are stripped from the name and from the first output line" || no "control chars: $(printf '%s' "$OUT" | od -c | head -3)"

case_; worker "$A"; live "$A"; mkdir "$SP/workers.lock"; t0=$SECONDS; remove --scratchpad "$SP" --id "$A"; waited=$((SECONDS - t0))
{ [ "$RC" -eq 0 ] && [ -z "$(rows)" ] && [ -d "$SP/workers.lock" ] && [ "$waited" -ge 4 ]; } && ok "a held workers lock delays the rewrite for a bounded wait and is left alone" || no "held lock (rc=$RC, waited ${waited}s): $OUT $(rows)"
rmdir "$SP/workers.lock"
case_; worker "$A"; live "$A"; mkdir "$SP/workers.lock"; touch -t 202001010000 "$SP/workers.lock"; t0=$SECONDS; remove --scratchpad "$SP" --id "$A"; waited=$((SECONDS - t0))
{ [ "$RC" -eq 0 ] && [ -z "$(rows)" ] && [ ! -e "$SP/workers.lock" ] && [ "$waited" -lt 4 ]; } && ok "a stale workers lock is broken at once and released after the rewrite" || no "stale lock (rc=$RC, waited ${waited}s): $OUT $(rows)"
rmdir "$SP/workers.lock" 2>/dev/null
case_; worker "$A"; live "$A"; remove --scratchpad "$SP" --id "$A"
[ ! -e "$SP/workers.lock" ] && ok "the workers lock is released after the rewrite" || no "lock left behind"

case_; worker "$A"; printf '%s\tbusy\t%s\t0\n' "$A" "$(date +%s)" > "$SP/worker-watch.state"; watch
[ "$OUT" = "GONE worker-execute-$A $A" ] && ok "control: a recorded worker whose row vanished makes worker-watch print GONE" || no "control: $OUT"
case_; worker "$A"; live "$A"; printf '%s\tbusy\t%s\t0\n' "$A" "$(date +%s)" > "$SP/worker-watch.state"
remove --scratchpad "$SP" --id "$A"; echo '[]' > "$CASE/agents"; watch
[ "$OUT" = NONE ] && ok "after worker-remove, worker-watch prints no GONE line for the removed worker" || no "after remove: $OUT"
rm -f "$SP/worker-watch.state"

echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
