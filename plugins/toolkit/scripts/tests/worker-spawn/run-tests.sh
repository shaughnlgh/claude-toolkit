#!/usr/bin/env bash
# Hermetic behavior suite for worker-spawn.sh. A stub claude first on PATH answers --help,
# agents --json --all from a per-call output list, and a spawn call whose argv, working
# directory and prompt it records per case, and runs a per-case onspawn snippet first. HOME points at the temp dir. No network.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
SPAWN="$TOOLKIT/scripts/worker-spawn.sh"
PASS=0; FAIL=0
ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL+1)); }

T="$(cd "$(mktemp -d -t wspawn.XXXXXX)" && pwd -P)"
trap 'rm -rf "$T"' EXIT
export HOME="$T/home"; mkdir -p "$HOME" "$T/bin" "$T/repo" "$T/notes"
unset TOOLKIT_AGENTS_FILE CLAUDE_CONFIG_DIR
SP="$T/sessions/3a4b5c6d-1111-4222-8333-444455556666/scratchpad"; mkdir -p "$SP"

# The stub answers agents.<n> before agents for the n-th agents call, and out/rc for a spawn.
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
printf -- '---\nstatus: approved\nceiling: mr\nnits: fix\nsession_model: opus\nsession_effort: high\n---\n\n## Objective\n' > "$NOTE"
mkdir -p "$T/bare"; BARE="$T/bare/plan - proj-12.md"
printf -- '---\nstatus: approved\n---\n' > "$BARE"
TASK="$T/task.txt"; printf 'Build the widget & ship it\n' > "$TASK"
N=0
case_() {  # $1 the recorded mode, or - for no record
  N=$((N + 1)); export CASE="$T/case.$N"; mkdir -p "$CASE"
  rm -f "$SP/workers" "$SP/worker-spawn-mode"
  touch -t "$(ago 180)" "$TASK"
  [ "${1:-auto}" = - ] || { printf 'permission_mode: %s\n' "${1:-auto}" > "$SP/worker-spawn-mode"; touch -t "$(ago 120)" "$SP/worker-spawn-mode"; }
}
BASE=(--scratchpad "$SP" --type execute --key proj-12 --plan proj-12 --note "$NOTE" --lead-name lead-proj --model opus --effort high --task-file "$TASK" --cwd "$T/repo")
run() { FULL="$(bash "$SPAWN" "$@" 2>"$CASE/err")"; RC=$?; OUT="$(grep -v '^CWD ' <<<"$FULL")"; ERR="$(cat "$CASE/err")"; }
calls() { cat "$CASE/calls" 2>/dev/null; }
argv_has() { grep -qxF -- "$1" "$CASE/argv" 2>/dev/null; }
argv_pair() { grep -A1 -xF -- "$1" "$CASE/argv" 2>/dev/null | sed -n 2p; }
no_stub() { [ ! -e "$CASE/calls" ]; }
no_spawn() { [ ! -e "$CASE/argv" ]; }

case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ]; } && ok "clean spawn prints STARTED with id and name" || no "clean spawn (rc=$RC): $OUT $ERR"
[ "$FULL" = "CWD $T/repo"$'\n'"STARTED a1b2c3d4 worker-execute-proj-12" ] && ok "clean spawn prints its canonical cwd on a CWD line before STARTED" || no "CWD line: $FULL"
awk -F'\t' 'NF == 6 && $1 == "a1b2c3d4" && $2 == "worker-execute-proj-12" && $3 == "execute" && $4 == "proj-12" && $5 ~ /^[0-9]+$/ && $6 == "owns-worktree:no"' "$SP/workers" | grep -q . \
  && [ "$(wc -l < "$SP/workers" | tr -d ' ')" -eq 1 ] && ok "workers line holds id, name, type, plan, epoch and owns-worktree:no" || no "workers line: $(cat "$SP/workers" 2>&1)"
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
{ [ "$RC" -eq 2 ] && printf '%s' "$ERR" | grep -qF -- '--cwd' && no_spawn && [ ! -e "$SP/workers" ]; } && ok "--worktree exits 2 naming --cwd with no spawn call and no workers line" || no "--worktree (rc=$RC): $ERR"

case_; printf 'Starting background service…\nbackgrounded · a1b2c3d4 · worker-execute-proj-12\n' > "$CASE/out"; run "${BASE[@]}"
[ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && ok "id read below a Starting background service line" || no "service line (rc=$RC): $OUT"

case_; mkdir "$SP/workers.lock"; t0=$SECONDS; run "${BASE[@]}"; waited=$((SECONDS - t0))
{ [ "$RC" -eq 0 ] && [ "$(wc -l < "$SP/workers" | tr -d ' ')" -eq 1 ] && [ "$waited" -ge 4 ]; } && ok "a held workers lock delays the workers line write for a bounded wait" || no "held lock (rc=$RC, waited ${waited}s): $OUT $ERR"
rmdir "$SP/workers.lock"
case_; run "${BASE[@]}"
[ ! -e "$SP/workers.lock" ] && ok "the workers lock is released after the append" || no "lock left behind"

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
case_; run "${BASE[@]}" --type ship --note "$QUOTED" --merge
{ [ "$RC" -eq 0 ] && grep -qF "Run options recorded for this task: ceiling: merge, session_model: opus. " "$CASE/prompt"; } \
  && ok "a quoted ceiling with trailing space in a CRLF note reads as validate-plan reads it" || no "quoted ceiling (rc=$RC): $ERR $(grep '^Run options' "$CASE/prompt" 2>&1)"
THREADED="$T/threaded/plan - proj-12.md"; mkdir -p "$T/threaded"
printf -- '---\nstatus: approved\nceiling: merge\nthread_mode: automatic\n---\n' > "$THREADED"
case_; run "${BASE[@]}" --type ship --note "$THREADED" --merge
{ [ "$RC" -eq 0 ] && grep -qF "Run options recorded for this task: ceiling: merge, thread_mode: automatic. " "$CASE/prompt"; } \
  && ok "a note's thread_mode reaches the template's run options" || no "thread_mode (rc=$RC): $ERR $(grep '^Run options' "$CASE/prompt" 2>&1)"
DRAFTED="$T/drafted/plan - proj-12.md"; mkdir -p "$T/drafted"
printf -- '---\nstatus: approved\nceiling: mr\ndraft_mr: true\n---\n' > "$DRAFTED"
case_; run "${BASE[@]}" --type ship --note "$DRAFTED"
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
printf 'a1\tworker-plan-a\tplan\ta\t1\nb1\tworker-plan-b\tplan\tb\t1\nc1\tworker-plan-c\tplan\tc\t1\n' > "$SP/workers"; run "${BASE[@]}"
[ "$RC" -eq 0 ] && ok "three owned working rows still spawn" || no "no cap (rc=$RC): $OUT $ERR"

case_; echo 'not json' > "$CASE/agents.1"; run "${BASE[@]}"
[ "$RC" -eq 0 ] && ok "a failed first agents read followed by a valid list spawns" || no "one bad read (rc=$RC): $OUT $ERR"
case_; echo 'not json' > "$CASE/agents"; run "${BASE[@]}"
{ [ "$RC" -eq 3 ] && no_spawn; } && ok "three failed agents reads exit 3 with no spawn" || no "three bad reads (rc=$RC): $OUT"

for ty in plan execute ship build investigate; do
  case_
  if [ "$ty" = investigate ]; then run "${BASE[@]}" --type "$ty" --note - --plan -; want=none; else run "${BASE[@]}" --type "$ty"; want=$NOTE; fi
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
{ [ "$RC" -eq 16 ] && [ ! -e "$SP/workers" ]; } && ok "an untrusted start exits 16 and writes no workers line" || no "untrusted (rc=$RC): $OUT $ERR"
[[ $OUT == "UNTRUSTED $T/repo" ]] && ok "an untrusted start prints UNTRUSTED with the root" || no "untrusted line: $OUT"
case_; echo 1 > "$CASE/rc"; printf 'Starting background service...\nSome other refusal\n' > "$CASE/out"; run "${BASE[@]}"
{ [ "$RC" -eq 3 ] && [[ $ERR == *"exited non-zero: Some other refusal"* ]]; } && ok "a non-trust refusal exits 3 and names Claude Code's first output line" || no "generic refusal (rc=$RC): $OUT $ERR"
case_; echo 'started something' > "$CASE/out"; run "${BASE[@]}"
{ [ "$RC" -eq 14 ] && [ "$OUT" = "UNRECORDED worker-execute-proj-12" ] && [ ! -e "$SP/workers" ]; } \
  && ok "a started spawn with no 8-hex id gives UNRECORDED exit 14 and writes no workers line" || no "no id (rc=$RC): $OUT $ERR"

VAULT="$T/vault/AI"; mkdir -p "$VAULT/Projects/proj" "$HOME/.claude"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
VNOTE="$VAULT/Projects/proj/plan - proj-12.md"
vnote() {  # $1 the sessions block, or - for no sessions key, $2 the lines after it
  { printf -- '---\ntype: plan\ndate: 2026-12-01\ncreated: 2026-12-01\nupdated: 2026-12-01\nproject: proj\nrepo: proj\nplan: proj-12\nstatus: approved\napproved: 2026-12-01\ntool: Claude Code\nbranch:\nticket:\nmr:\nmodules:\nrepos:\nceiling: mr\n'
    [ "$1" = - ] || printf '%s' "$1"
    printf '%s---\n\n' "${2-$'tags:\nrelated_topics:\n'}"
    for h in Objective "Plain Language Summary" "Current Context" Assumptions "Affected Files" "Implementation Steps" "Validation Steps" Risks "Rollback Notes" "Open Questions" "Plan Changes During Execution" "Related Topics" "Linked Artifacts"; do printf '## %s\nx\n' "$h"; done
  } > "$VNOTE"
}
SID=11111111-2222-3333-4444-555555555555
OLD=$'sessions:\n  - date: 2026-12-01\n    summary: "lead plan"\n    id: 99999999-2222-3333-4444-555555555555\n    name: "lead-proj"\n'
VBASE=("${BASE[@]}"); VBASE[9]=$VNOTE
entry_count() { grep -cF 'name: "worker-execute-proj-12"' "$VNOTE"; }
name_count() { grep -c 'worker-execute-proj-12' "$VNOTE"; }
valid() { python3 "$TOOLKIT/scripts/validate-plan.py" "$VNOTE" >/dev/null; }
seen_before_start() { printf 'cp "%s" "$CASE/seen"\n' "$VNOTE" > "$CASE/onspawn"; }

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
case_; vnote "$OLD"; printf keep > "$T/victim"; ln -s "$T/victim" "$VAULT/Projects/proj/plan - proj-12.spawn.tmp.md"; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(cat "$T/victim")" = keep ] && [ "$(entry_count)" -eq 1 ]; } && ok "a symlink planted at the temp path is replaced, never written through" || no "symlink (rc=$RC): $ERR $(cat "$T/victim")"
case_; vnote "$OLD"; VROOT="$VAULT/plan - proj-12.md"; cp "$VNOTE" "$VROOT"; VR=("${BASE[@]}"); VR[9]=$VROOT; run "${VR[@]}"
{ [ "$RC" -eq 0 ] && [ -z "$ERR" ] && grep -qF 'name: "worker-execute-proj-12"' "$VROOT"; } && ok "a note placed directly in the vault root gets its entry" || no "root note (rc=$RC): $ERR"
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && printf '%s' "$ERR" | grep -qF 'outside the vault root'; } && ok "a note outside the vault warns that it sits outside the vault root" || no "outside vault (rc=$RC): $ERR"
case_; vnote -; run "${VBASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && [ "$(printf '%s' "$ERR" | grep -c '^warning: ')" -eq 1 ] && printf '%s' "$ERR" | grep -qF 'sessions key'; } \
  && ok "a failed note write warns once with its cause and the spawn still prints STARTED and exits 0" || no "failed write (rc=$RC): $OUT $ERR"
[ -z "$(ls "$VAULT/Projects/proj" | grep -F .tmp.md)" ] && ok "a failed note write leaves no temp file" || no "temp file left: $(ls "$VAULT/Projects/proj")"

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
case_; vnote "$OLD"; echo 1 > "$CASE/rc"; printf 'mkdir "%s/plan - proj-12.spawn.tmp.md"\n' "$VAULT/Projects/proj" > "$CASE/onspawn"; run "${VBASE[@]}"
{ [ "$RC" -eq 3 ] && [ "$(printf '%s' "$ERR" | grep -c '^warning: the placeholder entry')" -eq 1 ] && [ "$(name_count)" -eq 2 ]; } \
  && ok "a failed placeholder removal warns once and keeps the exit code" || no "failed removal (rc=$RC): $ERR"
rmdir "$VAULT/Projects/proj/plan - proj-12.spawn.tmp.md"

# A worker type that writes repo files never starts in a repo's main checkout, and only --seat lifts that for an execute worker.
GMAIN="$T/gitmain"; GWT="$T/gitwt"; GBARE="$T/gitbare.git"
git init -q "$GMAIN" && git -C "$GMAIN" -c user.name=t -c user.email=t@t.test commit -q --allow-empty -m init && git -C "$GMAIN" worktree add -q -b wt "$GWT"
mkdir -p "$GMAIN/sub/dir"; git init -q --bare "$GBARE"
for ty in build execute ship; do
  case_; vnote "$OLD"; seen_before_start; run "${VBASE[@]}" --type "$ty" --cwd "$GMAIN"
  { [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN" ] && [ -n "$ERR" ]; } && ok "a $ty worker in a main checkout gives INMAIN exit 15 with a stderr line" || no "$ty in main (rc=$RC): $OUT $ERR"
  { no_stub && no_spawn && [ ! -e "$SP/workers" ] && ! grep -qF "worker-$ty-proj-12" "$VNOTE"; } && ok "a refused $ty start calls no claude, writes no workers line and leaves no placeholder entry" || no "$ty refusal left traces: $(ls "$CASE") $(cat "$VNOTE")"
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
  { [ "$RC" -eq 2 ] && no_spawn && [ ! -e "$SP/workers" ]; } && ok "--seat with a $ty worker exits 2 and starts nothing" || no "--seat with $ty (rc=$RC): $OUT $ERR"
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
case_; run "${BASE[@]}" --type ship --cwd "$GMAIN"
{ [ "$RC" -eq 15 ] && [ "$OUT" = "INMAIN $GMAIN" ]; } && ok "--type ship in the main checkout with no --main still gives INMAIN" || no "ship without --main (rc=$RC): $OUT $ERR"
QDIR="$GMAIN/.git/toolkit-seat-queue"; mkdir -p "$QDIR"; printf 'seated\n' > "$QDIR/1700000000-seat-sid-9"
case_; printf '[{"name":"worker-execute-proj-9","sessionId":"seat-sid-9","pid":%s,"cwd":"%s","status":"busy","kind":"background"}]' "$$" "$GMAIN" > "$CASE/agents"
run "${BASE[@]}" --type ship --main --cwd "$GMAIN"
{ [ "$RC" -eq 18 ] && [ "$OUT" = "SEATED $GMAIN" ] && no_spawn && [ ! -e "$SP/workers" ]; } && ok "--type ship --main while the seat queue holds a seated entry gives SEATED exit 18 and starts nothing" || no "ship --main while seated (rc=$RC): $OUT $ERR"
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
trust() { jq -n --arg p "$1" --argjson v "$2" '{projects: {($p): {hasTrustDialogAccepted: $v}}}' > "$HOME/.claude.json"; }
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
{ [ "$RC" -eq 3 ] && no_spawn && [ ! -e "$SP/workers" ] && [ "$ERR" = "error: seat-queue.sh list $SR_PROJECTS failed" ]; } && ok "a --main start in the projects root exits 3 and starts nothing, because the closing cleanup of a several-repos note is handed per repo" || no "ship --main in the projects root (rc=$RC): $OUT $ERR"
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

# A spawn copies the lead's records from the earlier session its transcript descends from.
PROJ="$HOME/.claude/projects/sessions"; mkdir -p "$PROJ"
transcript() {  # $1 file, $2 shared-message number, then the scratchpad paths the transcript names
  local f=$1 u=$2 d; shift 2
  { printf '{"type":"user","uuid":"%08d-0000-0000-0000-000000000000","message":{"content":"hello"}}\n' "$u"
    for d in "$@"; do printf '{"type":"assistant","uuid":"%08d-1111-1111-1111-%012d","message":{"content":"scratchpad %s"}}\n' "$u" "$RANDOM" "$d"; done; } > "$f"
}
mkscratch() { mkdir -p "$T/sessions/$1/scratchpad"; rm -f "$T/sessions/$1/scratchpad/workers"; }
carry_clean() { rm -f "$PROJ"/*.jsonl "$SP/flow-run-options"; }
mkscratch old-a; printf 'a1\told-worker\tplan\tx\t1\towns-worktree:no\n' > "$T/sessions/old-a/scratchpad/workers"
transcript "$PROJ/old-a.jsonl" 7
transcript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" 7 "$T/sessions/old-a/scratchpad"
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(sed -n 1p "$SP/workers" | cut -f2)" = old-worker ] && [ "$(wc -l < "$SP/workers" | tr -d ' ')" -eq 2 ]; } && ok "a spawn copies the old workers file in before the new record line" || no "carry (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
carry_clean
transcript "$PROJ/old-a.jsonl" 7
transcript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" 8 "$T/sessions/old-a/scratchpad"
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && [ "$(wc -l < "$SP/workers" | tr -d ' ')" -eq 1 ]; } && ok "a transcript that names an old scratchpad but shares no message copies nothing" || no "no carry (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
carry_clean
mkscratch old-b
printf 'a1\tw-a\tplan\tx\t1\towns-worktree:no\n' > "$T/sessions/old-a/scratchpad/workers"
printf 'a1\tw-a\tplan\tx\t1\towns-worktree:no\nb1\tw-b\tplan\ty\t2\towns-worktree:no\n' > "$T/sessions/old-b/scratchpad/workers"
transcript "$PROJ/old-a.jsonl" 7
transcript "$PROJ/old-b.jsonl" 7 "$T/sessions/old-a/scratchpad"
transcript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" 7 "$T/sessions/old-a/scratchpad" "$T/sessions/old-b/scratchpad"
case_; run "${BASE[@]}"
grep -q 'w-b' "$SP/workers" 2>/dev/null && ok "after two id changes the newest earlier scratchpad's extra line arrives" || no "two changes (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
carry_clean
mkscratch old-c; printf 'c1\tw-c\tplan\tx\t1\towns-worktree:no\n' > "$T/sessions/old-c/scratchpad/workers"
transcript "$PROJ/old-c.jsonl" 7
case_; run "${BASE[@]}"
{ [ "$RC" -eq 0 ] && ! grep -q 'w-c' "$SP/workers"; } && ok "a lead session with no transcript copies nothing from an earlier scratchpad" || no "no transcript (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
carry_clean
# A real lead transcript holds hundreds of shared uuids, which ends a short-circuiting grep early under pipefail.
bigtranscript() {  # $1 file, $2 the scratchpad path the transcript names
  local i; { for i in $(seq 1 1000); do printf '{"type":"user","uuid":"%08d-0000-0000-0000-000000000000","message":{"content":"m"}}\n' "$i"; done
    printf '{"type":"assistant","uuid":"99999999-1111-1111-1111-000000000001","message":{"content":"scratchpad %s"}}\n' "$2"; } > "$1"
}
mkscratch old-d; printf 'd1\tw-d\tplan\tx\t1\towns-worktree:no\n' > "$T/sessions/old-d/scratchpad/workers"
bigtranscript "$PROJ/old-d.jsonl" ""
bigtranscript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" "$T/sessions/old-d/scratchpad"
case_; run "${BASE[@]}"
grep -q 'w-d' "$SP/workers" 2>/dev/null && ok "a transcript with 1000 shared messages still carries the old workers file" || no "big carry (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
carry_clean
# A scratchpad that holds only flow-run-options still receives the workers file.
transcript "$PROJ/old-d.jsonl" 7
transcript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" 7 "$T/sessions/old-d/scratchpad"
case_; printf 'tests: on\n' > "$SP/flow-run-options"; run "${BASE[@]}"
{ grep -q 'w-d' "$SP/workers" 2>/dev/null && [ "$(cat "$SP/flow-run-options")" = "tests: on" ] && [[ $ERR == *"Scratchpad moved: this session id changed"* ]]; } && ok "a scratchpad holding only flow-run-options gets the workers file and keeps its options" || no "per-file carry (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
carry_clean
transcript "$PROJ/old-a.jsonl" 7
transcript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" 7 "$T/sessions/old-a/scratchpad"
case_; run "${BASE[@]}"
{ grep -q 'w-a' "$SP/workers" 2>/dev/null && [[ $FULL$ERR != *old-a* ]]; } && ok "a spawn that carries records prints no folder name on stdout or stderr" || no "carry names a folder (rc=$RC): $FULL $ERR"
carry_clean
badname() {  # $1 a candidate folder name. Runs a spawn whose transcript names that candidate.
  mkscratch "$1"; printf 'e1\tw-e\tplan\tx\t1\towns-worktree:no\n' > "$T/sessions/$1/scratchpad/workers"
  transcript "$PROJ/$1.jsonl" 7
  transcript "$PROJ/3a4b5c6d-1111-4222-8333-444455556666.jsonl" 7 "$T/sessions/$1/scratchpad"
  case_; run "${BASE[@]}"
}
badname "old e"
{ [ "$RC" -eq 0 ] && ! grep -q 'w-e' "$SP/workers"; } && ok "a candidate scratchpad whose folder name holds a space is skipped by the carry" || no "space name carry (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
rm -rf "$T/sessions/old e"; carry_clean
badname "old"$'\n'"e"
{ [ "$RC" -eq 0 ] && ! grep -q 'w-e' "$SP/workers"; } && ok "a candidate scratchpad whose folder name holds a newline is skipped by the carry" || no "newline name carry (rc=$RC): $ERR $(cat "$SP/workers" 2>&1)"
rm -rf "$T/sessions/old"$'\n'"e"; carry_clean

# --merge is the lead's own grant: a ship worker on a ceiling-merge note starts only with it, and no other type takes it.
MNOTE="$T/notes/plan - merge-12.md"
printf -- '---\nstatus: approved\nceiling: merge\nsession_model: opus\nsession_effort: high\n---\n' > "$MNOTE"
case_; run "${BASE[@]}" --type ship --note "$MNOTE"
{ [ "$RC" -eq 2 ] && no_spawn && [ ! -e "$SP/workers" ] && [[ $ERR == *--merge* ]]; } && ok "ship on a ceiling-merge note with no --merge exits 2, starts nothing and names --merge" || no "ship merge note without --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --type ship --note "$MNOTE" --merge
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-ship-proj-12" ] && grep -qF 'up to the ceiling merge' "$CASE/prompt"; } && ok "ship with --merge on a ceiling-merge note starts and its prompt holds the ceiling merge" || no "ship --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --note "$MNOTE" --merge
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *"only a ship worker merges"* ]]; } && ok "execute with --merge exits 2, starts nothing and says only a ship worker merges" || no "execute --merge (rc=$RC): $OUT $ERR"
case_; run "${BASE[@]}" --note "$MNOTE"
{ [ "$RC" -eq 0 ] && [ "$OUT" = "STARTED a1b2c3d4 worker-execute-proj-12" ] && ! grep -qF 'up to the ceiling merge' "$CASE/prompt"; } && ok "execute on a ceiling-merge note with no --merge starts and its Flows line grants no merge" || no "execute merge note without --merge (rc=$RC): $OUT $ERR"
mkdir -p "$T/sessions/lead-sid-1/scratchpad"
case_; run "${BASE[@]}" --type ship --note "$MNOTE" --merge --scratchpad "$T/sessions/lead-sid-1/scratchpad"
{ [ "$RC" -eq 2 ] && no_spawn && [[ $ERR == *uuid* ]]; } && ok "--merge with a scratchpad parent that is no uuid exits 2 and starts nothing" || no "--merge non-uuid lead (rc=$RC): $OUT $ERR"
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
grants() { grep -oiE 'run the (plan|execute|ship)[ -]flow|run the straight to execute' "$1" | tr '[:upper:]' '[:lower:]' | tr '-' ' ' | sort -u; }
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

echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
