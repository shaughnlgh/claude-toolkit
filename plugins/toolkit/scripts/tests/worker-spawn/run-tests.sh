#!/usr/bin/env bash
# Hermetic behavior suite for worker-spawn.sh. A stub claude first on PATH answers --help,
# agents --json --all from a per-call output list, and a spawn call whose argv, working
# directory and prompt it records per case, and runs a per-case onspawn snippet first. HOME and the state folder point at the temp dir. No network.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
SPAWN="$TOOLKIT/scripts/worker-spawn.sh"
STATE="$TOOLKIT/scripts/state.py"
WR="$TOOLKIT/scripts/worker-records.py"
WF="$TOOLKIT/scripts/worktree-fact.py"
HOLD="$TOOLKIT/scripts/tests/state/hold-lock.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

T="$(cd "$(mktemp -d -t wspawn.XXXXXX)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME" "$T/bin" "$T/repo" "$T/notes"
unset TOOLKIT_AGENTS_FILE CLAUDE_CONFIG_DIR TOOLKIT_PROJECTS_DIR CLAUDE_CODE_SESSION_ID
export TOOLKIT_STATE_DIR="$T/state"
SP="$T/sessions/3a4b5c6d-1111-4222-8333-444455556666/scratchpad"; mkdir -p "$SP"

# The stub answers agents.<n> before agents for the n-th agents call after sleeping agents.sleep seconds when that file exists, and out/rc for a spawn.
cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$1" >> "$CASE/calls"
if [ "$1" = --help ]; then
  echo "  -n, --name <name>   Set a display name"
  [ -e "$CASE/nobg" ] || echo "  --bg, --background   Start the session in the background"
  exit 0
fi
if [ "$1" = agents ]; then
  n=$(( $(cat "$CASE/.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$CASE/.n"
  [ -e "$CASE/agents.sleep" ] && sleep "$(cat "$CASE/agents.sleep")"
  if [ -e "$CASE/agents.$n" ]; then cat "$CASE/agents.$n"; elif [ -e "$CASE/agents" ]; then cat "$CASE/agents"; else echo '[]'; fi
  exit 0
fi
[ -e "$CASE/onspawn" ] && . "$CASE/onspawn"
printf '%s\n' "$@" > "$CASE/argv"
printf '%s' "${@: -1}" > "$CASE/prompt"
pwd -P > "$CASE/pwd"
name=""; prev=""; for a in "$@"; do [ "$prev" = -n ] && name=$a; prev=$a; done
if [ -e "$CASE/out" ]; then cat "$CASE/out"; else echo "backgrounded · a1b2c3d4 · $name"; fi
exit "$(cat "$CASE/rc" 2>/dev/null || echo 0)"
STUB
chmod +x "$T/bin/claude"
export PATH="$T/bin:$PATH"

ago() { local e=$(( $(date +%s) - $1 )); date -r "$e" +%Y%m%d%H%M.%S 2>/dev/null || date -d "@$e" +%Y%m%d%H%M.%S; }
NOTE="$T/notes/plan - proj-12.md"
printf -- '---\nstatus: approved\nceiling: mr\nnits: fix\nsession_model: opus\nsession_effort: high\nrepo: proj\nbranch: proj-12-br\n---\n\n## Objective\n' > "$NOTE"
mkdir -p "$T/bare"; BARE="$T/bare/plan - proj-12.md"
printf -- '---\nstatus: approved\n---\n' > "$BARE"
TASK="$T/task.txt"; printf 'Build the widget & ship it\n' > "$TASK"
N=0
case_() {  # $1 the recorded mode, or - for no record
  N=$((N + 1)); export CASE="$T/case.$N"; mkdir -p "$CASE"
  rm -f "$SP/worker-spawn-mode"
  touch -t "$(ago 180)" "$TASK"
  [ "${1:-auto}" = - ] || { printf 'permission_mode: %s\n' "${1:-auto}" > "$SP/worker-spawn-mode"; touch -t "$(ago 120)" "$SP/worker-spawn-mode"; }
  TOP=$(python3 -I "$STATE" get --history 2>/dev/null | sed 1d | tail -1 | cut -f1); TOP=${TOP:-0}
}
BASE=(--scratchpad "$SP" --type execute --key proj-12 --plan proj-12 --note "$NOTE" --lead-name lead-proj --model opus --effort high --task-file "$TASK" --cwd "$T/repo")
# ERR leaves out the pending notice, which the record cases read from $CASE/err.
run() { bash "$SPAWN" "$@" >"$CASE/stdout" 2>"$CASE/err"; RC=$?; FULL="$(cat "$CASE/stdout")"; OUT="$(grep -v '^CWD ' <<<"$FULL")"; ERR="$(grep -v '^pending: ' "$CASE/err")"; }
calls() { cat "$CASE/calls" 2>/dev/null; }
argv_has() { grep -qxF -- "$1" "$CASE/argv" 2>/dev/null; }
argv_pair() { grep -A1 -xF -- "$1" "$CASE/argv" 2>/dev/null | sed -n 2p; }
no_stub() { [ ! -e "$CASE/calls" ]; }
no_spawn() { [ ! -e "$CASE/argv" ]; }
# Prints the value of each fact of kind $1 written since the case started, oldest first.
vals() { python3 -I "$STATE" get --kind "$1" --history 2>/dev/null | sed 1d | awk -F'\t' -v b="$TOP" '$1 > b { print $9 }'; }
nent() { vals worker-entry | grep -c .; }
# Succeeds when stdout is exactly the CWD and STARTED lines: $1 short id, $2 name, $3 cwd, $4 the full id a resolved record adds.
pinned() { printf 'CWD %s\nSTARTED %s %s%s\n' "${3:-$T/repo}" "${1:-a1b2c3d4}" "${2:-worker-execute-proj-12}" "${4:+ $4}" | cmp -s - "$CASE/stdout"; }
# Prints one agents row: $1 sessionId, $2 id, $3 name, $4 pid.
arow() { printf '{"id":"%s","sessionId":"%s","name":"%s","kind":"background","pid":%s,"cwd":"%s","status":"idle","state":"working"}' "$2" "$1" "${3:-worker-execute-proj-12}" "${4:-4242}" "$T/repo"; }
# Lists the spawned row on the record's agents read, the one after the name check's read.
listed() { printf '[%s]\n' "$(arow "${1:-$WID}" "${2:-a1b2c3d4}" "${3:-worker-execute-proj-12}")" > "$CASE/agents.2"; }
# Gives scratchpad $1 the case's mode record, so a spawn from it starts.
use_sp() { mkdir -p "$1"; cp -p "$SP/worker-spawn-mode" "$1/"; }
LEAD=3a4b5c6d-1111-4222-8333-444455556666
WID=a1b2c3d4-0000-4000-8000-000000000001
vnote() {  # $1 the sessions block, or - for no sessions key, $2 the lines after it
  { printf -- '---\ntype: plan\ndate: 2026-12-01\ncreated: 2026-12-01\nupdated: 2026-12-01\nproject: proj\nrepo: proj\nplan: proj-12\nstatus: approved\napproved: 2026-12-01\ntool: Claude Code\nbranch:\nticket:\nmr:\nmodules:\nrepos:\nceiling: mr\n'
    [ "$1" = - ] || printf '%s' "$1"
    printf '%s---\n\n' "${2-$'tags:\nrelated_topics:\n'}"
    for h in Objective "Plain Language Summary" "Current Context" Assumptions "Affected Files" "Implementation Steps" "Validation Steps" Risks "Rollback Notes" "Open Questions" "Plan Changes During Execution" "Related Topics" "Linked Artifacts"; do printf '## %s\nx\n' "$h"; done
  } > "$VNOTE"
}
entry_count() { grep -cF 'name: "worker-execute-proj-12"' "$VNOTE"; }
name_count() { grep -c 'worker-execute-proj-12' "$VNOTE"; }
valid() { python3 -I "$TOOLKIT/scripts/validate-plan.py" "$VNOTE" >/dev/null; }
seen_before_start() { printf 'cp "%s" "$CASE/seen"\n' "$VNOTE" > "$CASE/onspawn"; }
trust() { jq -n --arg p "$1" --argjson v "$2" '{projects: {($p): {hasTrustDialogAccepted: $v}}}' > "$HOME/.claude.json"; }
transcript() {  # $1 file, $2 shared-message number, then the scratchpad paths the transcript names
  local f=$1 u=$2 d; shift 2
  { printf '{"type":"user","uuid":"%08d-0000-0000-0000-000000000000","message":{"content":"hello"}}\n' "$u"
    for d in "$@"; do printf '{"type":"assistant","uuid":"%08d-1111-1111-1111-%012d","message":{"content":"scratchpad %s"}}\n' "$u" "$RANDOM" "$d"; done; } > "$f"
}
mkscratch() { mkdir -p "$T/sessions/$1/scratchpad"; rm -f "$T/sessions/$1/scratchpad/flow-run-options"; }
carry_clean() { rm -f "$PROJ"/*.jsonl "$SP/flow-run-options"; }
bigtranscript() {  # $1 file, $2 the scratchpad path the transcript names
  local i; { for i in $(seq 1 1000); do printf '{"type":"user","uuid":"%08d-0000-0000-0000-000000000000","message":{"content":"m"}}\n' "$i"; done
    printf '{"type":"assistant","uuid":"99999999-1111-1111-1111-000000000001","message":{"content":"scratchpad %s"}}\n' "$2"; } > "$1"
}
badname() {  # $1 a candidate folder name. Runs a spawn whose transcript names that candidate.
  mkscratch "$1"; printf 'tests: e\n' > "$T/sessions/$1/scratchpad/flow-run-options"
  transcript "$PROJ/$1.jsonl" 7
  transcript "$LT" 7 "$T/sessions/$1/scratchpad"
  case_; run "${BASE[@]}"
}
grants() { grep -oiE 'run the (plan|execute|ship)[ -]flow|run the straight to execute' "$1" | tr '[:upper:]' '[:lower:]' | tr '-' ' ' | sort -u; }

# Succeeds when the case's spawn exited 0 with the two pinned lines, started the worker, recorded nothing and printed one pending notice
# whose reason starts with $2: $1 label, $3 yes when the notice ends with the later round clause.
pending_ok() {
  local line later=no
  line=$(grep '^pending: ' "$CASE/err")
  [[ $line == *", the worker watch records it on a later round" ]] && later=yes
  { [ "$RC" -eq 0 ] && pinned && [ "$(nent)" -eq 0 ] && argv_has --bg && [ "$(grep -c '^pending: ' "$CASE/err")" -eq 1 ] \
    && [[ $line == "pending: a1b2c3d4 worker-execute-proj-12: $2"* ]] && [ "$later" = "$3" ]; } \
    && ok "record: $1 exits 0 with the two pinned lines on stdout, starts the worker, records nothing and names $2 on stderr" \
    || no "record: $1 (rc=$RC): $(cat "$CASE/err") $(cat "$CASE/stdout") $(vals worker-entry)"
}
lock_on() {
  rm -f "$CASE/ready" "$CASE/release"
  python3 -I "$HOLD" "$TOOLKIT_STATE_DIR/state.db" "$CASE/ready" "$CASE/release" &
  HOLD_PID=$!
  wait_for "$CASE/ready" 50
}
lock_off() { touch "$CASE/release"; wait "$HOLD_PID"; }
seed() { python3 -I "$STATE" put --plan - --kind "$1" --writer script --session "$2" --value "$3" >/dev/null || no "seed $1" "state.py put failed"; }
# Seeds a live worker entry: $1 worker id, $2 lead, $3 cwd, $4 name.
seed_worker() {
  seed worker-entry "$2" "$(jq -cn --arg w "$1" --arg l "$2" --arg c "${3:-$T/repo}" --arg n "${4:-worker-plan-wk}" \
    '{worker_session: $w, name: $n, type: "plan", plan: "-", lead_session: $l, spawned_by: $l, event: "spawned", cwd: $c}')"
}
# Appends one user record: $1 transcript, $2 uuid, $3 text, $4 timestamp.
urec() { jq -cn --arg u "$2" --arg t "$3" --arg ts "${4:-2026-01-01T00:00:00.000Z}" '{type: "user", uuid: $u, timestamp: $ts, message: {role: "user", content: $t}}' >> "$1"; }
wprompt() { printf 'You are the worker session %s. Your lead is the session "lead-proj", session id %s.\nTask: wait\nPlan note: none' "$1" "$2"; }
# Wakes as the lead that $SP names.
wake() { CLAUDE_CODE_SESSION_ID=$LEAD run --wake "$1" --scratchpad "$SP" --task-file "$TASK" "${@:2}"; }
ev() { vals worker-entry | jq -r '[.worker_session, .event, (.from_session // "-")] | join(" ")' | paste -s -d ';' -; }
wread() { mkdir -p "$CASE/scratchpad" && python3 -I "$WR" watch-read --lead "$LEAD" --cursor "$CASE/scratchpad/worker-watch.cursor" --rows - <<< "$1" >/dev/null; }
gq() { git -c commit.gpgsign=false -c user.name=t -c user.email=t@t.test "$@" >/dev/null 2>&1; }
# Records the worktree fact as lead $4 (default the suite's lead) from its own scratchpad: $1 plan, $2 worktree, $3 branch.
fact() { CLAUDE_CODE_SESSION_ID="${4:-$LEAD}" python3 -I "$WF" record --scratchpad "$T/sessions/${4:-$LEAD}/scratchpad" --plan "$1" --path "$2" --branch "$3" >/dev/null || no "fact $1 $2" "worktree-fact.py record failed"; }
unfact() { CLAUDE_CODE_SESSION_ID="$3" python3 -I "$STATE" withdraw --writer script --plan "$1" --kind seat-worktree --repo "$2" --reason gone >/dev/null || no "unfact $1" "state.py withdraw failed"; }
# Gives lead $1 a transcript when it has none, because a --merge spawn sizes it for the offset line.
lt_for() { local f="$HOME/.claude/projects/sessions/$1.jsonl"; mkdir -p "${f%/*}"; [ -s "$f" ] || printf '{"type":"user","uuid":"ffffffff-0000-4000-8000-000000000000","message":{"content":"lead"}}\n' > "$f"; }
# Runs a ship spawn as lead SL (default the suite's lead) from its scratchpad with --cwd at the plan's worktree, then any extra arguments. A --merge spawn gets a lead transcript.
ship() {
  local sl=${SL:-$LEAD}
  case " $* " in *" --merge "*) lt_for "$sl" ;; esac
  CLAUDE_CODE_SESSION_ID=$sl run "${BASE[@]}" --scratchpad "$T/sessions/$sl/scratchpad" --type ship --cwd "$SWT" "$@"
}
# The ship worker of plan proj-12 starts in the worktree that the lead's worktree fact names.
SMAIN="$T/projects/proj"; SWT="$SMAIN/.claude/worktrees/proj-12"
gq init -q -b main "$SMAIN" && gq -C "$SMAIN" commit -q --allow-empty --no-verify -m init && gq -C "$SMAIN" worktree add -q -b proj-12-br "$SWT" main || no "the ship worktree fixture did not build"
fact proj-12 "$SWT" proj-12-br

if suite_case main; then

case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ]; } && ok "clean spawn prints STARTED with id and name" || no "clean spawn (rc=$RC): $OUT $ERR"
[ "$FULL" = "CWD $T/repo"$'\n'"STARTED a1b2c3d4 worker-execute-proj-12" ] && ok "clean spawn prints its canonical cwd on a CWD line before STARTED" || no "CWD line: $FULL"
[ "$(nent)" -eq 0 ] && grep -qxF 'pending: a1b2c3d4 worker-execute-proj-12: UNLISTED a1b2c3d4 is not listed by claude agents, the worker watch records it on a later round' "$CASE/err" \
  && ok "a row the agents read does not list records nothing and prints the pending notice on stderr" || no "unlisted record: $(cat "$CASE/err") $(vals worker-entry)"
{ argv_has --bg && [ "$(argv_pair -n)" = worker-execute-proj-12 ] && [ "$(argv_pair --permission-mode)" = auto ] \
  && [ "$(argv_pair --model)" = opus ] && [ "$(argv_pair --effort)" = high ]; } && ok "argv carries --bg, -n, mode, --model and --effort" || no "argv: $(cat "$CASE/argv")"
! argv_has -w && ok "the spawn call passes no -w" || no "-w passed to the spawn call"
[ "$(cat "$CASE/pwd")" = "$T/repo" ] && ok "the spawn runs in --cwd" || no "spawn pwd: $(cat "$CASE/pwd")"
[ "$(argv_pair --plugin-dir)" = "$TOOLKIT" ] && ok "run from the repo passes --plugin-dir" || no "plugin-dir: $(argv_pair --plugin-dir)"
grep -qF "Run options recorded for this task: ceiling: mr, nits: fix, session_model: opus, session_effort: high. " "$CASE/prompt" && ok "execute prompt holds every run option the note records" || no "run options line: $(grep '^Run options' "$CASE/prompt")"
grep -qF 'Build the widget & ship it' "$CASE/prompt" && ok "an & in the task text stays literal" || no "task text: $(grep '^Task' "$CASE/prompt")"
case_; ln -s "$T/repo" "$T/repolink"; run "${BASE[@]}" --cwd "$T/repolink"
[ "$FULL" = "CWD $T/repo"$'\n'"STARTED a1b2c3d4 worker-execute-proj-12" ] && ok "a spawn whose --cwd is a symlink prints the resolved path on its CWD line" || no "CWD line of a symlink (rc=$RC): $FULL $ERR"
case_; mkdir -p "$T/ctl"$'\n'"dir"; run "${BASE[@]}" --cwd "$T/ctl"$'\n'"dir"
{ [ "$RC" -eq 2 ] && [ -z "$FULL" ] && no_spawn; } && ok "a --cwd whose real path holds a control character exits 2 and starts nothing" || no "control character cwd (rc=$RC): $FULL $ERR"

case_; run "${BASE[@]}" --worktree proj-12
{ [ "$RC" -eq 2 ] && grep -qF -- '--cwd' <<<"$ERR" && no_spawn && [ "$(nent)" -eq 0 ]; } && ok "--worktree exits 2 naming --cwd with no spawn call and no worker entry" || no "--worktree (rc=$RC): $ERR"

case_; printf 'Starting background service…\nbackgrounded · a1b2c3d4 · worker-execute-proj-12\n' > "$CASE/out"; run "${BASE[@]}"
[ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && ok "id read below a Starting background service line" || no "service line (rc=$RC): $OUT"


for drop in --model --effort; do
  case_; A=(); skip=""
  for a in "${BASE[@]}"; do if [ -n "$skip" ]; then skip=""; elif [ "$a" = "$drop" ]; then skip=1; else A+=("$a"); fi; done
  run "${A[@]}"
  { [ "$RC" -eq 2 ] && no_stub; } && ok "a missing $drop exits 2 with no stub call" || no "missing $drop (rc=$RC): $OUT $ERR"
done
for m in inherit haiku claude-haiku-4-5 -p; do
  case_; run "${BASE[@]}" --model "$m"
  { [ "$RC" -eq 2 ] && no_stub; } && ok "--model $m exits 2 with no stub call" || no "--model $m (rc=$RC): $ERR"
done
case_; run "${BASE[@]}" --effort inherit
{ [ "$RC" -eq 2 ] && no_stub; } && ok "--effort inherit exits 2 with no stub call" || no "--effort inherit (rc=$RC): $ERR"
case_; run "${BASE[@]}" --model 'claude-opus-4-7[1m]'
[ "$(argv_pair --model)" = 'claude-opus-4-7[1m]' ] && ok "a model with the [1m] suffix spawns" || no "[1m] model (rc=$RC): $ERR"
case_; run "${BASE[@]}" --plan -
{ [ "$RC" -eq 2 ] && no_stub; } && ok "an execute worker with --plan - exits 2 with no stub call" || no "execute plan - (rc=$RC): $ERR"
case_; run "${BASE[@]}" --type build --plan -
{ [ "$RC" -eq 2 ] && grep -qF 'takes a plan name in --plan' "$CASE/err" && no_stub; } && ok "a build worker with --plan - exits 2 naming --plan with no stub call" || no "build plan - (rc=$RC): $ERR"
case_; OUT="$(cd "$T" && bash "$SPAWN" "${BASE[@]}" --note "notes/plan - proj-12.md" 2>"$CASE/err")"; RC=$?
grep -qxF "Plan note: $NOTE" "$CASE/prompt" && ok "a relative --note reaches the prompt as an absolute path" || no "relative note (rc=$RC): $(grep '^Plan note' "$CASE/prompt" 2>&1) $(cat "$CASE/err")"
QUOTED="$T/quoted/plan - proj-12.md"; mkdir -p "$T/quoted"
printf -- '---\r\nstatus: approved\r\nceiling: "merge" \r\nsession_model: opus\r\n---\r\n' > "$QUOTED"
case_; run "${BASE[@]}" --note "$QUOTED"
{ [ "$RC" -eq 0 ] && grep -qF "Run options recorded for this task: ceiling: merge, session_model: opus. " "$CASE/prompt"; } \
  && ok "a quoted ceiling with trailing space in a CRLF note reads as validate-plan reads it" || no "quoted ceiling (rc=$RC): $ERR $(grep '^Run options' "$CASE/prompt" 2>&1)"
THREADED="$T/threaded/plan - proj-12.md"; mkdir -p "$T/threaded"
printf -- '---\nstatus: approved\nceiling: merge\nthread_mode: automatic\nrepo: proj\nbranch: proj-12-br\n---\n' > "$THREADED"
case_; listed a1b2c3d4-0000-4000-8000-0000000000a1 a1b2c3d4 worker-ship-proj-12; ship --note "$THREADED" --merge
{ [ "$RC" -eq 0 ] && grep -qF "Run options recorded for this task: ceiling: merge, thread_mode: automatic. " "$CASE/prompt"; } \
  && ok "a note's thread_mode reaches the template's run options" || no "thread_mode (rc=$RC): $ERR $(grep '^Run options' "$CASE/prompt" 2>&1)"
DRAFTED="$T/drafted/plan - proj-12.md"; mkdir -p "$T/drafted"
printf -- '---\nstatus: approved\nceiling: mr\ndraft_mr: true\nrepo: proj\nbranch: proj-12-br\n---\n' > "$DRAFTED"
case_; ship --note "$DRAFTED"
{ [ "$RC" -eq 0 ] && grep -qF "Run options recorded for this task: ceiling: mr, draft_mr: true. " "$CASE/prompt"; } \
  && ok "a note's draft_mr reaches the template's run options" || no "draft_mr (rc=$RC): $ERR $(grep '^Run options' "$CASE/prompt" 2>&1)"

case_ default; run "${BASE[@]}"
[ "$(argv_pair --permission-mode)" = manual ] && ok "a default record spawns with --permission-mode manual" || no "default mode: $(argv_pair --permission-mode) rc=$RC"

case_ -; run "${BASE[@]}"
{ [ "$RC" -eq 13 ] && [ "$OUT" = NOMODE ] && no_spawn; } && ok "no mode record gives NOMODE and no spawn" || no "no record (rc=$RC): $OUT"
case_; touch -t "$(ago 240)" "$SP/worker-spawn-mode"; run "${BASE[@]}"
{ [ "$RC" -eq 13 ] && [ "$OUT" = NOMODE ] && no_spawn; } && ok "a record older than the task file gives NOMODE" || no "old record (rc=$RC): $OUT"
case_ weird; run "${BASE[@]}"
{ [ "$RC" -eq 13 ] && [ "$OUT" = NOMODE ] && no_spawn; } && ok "an unknown mode gives NOMODE" || no "unknown mode (rc=$RC): $OUT"
case_; run "${BASE[@]}"
[ "$RC" -eq 0 ] && ok "a record two minutes old, newer than a task file three minutes old, spawns" || no "two-minute record (rc=$RC): $OUT $ERR"

case_; : > "$CASE/nobg"; run "${BASE[@]}"
{ [ "$RC" -eq 12 ] && [ "$OUT" = NOBG ] && no_spawn; } && ok "a --help without --bg gives NOBG" || no "nobg (rc=$RC): $OUT"

case_; echo '[{"name":"worker-execute-proj-12","pid":null,"state":"done"}]' > "$CASE/agents"; run "${BASE[@]}"
[ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12-2" ] && ok "a stopped row with the base name gives -2" || no "collision -2: $OUT $ERR"
case_; echo '[{"name":"worker-execute-proj-12","pid":1},{"name":"worker-execute-proj-12-2","pid":2}]' > "$CASE/agents"; run "${BASE[@]}"
[ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12-3" ] && ok "rows with the base name and -2 give -3" || no "collision -3: $OUT $ERR"
case_; printf '%s' '[{"name":"worker-plan-a","pid":1,"state":"working"},{"name":"worker-plan-b","pid":2,"state":"working"},{"name":"worker-plan-c","pid":3,"state":"working"}]' > "$CASE/agents"
run "${BASE[@]}"
[ "$RC" -eq 0 ] && ok "three owned working rows still spawn" || no "no cap (rc=$RC): $OUT $ERR"

case_; echo 'not json' > "$CASE/agents.1"; run "${BASE[@]}"
[ "$RC" -eq 0 ] && ok "a failed first agents read followed by a valid list spawns" || no "one bad read (rc=$RC): $OUT $ERR"
case_; echo 'not json' > "$CASE/agents"; run "${BASE[@]}"
{ [ "$RC" -eq 3 ] && no_spawn; } && ok "three failed agents reads exit 3 with no spawn" || no "three bad reads (rc=$RC): $OUT"

for ty in plan execute ship build investigate; do
  case_
  if [ "$ty" = investigate ]; then run "${BASE[@]}" --type "$ty" --note - --plan -; want=none; elif [ "$ty" = ship ]; then ship; want=$NOTE; else run "${BASE[@]}" --type "$ty"; want=$NOTE; fi
  P="$CASE/prompt"
  { [ "$RC" -eq 0 ] && grep -qF "worker-$ty-proj-12" "$P" && grep -qF '"lead-proj"' "$P" && grep -qF 3a4b5c6d-1111-4222-8333-444455556666 "$P" \
    && grep -qxF "Plan note: $want" "$P" && grep -qF 'Build the widget' "$P" && grep -qF "$TOOLKIT/scripts/" "$P" && ! grep -qF '{{' "$P"; } \
    && ok "the $ty template fills every placeholder" || no "$ty template (rc=$RC): $ERR $(cat "$P" 2>&1)"
done
grep -qF 'The ceiling none is' "$CASE/prompt" && ok "an investigate prompt holds ceiling none" || no "investigate ceiling: $(grep '^Run options' "$CASE/prompt")"

case_; run "${BASE[@]}" --note "$BARE"
{ [ "$RC" -eq 2 ] && no_stub; } && ok "an execute note with no ceiling exits 2 with no stub call" || no "no ceiling (rc=$RC): $ERR"
case_; run "${BASE[@]}" --type build --note "$BARE"
{ [ "$RC" -eq 2 ] && no_stub; } && ok "a build note with no ceiling exits 2 with no stub call" || no "build no ceiling (rc=$RC): $ERR"
case_; run "${BASE[@]}" --type chain
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-build-proj-12" ] && grep -qF 'run the Straight to execute section of' "$CASE/prompt"; } \
  && ok "--type chain starts worker-build-<key> from worker-build.md" || no "chain spawn (rc=$RC): $OUT $ERR"

C="$T/copy"; mkdir -p "$C/scripts" "$C/templates" "$C/hooks"; cp "$SPAWN" "$C/scripts/"; cp -R "$TOOLKIT/scripts/lib" "$C/scripts/"; cp -R "$TOOLKIT/hooks/lib" "$C/hooks/"
printf 'You are {{worker_name}} with {{unknown}}.\n' > "$C/templates/worker-execute.md"
case_; OUT="$(bash "$C/scripts/worker-spawn.sh" "${BASE[@]}" 2>"$CASE/err")"; RC=$?
{ [ "$RC" -eq 2 ] && grep -q '^error: .*{{unknown}}' "$CASE/err" && no_stub; } && ok "an unfilled placeholder exits 2 naming it" || no "unknown placeholder (rc=$RC): $(cat "$CASE/err")"
rm -f "$C/templates/worker-execute.md"
case_; OUT="$(bash "$C/scripts/worker-spawn.sh" "${BASE[@]}" 2>"$CASE/err")"; RC=$?
[ "$RC" -eq 3 ] && ok "a missing template exits 3" || no "missing template (rc=$RC): $(cat "$CASE/err")"

case_; run "${BASE[@]}" --lead-name 'lead "x"'
{ [ "$RC" -eq 2 ] && no_stub; } && ok "a lead name with a double quote exits 2" || no "quoted lead name (rc=$RC): $ERR"
case_; printf 'use {{key}} here\n' > "$T/bad-task.txt"; run "${BASE[@]}" --task-file "$T/bad-task.txt"
{ [ "$RC" -eq 2 ] && no_stub; } && ok "a task file holding {{ exits 2" || no "task braces (rc=$RC): $ERR"

K="$HOME/.claude/plugins/cache/shaughn-toolkit/toolkit/9.9.9"; mkdir -p "$K/scripts" "$K/hooks"
cp "$SPAWN" "$K/scripts/"; cp -R "$TOOLKIT/scripts/lib" "$K/scripts/"; cp -R "$TOOLKIT/templates" "$K/"; cp -R "$TOOLKIT/hooks/lib" "$K/hooks/"
case_; OUT="$(bash "$K/scripts/worker-spawn.sh" "${BASE[@]}" 2>"$CASE/err")"; RC=$?
{ [ "$RC" -eq 0 ] && ! argv_has --plugin-dir; } && ok "a plugin cache copy passes no --plugin-dir" || no "cache copy (rc=$RC): $(cat "$CASE/argv" "$CASE/err" 2>&1)"

for bad in "--type explore" "--key Bad_Key" "--scratchpad $T/repo" "--note $TASK"; do
  case_; run "${BASE[@]}" ${bad%% *} "${bad#* }"
  { [ "$RC" -eq 2 ] && no_stub; } && ok "bad ${bad%% *} exits 2 with no stub call" || no "bad ${bad%% *} (rc=$RC): $ERR"
done

case_; echo 1 > "$CASE/rc"; printf "Workspace not trusted. Run 'claude' in %s once and accept the trust prompt, then retry.\n" "$T/repo" > "$CASE/out"; run "${BASE[@]}"
{ [ "$RC" -eq 16 ] && [ "$(nent)" -eq 0 ]; } && ok "an untrusted start exits 16 and writes no worker entry" || no "untrusted (rc=$RC): $OUT $ERR"
[[ $OUT == "UNTRUSTED $T/repo" ]] && ok "an untrusted start prints UNTRUSTED with the root" || no "untrusted line: $OUT"
case_; echo 1 > "$CASE/rc"; printf 'Starting background service...\nSome other refusal\n' > "$CASE/out"; run "${BASE[@]}"
{ [ "$RC" -eq 3 ] && [[ $ERR == *"exited non-zero: Some other refusal"* ]]; } && ok "a non-trust refusal exits 3 and names Claude Code's first output line" || no "generic refusal (rc=$RC): $OUT $ERR"
case_; echo 'started something' > "$CASE/out"; run "${BASE[@]}"
{ [ "$RC" -eq 14 ] && [ "$OUT" = "UNRECORDED worker-execute-proj-12" ] && [ "$(nent)" -eq 0 ] && ! grep -q '^agents$' <(sed -n '/^--bg$/,$p' "$CASE/calls"); } \
  && ok "a started spawn with no 8-hex id gives UNRECORDED exit 14, reads no agents row and writes no worker entry" || no "no id (rc=$RC): $OUT $ERR"

VAULT="$T/vault/AI"; mkdir -p "$VAULT/Projects/proj" "$HOME/.claude"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
VNOTE="$VAULT/Projects/proj/plan - proj-12.md"
SID=11111111-2222-3333-4444-555555555555
OLD=$'sessions:\n  - date: 2026-12-01\n    summary: "lead plan"\n    id: 99999999-2222-3333-4444-555555555555\n    name: "lead-proj"\n'
VBASE=("${BASE[@]}"); VBASE[9]=$VNOTE

case_; vnote "$OLD"; seen_before_start; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && [ "$(entry_count)" -eq 1 ] \
  && grep -qx '    id:' "$VNOTE" && grep -qxF '    summary: "worker-execute-proj-12: in progress"' "$VNOTE" \
  && grep -qxF "  - date: $(date +%F)" "$VNOTE" && valid; } \
  && ok "the spawn adds a validated sessions entry with the worker's name and a blank id" || no "entry written (rc=$RC): $OUT $ERR $(cat "$VNOTE")"
grep -qF 'name: "worker-execute-proj-12"' "$CASE/seen" 2>/dev/null && ok "the entry is on the note before claude --bg runs" || no "no entry before the start: $(cat "$CASE/seen" 2>&1)"
{ [ "$(grep -n 'name: "lead-proj"' "$VNOTE" | cut -d: -f1)" -lt "$(grep -n 'name: "worker-execute-proj-12"' "$VNOTE" | cut -d: -f1)" ] && [ -z "$(ls "$VAULT/Projects/proj" | grep -F .tmp.md)" ]; } \
  && ok "the new entry sits after the existing ones and leaves no temp file" || no "entry order: $(cat "$VNOTE")"
BLANKID=$'sessions:\n  - date: 2026-12-01\n    summary: "x"\n    id:\n    name: "worker-execute-proj-12"\n'
case_; vnote "$BLANKID"; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(entry_count)" -eq 1 ] && [ -z "$ERR" ]; } && ok "a blank-id entry that carries the worker's name gets no second entry" || no "no second entry (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'sessions:\n  - date: 2026-12-01\n    summary: "x"\n    id: ""\n    name: '"'worker-execute-proj-12'"$'\n'; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(name_count)" -eq 1 ] && [ -z "$ERR" ] && valid; } && ok "a quoted-empty id and a single-quoted name count as the blank-id entry of that name" || no "quoted blank id (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'sessions:\n  - date: 2026-12-01\n    summary: "x"\n    id: "'"$SID"$'"\n    name: "worker-execute-proj-12"\n'; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(entry_count)" -eq 2 ] && grep -qxF "    id: \"$SID\"" "$VNOTE" && grep -qx '    id:' "$VNOTE" && valid; } \
  && ok "a reused name whose earlier entry holds a quoted id gets its own entry with a blank id" || no "reused name (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'sessions:\n'; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && grep -qx '    id:' "$VNOTE" && [ "$(entry_count)" -eq 1 ] && valid; } \
  && ok "an empty sessions list gets the entry with a blank id" || no "blank id (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'sessions:\n  - date: 2026-12-01\n    summary: "lead plan"\n    id:\n    name: "lead-proj"\n'; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(entry_count)" -eq 1 ] && valid; } && ok "the entry is added beside a blank-id entry of another name" || no "blank id beside blank id (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'tags:\nrelated_topics:\n'"$OLD" ''; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(entry_count)" -eq 1 ] && [ -z "$ERR" ] && valid; } && ok "a sessions list that is the last frontmatter key gets its entry" || no "sessions last (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'tags:\nrelated_topics:\n'"$OLD"$'\n\n' ''; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(entry_count)" -eq 1 ] && [ -z "$(grep -A1 'name: "worker-execute-proj-12"' "$VNOTE" | tail -1)" ] && valid; } && ok "the entry sits before the blank lines that follow the sessions list" || no "blank lines (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote $'sessions:\n    - date: 2026-12-01\n      summary: "lead plan"\n      id: 99999999-2222-3333-4444-555555555555\n      name: "lead-proj"\n'; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && grep -qxF "    - date: $(date +%F)" "$VNOTE" && valid; } && ok "the entry takes the item indent of the existing entries" || no "indent (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote "$OLD"; awk '{ print $0 "\r" }' "$VNOTE" > "$VNOTE.crlf" && mv "$VNOTE.crlf" "$VNOTE"; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(entry_count)" -eq 1 ] && [ -z "$ERR" ] && ! grep -vq $'\r$' "$VNOTE" && valid; } && ok "a note with CRLF line endings gets a CRLF entry" || no "crlf (rc=$RC): $ERR $(od -c "$VNOTE" | head -5)"
case_; vnote "$OLD"; printf keep > "$T/victim"; ln -s "$T/victim" "$VAULT/Projects/proj/plan - proj-12.record.tmp.md"; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(cat "$T/victim")" = keep ] && [ "$(entry_count)" -eq 1 ]; } && ok "a symlink planted at the temp path is replaced, never written through" || no "symlink (rc=$RC): $ERR $(cat "$T/victim")"
case_; vnote "$OLD"; VROOT="$VAULT/plan - proj-12.md"; cp "$VNOTE" "$VROOT"; VR=("${BASE[@]}"); VR[9]=$VROOT; run "${VR[@]}"
{ [ "$RC" -eq 0 ] && [ -z "$ERR" ] && grep -qF 'name: "worker-execute-proj-12"' "$VROOT"; } && ok "a note placed directly in the vault root gets its entry" || no "root note (rc=$RC): $ERR"
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && grep -qF "is not a file named plan - proj-12.md under the notes root $VAULT)" <<<"$ERR"; } && ok "a note outside the vault warns that it is not under the notes root" || no "outside vault (rc=$RC): $ERR"
case_; vnote -; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && [ "$(printf '%s' "$ERR" | grep -c '^warning: ')" -eq 1 ] && grep -qF 'sessions key' <<<"$ERR"; } \
  && ok "a failed note write warns once with its cause and the spawn still prints STARTED and exits 0" || no "failed write (rc=$RC): $OUT $ERR"
case_; vnote "$OLD"; printf 'ls "%s" > "%s/between.ls"\nprintf "x\\n" >> "%s"\n' "$VAULT/Projects/proj" "$CASE" "$VNOTE" > "$CASE/between.sh"
TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash '$CASE/between.sh'" run "${VBASE[@]}"
{ [ "$ERR" = "warning: no sessions entry written on $VNOTE (NOTE_CHANGED the note changed while the entry was being written, no entry was written), the worker records itself" ] && [ "$(name_count)" -eq 0 ]; } \
  && ok "a note that changes while the entry is written gets no entry and one warning" || no "changed during write (rc=$RC): $ERR $(cat "$VNOTE")"
{ grep -qF 'plan - proj-12.record.tmp.md' "$CASE/between.ls" && [ -z "$(ls "$VAULT/Projects/proj" | grep -F .tmp.md)" ]; } && ok "a failed note write leaves no temp file" || no "temp file left: $(ls "$VAULT/Projects/proj"), during the write: $(cat "$CASE/between.ls" 2>&1)"

case_; vnote "$OLD"; echo 1 > "$CASE/rc"; printf 'Workspace not trusted.\n' > "$CASE/out"; seen_before_start; run "${VBASE[@]}"
{ [ "$RC" -eq 16 ] && [ "$(name_count)" -eq 0 ] && grep -qF 'name: "lead-proj"' "$VNOTE" && [ -z "$(printf '%s' "$ERR" | grep '^warning: ')" ] && valid; } \
  && ok "a trust-refused start removes the placeholder and keeps the other entries" || no "refused start (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote "$OLD"; echo 'started something' > "$CASE/out"; run "${VBASE[@]}"
{ [ "$RC" -eq 14 ] && [ "$OUT" = "UNRECORDED worker-execute-proj-12" ] && [ "$(name_count)" -eq 0 ] && valid; } && ok "a start that prints no 8-hex id removes the placeholder" || no "no id (rc=$RC): $OUT $ERR $(cat "$VNOTE")"
case_; vnote "$BLANKID"; echo 1 > "$CASE/rc"; run "${VBASE[@]}"
{ [ "$RC" -eq 3 ] && [ "$(name_count)" -eq 1 ]; } && ok "a failed start leaves an entry the script did not write" || no "foreign entry (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote "sessions: "$'\n  - date: '"$(date +%F)"$'\n    summary: "worker-execute-proj-12: in progress"\n    id:\n    name: "worker-execute-proj-12"\n'; echo 1 > "$CASE/rc"; run "${VBASE[@]}"
{ [ "$RC" -eq 3 ] && [ "$(entry_count)" -eq 1 ] && [ -z "$(printf '%s' "$ERR" | grep '^warning: ')" ]; } && ok "a failed start leaves a same-name entry under a trailing-space sessions key" || no "trailing-space key (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote "$OLD"; printf '```\n- date: %s\n  summary: "worker-execute-proj-12: in progress"\n  id:\n  name: "worker-execute-proj-12"\n```\n' "$(date +%F)" >> "$VNOTE"; echo 1 > "$CASE/rc"; run "${VBASE[@]}"
{ [ "$RC" -eq 3 ] && [ "$(entry_count)" -eq 1 ] && [ -z "$(awk 'NR > 1 && /^---$/ { exit } /worker-execute-proj-12/' "$VNOTE")" ] && grep -qxF '  id:' "$VNOTE"; } && ok "a failed start removes the frontmatter placeholder and keeps a body that quotes the same lines" || no "quoted body (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote "$OLD"; echo 1 > "$CASE/rc"; printf 'sed "s/^    id:\$/    id: %s/" "%s" > "%s.x" && mv "%s.x" "%s"\n' "$SID" "$VNOTE" "$VNOTE" "$VNOTE" "$VNOTE" > "$CASE/onspawn"; run "${VBASE[@]}"
{ [ "$RC" -eq 3 ] && grep -qxF "    id: $SID" "$VNOTE" && [ "$(name_count)" -eq 2 ] && [ -z "$(printf '%s' "$ERR" | grep '^warning: ')" ]; } && ok "a failed start keeps an entry the worker already claimed" || no "claimed entry (rc=$RC): $ERR $(cat "$VNOTE")"
case_; vnote "$OLD"; echo 1 > "$CASE/rc"; printf 'mkdir "%s/plan - proj-12.record.tmp.md"\n' "$VAULT/Projects/proj" > "$CASE/onspawn"; run "${VBASE[@]}"
{ [ "$RC" -eq 3 ] && [ "$(printf '%s' "$ERR" | grep -c '^warning: the placeholder entry')" -eq 1 ] && [ "$(name_count)" -eq 2 ]; } \
  && ok "a failed placeholder removal warns once and keeps the exit code" || no "failed removal (rc=$RC): $ERR"
[[ $(grep '^warning: the placeholder entry' "$CASE/err") == "warning: the placeholder entry on $VNOTE was not removed (ENV "* ]] && ok "a failed placeholder removal names an ENV status line as its cause" || no "failed removal cause: $(cat "$CASE/err")"
rmdir "$VAULT/Projects/proj/plan - proj-12.record.tmp.md"

# A worker type that writes repo files never starts in a repo's main checkout, and only --seat lifts that for an execute worker.
GMAIN="$T/gitmain"; GWT="$T/gitwt"; GBARE="$T/gitbare.git"
git init -q "$GMAIN" && git -C "$GMAIN" -c user.name=t -c user.email=t@t.test commit -q --allow-empty -m init && git -C "$GMAIN" worktree add -q -b wt "$GWT"
mkdir -p "$GMAIN/sub/dir"; git init -q --bare "$GBARE"
for ty in build execute; do
  case_; vnote "$OLD"; seen_before_start; run "${VBASE[@]}" --type "$ty" --cwd "$GMAIN"
  { [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN" ] && [ -n "$ERR" ]; } && ok "a $ty worker in a main checkout gives INMAIN exit 15 with a stderr line" || no "$ty in main (rc=$RC): $OUT $ERR"
  { no_stub && no_spawn && [ "$(nent)" -eq 0 ] && ! grep -qF "worker-$ty-proj-12" "$VNOTE"; } && ok "a refused $ty start calls no claude, writes no worker entry and leaves no placeholder entry" || no "$ty refusal left traces: $(ls "$CASE") $(cat "$VNOTE")"
  case_; run "${BASE[@]}" --type "$ty" --cwd "$GMAIN/sub/dir"
  { [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN/sub/dir" ]; } && ok "a $ty worker in a subdirectory of a main checkout gives INMAIN" || no "$ty in a main subdirectory (rc=$RC): $OUT $ERR"
  case_; run "${BASE[@]}" --type "$ty" --cwd "$GBARE"
  { [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GBARE" ]; } && ok "a $ty worker with a bare repo as --cwd gives INMAIN" || no "$ty in a bare repo (rc=$RC): $OUT $ERR"
  case_; run "${BASE[@]}" --type "$ty" --key proj-12-seat --cwd "$GMAIN"
  { [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN" ]; } && ok "a $ty worker whose key ends in -seat but passes no --seat gives INMAIN" || no "$ty -seat key in main (rc=$RC): $OUT $ERR"
  case_; run "${BASE[@]}" --type "$ty" --cwd "$GWT"
  { [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-$ty-proj-12" ] && [ "$(cat "$CASE/pwd")" = "$GWT" ]; } && ok "a $ty worker in a linked worktree starts there" || no "$ty in a worktree (rc=$RC): $OUT $ERR"
  case_; run "${BASE[@]}" --type "$ty" --cwd "$T/repo"
  { [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-$ty-proj-12" ]; } && ok "a $ty worker with --cwd outside any git repo starts" || no "$ty outside a repo (rc=$RC): $OUT $ERR"
done
for ty in build ship; do
  case_; run "${BASE[@]}" --type "$ty" --seat --cwd "$GMAIN"
  { [ "$RC" -eq 2 ] && no_spawn && [ "$(nent)" -eq 0 ]; } && ok "--seat with a $ty worker exits 2 and starts nothing" || no "--seat with $ty (rc=$RC): $OUT $ERR"
done
case_; run "${BASE[@]}" --seat --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && [ "$(cat "$CASE/pwd")" = "$GMAIN" ]; } && ok "an execute worker started with --seat starts in a main checkout, because the seat run needs it by design" || no "--seat in main (rc=$RC): $OUT $ERR"
ORIG=$PWD
SEATOK='{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ]; }'
case_; cd "$GMAIN" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn from the main checkout starts the seat worker" || no "--seat from main (rc=$RC): $OUT $ERR"
case_; vnote "$OLD"; printf '[{"name":"lead-proj","sessionId":"3a4b5c6d-1111-4222-8333-444455556666","pid":%s,"cwd":"%s","status":"idle","kind":"interactive"}]' "$$" "$GMAIN" > "$CASE/agents"
run "${VBASE[@]}" --seat --cwd "$GMAIN"
eval "$SEATOK" && ok "a --seat spawn with the lead in the main checkout in the agents row starts the seat worker" || no "--seat with the lead in the agents row (rc=$RC): $OUT $ERR"
LEADWT="$GMAIN/.claude/worktrees/lead-3a4b5c6d-1111-4222-8333-444455556666"; git -C "$GMAIN" worktree add -q --detach "$LEADWT"
case_; printf '[{"name":"lead-proj","sessionId":"3a4b5c6d-1111-4222-8333-444455556666","pid":%s,"cwd":"%s","status":"idle","kind":"interactive"}]' "$$" "$LEADWT" > "$CASE/agents"
cd "$LEADWT" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn from a linked worktree of the main checkout starts the seat worker" || no "--seat from a linked worktree (rc=$RC): $OUT $ERR"
case_; printf '[{"name":"worker-execute-proj-9","sessionId":"other-sid-2","pid":%s,"cwd":"%s","status":"busy","kind":"background"}]' "$$" "$GMAIN" > "$CASE/agents"
cd "$LEADWT" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn with another holder of the main checkout starts the seat worker" || no "--seat with another holder (rc=$RC): $OUT $ERR"
case_; cd "$GMAIN/.claude/worktrees" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn from the worktrees folder starts the seat worker" || no "--seat from the worktrees folder (rc=$RC): $OUT $ERR"
case_; cd "$T/repo" && run "${BASE[@]}" --seat --cwd "$T/repo"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn with a --cwd outside any git repo starts the seat worker" || no "--seat outside a repo (rc=$RC): $OUT $ERR"
case_; : > "$CASE/nobg"; cd "$GMAIN" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
{ [ "$RC" -eq 12 ] && [ "$OUT" = NOBG ] && no_spawn; } && ok "a --seat spawn from the main checkout in a session that is no lead gives NOBG" || no "NOBG (rc=$RC): $OUT $ERR"
mkdir -p "$GMAIN/src"
case_; cd "$GMAIN/src" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn from a plain subdirectory of the main checkout starts the seat worker" || no "--seat from a subdirectory (rc=$RC): $OUT $ERR"
case_; cd "$(dirname "$GMAIN")" && run "${BASE[@]}" --seat --cwd "$GMAIN"; cd "$ORIG"
eval "$SEATOK" && ok "a --seat spawn from a projects root starts the seat worker" || no "--seat from a projects root (rc=$RC): $OUT $ERR"
# --main starts the closing cleanup of a ship worker in the main checkout.
case_; run "${BASE[@]}" --type ship --main --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12" ] && [ "$(cat "$CASE/pwd")" = "$GMAIN" ]; } && ok "--type ship --main starts in the main checkout" || no "ship --main (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type build --main --cwd "$GMAIN"
{ [ "$RC" -eq 2 ] && no_spawn; } && ok "--main with --type build exits 2 and starts nothing" || no "build --main (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --main --seat --cwd "$GMAIN"
{ [ "$RC" -eq 2 ] && no_spawn; } && ok "--main with --seat exits 2 and starts nothing" || no "--main --seat (rc=$RC): $OUT $ERR"
case_; ship --cwd "$GMAIN"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "CWDDIFFERS $SWT" ] && no_spawn; } && ok "--type ship with --cwd at a main checkout and no --main gives CWDDIFFERS, because its folder comes from the worktree fact" || no "ship without --main (rc=$RC): $OUT $ERR"
QDIR="$GMAIN/.git/toolkit-seat-queue"; mkdir -p "$QDIR"; printf 'seated\n' > "$QDIR/1700000000-seat-sid-9"
case_; printf '[{"name":"worker-execute-proj-9","sessionId":"seat-sid-9","pid":%s,"cwd":"%s","status":"busy","kind":"background"}]' "$$" "$GMAIN" > "$CASE/agents"
run "${BASE[@]}" --type ship --main --cwd "$GMAIN"
{ [ "$RC" -eq 18 ] && [ "$OUT" = "SEATED $GMAIN" ] && no_spawn && [ "$(nent)" -eq 0 ]; } && ok "--type ship --main while the seat queue holds a seated entry gives SEATED exit 18 and starts nothing" || no "ship --main while seated (rc=$RC): $OUT $ERR"
rm -f "$QDIR/1700000000-seat-sid-9"
: > "$QDIR/1700000000-seat-sid-9"
case_; printf '[{"name":"worker-execute-proj-9","sessionId":"seat-sid-9","pid":%s,"cwd":"%s","status":"busy","kind":"background"}]' "$$" "$GMAIN" > "$CASE/agents"
run "${BASE[@]}" --type ship --main --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12" ]; } && ok "--type ship --main while the seat queue holds only a waiter starts the worker" || no "ship --main with a waiter (rc=$RC): $OUT $ERR"
rm -f "$QDIR/1700000000-seat-sid-9"
case_; printf '[{"name":"lead-proj","sessionId":"3a4b5c6d-1111-4222-8333-444455556666","pid":%s,"cwd":"%s","status":"busy","kind":"interactive"}]' "$$" "$GMAIN" > "$CASE/agents"
run "${BASE[@]}" --type ship --main --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12" ]; } && ok "--type ship --main while an unqueued session sits in the main checkout starts the worker" || no "ship --main with an unqueued holder (rc=$RC): $OUT $ERR"
# A git before 2.31 has no --path-format, and the refusal must still hold there.
REALGIT=$(command -v git); mkdir -p "$T/oldgit"
printf '#!/bin/sh\ncase " $* " in *--path-format*) echo "fatal: unknown option --path-format" >&2; exit 129 ;; esac\nexec "%s" "$@"\n' "$REALGIT" > "$T/oldgit/git"; chmod +x "$T/oldgit/git"
case_; PATH="$T/oldgit:$PATH" run "${BASE[@]}" --cwd "$GMAIN"
{ [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN" ]; } && ok "an execute worker in a main checkout gives INMAIN with a git that lacks --path-format" || no "old git main (rc=$RC): $OUT $ERR"
case_; PATH="$T/oldgit:$PATH" run "${BASE[@]}" --cwd "$GMAIN/sub/dir"
{ [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN/sub/dir" ]; } && ok "an execute worker in a main checkout subdirectory gives INMAIN with a git that lacks --path-format" || no "old git main subdir (rc=$RC): $OUT $ERR"
case_; PATH="$T/oldgit:$PATH" run "${BASE[@]}" --cwd "$GWT"
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$GWT" ]; } && ok "an execute worker in a linked worktree starts with a git that lacks --path-format" || no "old git worktree (rc=$RC): $OUT $ERR"
# The refusal reads git, so a PATH with no git must stop the script, never skip the check.
mkdir -p "$T/nogit"; for c in basename dirname wc grep cat sed date jq claude awk head tr; do ln -sf "$(command -v "$c")" "$T/nogit/$c"; done
case_; OUT="$(PATH="$T/nogit" /bin/bash "$SPAWN" "${BASE[@]}" --type build --cwd "$GMAIN" 2>"$CASE/err")"; RC=$?; ERR="$(cat "$CASE/err")"
{ [ "$RC" -eq 2 ] && [ "$ERR" = "error: git not found" ] && no_spawn; } && ok "a PATH with no git exits 2 before any start, so the INMAIN refusal never fails open" || no "no git (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type plan --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-plan-proj-12" ]; } && ok "a plan worker in a main checkout starts, because it writes only vault notes" || no "plan in main (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type investigate --note - --plan - --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-investigate-proj-12" ]; } && ok "an investigate worker in a main checkout starts" || no "investigate in main (rc=$RC): $OUT $ERR"

# --check reads the trust record of the main checkout and changes nothing.
TMAIN="$T/trustmain"; TWT="$T/trustwt"; TPAR="$T/trustpar"
git init -q "$TMAIN" && git -C "$TMAIN" -c user.name=t -c user.email=t@t.test commit -q --allow-empty -m init && git -C "$TMAIN" worktree add -q -b twt "$TWT"
mkdir -p "$TPAR" && git init -q "$TPAR/child"
case_; trust "$TMAIN" true; run --check --cwd "$TMAIN"
[ "$RC" -eq 0 ] && ok "--check on a trusted main checkout exits 0" || no "check trusted (rc=$RC): $OUT $ERR"
[[ $OUT == "READY $TMAIN" ]] && ok "--check on a trusted main checkout prints READY with the root" || no "check ready: $OUT"
case_; run --check --cwd "$TWT"
[ "$RC" -eq 0 ] && ok "--check on a linked worktree reads the main checkout's record" || no "check worktree (rc=$RC): $OUT $ERR"
case_; trust "$TMAIN" false; run --check --cwd "$TMAIN"
{ [ "$RC" -eq 16 ] && [ "$OUT" = "UNTRUSTED $TMAIN" ]; } && ok "--check on a false record exits 16 with UNTRUSTED and the root" || no "check false (rc=$RC): $OUT $ERR"
case_; printf '{"projects":{"%s":{}}}\n' "$TMAIN" > "$HOME/.claude.json"; run --check --cwd "$TMAIN"
[ "$RC" -eq 16 ] && ok "--check on an entry without the key exits 16" || no "check no key (rc=$RC): $OUT $ERR"
case_; rm -f "$HOME/.claude.json"; run --check --cwd "$TMAIN"
[ "$RC" -eq 16 ] && ok "--check with no config file exits 16" || no "check no config (rc=$RC): $OUT $ERR"
case_; trust "$TPAR" true; run --check --cwd "$TPAR/child"
[ "$RC" -eq 16 ] && ok "--check on an untrusted repo under a trusted folder exits 16" || no "check parent (rc=$RC): $OUT $ERR"
case_; trust "$T/repo" true; run --check --cwd "$T/repo"
[ "$RC" -eq 0 ] && ok "--check on a trusted folder that is no git repo exits 0" || no "check non-repo (rc=$RC): $OUT $ERR"
case_; trust "$TMAIN" true; : > "$CASE/nobg"; run --check --cwd "$TMAIN"
{ [ "$RC" -eq 12 ] && [ "$OUT" = NOBG ]; } && ok "--check with a --help that lacks --bg exits 12 with NOBG" || no "check nobg (rc=$RC): $OUT $ERR"
case_; trust "$TMAIN" true; TOOLKIT_LEAD_FLOWS=1 run --check --cwd "$TMAIN"
{ [ "$RC" -eq 12 ] && [ "$OUT" = NOBG ]; } && ok "--check in a session that holds TOOLKIT_LEAD_FLOWS=1 exits 12 with NOBG, because it is no lead" || no "check lead flows (rc=$RC): $OUT $ERR"
case_; trust "$TMAIN" true; run --check --cwd "$TMAIN"
no_spawn && ok "--check with no scratchpad, note or task file starts no session" || no "check spawned: $(cat "$CASE/argv")"
case_; run --check --cwd "$TMAIN" --seat
[ "$RC" -eq 2 ] && ok "--check with an extra option exits 2" || no "check extra option (rc=$RC): $OUT $ERR"
case_; trust "$TMAIN" false; before=$(shasum -a 256 "$HOME/.claude.json"); run --check --cwd "$TMAIN"
[ "$before" = "$(shasum -a 256 "$HOME/.claude.json")" ] && ok "--check on an untrusted repo leaves the config unchanged" || no "check wrote the config"

# A several-repos note runs from the projects root, which is no checkout, so its seat worker starts there.
. "$HERE/../lib/several-repos-fixture.sh"
mkdir -p "$T/sr"; several_repos_fixture "$T/sr" || no "the several-repos fixture did not build"
case_; run "${BASE[@]}" --key proj-12-seat --seat --cwd "$SR_PROJECTS"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12-seat" ] && [ "$(cat "$CASE/pwd")" = "$SR_PROJECTS" ]; } && ok "a --seat start in the projects root of a several-repos fixture starts the seat worker there" || no "--seat in the projects root (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --key proj-12-seat --seat --cwd "$SR_MAIN1"
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$SR_MAIN1" ]; } && ok "a --seat start in one repo's main checkout of a several-repos fixture also starts, so only the written start folder keeps that seat run out of a checkout" || no "--seat in a several-repos main checkout (rc=$RC): $OUT $ERR"
case_; trust "$SR_MAIN1" true; run --check --cwd "$SR_PROJECTS"
{ [ "$RC" -eq 16 ] && [ "$OUT" = "UNTRUSTED $SR_PROJECTS" ]; } && ok "--check on the projects root reads the projects root's own trust record, not a repo's" || no "check projects root (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --main --cwd "$SR_PROJECTS"
{ [ "$RC" -eq 3 ] && no_spawn && [ "$(nent)" -eq 0 ] && [ "$ERR" = "error: seat-queue.sh list $SR_PROJECTS failed" ]; } && ok "a --main start in the projects root exits 3 and starts nothing, because the closing cleanup of a several-repos note is handed per repo" || no "ship --main in the projects root (rc=$RC): $OUT $ERR"
case_; mkdir -p "$T/cfg"; jq -n --arg p "$TMAIN" '{projects: {($p): {hasTrustDialogAccepted: true}}}' > "$T/cfg/.claude.json"; rm -f "$HOME/.claude.json"; CLAUDE_CONFIG_DIR="$T/cfg" run --check --cwd "$TMAIN"
[[ $OUT == "READY $TMAIN" ]] && ok "--check reads the trust record under CLAUDE_CONFIG_DIR when it is set" || no "check config dir (rc=$RC): $OUT $ERR"
SUPER="$T/trustsuper"; SEPD="$T/trustsep"
git init -q "$T/subsrc" && git -C "$T/subsrc" -c user.name=t -c user.email=t@t.test commit -q --allow-empty -m init
git init -q "$SUPER" && git -C "$SUPER" -c protocol.file.allow=always -c user.name=t -c user.email=t@t.test submodule add -q "$T/subsrc" mod 2>/dev/null
mkdir -p "$SEPD" && git init -q --separate-git-dir "$SEPD/gitdir" "$SEPD/work"
case_; trust "$SUPER/mod" true; run --check --cwd "$SUPER/mod"
[[ $OUT == "READY $SUPER/mod" ]] && ok "--check on a submodule reads the submodule checkout's own record" || no "check submodule (rc=$RC): $OUT $ERR"
case_; trust "$SEPD/work" true; run --check --cwd "$SEPD/work"
[[ $OUT == "READY $SEPD/work" ]] && ok "--check on a repo with a separate git dir reads its checkout's record" || no "check separate git dir (rc=$RC): $OUT $ERR"
mkdir -p "$TMAIN/sub"
case_; trust "$TMAIN" true; PATH="$T/oldgit:$PATH" run --check --cwd "$TMAIN/sub"
[[ $OUT == "READY $TMAIN" ]] && ok "--check from a main checkout subfolder resolves the root with a git that lacks --path-format" || no "check old git subfolder (rc=$RC): $OUT $ERR"
case_; trust "$TMAIN" true; PATH="$T/oldgit:$PATH" run --check --cwd "$TWT"
[[ $OUT == "READY $TMAIN" ]] && ok "--check on a linked worktree resolves the main checkout with a git that lacks --path-format" || no "check old git worktree (rc=$RC): $OUT $ERR"
case_; trust "$SUPER/mod" true; PATH="$T/oldgit:$PATH" run --check --cwd "$SUPER/mod"
[[ $OUT == "READY $SUPER/mod" ]] && ok "--check on a submodule resolves its own checkout with a git that lacks --path-format" || no "check old git submodule (rc=$RC): $OUT $ERR"
case_; run --check --cwd "$T/missing"
[ "$RC" -eq 2 ] && ok "--check on a missing folder exits 2" || no "check missing (rc=$RC): $OUT $ERR"
[[ $OUT != *UNTRUSTED* ]] && ok "--check on a missing folder prints no UNTRUSTED" || no "check missing out: $OUT"
case_; run --check --cwd "$TASK"
[ "$RC" -eq 2 ] && ok "--check on a regular file exits 2" || no "check file (rc=$RC): $OUT $ERR"
rm -f "$HOME/.claude.json"

# A spawn copies the lead's flow run options from the earlier session its transcript descends from.
PROJ="$HOME/.claude/projects/sessions"; mkdir -p "$PROJ"
LT="$PROJ/$LEAD.jsonl"
mkscratch old-a; printf 'tests: on\n' > "$T/sessions/old-a/scratchpad/flow-run-options"
transcript "$PROJ/old-a.jsonl" 7
transcript "$LT" 7 "$T/sessions/old-a/scratchpad"
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(cat "$SP/flow-run-options" 2>&1)" = "tests: on" ] && [ "$(grep -c '^Scratchpad moved: this session id changed, so the toolkit copied the flow run options of an earlier session of this lead into --scratchpad[.]$' "$CASE/err")" -eq 1 ]; } \
  && ok "a spawn copies the flow run options of an earlier session into a new scratchpad and says so on stderr" || no "carry (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
{ [[ $FULL$ERR != *old-a* ]] && pinned; } && ok "a spawn that carries the flow run options names no folder and prints only the two pinned lines on stdout" || no "carry names a folder (rc=$RC): $FULL $ERR"
carry_clean
transcript "$PROJ/old-a.jsonl" 7
transcript "$LT" 7 "$T/sessions/old-a/scratchpad"
case_; printf 'tests: off\n' > "$SP/flow-run-options"; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(cat "$SP/flow-run-options")" = "tests: off" ] && [[ $ERR != *Scratchpad* ]]; } && ok "a new scratchpad that already holds flow run options gets nothing copied and no line" || no "own options (rc=$RC): $ERR $(cat "$SP/flow-run-options")"
carry_clean
transcript "$PROJ/old-a.jsonl" 7
transcript "$LT" 8 "$T/sessions/old-a/scratchpad"
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ ! -e "$SP/flow-run-options" ]; } && ok "a transcript that names an old scratchpad but shares no message copies nothing" || no "no carry (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
carry_clean
mkscratch old-b; printf 'tests: a\n' > "$T/sessions/old-a/scratchpad/flow-run-options"; printf 'tests: b\n' > "$T/sessions/old-b/scratchpad/flow-run-options"
transcript "$PROJ/old-a.jsonl" 7
transcript "$PROJ/old-b.jsonl" 7 "$T/sessions/old-a/scratchpad"
transcript "$LT" 7 "$T/sessions/old-a/scratchpad" "$T/sessions/old-b/scratchpad"
case_; run "${BASE[@]}"
[ "$(cat "$SP/flow-run-options" 2>&1)" = "tests: b" ] && ok "after two id changes the newest earlier scratchpad's flow run options arrive" || no "two changes (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
carry_clean
mkscratch old-c; printf 'tests: c\n' > "$T/sessions/old-c/scratchpad/flow-run-options"
transcript "$PROJ/old-c.jsonl" 7
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ ! -e "$SP/flow-run-options" ]; } && ok "a lead session with no transcript copies nothing from an earlier scratchpad" || no "no transcript (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
carry_clean
# A real lead transcript holds hundreds of shared uuids, which ends a short-circuiting grep early under pipefail.
mkscratch old-d; printf 'tests: d\n' > "$T/sessions/old-d/scratchpad/flow-run-options"
bigtranscript "$PROJ/old-d.jsonl" ""
bigtranscript "$LT" "$T/sessions/old-d/scratchpad"
case_; run "${BASE[@]}"
[ "$(cat "$SP/flow-run-options" 2>&1)" = "tests: d" ] && ok "a transcript with 1000 shared messages still carries the flow run options" || no "big carry (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
carry_clean
badname "old e"
{ [ "$RC" -eq 0 ] && [ ! -e "$SP/flow-run-options" ]; } && ok "a candidate scratchpad whose folder name holds a space is skipped by the carry" || no "space name carry (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
rm -rf "$T/sessions/old e"; carry_clean
badname "old"$'\n'"e"
{ [ "$RC" -eq 0 ] && [ ! -e "$SP/flow-run-options" ]; } && ok "a candidate scratchpad whose folder name holds a newline is skipped by the carry" || no "newline name carry (rc=$RC): $ERR $(cat "$SP/flow-run-options" 2>&1)"
rm -rf "$T/sessions/old"$'\n'"e"; carry_clean

# --merge is the lead's own grant: a ship worker on a ceiling-merge note starts only with it, and no other type takes it.
MNOTE="$T/notes/plan - merge-12.md"
printf -- '---\nstatus: approved\nceiling: merge\nsession_model: opus\nsession_effort: high\nrepo: proj\nbranch: proj-12-br\n---\n' > "$MNOTE"
case_; run "${BASE[@]}" --type ship --note "$MNOTE"
{ [ "$RC" -eq 2 ] && no_spawn && [ "$(nent)" -eq 0 ] && [[ $ERR == *--merge* ]]; } && ok "ship on a ceiling-merge note with no --merge exits 2, starts nothing and names --merge" || no "ship merge note without --merge (rc=$RC): $OUT $ERR"
case_; listed a1b2c3d4-0000-4000-8000-0000000000a2 a1b2c3d4 worker-ship-proj-12; ship --note "$MNOTE" --merge
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12 a1b2c3d4-0000-4000-8000-0000000000a2" ] && grep -qF 'up to the ceiling merge' "$CASE/prompt"; } && ok "ship with --merge on a ceiling-merge note starts and its prompt holds the ceiling merge" || no "ship --merge (rc=$RC): $OUT $ERR"
ORIGW=$PWD; cd "$T" || no "cd $T"
case_; ship --note "notes/plan - merge-12.md" --merge; cd "$ORIGW" || no "cd back"
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *"bad --note: a --merge spawn takes the plan note's absolute path"* ]]; } \
  && ok "ship with --merge and a relative --note exits 2 and starts nothing" || no "ship --merge relative note (rc=$RC): $OUT $ERR"
case_; ship --note "$T/notes//plan - merge-12.md" --merge
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *"bad --note: a --merge spawn"* ]]; } && ok "ship with --merge and a --note holding a double slash exits 2 and starts nothing" || no "ship --merge double slash (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --note "$MNOTE" --merge
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *"only a ship worker merges"* ]]; } && ok "execute with --merge exits 2, starts nothing and says only a ship worker merges" || no "execute --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --note "$MNOTE"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && ! grep -qF 'up to the ceiling merge' "$CASE/prompt"; } && ok "execute on a ceiling-merge note with no --merge starts and its Flows line grants no merge" || no "execute merge note without --merge (rc=$RC): $OUT $ERR"
mkdir -p "$T/sessions/lead-sid-1/scratchpad"
case_; run "${BASE[@]}" --type ship --note "$MNOTE" --merge --scratchpad "$T/sessions/lead-sid-1/scratchpad"
{ [ "$RC" -eq 2 ] && no_spawn && [ "$ERR" = "error: bad --scratchpad: its parent folder is not the lead's full session id" ]; } && ok "--merge with a scratchpad parent that is no uuid exits 2 and starts nothing" || no "--merge non-uuid lead (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --merge
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *--merge* ]]; } && ok "ship with --merge on a ceiling-mr note exits 2 and starts nothing" || no "ship --merge on mr note (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type build --note "$MNOTE"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-build-proj-12" ]; } && ok "build on a ceiling-merge note with no --merge starts" || no "build merge note without --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type build --note "$MNOTE" --merge
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *"only a ship worker merges"* ]]; } && ok "build with --merge exits 2, starts nothing and says only a ship worker merges" || no "build --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type plan --note "$MNOTE" --merge
{ [ "$RC" -eq 2 ] && no_spawn; } && ok "plan with --merge exits 2 and starts nothing" || no "plan --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type plan --note "$MNOTE"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-plan-proj-12" ]; } && ok "plan on a ceiling-merge note with no flag starts" || no "plan merge note (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --main --note "$MNOTE" --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12" ]; } && ok "ship --main on a ceiling-merge note with no --merge starts" || no "ship --main merge note (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --main --merge --note "$MNOTE" --cwd "$GMAIN"
{ [ "$RC" -eq 2 ] && no_spawn; } && ok "ship --main --merge exits 2 and starts nothing" || no "ship --main --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --seat --note "$MNOTE" --cwd "$GMAIN"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ]; } && ok "execute --seat on a ceiling-merge note with no --merge starts" || no "--seat merge note (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --seat --merge --note "$MNOTE" --cwd "$GMAIN"
{ [ "$RC" -eq 2 ] && no_spawn; } && ok "execute --seat --merge exits 2 and starts nothing" || no "--seat --merge (rc=$RC): $OUT $ERR"

# A worker session has one job, so every template, a later one included, has one Flows granted line and names at most one flow in "run the <plan|execute|ship> flow" or "run the Straight to execute" phrasing anywhere in its text.
TEMPLATES=("$TOOLKIT"/templates/worker-*.md)
[ -f "${TEMPLATES[0]}" ] && ok "the worker templates glob finds templates" || no "no templates/worker-*.md found"
for t in "${TEMPLATES[@]}"; do
  lines=$(grep -c '^Flows granted:' "$t"); flows=$(grants "$t")
  { [ "$lines" -eq 1 ] && [ "$(grep -c . <<<"$flows")" -le 1 ]; } && ok "$(basename "$t") grants one job" || no "$(basename "$t") grants more than one job: $lines Flows granted lines granting $(tr '\n' ',' <<<"$flows")"
done
{ cat "$TOOLKIT/templates/worker-execute.md"; echo 'Stop point: when the lead messages you, run the ship flow on that plan note.'; } > "$T/stray-grant.md"
[ "$(grants "$T/stray-grant.md" | grep -c .)" -eq 2 ] && ok "the one-job check counts a ship grant added on a line other than Flows granted" || no "the one-job check misses a ship grant outside the Flows granted line"
{ cat "$TOOLKIT/templates/worker-plan.md"; echo 'Stop point: then Run The Ship-Flow on the note.'; } > "$T/hyphen-grant.md"
[ "$(grants "$T/hyphen-grant.md" | grep -c .)" -eq 2 ] && ok "the one-job check counts a hyphenated ship-flow grant in any case" || no "the one-job check misses a hyphenated ship-flow grant"

# The record: one agents read after the start, one worker entry for a listed row, and a pending notice on stderr for every other outcome.
WT="$HOME/.claude/projects/work"; mkdir -p "$WT"
# Appends one user record stamped with the current time: $1 transcript, $2 uuid, $3 text. A case's onspawn runs it.
cat > "$T/append-user" <<'APPEND'
#!/usr/bin/env bash
jq -cn --arg u "$2" --arg t "$3" --arg ts "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" '{type: "user", uuid: $u, timestamp: $ts, message: {role: "user", content: $t}}' >> "$1"
APPEND
case_; listed; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && pinned "" "" "" "$WID" && ! grep -q '^pending: ' "$CASE/err"; } && ok "record: a row listed on the one read exits 0 with the two pinned lines and no notice" || no "listed (rc=$RC): $(cat "$CASE/err")"
[ "$(vals worker-entry | jq -r '[.worker_session, .name, .type, .plan, .lead_session, .spawned_by, .event, .cwd] | join(" ")')" = "$WID worker-execute-proj-12 execute proj-12 $LEAD $LEAD spawned $T/repo" ] \
  && ok "record: the listed row writes one worker entry for the full session id, spawned by the lead" || no "listed entry: $(vals worker-entry)"
[ "$(sed -n '/^--bg$/,$p' "$CASE/calls" | grep -c '^agents$')" -eq 1 ] && ok "record: the spawn makes one agents read after the name check and the start" || no "agents reads: $(calls | paste -s -d ' ' -)"
case_; run "${BASE[@]}"
pending_ok "a row never listed" "UNLISTED" yes
for bad in "of 8 characters|a1b2c3d4" "in uppercase|A1B2C3D4-0000-4000-8000-000000000001" "that is malformed|a1b2c3d4-not-a-session" "with another prefix|b0b0b0b0-0000-4000-8000-000000000001"; do
  case_; printf '[%s]\n' "$(arow "${bad#*|}" a1b2c3d4)" > "$CASE/agents.2"; run "${BASE[@]}"
  pending_ok "a listed sessionId ${bad%%|*}" "BAD_ID" yes
done
case_; echo 'not json' > "$CASE/agents.2"; run "${BASE[@]}"
pending_ok "a failed agents read" "AGENTS_FAILED" yes
case_; python3 -I "$STATE" put --writer script --plan state-proof --kind plan-closed --value '{}' >/dev/null; listed; lock_on; run "${BASE[@]}"; lock_off
pending_ok "a busy state file" "BUSY" yes
mkdir -p "$T/py18"; printf '#!/bin/sh\necho "ENV_OLD worker records are unavailable: they need Python 3.9 and SQLite 3.35.0 and this machine has Python 3.8.0 and SQLite 3.31.0"\nexit 18\n' > "$T/py18/python3"; chmod +x "$T/py18/python3"
case_; listed; PATH="$T/py18:$PATH" run "${BASE[@]}"
pending_ok "an interpreter below the floors" "ENV_OLD worker records are unavailable" no
printf 'not a folder\n' > "$T/state-file"
case_; listed; TOOLKIT_STATE_DIR="$T/state-file" run "${BASE[@]}"
pending_ok "a TOOLKIT_STATE_DIR that names a regular file" "ENV FileExistsError" yes
mkdir -p "$T/text-state"; printf 'this is text, not a database\n' > "$T/text-state/state.db"
case_; listed; TOOLKIT_STATE_DIR="$T/text-state" run "${BASE[@]}"
pending_ok "a state file that SQLite cannot read" "NEEDS_SETUP" yes
mkdir -p "$T/nopy"
OLDIFS=$IFS; IFS=:; for d in $PATH; do IFS=$OLDIFS
  for f in "$d"/*; do b=${f##*/}; [ "$b" != python3 ] && [ -f "$f" ] && [ -x "$f" ] && [ ! -e "$T/nopy/$b" ] && ln -s "$f" "$T/nopy/$b"; done
done; IFS=$OLDIFS
case_; listed; PATH="$T/nopy" run "${BASE[@]}"
pending_ok "a PATH with no python3" "python3 not found, so worker records are unavailable on this machine" no
case_; bash "$SPAWN" "${BASE[@]}" > "$CASE/merged" 2>&1
{ [[ $(tail -n 3 "$CASE/merged" | sed -n 1p) == "pending: a1b2c3d4 worker-execute-proj-12: UNLISTED "* ]] && [ "$(tail -n 2 "$CASE/merged")" = "CWD $T/repo"$'\n'"STARTED a1b2c3d4 worker-execute-proj-12" ]; } \
  && ok "record: in one merged stream the notice comes directly before the two pinned lines, which stay last" || no "merged stream: $(cat "$CASE/merged")"
LL=4b4b4b4b-0000-4000-8000-000000000001 LX=4b4b4b4b-0000-4000-8000-000000000002
case_; use_sp "$T/sessions/$LL/scratchpad"
seed lead-succession "$LL" "{\"session\":\"$LL\",\"previous\":\"$LX\"}"; seed lead-succession "$LX" "{\"session\":\"$LX\",\"previous\":\"$LL\"}"
listed; run "${BASE[@]}" --scratchpad "$T/sessions/$LL/scratchpad"
{ [ "$RC" -eq 0 ] && pinned "" "" "" "$WID" && ! grep -q '^pending: ' "$CASE/err" && [ "$(vals worker-entry | jq -r '.event + " " + .lead_session')" = "spawned $LL" ]; } \
  && ok "record: a lead chain that loops still records one spawned entry with no notice, because record never walks the chain" || no "loop chain (rc=$RC): $(cat "$CASE/err") $(vals worker-entry)"
case_; run "${BASE[@]}" --scratchpad "$T/sessions/lead-sid-1/scratchpad"
{ [ "$RC" -eq 2 ] && no_stub && [ "$ERR" = "error: bad --scratchpad: its parent folder is not the lead's full session id" ]; } && ok "a scratchpad whose parent folder is no full session id exits 2 with no claude call" || no "non-uuid lead (rc=$RC): $ERR"
MW=c1c2c3d4-0000-4000-8000-000000000003
case_; printf 'backgrounded · c1c2c3d4 · worker-ship-proj-12\n' > "$CASE/out"; ship --note "$MNOTE" --merge
{ [ "$RC" -eq 0 ] && pinned c1c2c3d4 worker-ship-proj-12 "$SWT" && [ "$(nent)" -eq 0 ] && grep -q '^pending: c1c2c3d4 worker-ship-proj-12: UNLISTED ' "$CASE/err" \
  && grep -qxF "notice: the worker's full session id could not be read, so this worker holds no merge grant and stops at mr" "$CASE/err" && [ "$(sed -n '/^--bg$/,$p' "$CASE/calls" | grep -c '^agents$')" -eq 3 ]; } \
  && ok "record: a --merge spawn whose row is never listed in three reads exits 0 with STARTED <8hex> <name>, the pending notice and the no-merge-grant notice on stderr" || no "merge unlisted (rc=$RC): $(cat "$CASE/stdout") $(cat "$CASE/err")"
urec "$WT/$MW.jsonl" f1000000-0000-4000-8000-000000000001 "$(cat "$CASE/prompt")"
wread "[$(arow "$MW" c1c2c3d4 worker-ship-proj-12)]"
[ "$(vals worker-entry | jq -r '[.worker_session, .event, .lead_session, .type, .plan] | join(" ")')" = "$MW spawned $LEAD ship merge-12" ] \
  && ok "record: the next watch round heals the pending --merge worker from its first prompt" || no "merge heal: $(vals worker-entry)"
LN=4c4c4c4c-0000-4000-8000-000000000001 LP=4d4d4d4d-0000-4000-8000-000000000001 PW=4e4e4e4e-0000-4000-8000-000000000001
case_; use_sp "$T/sessions/$LN/scratchpad"; seed_worker "$PW" "$LP" "$T/repo" worker-plan-pred
for u in 1 2; do urec "$PROJ/$LP.jsonl" "f200000$u-0000-4000-8000-000000000001" hello; urec "$PROJ/$LN.jsonl" "f200000$u-0000-4000-8000-000000000001" hello; done
urec "$PROJ/$LN.jsonl" f2000003-0000-4000-8000-000000000001 again
run "${BASE[@]}" --scratchpad "$T/sessions/$LN/scratchpad"
[ "$RC.$(vals lead-succession | jq -r '.session + " " + .previous')" = "0.$LN $LP" ] && ok "record: a spawn by a new lead id whose start hook wrote no link writes the lead-succession fact" || no "self link (rc=$RC): $(vals lead-succession) $(cat "$CASE/err")"
[ "$(python3 -I "$WR" status --lead "$LN" | grep -c "^worker: worker-plan-pred"$'\t')" -eq 1 ] && ok "record: status of the new lead id lists the predecessor's worker" || no "status: $(python3 -I "$WR" status --lead "$LN")"

# --wake resumes a recorded worker of this lead's chain and prints WOKEN or COPIED, never a CWD or STARTED line.
K1=d1d1d1d1-0000-4000-8000-000000000001
case_; seed_worker "$K1" "$LEAD"; printf 'backgrounded · d1d1d1d1 · worker-plan-wk\n' > "$CASE/out"; printf '[%s]\n' "$(arow "$K1" d1d1d1d1 worker-plan-wk)" > "$CASE/agents"; wake "$K1"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN d1d1d1d1 worker-plan-wk" ] && ! grep -q '^pending: ' "$CASE/err"; } && ok "wake: a resume under the same id prints WOKEN and no CWD or STARTED line" || no "wake same id (rc=$RC): $FULL $(cat "$CASE/err")"
{ [ "$(paste -s -d ' ' - < "$CASE/argv")" = "--bg --resume $K1 Build the widget & ship it" ] && [ "$(cat "$CASE/pwd")" = "$T/repo" ]; } && ok "wake: the resume passes only --bg, --resume, the full id and the task text, from the worker's cwd" || no "wake argv: $(cat "$CASE/argv")"
[ "$(ev)|$(vals message-sent | jq -r '.worker_session + " " + .via')" = "$K1 spawned -;$K1 woken -|$K1 resume" ] && ok "wake: the same id gets event woken and a message sent via resume" || no "wake same id facts: $(ev) $(vals message-sent)"
K2=d2d2d2d2-0000-4000-8000-000000000001 N2=e2e2e2e2-0000-4000-8000-000000000001
case_; seed_worker "$K2" "$LEAD"; printf 'backgrounded · e2e2e2e2 · worker-plan-wk\n' > "$CASE/out"; printf '[%s]\n' "$(arow "$N2" e2e2e2e2 worker-plan-wk)" > "$CASE/agents"; wake "$K2"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "COPIED e2e2e2e2 worker-plan-wk" ] && [ "$(ev)" = "$K2 spawned -;$N2 woken $K2;$K2 superseded -" ]; } && ok "wake: a resume that starts a new id prints COPIED and records the copy as woken from the old id" || no "wake new id (rc=$RC): $FULL $(ev)"
case_; wake d3d3d3d3-0000-4000-8000-000000000001
{ [ "$RC" -eq 17 ] && [ "$FULL" = "UNKNOWN d3d3d3d3" ] && no_spawn; } && ok "wake: an id with no live worker entry prints UNKNOWN exit 17 and resumes nothing" || no "wake unknown (rc=$RC): $FULL $ERR"
KO=dadadada-0000-4000-8000-000000000001
case_; seed_worker "$KO" "$LX"; wake "$KO"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "NOTOWNED ${LX:0:8}" ] && no_spawn; } && ok "wake: another lead's worker prints NOTOWNED with that lead's short id, exit 17" || no "wake not owned (rc=$RC): $FULL $ERR"
case_; wake d1d1d1d1
{ [ "$RC" -eq 2 ] && no_stub; } && ok "wake: an 8-hex --wake exits 2 with no claude call" || no "wake short (rc=$RC): $FULL $ERR"
case_; wake "$K1" --merge
{ [ "$RC" -eq 2 ] && no_stub; } && ok "wake: --wake with --merge exits 2 with no claude call" || no "wake merge (rc=$RC): $FULL $ERR"
K4=d4d4d4d4-0000-4000-8000-000000000001
case_; seed_worker "$K4" "$LEAD" "$T/gone-dir"; wake "$K4"
{ [ "$RC" -eq 3 ] && [ "$ERR" = "error: the worker's directory is gone, start a fresh worker" ] && no_spawn; } && ok "wake: a worker whose cwd is gone exits 3 and resumes nothing" || no "wake gone (rc=$RC): $ERR"
K5=d5d5d5d5-0000-4000-8000-000000000001
case_; seed_worker "$K5" "$LEAD"; echo 1 > "$CASE/rc"; printf 'Workspace not trusted.\n' > "$CASE/out"; wake "$K5"
{ [ "$RC" -eq 16 ] && [ "$FULL" = "UNTRUSTED $T/repo" ] && [ "$(nent)" -eq 1 ]; } && ok "wake: an untrusted cwd prints UNTRUSTED exit 16 and records nothing" || no "wake untrusted (rc=$RC): $FULL $ERR"
K6=d6d6d6d6-0000-4000-8000-000000000001
case_; seed_worker "$K6" "$LEAD"; echo 'resumed something' > "$CASE/out"; wake "$K6"
{ [ "$RC" -eq 14 ] && [ "$FULL" = "UNRECORDED worker-plan-wk" ] && [ "$(nent)" -eq 1 ]; } && ok "wake: a resume output with no 8-hex id prints UNRECORDED exit 14" || no "wake no id (rc=$RC): $FULL $ERR"
K7=d7d7d7d7-0000-4000-8000-000000000001
case_; seed_worker "$K7" "$LEAD"; printf 'backgrounded · d7d7d7d7 · worker-plan-wk\n' > "$CASE/out"; wake "$K7"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN d7d7d7d7 worker-plan-wk" ] && grep -q '^pending: d7d7d7d7 worker-plan-wk: UNLISTED ' "$CASE/err" && [ "$(nent)" -eq 1 ] && [ -z "$(vals message-sent)" ]; } \
  && ok "wake: a woken row never listed prints WOKEN exit 0 with the notice on stderr and records nothing" || no "wake unlisted (rc=$RC): $FULL $(cat "$CASE/err") $(ev)"
K8=d8d8d8d8-0000-4000-8000-000000000001 N8=e8e8e8e8-0000-4000-8000-000000000001
case_; seed_worker "$K8" "$LEAD"; urec "$WT/$K8.jsonl" f8000001-0000-4000-8000-000000000001 "$(wprompt worker-plan-wk "$LEAD")"; urec "$WT/$K8.jsonl" f8000002-0000-4000-8000-000000000001 "worker reply"
printf 'cp "%s" "%s"; bash "%s" "%s" f8000003-0000-4000-8000-000000000001 resend\n' "$WT/$K8.jsonl" "$WT/$N8.jsonl" "$T/append-user" "$WT/$N8.jsonl" > "$CASE/onspawn"
printf 'backgrounded · e8e8e8e8 · worker-plan-wk\n' > "$CASE/out"; wake "$K8"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "COPIED e8e8e8e8 worker-plan-wk" ] && grep -q '^pending: e8e8e8e8 worker-plan-wk: UNLISTED ' "$CASE/err" && [ "$(nent)" -eq 1 ]; } \
  && ok "wake: a copy whose row is not listed prints COPIED exit 0 with the notice and records nothing" || no "wake copy unlisted (rc=$RC): $FULL $(cat "$CASE/err") $(ev)"
wread "[$(arow "$N8" e8e8e8e8 copy-session)]"
[ "$(ev)|$(vals message-sent | jq -r '.worker_session + " " + .via')" = "$K8 spawned -;$N8 woken $K8;$K8 superseded -|$N8 resume" ] \
  && ok "wake: the next watch round heals the copy as woken from the old id, supersedes the old key and records the resume message" || no "wake copy heal: $(ev) $(vals message-sent)"
# TODO(author): the stub's agents read sleeps 2 s, not the 3 s the plan names, because agents-list.sh kills a claude agents call at 3 s; raise it if that cap moves.
K9=d9d9d9d9-0000-4000-8000-000000000001
case_; seed_worker "$K9" "$LEAD"; urec "$WT/$K9.jsonl" f9000001-0000-4000-8000-000000000001 "$(wprompt worker-plan-wk "$LEAD")"
printf 'bash "%s" "%s" f9000002-0000-4000-8000-000000000001 resend\n' "$T/append-user" "$WT/$K9.jsonl" > "$CASE/onspawn"
printf 'backgrounded · d9d9d9d9 · worker-plan-wk\n' > "$CASE/out"; printf '[%s]\n' "$(arow "$K9" d9d9d9d9 worker-plan-wk)" > "$CASE/agents"; echo 2 > "$CASE/agents.sleep"; wake "$K9"
SENT=$(vals message-sent | jq -r .sent_at); PROMPT_TS=$(tail -n 1 "$WT/$K9.jsonl" | jq -r '.timestamp[0:19] + "Z"')
{ [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN d9d9d9d9 worker-plan-wk" ] && [ -n "$SENT" ] && [[ ! $SENT > $PROMPT_TS ]]; } \
  && ok "wake: a slow agents read still records the wake with a sent time at or before the resumed prompt record" || no "wake slow read (rc=$RC): $FULL sent $SENT prompt $PROMPT_TS $(cat "$CASE/err")"
rm -f "$CASE/agents.sleep"; wread "[$(arow "$K9" d9d9d9d9 worker-plan-wk)]"
[ "$(vals message-receipt | jq -r '.worker_session + " " + .shape')" = "$K9 resume-user" ] && ok "wake: the next watch round records the receipt of the resumed prompt with shape resume-user" || no "wake receipt: $(vals message-receipt)"

# Note lock cases: the placeholder entry goes through note-record.py placeholder under the note's lock. Every interleave comes from a seam and a signal file.
NRP="$TOOLKIT/scripts/note-record.py"
# nr_py <code> [args]: runs the python code with nr, the loaded note-record.py with its state module, and the arguments in A.
nr_py() {
  local code=$1; shift
  python3 -I -c 'import importlib.util, sys
def load(n, p):
    s = importlib.util.spec_from_file_location(n, p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
nr = load("nr", sys.argv[1]); nr.ST, nr.VP = load("st", sys.argv[2]), load("vp", sys.argv[3])
A = sys.argv[5:]
exec(sys.argv[4])' "$NRP" "$STATE" "$TOOLKIT/scripts/validate-plan.py" "$code" "$@"
}
# seen <file> <pid>: waits until the file exists or the process has ended.
seen() { until [ -e "$1" ] || ! kill -0 "$2" 2>/dev/null; do sleep 0.1; done; }
# hold_note <note>: a process, PID HP, that holds the note's lock until release_note.
hold_note() {
  nr_py 'import os, time
nr.lock_note(A[0])
open(A[1], "w").close()
end = time.monotonic() + 60
while not os.path.exists(A[2]) and time.monotonic() < end:
    time.sleep(0.05)' "$1" "$CASE/held" "$CASE/release" &
  HP=$!
  seen "$CASE/held" "$HP"
}
release_note() { touch "$CASE/release"; wait "$HP"; }
sha_of() { shasum -a 256 "$1" | cut -d' ' -f1; }
crlf() { awk '{ print $0 "\r" }' "$1" > "$1.crlf" && mv "$1.crlf" "$1"; }
PH_BUSY="NOTE_CHANGED another writer held the note past the lock wait, no entry was written"
NEWENT="  - date: $(date +%F)"$'\n    summary: "worker-execute-proj-12: in progress"\n    id:\n    name: "worker-execute-proj-12"\n'

# A record that lands while the spawn writes its placeholder waits on the lock and lands on its retry, so neither entry is lost.
case_; vnote "$OLD"
cat > "$CASE/between.sh" <<SEAM
[ -e "$CASE/between.ran" ] && exit 0
touch "$CASE/between.ran"
unset TOOLKIT_NOTE_RECORD_TEST_BETWEEN
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 python3 -I "$NRP" record --note "$VNOTE" --plan proj-12 --summary 'execute-flow run started' --session s-writer > "$CASE/writer.out"
SEAM
TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash '$CASE/between.sh'" run "${VBASE[@]}"
[ "$(cat "$CASE/writer.out" 2>/dev/null)" = "NOTE_CHANGED another writer holds the note, nothing was written, run the same call again" ] \
  && ok "note lock: a record that lands while the spawn writes its placeholder stops on the lock wait" || no "writer during the spawn's write: $(cat "$CASE/writer.out" 2>&1)"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ]; } && ok "note lock: the spawn that held the lock exits 0 with STARTED" || no "spawn holding the lock (rc=$RC): $OUT $ERR"
W2=$(python3 -I "$NRP" record --note "$VNOTE" --plan proj-12 --summary 'execute-flow run started' --session s-writer)
[ "${W2%% *}" = RECORDED ] && ok "note lock: the stopped record lands on its retry" || no "writer retry: $W2"
[ "$(entry_count)" -eq 1 ] && ok "note lock: the final note holds the spawn's placeholder entry once" || no "placeholder count: $(cat "$VNOTE")"
[ "$(grep -cxF '    id: s-writer' "$VNOTE")" -eq 1 ] && ok "note lock: the final note holds the record's entry once" || no "record entry count: $(cat "$VNOTE")"

# A spawn that finds the note's lock held writes no entry, warns once and still starts the worker.
case_; vnote "$OLD"; listed; before=$(sha_of "$VNOTE"); hold_note "$VNOTE"
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 run "${VBASE[@]}"; release_note
{ [ "$RC" -eq 0 ] && pinned "" "" "" "$WID"; } && ok "note lock: a spawn on a held note exits 0 with the two pinned lines" || no "held note (rc=$RC): $FULL $ERR"
[ "$ERR" = "warning: no sessions entry written on $VNOTE ($PH_BUSY), the worker records itself" ] && ok "note lock: a spawn on a held note prints the one busy warning" || no "busy warning: $ERR"
[ "$(sha_of "$VNOTE")" = "$before" ] && ok "note lock: a spawn on a held note leaves the note byte-identical" || no "held note changed: $(cat "$VNOTE")"
[ "$(grep -cx -- --bg "$CASE/calls")" -eq 1 ] && ok "note lock: a spawn on a held note starts claude once" || no "starts: $(calls)"
[ "$(nent)" -eq 1 ] && ok "note lock: a spawn on a held note records one worker entry" || no "worker entries: $(vals worker-entry)"

# A spawn adds exactly the four entry lines with the note's own line ending, and a failed start leaves the note byte-identical.
case_; vnote "$OLD$NEWENT"; cp "$VNOTE" "$CASE/want"; vnote "$OLD"; run "${VBASE[@]}"
cmp -s "$VNOTE" "$CASE/want" && ok "bytes: a spawn on an LF note inserts exactly the four entry lines after the last entry" || no "LF bytes: $(diff "$CASE/want" "$VNOTE")"
case_; vnote "$OLD$NEWENT"; crlf "$VNOTE"; cp "$VNOTE" "$CASE/want"; vnote "$OLD"; crlf "$VNOTE"; run "${VBASE[@]}"
cmp -s "$VNOTE" "$CASE/want" && ok "bytes: a spawn on a CRLF note inserts exactly the four entry lines with a CR on each" || no "CRLF bytes: $(od -c "$VNOTE" | head -20)"
case_; vnote "$OLD"; cp "$VNOTE" "$CASE/orig"; echo 1 > "$CASE/rc"; run "${VBASE[@]}"
cmp -s "$VNOTE" "$CASE/orig" && ok "bytes: a failed start leaves an LF note byte-identical" || no "LF failed start: $(diff "$CASE/orig" "$VNOTE")"
case_; vnote "$OLD"; crlf "$VNOTE"; cp "$VNOTE" "$CASE/orig"; echo 1 > "$CASE/rc"; run "${VBASE[@]}"
cmp -s "$VNOTE" "$CASE/orig" && ok "bytes: a failed start leaves a CRLF note byte-identical" || no "CRLF failed start: $(od -c "$VNOTE" | head -20)"

# A several-repos note takes the same lock and the same entry bytes.
REPOS2=$'repos:\n  - repo: shop\n    branch: shop-br\n    mr:\n  - repo: payments\n    branch: payments-br\n    mr:'
srnote() { vnote "$1"; R="$REPOS2" awk '$0 == "repos:" { print ENVIRON["R"]; next } { print }' "$VNOTE" > "$VNOTE.x" && mv "$VNOTE.x" "$VNOTE"; }
case_; srnote "$OLD$NEWENT"; SRWANT="$CASE/want"; cp "$VNOTE" "$SRWANT"; srnote "$OLD"; before=$(sha_of "$VNOTE"); hold_note "$VNOTE"
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 run "${VBASE[@]}"; release_note
[ "$ERR" = "warning: no sessions entry written on $VNOTE ($PH_BUSY), the worker records itself" ] && ok "several repos: a spawn on a held several-repos note prints the one busy warning" || no "several repos busy warning (rc=$RC): $ERR"
[ "$(sha_of "$VNOTE")" = "$before" ] && ok "several repos: a spawn on a held several-repos note leaves it byte-identical" || no "several repos held note changed: $(cat "$VNOTE")"
case_; run "${VBASE[@]}"
cmp -s "$VNOTE" "$SRWANT" && ok "several repos: after the release a spawn writes the same entry bytes as on a one-repo note" || no "several repos bytes (rc=$RC): $ERR $(diff "$SRWANT" "$VNOTE")"

# No python3 on the PATH: the entry is not written, the spawn warns once and the worker still starts.
case_; vnote "$OLD"; before=$(sha_of "$VNOTE"); PATH="$T/nopy" run "${VBASE[@]}"
[ "$ERR" = "warning: no sessions entry written on $VNOTE (python3 not found), the worker records itself" ] && ok "no python3: the spawn prints one warning that names python3 not found" || no "no python3 warning (rc=$RC): $ERR"
{ [ "$RC" -eq 0 ] && pinned && argv_has --bg; } && ok "no python3: the spawn starts the worker and exits 0 with the two pinned lines" || no "no python3 start (rc=$RC): $FULL"
[ "$(sha_of "$VNOTE")" = "$before" ] && ok "no python3: the note stays byte-identical" || no "no python3 note changed: $(cat "$VNOTE")"

# A state folder inside the vault: the note lock refuses, the spawn warns once and starts the worker.
case_; vnote "$OLD"; before=$(sha_of "$VNOTE"); TOOLKIT_STATE_DIR="$T/vault/state-in" run "${VBASE[@]}"
[ "$ERR" = "warning: no sessions entry written on $VNOTE (ENV the toolkit state folder sits inside the vault, nothing was written), the worker records itself" ] \
  && ok "state in vault: the spawn prints one warning from the refused note lock" || no "state in vault warning (rc=$RC): $ERR"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && argv_has --bg; } && ok "state in vault: the spawn starts the worker and exits 0 with STARTED" || no "state in vault start (rc=$RC): $FULL"
[ "$(sha_of "$VNOTE")" = "$before" ] && ok "state in vault: the note stays byte-identical" || no "state in vault note changed: $(cat "$VNOTE")"

# A placeholder call that prints no status line and exits non-zero: the spawn names the exit in its one warning and starts the worker.
mkdir -p "$T/pyshim"
printf '#!/bin/bash\ncase " $* " in *"note-record.py placeholder "*) exit 3 ;; esac\nexec "%s" "$@"\n' "$(command -v python3)" > "$T/pyshim/python3"
chmod +x "$T/pyshim/python3"
case_; vnote "$OLD"; PATH="$T/pyshim:$PATH" run "${VBASE[@]}"
[ "$ERR" = "warning: no sessions entry written on $VNOTE (note-record.py placeholder exited 3 with no status line), the worker records itself" ] \
  && ok "silent placeholder: the spawn prints one warning that names the exit and no status line" || no "silent placeholder warning (rc=$RC): $ERR"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && argv_has --bg; } && ok "silent placeholder: the spawn starts the worker and exits 0 with STARTED" || no "silent placeholder start (rc=$RC): $FULL"

# A note that is not UTF-8: no entry is written, the spawn warns once and starts the worker.
case_; vnote "$OLD"; printf 'caf\377\n' >> "$VNOTE"; before=$(sha_of "$VNOTE"); run "${VBASE[@]}"
{ [ "$(printf '%s\n' "$ERR" | grep -c '^warning: ')" -eq 1 ] && [[ $ERR == "warning: no sessions entry written on $VNOTE (NOTE_UNREADABLE "* ]]; } \
  && ok "not UTF-8: the spawn prints one warning from the unreadable note" || no "not UTF-8 warning (rc=$RC): $ERR"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && argv_has --bg; } && ok "not UTF-8: the spawn starts the worker and exits 0 with STARTED" || no "not UTF-8 start (rc=$RC): $FULL"
[ "$(sha_of "$VNOTE")" = "$before" ] && ok "not UTF-8: the note stays byte-identical" || no "not UTF-8 note changed: $(od -c "$VNOTE" | tail -5)"
fi

# Review cases

if suite_case wake-lead; then
KL=dbdbdbdb-0000-4000-8000-000000000001 KX=dcdcdcdc-0000-4000-8000-000000000001
case_; seed_worker "$KL" "$LEAD"; printf 'backgrounded · dbdbdbdb · worker-plan-wk\n' > "$CASE/out"; printf '[%s]\n' "$(arow "$KL" dbdbdbdb worker-plan-wk)" > "$CASE/agents"; wake "$KL"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN dbdbdbdb worker-plan-wk" ] && [ "$(ev)" = "$KL spawned -;$KL woken -" ]; } && ok "wake-lead: a caller whose session id is the scratchpad's lead id wakes the worker and prints WOKEN" || no "wake-lead match (rc=$RC): $FULL $(ev) $(cat "$CASE/err")"
case_; seed_worker "$KL" "$LEAD"; CLAUDE_CODE_SESSION_ID=$KX run --wake "$KL" --scratchpad "$SP" --task-file "$TASK"
{ [ "$RC" -eq 17 ] && [ "$FULL" = NOTLEAD ] && no_stub && [ "$(ev)" = "$KL spawned -" ] && [ -z "$(vals message-sent)" ]; } && ok "wake-lead: a caller with another full session id gets NOTLEAD exit 17 with no claude call and nothing recorded" || no "wake-lead other id (rc=$RC): $FULL $(calls) $(ev)"
case_; seed_worker "$KL" "$LEAD"; run --wake "$KL" --scratchpad "$SP" --task-file "$TASK"
{ [ "$RC" -eq 17 ] && [ "$FULL" = NOTLEAD ] && no_stub && [ "$(ev)" = "$KL spawned -" ] && [ -z "$(vals message-sent)" ]; } && ok "wake-lead: a caller with no CLAUDE_CODE_SESSION_ID gets NOTLEAD exit 17 with no claude call and nothing recorded" || no "wake-lead unset id (rc=$RC): $FULL $(calls) $(ev)"
fi

# The ship worker's folder comes only from the worktree fact of the lead's chain, or the projects root on a several-repos note.
if suite_case ship-folder; then
[ -n "${SR_PROJECTS:-}" ] || { . "$HERE/../lib/several-repos-fixture.sh"; mkdir -p "$T/sr"; several_repos_fixture "$T/sr" || no "the several-repos fixture did not build"; }
NOCWD=("${BASE[@]:0:18}")
OMAIN="$T/projects/other"; OWT="$OMAIN/.claude/worktrees/or-12"
gq init -q -b main "$OMAIN" && gq -C "$OMAIN" commit -q --allow-empty --no-verify -m init && gq -C "$OMAIN" worktree add -q -b proj-12-br "$OWT" main || no "the other repo fixture did not build"
SW1=f1f1f1f1-0000-4000-8000-000000000001 SW2=f2f2f2f2-0000-4000-8000-000000000001
OL=4f4f4f4f-0000-4000-8000-000000000001 L6=46464646-0000-4000-8000-000000000001 C6=c6c6c6c6-0000-4000-8000-000000000001 L7=47474747-0000-4000-8000-000000000001 P7=b7b7b7b7-0000-4000-8000-000000000001
case_; ship --plan nofact-12
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE nofact-12" ] && grep -qxF "nofact-12: no worktree fact from the lead chain, ready the worktree again" "$CASE/err" && no_spawn; } \
  && ok "ship-folder: a ship spawn whose plan has no worktree fact gives NOWORKTREE exit 19, says to ready the worktree again and starts nothing" || no "no fact (rc=$RC): $OUT $ERR"
case_; fact wf-12 "$SWT" proj-12-br "$SW1"; seed_worker "$SW1" "$LEAD"; ship --plan wf-12
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE wf-12" ] && no_spawn; } && ok "ship-folder: a plan whose only fact a worker wrote gives NOWORKTREE" || no "worker fact (rc=$RC): $OUT $ERR"
case_; use_sp "$T/sessions/$L6/scratchpad"; seed lead-succession "$L6" "{\"session\":\"$L6\",\"previous\":\"$C6\"}"; fact cw-12 "$SWT" proj-12-br "$C6"; seed_worker "$C6" "$OL"
SL=$L6 ship --plan cw-12
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE cw-12" ] && no_spawn; } && ok "ship-folder: a plan whose only fact a chain session with a worker entry wrote gives NOWORKTREE" || no "chain worker fact (rc=$RC): $OUT $ERR"
case_; fact or-12 "$OWT" proj-12-br; ship --plan or-12
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE or-12" ] && grep -qF "which is not the note's repo" "$CASE/err" && no_spawn; } && ok "ship-folder: a plan whose only fact names a worktree of another repo gives NOWORKTREE and names that repo" || no "other repo fact (rc=$RC): $OUT $ERR"
case_; fact tm-12 "$SWT" proj-12-br; unfact tm-12 "$SMAIN" "$LEAD"; fact tm-12 "$OWT" proj-12-br; ship --plan tm-12
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE tm-12" ] && grep -qF "only in $OMAIN, which is not the note's repo proj" "$CASE/err" && no_spawn; } && ok "ship-folder: a withdrawn fact in the note's repo beside a fact in another repo gives NOWORKTREE that names the other repo and starts nothing" || no "two mains (rc=$RC): $OUT $ERR"
case_; use_sp "$T/sessions/$L7/scratchpad"; seed lead-succession "$L7" "{\"session\":\"$L7\",\"previous\":\"$P7\"}"; fact wd-12 "$SWT" proj-12-br "$L7"; unfact wd-12 "$SMAIN" "$P7"
SL=$L7 ship --plan wd-12
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$SWT" ]; } && ok "ship-folder: a lead's fact withdrawn by another chain session still starts the worker in the lead's worktree" || no "foreign withdraw (rc=$RC): $OUT $ERR"
OTH="$SMAIN/.claude/worktrees/oth"; gq -C "$SMAIN" worktree add -q -b oth-br "$OTH" main
case_; fact nw-12 "$SWT" proj-12-br; fact nw-12 "$OTH" oth-br "$SW2"; seed_worker "$SW2" "$LEAD"
CLAUDE_CODE_SESSION_ID=$LEAD run "${NOCWD[@]}" --type ship --plan nw-12
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$SWT" ]; } && ok "ship-folder: a lead's fact with a newer worker-written fact starts the worker in the lead's worktree" || no "newer worker fact (rc=$RC): $OUT $ERR"
case_; ship
{ [ "$RC" -eq 0 ] && [ "$FULL" = "CWD $SWT"$'\n'"STARTED a1b2c3d4 worker-ship-proj-12" ] && [ "$(cat "$CASE/pwd")" = "$SWT" ]; } && ok "ship-folder: a ship spawn whose --cwd is the fact's worktree starts there" || no "cwd equals fact (rc=$RC): $FULL $ERR"
STW="$SMAIN/.claude/worktrees/st-12"; STNOTE="$T/notes/plan - st-12.md"
printf -- '---\nstatus: approved\nceiling: mr\nrepo: proj\nbranch: st-br\n---\n' > "$STNOTE"
gq -C "$SMAIN" branch st-br main && gq -C "$SMAIN" worktree add -q "$STW" st-br || no "the ship-time worktree did not build"
case_; fact st-12 "$STW" st-br; ship --plan st-12 --note "$STNOTE" --cwd "$STW"
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$STW" ]; } && ok "ship-folder: a worktree made on the plan's existing branch at ship time and then recorded starts the ship worker there" || no "ship-time worktree (rc=$RC): $OUT $ERR"
case_; ship --cwd "$T/repo"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "CWDDIFFERS $SWT" ] && no_spawn; } && ok "ship-folder: a ship spawn whose --cwd differs from the fact gives CWDDIFFERS and starts nothing" || no "cwd differs (rc=$RC): $OUT $ERR"
RMW="$SMAIN/.claude/worktrees/rm-12"; RMNOTE="$T/notes/plan - rm-12.md"
printf -- '---\nstatus: approved\nceiling: mr\nrepo: proj\nbranch: rm-br\n---\n' > "$RMNOTE"
gq -C "$SMAIN" worktree add -q -b rm-br "$RMW" main
case_; fact rm-12 "$RMW" rm-br; gq -C "$SMAIN" worktree remove "$RMW"; ship --plan rm-12 --note "$RMNOTE"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "STALEWORKTREE $RMW" ] && no_spawn; } && ok "ship-folder: a ship spawn whose recorded worktree was removed gives STALEWORKTREE and starts nothing" || no "removed worktree (rc=$RC): $OUT $ERR"
ORIG2=$PWD
case_; cd "$T/repo" && CLAUDE_CODE_SESSION_ID=$LEAD run "${NOCWD[@]}" --type ship; cd "$ORIG2"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "CWD $SWT"$'\n'"STARTED a1b2c3d4 worker-ship-proj-12" ] && [ "$(cat "$CASE/pwd")" = "$SWT" ]; } \
  && ok "ship-folder: a single-repo ship spawn run from a folder outside any checkout starts in the fact's worktree" || no "outside checkout (rc=$RC): $FULL $ERR"
SRA=(--plan "$SR_PLAN" --note "$SR_NOTE" --merge)
several_repos_facts "$LEAD" "$SP" || no "ship-folder: the lead's several-repos facts were not recorded"
case_; lt_for "$LEAD"; listed a1b2c3d4-0000-4000-8000-0000000000b1 a1b2c3d4 worker-ship-proj-12; cd "$SR_PROJECTS" && CLAUDE_CODE_SESSION_ID=$LEAD run "${NOCWD[@]}" --type ship "${SRA[@]}"; cd "$ORIG2"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "CWD $SR_PROJECTS"$'\n'"STARTED a1b2c3d4 worker-ship-proj-12 a1b2c3d4-0000-4000-8000-0000000000b1" ] && [ "$(cat "$CASE/pwd")" = "$SR_PROJECTS" ]; } \
  && ok "ship-folder: a several-repos ship spawn from a projects root that holds two repos starts there" || no "several repos root (rc=$RC): $FULL $ERR"
case_; cd "$SR_MAIN1" && CLAUDE_CODE_SESSION_ID=$LEAD run "${NOCWD[@]}" --type ship "${SRA[@]}"; cd "$ORIG2"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOTROOT $SR_MAIN1" ] && no_spawn; } && ok "ship-folder: a several-repos ship spawn from inside a checkout gives NOTROOT and starts nothing" || no "several repos in a checkout (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --main --plan nofact-12 --cwd "$SMAIN"
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$SMAIN" ]; } && ok "ship-folder: a --main ship spawn still starts in the main checkout with no worktree fact" || no "--main no fact (rc=$RC): $OUT $ERR"
O9=f9f9f9f9-0000-4000-8000-000000000001
case_; CLAUDE_CODE_SESSION_ID=$O9 python3 -I "$WF" record --scratchpad "$T/sessions/$O9/scratchpad" --plan "$SR_PLAN" --path "$SR_WT1" --branch "$SR_BRANCH1" >/dev/null \
  || no "ship-folder: another session's several-repos fact was not recorded"
cd "$SR_PROJECTS" && CLAUDE_CODE_SESSION_ID=$LEAD run "${NOCWD[@]}" --type ship "${SRA[@]}"; cd "$ORIG2"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "REREADY $SR_PLAN" ] && grep -qF "$SR_REPO1: the current fact was recorded by session ${O9:0:8}" "$CASE/err" && no_spawn; } \
  && ok "ship-folder: a several-repos --merge spawn where one repo's current fact is another session's gives REREADY naming that repo and starts nothing" || no "several repos other session (rc=$RC): $OUT $ERR"
# A later session of the lead chain over an earlier session's fact: a --merge spawn must ready again, a spawn without --merge reads the chain.
MN="$T/notes/plan - rr-12.md"; printf -- '---\nstatus: approved\nceiling: merge\nrepo: proj\nbranch: proj-12-br\n---\n' > "$MN"
L9=49494949-0000-4000-8000-000000000001 P9=b9b9b9b9-0000-4000-8000-000000000001
seed lead-succession "$L9" "{\"session\":\"$L9\",\"previous\":\"$P9\"}"; fact rr-12 "$SWT" proj-12-br "$P9"
case_; use_sp "$T/sessions/$L9/scratchpad"; SL=$L9 ship --plan rr-12 --note "$MN" --merge
{ [ "$RC" -eq 19 ] && [ "$OUT" = "REREADY rr-12" ] && grep -qF "record it from this session and run every owed record --module again" "$CASE/err" && no_spawn; } \
  && ok "ship-folder: a --merge spawn whose current fact an earlier chain session wrote gives REREADY exit 19, says to ready and record again and starts nothing" || no "merge earlier session (rc=$RC): $OUT $ERR"
case_; use_sp "$T/sessions/$L9/scratchpad"; SL=$L9 ship --plan rr-12
{ [ "$RC" -eq 0 ] && [ "$(cat "$CASE/pwd")" = "$SWT" ]; } && ok "ship-folder: a spawn without --merge over an earlier chain session's fact still starts in that worktree" || no "no merge earlier session (rc=$RC): $OUT $ERR"
case_; ship --plan nf-13 --note "$MN" --merge
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE nf-13" ] && no_spawn; } && ok "ship-folder: a --merge spawn whose plan has no worktree fact still gives NOWORKTREE" || no "merge no fact (rc=$RC): $OUT $ERR"
# A git whose worktree list read fails.
case_; mkdir -p "$CASE/bin"
printf '#!/bin/bash\ncase " $* " in *" worktree list "*) echo "fatal: cannot list worktrees" >&2; exit 128 ;; esac\nexec "%s" "$@"\n' "$(command -v git)" > "$CASE/bin/git"
chmod +x "$CASE/bin/git"; PATH="$CASE/bin:$PATH" ship
{ [ "$RC" -eq 19 ] && [ "$OUT" = "READFAILED proj-12" ] && grep -qF "cannot list worktrees" "$CASE/err" && no_spawn; } \
  && ok "ship-folder: a ship spawn whose git read fails gives READFAILED exit 19 and starts nothing" || no "read failed (rc=$RC): $OUT $ERR"
# The ship worker's first prompt carries the lead transcript's byte size, read before the start.
LTX="$HOME/.claude/projects/sessions/$LEAD.jsonl"; mkdir -p "${LTX%/*}"
case_; printf '{"type":"user","uuid":"00000001-0000-0000-0000-000000000000","message":{"content":"hello"}}\n' > "$LTX"; LTSIZE=$(wc -c < "$LTX" | tr -d ' '); ship
{ [ "$RC" -eq 0 ] && grep -qxF "Lead transcript offset: $LTSIZE" "$CASE/prompt"; } && ok "ship-folder: the ship worker's first prompt names the lead transcript's byte size as its offset" || no "offset (rc=$RC): $(grep -F 'offset' "$CASE/prompt") $ERR"
rm -f "$LTX"
case_; ship
{ [ "$RC" -eq 0 ] && grep -qxF "Lead transcript offset: unknown" "$CASE/prompt"; } && ok "ship-folder: the ship worker's first prompt names the offset unknown when the lead transcript is missing" || no "offset unknown (rc=$RC): $(grep -F 'offset' "$CASE/prompt") $ERR"
case_; CLAUDE_CODE_SESSION_ID=$LEAD run "${BASE[@]}" --type ship --cwd "$SWT" --note "$MN" --merge
{ [ "$RC" -eq 3 ] && no_spawn && grep -qF "could not be sized, so the merge guard could not read this spawn's merge grant" "$CASE/err"; } \
  && ok "ship-folder: a --merge spawn whose lead transcript is missing exits 3 and starts nothing" || no "merge offset unknown (rc=$RC): $OUT $ERR"
# A several-repos note with a nested module: every fact must be this session's, the nested module checkout fact included.
mkdir -p "$T/sr2"; several_repos_fixture "$T/sr2" || no "the second several-repos fixture did not build"
MB=feature/mod MP="$SR_WT1/vendor/acme/pay"
printf -- '---\nplan: %s\nrepo: %s\nstatus: in-progress\nceiling: merge\nbranch:\nrepos:\n  - repo: %s\n    branch: %s\n  - repo: %s\n    branch: %s\nmodules:\n  - name: acme/pay\n    path: vendor/acme/pay\n    branch: %s\n---\n# Plan: %s\n' \
  "$SR_PLAN" "$SR_REPO1" "$SR_REPO1" "$SR_BRANCH1" "$SR_REPO2" "$SR_BRANCH2" "$MB" "$SR_PLAN" > "$SR_NOTE"
gq init -q -b main "$MP" && gq -C "$MP" commit -q --allow-empty --no-verify -m init && gq -C "$MP" switch -q -c "$MB" || no "the nested module fixture did not build"
several_repos_facts "$LEAD" "$SP" || no "ship-folder: the lead's facts on the second several-repos fixture were not recorded"
SRA=(--plan "$SR_PLAN" --note "$SR_NOTE" --merge)
case_; cd "$SR_PROJECTS" && CLAUDE_CODE_SESSION_ID=$LEAD run "${NOCWD[@]}" --type ship "${SRA[@]}"; cd "$ORIG2"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "NOWORKTREE $SR_PLAN" ] && grep -qF "acme/pay: no module checkout fact" "$CASE/err" && no_spawn; } \
  && ok "ship-folder: a several-repos --merge spawn with a nested module that has no fact gives NOWORKTREE naming the package" || no "nested no fact (rc=$RC): $OUT $ERR"
CLAUDE_CODE_SESSION_ID=$LEAD python3 -I "$WF" record --module acme/pay --within "$SR_WT1" --scratchpad "$SP" --plan "$SR_PLAN" --path "$MP" --branch "$MB" >/dev/null \
  || no "ship-folder: the lead's nested module fact was not recorded"
L10=4a4a4a4a-0000-4000-8000-000000000001; SP10="$T/sessions/$L10/scratchpad"
seed lead-succession "$L10" "{\"session\":\"$L10\",\"previous\":\"$LEAD\"}"
case_; use_sp "$SP10"; several_repos_facts "$L10" "$SP10" || no "ship-folder: the later session's top-level facts were not recorded"
cd "$SR_PROJECTS" && CLAUDE_CODE_SESSION_ID=$L10 run "${NOCWD[@]}" --type ship "${SRA[@]}" --scratchpad "$SP10"; cd "$ORIG2"
{ [ "$RC" -eq 19 ] && [ "$OUT" = "REREADY $SR_PLAN" ] && grep -qF "acme/pay: the current fact was recorded by session ${LEAD:0:8}" "$CASE/err" && no_spawn; } \
  && ok "ship-folder: a several-repos --merge spawn whose nested module fact an earlier session recorded, after the lead re-recorded every top-level fact, gives REREADY naming the package" || no "nested earlier session (rc=$RC): $OUT $ERR"
fi

# The STARTED line carries the worker's full session id when the record names it, which the merge grant reads.
if suite_case started-id; then
SID1=a1b2c3d4-0000-4000-8000-0000000000c1 SID2=a1b2c3d4-0000-4000-8000-0000000000c2
MNOTE2="$T/notes/plan - merge-13.md"
printf -- '---\nstatus: approved\nceiling: merge\nrepo: proj\nbranch: proj-12-br\n---\n' > "$MNOTE2"
case_; listed "$SID1"; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12 $SID1" ]; } && ok "started-id: STARTED carries the full id as its fourth field when the record resolves" || no "full id (rc=$RC): $OUT $ERR"
# Runs functional-test.sh's own read of a STARTED line on the line above.
shipped_read=$(grep -m1 -E '^ *read -r _ id name.* <<<"\$line"$' "$TOOLKIT/../../functional-test.sh")
got=$(line=$OUT; eval "$shipped_read"; printf '%s %s' "${id-}" "${name-}")
{ [ -n "$shipped_read" ] && [ "$got" = "a1b2c3d4 worker-execute-proj-12" ] && [ "$(cut -d' ' -f2 <<<"$OUT")" = a1b2c3d4 ]; } \
  && ok "started-id: functional-test.sh's read of a STARTED line with the full id gives the 8-hex id and the name, and so does cut -d' ' -f2 for the id" \
  || no "started-id: functional-test.sh's read [$shipped_read] gave [$got], cut gave [$(cut -d' ' -f2 <<<"$OUT")]"
case_; printf '[%s]\n' "$(arow "$SID2" a1b2c3d4 worker-ship-proj-12)" > "$CASE/agents.3"; ship --note "$MNOTE2" --merge
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12 $SID2" ] && ! grep -q '^notice: ' "$CASE/err"; } \
  && ok "started-id: a --merge spawn whose rows list the worker only on the second read still prints the full id" || no "second read (rc=$RC): $OUT $(cat "$CASE/err")"
fi

# --wake refuses a worker whose usage limit has not passed by the watch's record, one the list shows running, one it shows waiting with no passed limit, and a list it cannot read.
if suite_case wake-live; then
WK="$HOME/.claude/projects/work"; mkdir -p "$WK"
# Gives worker $1 a transcript whose newest assistant line is a usage limit that resets $2 seconds from now, with key $1-lim. Sets AT.
limited() { AT=$(( $(date +%s) + $2 )); jq -cn --arg k "$1-lim" --argjson at "$AT" '{type: "assistant", uuid: $k, apiError: "usage_limit_reached", quotaLimits: {resetsAt: $at, rateLimitType: "five_hour"}}' > "$WK/$1.jsonl"; }
# Stores the reset key the watch stores when it raises LIMIT for worker $1.
stored() { printf 'state\t%s\twaiting\t%s\t0\t%s-lim\t0\t0\n' "$1" "$(date +%s)" "$1" | python3 -I "$WR" watch-write --lead "${2:-$LEAD}" >/dev/null || no "stored $1" "watch-write failed"; }
# Lists worker $1 with status $2 and state $3, or with no pid when $2 is ended.
wrow() {
  if [ "$2" = ended ]; then printf '[{"id":"%s","sessionId":"%s","name":"worker-plan-wk","kind":"background","pid":null,"cwd":"%s","status":"idle","state":"done"}]\n' "${1:0:8}" "$1" "$T/repo"
  else printf '[{"id":"%s","sessionId":"%s","name":"worker-plan-wk","kind":"background","pid":4242,"cwd":"%s","status":"%s","state":"%s"}]\n' "${1:0:8}" "$1" "$T/repo" "$2" "$3"; fi > "$CASE/agents"
}
outw() { printf 'backgrounded · %s · worker-plan-wk\n' "${1:0:8}" > "$CASE/out"; }
RUNNING="busy working" WAITINGROW="waiting working" IDLE="idle working"
W1=a0a0a001-0000-4000-8000-000000000001 W2=a0a0a002-0000-4000-8000-000000000001 W3=a0a0a003-0000-4000-8000-000000000001 W4=a0a0a004-0000-4000-8000-000000000001
W5=a0a0a005-0000-4000-8000-000000000001 W6=a0a0a006-0000-4000-8000-000000000001 W7=a0a0a007-0000-4000-8000-000000000001 W8=a0a0a008-0000-4000-8000-000000000001
W9=a0a0a009-0000-4000-8000-000000000001 W10=a0a0a010-0000-4000-8000-000000000001 W11=a0a0a011-0000-4000-8000-000000000001 W12=a0a0a012-0000-4000-8000-000000000001
case_; seed_worker "$W1" "$LEAD"; limited "$W1" 120; wrow "$W1" $WAITINGROW; wake "$W1"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "LIMITED ${W1:0:8} $AT" ] && no_spawn; } && ok "wake-live: a limit that resets in 120 s with no stored reset gives LIMITED on a waiting row and resumes nothing" || no "limit ahead waiting (rc=$RC): $FULL $ERR"
case_; seed_worker "$W2" "$LEAD"; limited "$W2" 120; wrow "$W2" $RUNNING; wake "$W2"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "LIMITED ${W2:0:8} $AT" ] && no_spawn; } && ok "wake-live: a limit that resets in 120 s with no stored reset gives LIMITED on a running row" || no "limit ahead running (rc=$RC): $FULL $ERR"
case_; seed_worker "$W3" "$LEAD"; limited "$W3" -120; stored "$W3"; wrow "$W3" $WAITINGROW; outw "$W3"; wake "$W3"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN ${W3:0:8} worker-plan-wk" ]; } && ok "wake-live: a limit that reset 120 s ago with the watch's stored reset wakes a waiting row" || no "passed limit waiting (rc=$RC): $FULL $ERR"
case_; wrow "$W3" $RUNNING; wake "$W3"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "ACTIVE ${W3:0:8}" ] && no_spawn; } && ok "wake-live: a second wake right after a woken limited worker, now running on the unchanged transcript, gives ACTIVE and resumes nothing" || no "second wake (rc=$RC): $FULL $ERR"
case_; seed_worker "$W4" "$LEAD"; limited "$W4" -120; stored "$W4"; wrow "$W4" $RUNNING; wake "$W4"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "ACTIVE ${W4:0:8}" ] && no_spawn; } && ok "wake-live: a passed limit with the stored reset on a running row gives ACTIVE and resumes nothing" || no "passed limit running (rc=$RC): $FULL $ERR"
case_; seed_worker "$W5" "$LEAD"; limited "$W5" -120; wrow "$W5" $WAITINGROW; wake "$W5"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "LIMITED ${W5:0:8} $AT" ] && no_spawn; } && ok "wake-live: a limit that reset 120 s ago with no stored reset gives LIMITED" || no "passed limit unstored (rc=$RC): $FULL $ERR"
W13=a0a0a013-0000-4000-8000-000000000001
case_; seed_worker "$W13" "$LEAD"; limited "$W13" -30; stored "$W13"; wrow "$W13" $WAITINGROW; wake "$W13"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "LIMITED ${W13:0:8} $AT" ] && no_spawn; } && ok "wake-live: a limit that reset 30 s ago with the stored reset is still inside the 60 s grace and gives LIMITED" || no "grace (rc=$RC): $FULL $ERR"
mkdir -p "$T/clock"; echo 100000 > "$T/clock/test-clock"
case_; seed_worker "$W12" "$LEAD"; limited "$W12" 120; stored "$W12"; wrow "$W12" $WAITINGROW; TOOLKIT_TEST_CLOCK="$T/clock/test-clock" wake "$W12"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "LIMITED ${W12:0:8} $AT" ] && no_spawn; } && ok "wake-live: the wake reads the real clock while TOOLKIT_TEST_CLOCK names a valid clock file" || no "test clock (rc=$RC): $FULL $ERR"
case_; seed_worker "$W6" "$LEAD"; wrow "$W6" $RUNNING; wake "$W6"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "ACTIVE ${W6:0:8}" ] && no_spawn; } && ok "wake-live: a running row with no limit gives ACTIVE and resumes nothing" || no "running (rc=$RC): $FULL $ERR"
case_; seed_worker "$W7" "$LEAD"; wrow "$W7" $WAITINGROW; wake "$W7"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "WAITING ${W7:0:8}" ] && no_spawn; } && ok "wake-live: a waiting row with no limit gives WAITING and resumes nothing" || no "waiting (rc=$RC): $FULL $ERR"
case_; seed_worker "$W8" "$LEAD"; echo 'not json' > "$CASE/agents"; wake "$W8"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "NOLIST ${W8:0:8}" ] && no_spawn && [ "$(grep -c '^agents$' "$CASE/calls")" -eq 3 ]; } && ok "wake-live: a list that is not JSON in three reads gives NOLIST and resumes nothing" || no "nolist (rc=$RC): $FULL $ERR"
for st in idle ended unlisted; do
  case $st in idle) w=$W9 ;; ended) w=$W10 ;; *) w=$W11 ;; esac
  case_; seed_worker "$w" "$LEAD"; outw "$w"
  case $st in idle) wrow "$w" $IDLE ;; ended) wrow "$w" ended ;; *) echo '[]' > "$CASE/agents" ;; esac
  wake "$w"
  { [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN ${w:0:8} worker-plan-wk" ]; } && ok "wake-live: an $st row with no limit wakes as before" || no "$st (rc=$RC): $FULL $ERR"
done
[ -n "${SR_PROJECTS:-}" ] || { . "$HERE/../lib/several-repos-fixture.sh"; mkdir -p "$T/sr"; several_repos_fixture "$T/sr" || no "the several-repos fixture did not build"; }
L8=48484848-0000-4000-8000-000000000001; SP8="$SR_PROJECTS/.sessions/$L8/scratchpad"; mkdir -p "$SP8"; ORIG3=$PWD
SRW1=a0a0a021-0000-4000-8000-000000000001 SRW2=a0a0a022-0000-4000-8000-000000000001 SRW3=a0a0a023-0000-4000-8000-000000000001
wake8() { cd "$SR_PROJECTS" && CLAUDE_CODE_SESSION_ID=$L8 run --wake "$1" --scratchpad "$SP8" --task-file "$TASK"; cd "$ORIG3"; }
case_; seed_worker "$SRW1" "$L8" "$SR_PROJECTS"; wrow "$SRW1" $RUNNING; wake8 "$SRW1"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "ACTIVE ${SRW1:0:8}" ] && no_spawn; } && ok "wake-live: several repos: a running row of a worker in a projects root that holds two repos gives ACTIVE and resumes nothing" || no "several repos running (rc=$RC): $FULL $ERR"
case_; seed_worker "$SRW2" "$L8" "$SR_PROJECTS"; wrow "$SRW2" $WAITINGROW; wake8 "$SRW2"
{ [ "$RC" -eq 17 ] && [ "$FULL" = "WAITING ${SRW2:0:8}" ] && no_spawn; } && ok "wake-live: several repos: a waiting row with no limit gives WAITING" || no "several repos waiting (rc=$RC): $FULL $ERR"
case_; seed_worker "$SRW3" "$L8" "$SR_PROJECTS"; wrow "$SRW3" $IDLE; outw "$SRW3"; wake8 "$SRW3"
{ [ "$RC" -eq 0 ] && [ "$FULL" = "WOKEN ${SRW3:0:8} worker-plan-wk" ] && [ "$(cat "$CASE/pwd")" = "$SR_PROJECTS" ]; } && ok "wake-live: several repos: an idle row wakes in the projects root" || no "several repos idle (rc=$RC): $FULL $ERR"
fi

echo
suite_only_check || FAIL=$((FAIL+1))
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
