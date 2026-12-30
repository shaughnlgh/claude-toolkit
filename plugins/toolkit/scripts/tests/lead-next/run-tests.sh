#!/usr/bin/env bash
# Behavior suite for lead-next.py. Every case runs the script for real against a lead session folder under mktemp -d that holds
# scratchpad and tasks, with CLAUDE_CODE_SESSION_ID set to that folder's name and a state folder per case. A stub claude first on PATH
# answers agents --json --all from $CASE/agents and logs every call, and a stub git that logs and exits 99 sits first on PATH for each
# lead-next call. Worker entries are written with worker-records.py record. The drift cases read the status words from the scripts.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
S="$TOOLKIT/scripts"
LN="$S/lead-next.py"
WR="$S/worker-records.py"
STATE="$S/state.py"
SPAWN="$S/worker-spawn.sh"
WATCH="$S/worker-watch.sh"
REMOVE="$S/worker-remove.sh"
. "$S/tests/lib/suite.sh"
. "$S/tests/lib/several-repos-fixture.sh"
suite_args "$@"
SUITE_SCRIPT="$LN"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset TOOLKIT_AGENTS_FILE CLAUDE_CONFIG_DIR TOOLKIT_LEAD_FLOWS TOOLKIT_TEST_SEAMS
export HOME="$T/home" TOOLKIT_PROJECTS_DIR="$T/projects"
mkdir -p "$HOME" "$T/bin" "$T/gbin" "$T/projects"

L=1a1a1a1a-1111-4111-8111-111111111111
OTHER=2b2b2b2b-2222-4222-8222-222222222222
export CLAUDE_CODE_SESSION_ID=$L
SP="$T/$L/scratchpad"
TASKS="$T/$L/tasks"
IN="$SP/lead-next.in"
mkdir -p "$SP" "$TASKS"
A=a1a1a1a1-0000-4000-8000-00000000000a B=b2b2b2b2-0000-4000-8000-00000000000b C=c3c3c3c3-0000-4000-8000-00000000000c
D=d4d4d4d4-0000-4000-8000-00000000000d E=e5e5e5e5-0000-4000-8000-00000000000e F=f6f6f6f6-0000-4000-8000-00000000000f
G=a7a7a7a7-0000-4000-8000-000000000007 H=a8a8a8a8-0000-4000-8000-000000000008
DU=0123abcd-0000-4000-8000-000000000001
ALL="$T/all.out"
IDLES="$T/idle.out"
: > "$ALL"; : > "$IDLES"

cat > "$T/bin/claude" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "${CLAUDE_LOG:-/dev/null}"
[ "$1" = agents ] || exit 1
cat "$CASE/agents"
STUB
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexit 99\n' "$T/git.log" > "$T/gbin/git"
chmod +x "$T/bin/claude" "$T/gbin/git"
export PATH="$T/bin:$PATH"

# Holds the state file in exclusive locking mode, because a plain write lock does not block a WAL reader.
cat > "$T/xhold.py" <<'HOLD'
import os, sqlite3, sys, time
db, ready, release = sys.argv[1:4]
conn = sqlite3.connect(db, isolation_level=None, timeout=0)
conn.execute("PRAGMA locking_mode=EXCLUSIVE")
conn.execute("BEGIN EXCLUSIVE")
open(ready, "w").close()
deadline = time.monotonic() + 40
while not os.path.exists(release) and time.monotonic() < deadline:
    time.sleep(0.05)
conn.execute("ROLLBACK")
conn.close()
HOLD
printf '#!/usr/bin/env bash\nprintf "%%s" "$3" > "%s"\n' "$T/watch.arg" > "$T/stubwatch.sh"
# A python3 first on PATH that logs its arguments and runs the real python3.
mkdir -p "$T/pybin"; printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >> "%s"\nexec "%s" "$@"\n' "$T/py.log" "$(command -v python3)" > "$T/pybin/python3"; chmod +x "$T/pybin/python3"

N=0
ROWS=""
# Starts a case: its own state folder, an empty agents list and no input file.
case_() {
  N=$((N + 1)); export CASE="$T/c$N"; mkdir -p "$CASE"
  export TOOLKIT_STATE_DIR="$CASE/state"
  ROWS=""; echo '[]' > "$CASE/agents"
  rm -f "$IN"
}
# rec <full id> <name> <type> <plan> [cwd]: a worker entry through worker-records.py record, with its row on the case's agents list.
rec() {
  ROWS="${ROWS:+$ROWS,}$(printf '{"id":"%s","sessionId":"%s","name":"%s","kind":"background","pid":4242,"status":"idle","state":"done"}' "${1:0:8}" "$1" "$2")"
  printf '[%s]\n' "$ROWS" > "$CASE/agents"
  TOOLKIT_AGENTS_FILE="$CASE/agents" python3 -I "$WR" record --lead "$L" --short "${1:0:8}" --name "$2" --type "$3" --plan "$4" --cwd "${5:-$T}" \
    >/dev/null 2>&1 || no "seed: record $2" "worker-records.py record failed"
}
inp() { printf '%s\n' "$@" > "$IN"; }
# taskf <id> <exit> <line>...: a task output file with a blank line and the exit trailer.
taskf() { local id=$1 rc=$2; shift 2; { [ $# -eq 0 ] || printf '%s\n' "$@"; printf '\n[exited with code %s]\n' "$rc"; } > "$TASKS/$id.output"; }
adv() {
  run env PATH="$T/gbin:$PATH" CLAUDE_LOG="$T/claude.log" python3 -I "$LN" advise "$@" </dev/null 2>"$T/err"
  printf '%s\n' "$OUT" >> "$ALL"
}
ad() { local s=$1 e=$2; shift 2; adv --source "$s" --exit "$e" --scratchpad "$SP" "$@"; }
is() { [ "${STATUS%% *}" = "$1" ] && want_code "$1"; }
do_of() { printf '%s\n' "$OUT" | K="line: $1" awk 'f { sub(/^do: /, ""); print; exit } $0 == ENVIRON["K"] { f = 1 }'; }
dsub() { [[ $(do_of "$1") == *"$2"* ]]; }
has() { grep -qF -- "$1" <<<"$OUT"; }
hasx() { grep -qxF -- "$1" <<<"$OUT"; }
last() { printf '%s\n' "$OUT" | tail -n 1; }
nline() { printf '%s\n' "$OUT" | grep -c '^line: '; }
nblock() { local w; w=${STATUS#* }; printf '%s' "${w%% *}"; }
dump() { printf '%s (exit %s) | %s' "$STATUS" "$CODE" "$(printf '%s' "$OUT" | tr '\n' '|' | cut -c1-700)"; }
idx() { local pre=${1%%"$2"*}; if [ "$pre" = "$1" ]; then echo -1; else echo "${#pre}"; fi; }
sha() { python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"; }
ARM="worker-watch.sh wait --scratchpad"
# rowc <source> <exit> <do: text> <line> [more lines]: the first line's block holds the do: text and the call gives ADVISED.
rowc() {
  local s=$1 e=$2 want=$3; shift 3
  inp "$@"; ad "$s" "$e"
  { is ADVISED && dsub "$1" "$want"; } && ok "row: $s exit $e, ${1:0:40} gives: $want" || no "row: $s exit $e ${1:0:40}" "$(dump)"
}

if suite_case main; then

# One positive case per table row.
case_
rowc spawn 0 "nothing, context" "CWD $T/w"
rowc spawn 0 "$ARM" "STARTED 0123abcd worker-execute-demo"
rowc spawn 0 'offer `start the worker`' "READY $T/main"
rowc spawn 0 "nothing, context" "pending: 0123abcd worker-execute-demo: BUSY state file busy, the worker watch records it on a later round"
rowc spawn 0 "worker records are unavailable on this machine" "pending: 0123abcd worker-execute-demo: python3 not found, so worker records are unavailable on this machine"
rowc spawn 0 "the start stands" "warning: no sessions entry written on x (y), the worker records itself"
rowc spawn 0 "the start stands" "Scratchpad moved: this session id changed, so the toolkit copied the flow run options of an earlier session of this lead into --scratchpad."
rowc spawn 0 "the start stands" "Scratchpad carry failed: a record of an earlier session of this lead could not be copied into --scratchpad."
rowc spawn 12 "not a lead" NOBG
rowc spawn 13 "permission mode was not recorded" NOMODE
rowc spawn 14 "got no merge grant" "UNRECORDED worker-execute-demo"
rowc spawn 14 "nothing, context" "error: claude --bg printed no 8-hex id" "UNRECORDED worker-execute-demo"
rowc spawn 15 "linked worktree" "INMAIN $T/main"
rowc spawn 15 "nothing, context" "a worker of type execute writes repo files and $T/main is inside a main checkout or a bare repo, so start it in a linked worktree" "INMAIN $T/main"
rowc spawn 16 "--check --cwd $T/main" "UNTRUSTED $T/main"
rowc spawn 18 "start no closing ship worker" "SEATED $T/main"
rowc spawn 0 "$ARM" "STARTED 0123abcd worker-execute-demo $DU"
rowc spawn 0 "Grant bullet for a worker stopped at mr" "notice: the worker's full session id could not be read, so this worker holds no merge grant and stops at mr" "STARTED 0123abcd worker-execute-demo"
rowc spawn 19 "Readying the worktree, which records the worktree fact" "NOWORKTREE demo"
rowc spawn 19 "run that module's owed \`record --module\` from this session" "NOWORKTREE demo"
rowc spawn 19 "Readying the worktree, which records the worktree fact" "STALEWORKTREE $T/w"
rowc spawn 19 "--cwd set to the path this line names" "CWDDIFFERS $T/w"
rowc spawn 19 "projects root that holds every repo of the note" "NOTROOT $T"
rowc spawn 19 "run every owed \`record --module\` again" "REREADY demo"
rowc spawn 19 "name the failed read" "READFAILED demo"
rowc spawn 19 "nothing, context" "the plan's worktree has no worktree fact of this lead's chain, ready the worktree again" "NOWORKTREE demo"
rowc spawn 2 "why the start failed" "error: bad --key: X"
rowc spawn 3 "why the start failed" "error: claude --bg exited non-zero: boom"
rowc wake 0 "--hold 0123abcd" "WOKEN 0123abcd worker-execute-demo"
rowc wake 0 "Grant bullet" "COPIED 0123abcd worker-execute-demo"
rowc wake 0 "nothing, context" "pending: 0123abcd worker-execute-demo: BUSY state file busy, the worker watch records it on a later round"
rowc wake 12 "not a lead" NOBG
rowc wake 14 "got no merge grant" "UNRECORDED worker-execute-demo"
rowc wake 16 "trust step" "UNTRUSTED $T/main"
rowc wake 16 "run the same --wake call again" "UNTRUSTED $T/main"
rowc wake 14 "counts as a copy" "UNRECORDED worker-execute-demo"
rowc wake 12 "cannot wake the worker session" NOBG
rowc spawn 16 "no worker started" "warning: the placeholder entry was not removed" "UNTRUSTED $T/main"
rowc spawn 3 "no worker started" "Scratchpad moved: this session id changed" "error: claude --bg exited non-zero: boom"
rowc wake 17 "only from the lead's own session" NOTLEAD
rowc wake 17 "act on no worker" "UNKNOWN 0123abcd"
rowc wake 17 "before an adopt" "NOTOWNED 2b2b2b2b"
rowc wake 17 "wait for its report or message it, and never resume it" "ACTIVE 0123abcd"
rowc wake 17 "answer what it owes, or tell the user it waits on them" "WAITING 0123abcd"
rowc wake 17 "until the reset at epoch 1700000000 plus 60 seconds and for the worker watch's LIMIT line" "LIMITED 0123abcd 1700000000"
rowc wake 17 "again shortly and never resume it another way" "NOLIST 0123abcd"
rowc wake 3 "why the wake failed" "error: the worker's directory is gone, start a fresh worker"
rowc watch 0 "needs them (permission)" "NEEDS worker-demo-x 0123abcd permission"
rowc watch 0 "PushNotification" "PUSH worker-demo-x 0123abcd input 16m"
rowc watch 0 "after 6m" "UNREAD worker-demo-x 0123abcd 6m idle:done"
rowc watch 0 "receipts of worker-demo-x are unreadable" "SHAPE worker-demo-x 0123abcd receipt"
rowc watch 0 "disappeared mid-task" "GONE worker-demo-x 0123abcd"
rowc watch 0 "unowned" "UNOWNED 2: worker-a (0123abcd), worker-b (4567abcd)"
rowc watch 0 "continue the turn the limit interrupted" "LIMIT self - 1700000000 $L"
rowc watch 0 "the events stand" "warning: $SP/worker-watch.cursor cannot be written, so each round reads up to 32 MiB of every worker transcript" "GONE worker-demo-x 0123abcd"
inp "GONE worker-demo-x 0123abcd"; ad watch 0
{ is ADVISED && dsub "(watch exit 0)" "re-arm now with \`" && dsub "(watch exit 0)" "$ARM"; } && ok "row: a watch exit 0 opens with the re-arm block and its exact command" || no "row: watch exit 0" "$(dump)"
rowc watch 10 "re-arm with" BOUND
rowc watch 11 "arm no watch" NONE
rowc watch 12 "arm nothing" RUNNING
rowc watch 2 "arm nothing until the call is fixed" "error: bad duration: x"
rowc watch 3 "worker records are unavailable on this machine" "error: ENV_OLD worker records need Python 3.9 and SQLite 3.35"
rowc watch 3 "worker records are unavailable on this machine" "error: python3 not found"
rowc watch 3 "re-arm once" "error: agents source gave no JSON array in 3 rounds in a row"
rowc status 0 "read the list" "STATUS 1 live 0 unread"
rowc status 14 "may be stale" "PARTIAL 1 live 0 unread agents: no answer"
rowc status 11 "act on no worker" "BAD_ID --scratchpad must be a folder"
rowc status 20 "act on no worker" "CHAIN_BROKEN the lead chain loops"
rowc status 19 "/toolkit:setup" "NEEDS_SETUP run setup"
rowc status 18 "worker records are unavailable on this machine" "ENV_OLD worker-records.py needs Python 3.9"
rowc status 2 "fix the call" "USAGE --plan x is not a plan slug"
rowc status 3 "act on no worker" "ENV OSError: disk"
rowc status 13 "run the same call once more" "BUSY OperationalError: database is locked"
rowc status 0 "nothing, context" "worker: worker-execute-demo	a1a1a1a1	execute	demo	idle	-	none	$T"
rowc status 0 "nothing, context" "linked: 2b2b2b2b"
rowc status 0 "nothing, context" "pending: 0"
rowc status 0 "nothing, context" "note: lead unproven means no session list entry shows that lead running or ended, as with a plain terminal lead."
rowc status 0 "report this line" "records: none under $T/state. A lead started under another Claude config folder keeps its records in that folder."
rowc status 0 "--outside" "outside: 2 (entries 1, unrecorded rows 1)"
rowc status 0 "nothing, context" "outside: 0 (entries 0, unrecorded rows 0)"
rowc status 0 "adopt --by-user --scratchpad" "outside-entry: worker-execute-demo	a1a1a1a1	2b2b2b2b	lead gone	$A"
rowc status 0 "adopt --by-user --scratchpad" "outside-entry: worker-execute-demo	a1a1a1a1	2b2b2b2b	lead unproven	$A"
rowc status 0 "--worker $A\`" "outside-entry: worker-execute-demo	a1a1a1a1	2b2b2b2b	lead gone	$A"
rowc status 0 "did not carry --outside" "outside: 2 (entries 1, unrecorded rows 1)"
rowc status 0 "nothing, context" "outside-entry: worker-execute-demo	a1a1a1a1	2b2b2b2b	lead live	$A"
rowc status 0 "tell the user this line" "unrecorded: worker-x	a1a1a1a1	$T	$A	-"
rowc status 0 "nothing, context" "unrecorded: worker-x	a1a1a1a1	$T	$A	pending"
rowc adopt 0 "on this lead's chain" "ADOPTED a1a1a1a1 worker-execute-demo"
rowc adopt 0 "nothing, context" "linked: 2b2b2b2b" "ADOPTED a1a1a1a1 worker-execute-demo"
rowc adopt 24 "on this lead's chain" "ALREADY_OWNED a1a1a1a1"
rowc adopt 22 "that lead still runs" "LEAD_LIVE 2b2b2b2b runs"
rowc adopt 30 "ask again later" "PROOF_UNREADABLE agents: no answer"
rowc adopt 23 "act on no worker" "WORKER_NOT_LIVE a1a1a1a1"
rowc adopt 33 "act on no worker" "NO_ENTRY a1a1a1a1"
rowc adopt 26 "act on no worker" "UNREADABLE a1a1a1a1"
rowc adopt 31 "act on no worker" "REFUSED_WRITER --by-user needs CLAUDE_CODE_SESSION_ID"
rowc remove 0 "decisions-made list" "REMOVED worker-execute-demo 0123abcd"
rowc remove 14 "worker-remove.sh" "UNRECORDED worker-execute-demo 0123abcd"
rowc remove 14 "--id 0123abcd\` again" "UNRECORDED worker-execute-demo 0123abcd"
rowc remove 11 "once more in the closing step" "REFUSED worker-execute-demo 0123abcd cannot remove: unpushed commits"
rowc remove 11 "first output line (cannot remove: unpushed commits)" "REFUSED worker-execute-demo 0123abcd cannot remove: unpushed commits"
rowc remove 11 "--id 0123abcd\` once more" "REFUSED worker-execute-demo 0123abcd cannot remove: unpushed commits"
rowc remove 12 "nothing ran" "UNKNOWN 0123abcd"
rowc remove 13 "before an adopt" "NOTOWNED 0123abcd 2b2b2b2b"
rowc remove 2 "fix the call" "error: bad --id: xyz"
inp "BUSY OperationalError: database is locked"; ad status 13 --repeat
{ is ADVISED && dsub "BUSY OperationalError: database is locked" "act on no worker"; } && ok "row: status BUSY with --repeat quotes the line and acts on no worker" || no "busy repeat" "$(dump)"
inp "error: agents source gave no JSON array in 3 rounds in a row"; ad watch 3 --repeat
{ is ADVISED && dsub "error: agents source gave no JSON array in 3 rounds in a row" "the worker watch is off"; } && ok "row: a second watch exit 3 with --repeat turns the watch off" || no "watch repeat" "$(dump)"
inp "REFUSED worker-execute-demo 0123abcd cannot remove: unpushed commits"; ad remove 11 --repeat
{ is ADVISED && dsub "REFUSED worker-execute-demo 0123abcd cannot remove: unpushed commits" '`! claude stop 0123abcd` then `! claude rm 0123abcd`'; } \
  && ok "row: a second REFUSED with --repeat hands the user claude stop then claude rm" || no "remove repeat" "$(dump)"

# Real output per source, captured from the real script.
case_
GM="$T/gmain"; mkdir -p "$T/notes"
git init -q "$GM" && git -C "$GM" -c commit.gpgsign=false -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty --no-verify -m init
printf -- '---\nstatus: approved\nceiling: mr\n---\n' > "$T/notes/plan - demo.md"
printf 'Build the widget\n' > "$T/task.txt"
bash "$SPAWN" --scratchpad "$SP" --type execute --key demo --plan demo --note "$T/notes/plan - demo.md" --lead-name lead-demo --model opus --effort high \
  --task-file "$T/task.txt" --cwd "$GM" > "$IN" 2>&1
rc=$?
pre=$(head -n 1 "$IN")
ad spawn "$rc"
{ [ "$rc" -eq 15 ] && is ADVISED && [[ $STATUS == *", 0 unmatched" ]] && [ "$(do_of "$pre")" = "nothing, context" ] && dsub "INMAIN $GM" "linked worktree"; } \
  && ok "real output: a worker-spawn.sh INMAIN refusal with its stderr preamble gives ADVISED, 0 unmatched, context for the preamble and the worktree advice" \
  || no "real output: INMAIN (spawn exit $rc)" "$(dump)"

case_
python3 -I "$STATE" put --plan - --kind worker-entry --writer script --session "$L" \
  --value "{\"worker_session\":\"$A\",\"name\":\"worker-execute-a1a1a1a1\",\"type\":\"execute\",\"plan\":\"-\",\"lead_session\":\"$L\",\"spawned_by\":\"$L\",\"event\":\"spawned\",\"cwd\":\"$T\"}" >/dev/null
python3 -I "$STATE" put --plan - --kind worker-watch-state --writer script --session "$L" \
  --value "{\"lead_session\":\"$L\",\"worker_session\":\"$A\",\"sig\":\"idle:done\",\"since\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}" >/dev/null
printf '[{"id":"a1a1a1a1","name":"worker-execute-a1a1a1a1","sessionId":"%s","kind":"background","pid":4242,"status":"idle","state":"done","waitingFor":null}]\n' "$A" > "$CASE/agents"
TOOLKIT_AGENTS_FILE="$CASE/agents" bash "$WATCH" wait --scratchpad "$SP" --interval 1 --bound 3s > "$TASKS/w1.output" 2>&1
rc=$?
printf '\n[exited with code %s]\n' "$rc" >> "$TASKS/w1.output"
rm -f "$SP/worker-watch.cursor"
adv --source watch --task w1 --scratchpad "$SP"
{ [ "$rc" -eq 11 ] && is ADVISED && dsub NONE "arm no watch"; } && ok "real output: a worker-watch.sh NONE exit on a settled worker, read through --task, gives ADVISED" \
  || no "real output: NONE (watch exit $rc)" "$(dump)"

case_
bash "$REMOVE" --scratchpad "$SP" --id 0123abcd > "$IN" 2>&1
rc=$?
ad remove "$rc"
{ [ "$rc" -eq 12 ] && is ADVISED && dsub "UNKNOWN 0123abcd" "act on no worker"; } && ok "real output: a worker-remove.sh UNKNOWN exit gives ADVISED" || no "real output: UNKNOWN (remove exit $rc)" "$(dump)"

case_; rec "$A" worker-execute-demo execute demo
TOOLKIT_AGENTS_FILE="$CASE/agents" python3 -I "$WR" status --scratchpad "$SP" > "$IN" 2>&1
rc=$?
k=$(grep -c . "$IN")
ad status "$rc"
{ [ "$rc" -eq 0 ] && is ADVISED && [ "$(nblock)" = "$k" ] && [ "$k" -ge 3 ]; } && ok "real output: a worker-records.py status run gives ADVISED with one block per line ($k)" \
  || no "real output: status (exit $rc, $k lines)" "$(dump)"

# Drift: the word list comes from the scripts at test time.
# shape <group> <word>: the line a word takes in its script's print form, else the generic drift line.
shape() {
  case "$1 $2" in
    "spawn STARTED" | "spawn WOKEN" | "spawn COPIED") echo "$2 0123abcd worker-demo-x" ;;
    "remove REMOVED" | "remove UNRECORDED") echo "$2 worker-demo-x 0123abcd" ;;
    "watch BOUND" | "watch NONE" | "watch RUNNING") echo "$2" ;;
    "event NEEDS") echo "NEEDS worker-demo-x 0123abcd permission" ;;
    "event PUSH") echo "PUSH worker-demo-x 0123abcd input 16m" ;;
    "event UNREAD") echo "UNREAD worker-demo-x 0123abcd 6m idle:done" ;;
    "event SHAPE") echo "SHAPE worker-demo-x 0123abcd receipt" ;;
    "event IDLE") echo "IDLE worker-demo-x 0123abcd done" ;;
    "event NOSTART" | "event GONE") echo "$2 worker-demo-x 0123abcd" ;;
    "event UNOWNED") echo "UNOWNED 1: worker-demo-x (0123abcd)" ;;
    *) echo "$2 worker-demo-x 0123abcd 1700000000 $DU" ;;
  esac
}
# drift <case name> <line> <exit> <source>...: passes when one of the sources gives 0 unmatched for the line at that exit.
drift() {
  local name=$1 line=$2 ex=$3 s got=""; shift 3
  for s in "$@"; do inp "$line"; ad "$s" "$ex"; case $STATUS in *", 0 unmatched") got=1; break ;; esac; done
  [ -n "$got" ] && ok "$name" || no "$name" "$(dump)"
}
pairs() { grep -oE 'finish [0-9]+ "?[A-Z_]+' "$1" | sed -E 's/^finish ([0-9]+) "?([A-Z_]+)$/\2 \1/' | sort -u; }
SPAIRS=$(pairs "$SPAWN")
awk '/^if \[ "\$wake" -eq 1 \]; then$/ {f=1} f {print} f && /^fi$/ {exit}' "$SPAWN" > "$T/spawn-wake.part"
awk '/^if \[ "\$wake" -eq 1 \]; then$/ {f=1} !f {print} f && /^fi$/ {f=0}' "$SPAWN" > "$T/spawn-rest.part"
SWPAIRS=$(pairs "$T/spawn-wake.part")
SRPAIRS=$(pairs "$T/spawn-rest.part")
SSTART=$(grep -oE "\\\$'\\\\n'\"[A-Z]+" "$SPAWN" | sed 's/.*"//' | sort -u)
RPAIRS=$(pairs "$REMOVE")
WPAIRS=$(pairs "$WATCH")
WEVENTS=$(grep -oE '"[A-Z]+ \\\(' "$WATCH" | sed -E 's/^"([A-Z]+).*/\1/' | sort -u)
WSELF=$(grep -oF '"LIMIT self' "$WATCH" | sort -u)
OSTATUS=$(python3 -I "$WR" --outcomes status)
OADOPT=$(python3 -I "$WR" --outcomes adopt)
cnt() { if [ -z "$1" ]; then echo 0; else printf '%s\n' "$1" | grep -c .; fi; }

case_
{ [ "$(cnt "$SPAIRS")" -ge 13 ] && [ "$SSTART" = STARTED ]; } && ok "drift floor: worker-spawn.sh gives at least 13 finish pairs and the STARTED line" || no "drift floor: worker-spawn.sh" "$(cnt "$SPAIRS") pairs, start [$SSTART]"
[ "$(cnt "$RPAIRS")" -ge 5 ] && ok "drift floor: worker-remove.sh gives at least 5 finish pairs" || no "drift floor: worker-remove.sh" "$(cnt "$RPAIRS") pairs"
{ [ "$(cnt "$WPAIRS")" -ge 3 ] && [ "$(cnt "$WEVENTS")" -ge 9 ] && [ "$WSELF" = '"LIMIT self' ]; } \
  && ok "drift floor: worker-watch.sh gives at least 3 finish pairs, 9 event words and the LIMIT self event" || no "drift floor: worker-watch.sh" "$(cnt "$WPAIRS") pairs, $(cnt "$WEVENTS") events, self [$WSELF]"
{ [ "$(cnt "$OSTATUS")" -ge 9 ] && [ "$(cnt "$OADOPT")" -ge 15 ]; } && ok "drift floor: worker-records.py lists at least 9 status and 15 adopt codes" || no "drift floor: worker-records.py" "$(cnt "$OSTATUS") status, $(cnt "$OADOPT") adopt"
{ [ "$(cnt "$SWPAIRS")" -ge 8 ] && [ "$(cnt "$SRPAIRS")" -ge 7 ]; } && ok "drift floor: worker-spawn.sh gives at least 8 --wake and 7 other finish pairs" || no "drift floor: worker-spawn.sh split" "$(cnt "$SWPAIRS") wake, $(cnt "$SRPAIRS") other"
grep -qF ', the worker watch records it on a later round' "$SPAWN" && ok "drift: worker-spawn.sh still holds the later-round pending suffix" || no "drift: pending suffix" "missing in worker-spawn.sh"
NOFULL=$(python3 -I -c 'import importlib.util, sys
s = importlib.util.spec_from_file_location("ln", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); print(m.NOFULL)' "$S/lead-next.py")
[ -n "$NOFULL" ] && grep -qF "printf \"$NOFULL" "$SPAWN" && ok "drift: worker-spawn.sh prints the full id notice that lead-next.py matches" || no "drift: full id notice" "lead-next.py NOFULL [$NOFULL] is not what worker-spawn.sh prints"

while read -r w e; do
  [ -n "$w" ] || continue
  drift "drift: worker-spawn.sh $w at exit $e" "$(shape spawn "$w")" "$e" spawn
done <<EOF
$SRPAIRS
$SSTART 0
EOF
while read -r w e; do
  [ -n "$w" ] || continue
  drift "drift: worker-spawn.sh --wake $w at exit $e" "$(shape spawn "$w")" "$e" wake
done <<EOF
$SWPAIRS
EOF
while read -r w e; do
  [ -n "$w" ] || continue
  drift "drift: worker-remove.sh $w at exit $e" "$(shape remove "$w")" "$e" remove
done <<EOF
$RPAIRS
EOF
while read -r w e; do
  [ -n "$w" ] || continue
  drift "drift: worker-watch.sh $w at exit $e" "$(shape watch "$w")" "$e" watch
done <<EOF
$WPAIRS
EOF
while read -r w; do
  [ -n "$w" ] || continue
  drift "drift: worker-watch.sh event $w at exit 0" "$(shape event "$w")" 0 watch
done <<EOF
$WEVENTS
EOF
[ -z "$WSELF" ] || drift "drift: worker-watch.sh LIMIT self at exit 0" "LIMIT self - 1700000000 $L" 0 watch
while read -r sub code e; do
  [ -n "$sub" ] || continue
  drift "drift: worker-records.py $sub $code at exit $e" "$code drift" "$e" "$sub"
done <<EOF
$OSTATUS
$OADOPT
EOF

# Starts and wakes.
case_
inp "STARTED 0123abcd worker-execute-demo 0123abcd-extra"; ad spawn 0
is UNMATCHED && ok "STARTED whose fourth field is no full session id stays unmatched" || no "started bad full id" "$(dump)"
inp "STARTED 0123abcd worker-execute-demo $DU more"; ad spawn 0
is UNMATCHED && ok "STARTED with a field after the full session id stays unmatched" || no "started five fields" "$(dump)"
inp "notice: the worker's full session id could not be read, so this worker holds no merge grant and stops at mr"; ad spawn 3
is UNMATCHED && ok "the full id notice at an exit other than 0 stays unmatched" || no "notice exit 3" "$(dump)"
case_; rec "$A" worker-execute-demo execute demo
inp "CWD $T" "STARTED a1a1a1a1 worker-execute-demo"; ad spawn 0
d=$(do_of "STARTED a1a1a1a1 worker-execute-demo" | sed -n 's/^[^`]*`\([^`]*\)`.*/\1/p')
{ is ADVISED && [[ $d == *"$ARM"* ]] && [[ $d != *"--hold"* ]]; } && ok "STARTED with a record from record gives the arm command with no --hold" || no "started recorded" "$(dump)"
case_
inp "CWD $T" "pending: a1a1a1a1 worker-execute-demo: BUSY state file busy, the worker watch records it on a later round" "STARTED a1a1a1a1 worker-execute-demo"; ad spawn 0
{ is ADVISED && [ "$CODE" -eq 0 ] && dsub "STARTED a1a1a1a1 worker-execute-demo" "$ARM" \
  && [ "$(do_of "pending: a1a1a1a1 worker-execute-demo: BUSY state file busy, the worker watch records it on a later round")" = "nothing, context" ]; } \
  && ok "STARTED with a healable pending line and no record gives the arm command, context for the pending line, ADVISED and exit 0" || no "started pending" "$(dump)"
inp "WOKEN a1a1a1a1 worker-execute-demo"; ad wake 0
{ is ADVISED && dsub "WOKEN a1a1a1a1 worker-execute-demo" "$ARM" && dsub "WOKEN a1a1a1a1 worker-execute-demo" "--hold a1a1a1a1"; } && ok "WOKEN with no record gives the arm command with --hold" || no "woken" "$(dump)"
inp "COPIED b2b2b2b2 worker-execute-demo"; ad wake 0
{ is ADVISED && dsub "COPIED b2b2b2b2 worker-execute-demo" "$ARM" && dsub "COPIED b2b2b2b2 worker-execute-demo" "--hold b2b2b2b2"; } && ok "COPIED with no record gives the arm command with --hold of the new id" || no "copied" "$(dump)"

# IDLE order for the types the Seat bullet covers.
idle_case() { # $1 full id, $2 name, $3 type, $4 plan
  case_; rec "$1" "$2" "$3" "$4"
  inp "IDLE $2 ${1:0:8} done"; ad watch 0
  printf '%s\n' "$OUT" >> "$IDLES"
  D_=$(do_of "IDLE $2 ${1:0:8} done")
}
order_ok() { # $1 name, $2 continue text: the Seat bullet, the continue line, any other blocked reason and the remove command in that order
  local s c b r
  s=$(idx "$D_" "Seat bullet"); c=$(idx "$D_" "$2"); b=$(idx "$D_" "any other blocked reason"); r=$(idx "$D_" "worker-remove.sh")
  { is ADVISED && [ "$s" -ge 0 ] && [ "$s" -lt "$c" ] && [ "$c" -lt "$b" ] && [ "$b" -lt "$r" ] && [[ $D_ == *"--id $3\`"* ]]; } \
    && ok "IDLE order: $1 names the Seat bullet, then $2, then any other blocked reason, then the worker-remove.sh command" || no "IDLE order: $1" "$s $c $b $r | $(dump)"
}
idle_case "$A" worker-execute-demo execute demo; order_ok "an execute worker" "continue message" a1a1a1a1
IDLE_EXEC=$D_
idle_case "$B" worker-build-demo build demo; order_ok "a build worker" "continue message" b2b2b2b2
IDLE_BUILD=$D_
idle_case "$C" worker-ship-demo ship demo; order_ok "a ship worker" "Next:" c3c3c3c3
IDLE_SHIP=$D_
{ [ "$(idx "$D_" "Next:")" -lt "$(idx "$D_" "run the ship flow")" ] && [ "$(idx "$D_" "run the ship flow")" -lt "$(idx "$D_" "any other blocked reason")" ]; } \
  && ok "IDLE order: a ship worker's Next: line names run the ship flow before any other blocked reason" || no "IDLE ship Next" "$D_"
idle_case "$D" worker-plan-demo plan demo
{ is ADVISED && [[ $D_ == *"plan approval"* ]] && [[ $D_ != *"worker-remove.sh"* ]]; } && ok "IDLE for a plan worker names plan approval and no worker-remove.sh" || no "IDLE plan" "$(dump)"
idle_case "$E" worker-investigate-demo investigate -
{ is ADVISED && [ "$(idx "$D_" "blocked reason")" -ge 0 ] && [ "$(idx "$D_" "blocked reason")" -lt "$(idx "$D_" "worker-remove.sh")" ] && [[ $D_ != *"Seat bullet"* ]]; } \
  && ok "IDLE for an investigate worker names a blocked reason before its worker-remove.sh command and no Seat bullet" || no "IDLE investigate" "$(dump)"
idle_case "$F" worker-execute-demo-seat execute demo
{ is ADVISED && [[ $D_ == *"Seat bullet"* ]] && [[ $D_ != *"worker-remove.sh"* ]]; } && ok "IDLE for an execute worker named -seat names the Seat bullet and no worker-remove.sh" || no "IDLE seat" "$(dump)"
idle_case "$G" worker-execute-demo-seat-2 execute demo
{ is ADVISED && [[ $D_ == *"Seat bullet"* ]] && [[ $D_ != *"worker-remove.sh"* ]]; } && ok "IDLE for an execute worker named -seat-2 names the Seat bullet and no worker-remove.sh" || no "IDLE seat-2" "$(dump)"
idle_case "$H" worker-execute-demo-seat-extra execute demo
{ is ADVISED && [ "$(idx "$D_" "Seat bullet")" -ge 0 ] && [ "$(idx "$D_" "Seat bullet")" -lt "$(idx "$D_" "worker-remove.sh")" ]; } \
  && ok "IDLE for an execute worker named -seat-extra names the Seat bullet before its worker-remove.sh command" || no "IDLE seat-extra" "$(dump)"
case_; inp "IDLE worker-execute-demo a1a1a1a1 done"; ad watch 0
{ is NO_RECORD && [ "$CODE" -eq 11 ] && dsub "IDLE worker-execute-demo a1a1a1a1 done" "act on no worker with short id a1a1a1a1"; } && ok "IDLE with no record gives a NO_RECORD block and exit 11" || no "IDLE no record" "$(dump)"
inp "NOSTART worker-execute-demo a1a1a1a1"; ad watch 0
{ is NO_RECORD && [[ $(do_of "NOSTART worker-execute-demo a1a1a1a1") == "if the lead removed this worker: nothing"* ]]; } \
  && ok "NOSTART with no record, as after the lead's removal, opens with the removal case" || no "NOSTART no record" "$(dump)"

# NOSTART gives the IDLE advice for the same worker.
nostart_case() { # $1 full id, $2 name, $3 type, $4 the IDLE do: line
  local d seg1 seg2
  case_; rec "$1" "$2" "$3" demo
  inp "NOSTART $2 ${1:0:8}"; ad watch 0
  printf '%s\n' "$OUT" >> "$IDLES"
  d=$(do_of "NOSTART $2 ${1:0:8}")
  seg1=${4#*"first. "}; seg1=${seg1%%" If no message came"*}
  seg2="Otherwise, when its job${4##*Otherwise, when its job}"
  { is ADVISED && [[ $d == *"$seg1"* ]] && [[ $d == *"$seg2" ]] && [[ $d == "if the lead removed this worker: nothing"* ]]; } \
    && ok "NOSTART for a $3 worker opens with the removal case and gives the same conditional advice as its IDLE line" || no "NOSTART $3" "$(dump)"
}
nostart_case "$A" worker-execute-demo execute "$IDLE_EXEC"
nostart_case "$B" worker-build-demo build "$IDLE_BUILD"
nostart_case "$C" worker-ship-demo ship "$IDLE_SHIP"
case_
rec "$D" worker-plan-demo plan demo; rec "$E" worker-investigate-demo investigate -; rec "$F" worker-execute-demo-seat execute demo
inp "NOSTART worker-plan-demo d4d4d4d4" "NOSTART worker-investigate-demo e5e5e5e5" "NOSTART worker-execute-demo-seat f6f6f6f6"; ad watch 0
printf '%s\n' "$OUT" >> "$IDLES"
{ is ADVISED && [ "$(nline)" -eq 4 ]; } && ok "NOSTART for a plan, an investigate and a seat worker gives one block each" || no "NOSTART others" "$(dump)"
bad=""
for x in "seat-run finished:" "seat-run blocked:" "ship-flow stopped:" "direct-route finished:"; do grep -qF -- "$x" "$IDLES" && bad="$bad $x"; done
[ -z "$bad" ] && ok "no IDLE or NOSTART block of any type names a report summary" || no "summary matching" "$bad"

# LIMIT.
case_; rec "$A" worker-execute-demo execute demo-plan
inp "LIMIT worker-execute-demo a1a1a1a1 1700000000 $A"; ad watch 0
{ is ADVISED && dsub "LIMIT worker-execute-demo a1a1a1a1 1700000000 $A" '"demo-plan: the usage limit has reset, continue where you stopped"'; } && ok "LIMIT with a record names the plan in the message text" || no "LIMIT record" "$(dump)"
dsub "LIMIT worker-execute-demo a1a1a1a1 1700000000 $A" "--wake $A --scratchpad" && ok "LIMIT with a record names the worker's full session id in its --wake fallback" || no "LIMIT wake id" "$(dump)"
case_; rec "$E" worker-investigate-demo investigate -
inp "LIMIT worker-investigate-demo e5e5e5e5 1700000000 $E"; ad watch 0
{ is ADVISED && dsub "LIMIT worker-investigate-demo e5e5e5e5 1700000000 $E" '"worker-investigate-demo: the usage limit has reset'; } \
  && ok "LIMIT for a worker recorded with plan - names the worker in the message text" || no "LIMIT plan dash" "$(dump)"
case_; inp "LIMIT worker-execute-demo a1a1a1a1 1700000000 $A"; ad watch 0
{ is NO_RECORD && [ "$CODE" -eq 11 ]; } && ok "LIMIT with no record gives NO_RECORD" || no "LIMIT no record" "$(dump)"

# Every block stands beside an unmatched or unrecorded one.
case_; rec "$A" worker-execute-demo execute demo
inp "IDLE worker-execute-demo a1a1a1a1 done" "BOGUS line here"; ad watch 0
{ is UNMATCHED && [ "$CODE" -eq 10 ] && dsub "(watch exit 0)" "$ARM" && dsub "IDLE worker-execute-demo a1a1a1a1 done" "worker-remove.sh"; } \
  && ok "a watch exit 0 with a recorded IDLE line and an unknown line exits 10 and prints the re-arm and IDLE do: lines in full" || no "unmatched beside idle" "$(dump)"
case_; inp "IDLE worker-execute-demo a1a1a1a1 done"; ad watch 0
dsub "(watch exit 0)" "$ARM" && ok "a watch exit 0 with an unrecorded IDLE line still prints the arm command" || no "rearm beside no record" "$(dump)"
inp "IDLE worker-execute-demo a1a1a1a1 done" "BOGUS line here"; ad watch 0
{ is UNMATCHED && [ "$CODE" -eq 10 ]; } && ok "an unrecorded IDLE line beside an unknown line gives UNMATCHED and exit 10" || no "unmatched over no record" "$(dump)"
case_; rec "$A" worker-execute-demo execute demo
echo 'not json' > "$CASE/agents"
inp "IDLE worker-execute-demo a1a1a1a1 done"; ad watch 0
{ is ADVISED && dsub "IDLE worker-execute-demo a1a1a1a1 done" "States may be stale"; } && ok "IDLE while status reads PARTIAL says the states may be stale" || no "IDLE partial" "$(dump)"

case_; rec "$A" worker-execute-demo execute demo
rm -f "$CASE/ready" "$CASE/release"
python3 -I "$T/xhold.py" "$TOOLKIT_STATE_DIR/state.db" "$CASE/ready" "$CASE/release" &
HOLD_PID=$!
if wait_for "$CASE/ready" 100; then
  inp "IDLE worker-execute-demo a1a1a1a1 done"; : > "$T/py.log"; PATH="$T/pybin:$PATH" ad watch 0 --busy-ms 300
  grep -q 'worker-records.py status .*--busy-ms 300' "$T/py.log" && ok "advise passes --busy-ms 300 on to its worker-records.py status call" || no "busy-ms forwarded" "$(cat "$T/py.log")"
  { is RECORDS_UNREAD && [ "$CODE" -eq 12 ] && dsub "IDLE worker-execute-demo a1a1a1a1 done" "worker-records.py status gave BUSY" && dsub "(watch exit 0)" "$ARM"; } \
    && ok "status BUSY under a held lock gives RECORDS_UNREAD for an IDLE line and the re-arm block still prints" || no "records unread" "$(dump)"
  [ ! -e "$IN" ] && ok "lifecycle: RECORDS_UNREAD removes lead-next.in" || no "lifecycle: RECORDS_UNREAD" "lead-next.in left"
  inp "IDLE worker-execute-demo a1a1a1a1 done" "BOGUS line here"; ad watch 0 --busy-ms 300
  { is UNMATCHED && [ "$CODE" -eq 10 ]; } && ok "an unread IDLE line beside an unknown line gives UNMATCHED and exit 10" || no "unmatched over records unread" "$(dump)"
  touch "$CASE/release"; wait "$HOLD_PID"
else
  touch "$CASE/release"; wait "$HOLD_PID"
  no "records unread" "the lock holder never became ready"; no "lifecycle: RECORDS_UNREAD" "the lock holder never became ready"
  no "unmatched over records unread" "the lock holder never became ready"; no "busy-ms forwarded" "the lock holder never became ready"
fi

# The --task path.
case_; rec "$A" worker-execute-demo execute demo
taskf t1 0 "NEEDS worker-demo-x 0123abcd input" "IDLE worker-execute-demo a1a1a1a1 done"
h=$(sha "$TASKS/t1.output")
adv --source watch --task t1 --scratchpad "$SP"
{ is ADVISED && hasx "line: (watch exit 0)" && hasx "line: NEEDS worker-demo-x 0123abcd input" && hasx "line: IDLE worker-execute-demo a1a1a1a1 done"; } \
  && ok "--task: a task file of NEEDS and IDLE lines with exit 0 gives a block for each and the re-arm block" || no "task blocks" "$(dump)"
[ "$(sha "$TASKS/t1.output")" = "$h" ] && ok "--task: the task file's sha256 is unchanged after the call" || no "task sha" "changed"
[ "$(last)" = "lines 2 blocks 2" ] && ok "--task: the count line equals the task file's non-blank lines before the trailer" || no "task count" "$(dump)"
taskf t8 130
adv --source watch --task t8 --scratchpad "$SP"
{ is ADVISED && hasx "line: (no output at exit 130)" && dsub "(no output at exit 130)" "$ARM"; } && ok "--task: a watch a signal ended at exit 130 with no output gives the re-arm advice" || no "task exit 130" "$(dump)"
taskf t2 3 "error: x" "error: x again"
adv --source watch --task t2 --scratchpad "$SP"
{ is ADVISED && dsub "error: x" "re-arm once"; } && ok "--task: error lines with exit 3 give the exit 3 advice" || no "task exit 3" "$(dump)"
printf '[killed]\n' > "$TASKS/t3.output"
adv --source watch --task t3 --scratchpad "$SP"
{ is ADVISED && hasx "line: (watch killed)" && dsub "(watch killed)" "$ARM"; } && ok "--task: a [killed] trailer gives the (watch killed) block" || no "task killed" "$(dump)"
task_usage() { # $1 case name, then the call's arguments
  local name=$1; shift
  adv "$@"
  { is USAGE && [[ $STATUS == *lead-next.in* ]]; } && ok "--task: $name gives USAGE that names lead-next.in" || no "--task: $name" "$(dump)"
}
printf 'IDLE worker-execute-demo a1a1a1a1 done\n' > "$TASKS/t4.output"
task_usage "a task file with no trailer" --source watch --task t4 --scratchpad "$SP"
task_usage "a missing task file" --source watch --task t99 --scratchpad "$SP"
ln -s "$TASKS/t1.output" "$TASKS/t5.output"
task_usage "a symlinked task file" --source watch --task t5 --scratchpad "$SP"
{ python3 -I -c 'print("GONE worker-demo-x 0123abcd\n" * 3000)'; printf '\n[exited with code 0]\n'; } > "$TASKS/t6.output"
task_usage "a task file over 65536 bytes" --source watch --task t6 --scratchpad "$SP"
task_usage "a bad task id" --source watch --task ../x --scratchpad "$SP"
task_usage "--task with --source spawn" --source spawn --task t1 --scratchpad "$SP"
task_usage "--task with --exit 0 against a trailer of 3" --source watch --task t2 --exit 0 --scratchpad "$SP"
inp "BOGUSWORD from an earlier event"
adv --source watch --task t1 --scratchpad "$SP"
{ ! has "BOGUSWORD" && [ ! -e "$IN" ]; } && ok "--task: a lead-next.in present during the call is not read and is gone afterwards" || no "task ignores input" "$(dump)"

# Unmatched and empty input.
case_
inp "FROBNICATE worker-x"; ad spawn 0
{ is UNMATCHED && [[ $(do_of "FROBNICATE worker-x") == nothing* ]]; } && ok "an unknown word gives an unmatched block whose do: is nothing" || no "unknown word" "$(dump)"
inp "NOBG"; ad spawn 13
{ is UNMATCHED && [[ $STATUS == *", 1 unmatched" ]]; } && ok "a known word at the wrong exit gives an unmatched block" || no "wrong exit" "$(dump)"
: > "$IN"; ad spawn 3
{ is ADVISED && dsub "(no output at exit 3)" "why the start failed"; } && ok "an empty input at spawn exit 3 gives the error advice" || no "empty spawn 3" "$(dump)"

# NO_EVENT.
noevent_ok() {
  local i w
  i=$(idx "$STATUS" "worker-watch.sh wait"); w=$(idx "$STATUS" "lead-next.in")
  { is NO_EVENT && [ "$CODE" -eq 13 ] && [ "$i" -ge 0 ] && [ "$i" -lt "$w" ] && [ "$(printf '%s\n' "$OUT" | grep -c .)" -eq 1 ]; } \
    && ok "NO_EVENT: $1 gives exit 13 and one line naming worker-watch.sh wait before lead-next.in" || no "NO_EVENT: $1" "$(dump)"
}
: > "$IN"; ad watch 0; noevent_ok "an empty lead-next.in at watch exit 0"
inp "warning: $SP/worker-watch.cursor cannot be written, so each round reads up to 32 MiB of every worker transcript"; ad watch 0; noevent_ok "a lead-next.in of only a warning line"
taskf t7 0 "warning: one" "warning: two"; adv --source watch --task t7 --scratchpad "$SP"; noevent_ok "a task file of only warning lines"
case_; rec "$A" worker-execute-demo execute demo
inp "IDLE worker-execute-demo a1a1a1a1 done"; ad watch 0
! is NO_EVENT && ok "NO_EVENT: a watch exit 0 input with one IDLE line is advised" || no "NO_EVENT: idle" "$(dump)"

# The count line.
case_
inp "STATUS 1 live 0 unread" "worker: worker-execute-demo	a1a1a1a1	execute	demo	idle	-	none	$T" "pending: 0" "linked: 2b2b2b2b" "outside: 0 (entries 0, unrecorded rows 0)"
ad status 0
firsts=$(printf '%s\n' "$OUT" | sed -n 's/^line: \([^ ]*\).*/\1/p' | tr '\n' ' ')
{ [ "$(last)" = "lines 5 blocks 5" ] && [ "$firsts" = "STATUS worker: pending: linked: outside: " ]; } && ok "count: a status input of five lines gives lines 5 blocks 5 and five line: lines in input order" || no "count five" "$firsts | $(dump)"
inp "CWD $T" "STARTED a1a1a1a1 worker-execute-demo"; ad spawn 0
[ "$(last)" = "lines 2 blocks 2" ] && ok "count: a spawn input of CWD and STARTED gives lines 2 blocks 2" || no "count spawn" "$(dump)"
inp "CWD $T"; ad spawn 0
{ [ "$(last)" = "lines 1 blocks 1" ] && ! has "line: STARTED"; } && ok "count: the same input without its STARTED line gives lines 1 blocks 1 and no line: STARTED" || no "count dropped" "$(dump)"
inp "CWD $T" "CWD $T"; ad spawn 0
[ "$(last)" = "lines 2 blocks 1" ] && ok "count: two identical lines give lines 2 blocks 1" || no "count duplicate" "$(dump)"
inp "Exit code 15" "a worker of type execute writes repo files and $T/main is inside a main checkout or a bare repo, so start it in a linked worktree" "INMAIN $T/main"; ad spawn 15
{ is ADVISED && [ "$(last)" = "lines 2 blocks 2" ]; } && ok "count: an Exit code 15 wrapper, the INMAIN preamble and INMAIN give lines 2 blocks 2" || no "count wrapper" "$(dump)"
inp "worker: worker-execute-demo	a1a1a1a1	execute	demo	idle	-	none	$T" "pending: 0" "outside: 0 (entries 0, unrecorded rows 0)"; ad status 0
[ "$(nblock)" = "$(nline)" ] && ok "count: the first line's block count equals the number of line: lines" || no "count first line" "$(dump)"

# Input file lifecycle, one case per exit.
gone_ok() { [ ! -e "$IN" ] && ok "lifecycle: $1 removes lead-next.in" || no "lifecycle: $1" "lead-next.in left | $(dump)"; }
case_
inp "CWD $T"; ad spawn 0; is ADVISED && gone_ok ADVISED || no "lifecycle: ADVISED" "$(dump)"
inp "FROBNICATE"; ad spawn 0; is UNMATCHED && gone_ok UNMATCHED || no "lifecycle: UNMATCHED" "$(dump)"
inp "IDLE worker-execute-demo a1a1a1a1 done"; ad watch 0; is NO_RECORD && gone_ok NO_RECORD || no "lifecycle: NO_RECORD" "$(dump)"
: > "$IN"; ad watch 0; is NO_EVENT && gone_ok NO_EVENT || no "lifecycle: NO_EVENT" "$(dump)"
inp "Exit code 1" "error: x"; ad spawn 3
{ is USAGE && [[ $STATUS == *"$IN again with the Write tool"* ]]; } && ok "lifecycle: a USAGE that follows the removal names lead-next.in in its why" || no "lifecycle: wrapper why" "$(dump)"
gone_ok "a USAGE for a wrapper mismatch"
inp "CWD $T"; adv --source bogus --exit 0 --scratchpad "$SP"; is USAGE && gone_ok "a USAGE for a bad --source" || no "lifecycle: bad source" "$(dump)"
inp "CWD $T"; adv --source spawn --exit x --scratchpad "$SP"; is USAGE && gone_ok "a USAGE for a non-integer --exit" || no "lifecycle: bad exit" "$(dump)"
inp "CWD $T"; adv --source spawn --exit 0 --exit 0 --scratchpad "$SP"; is USAGE && gone_ok "a USAGE for a repeated --exit" || no "lifecycle: repeated exit" "$(dump)"
inp "CWD $T"
run env PATH="$T/gbin:$PATH" python3 -I -c 'import runpy, sys
sys.version_info = (3, 8, 0, "final", 0)
sys.argv = sys.argv[1:]
runpy.run_path(sys.argv[0], run_name="__main__")' "$LN" advise --source spawn --exit 0 --scratchpad "$SP" </dev/null 2>/dev/null
is ENV_OLD && gone_ok ENV_OLD || no "lifecycle: ENV_OLD" "$(dump)"

kept_ok() { # $1 case name
  { is USAGE && [[ $STATUS == *--scratchpad* ]] && [ -f "$IN" ]; } && ok "lifecycle: $1 gives USAGE naming --scratchpad and leaves lead-next.in" || no "lifecycle: $1" "$(dump)"
}
inp "CWD $T"; adv --source spawn --exit 0; kept_ok "a call with no --scratchpad"
adv --source spawn --exit 0 --scratchpad "$SP" --scratchpad "$SP"; kept_ok "a call with --scratchpad given twice"
CLAUDE_CODE_SESSION_ID=$OTHER adv --source spawn --exit 0 --scratchpad "$SP"; kept_ok "a call from another session id"
ad spawn 0
{ is ADVISED && hasx "line: CWD $T" && [ ! -e "$IN" ]; } && ok "lifecycle: a rerun with one correct --scratchpad and no new write reads lead-next.in and removes it" || no "lifecycle: rerun" "$(dump)"
ad spawn 0
{ is USAGE && [[ $STATUS == *lead-next.in* ]]; } && ok "lifecycle: a second advise with no new write gives USAGE naming lead-next.in" || no "lifecycle: second call" "$(dump)"
printf 'CWD x\n' > "$T/target.in"; ln -s "$T/target.in" "$IN"; ad spawn 0
{ is USAGE && [ -L "$IN" ] && [ -f "$T/target.in" ]; } && ok "lifecycle: a symlink named lead-next.in gives USAGE and the symlink and its target remain" || no "lifecycle: symlink" "$(dump)"
rm -f "$IN"; mkdir "$IN"; ad spawn 0
{ is USAGE && [ -d "$IN" ]; } && ok "lifecycle: a folder named lead-next.in gives USAGE and remains" || no "lifecycle: folder" "$(dump)"
rmdir "$IN"

# Input file refusals.
case_
ad spawn 0; is USAGE && ok "refusal: a missing lead-next.in gives USAGE" || no "refusal: missing" "$(dump)"
printf 'CWD x\n' > "$T/target2.in"; ln -s "$T/target2.in" "$IN"; ad spawn 0; is USAGE && ok "refusal: a symlinked lead-next.in gives USAGE" || no "refusal: symlink" "$(dump)"
rm -f "$IN"; mkdir "$IN"; ad spawn 0; is USAGE && ok "refusal: a folder at lead-next.in gives USAGE" || no "refusal: folder" "$(dump)"
rmdir "$IN"
python3 -I -c 'print("CWD x\n" * 14000)' > "$IN"; ad spawn 0; is USAGE && ok "refusal: a lead-next.in over 65536 bytes gives USAGE" || no "refusal: big" "$(dump)"

# Transcription forms.
case_
same_do() { # $1 case name, $2 tab form, $3 space form, $4 source
  local a b
  inp "$2"; ad "$4" 0; a=$(do_of "$2")
  inp "$3"; ad "$4" 0; b=$(do_of "$3")
  { [ -n "$a" ] && [ "$a" = "$b" ]; } && ok "transcription: $1 with tabs and with spaces gives the same advice" || no "transcription: $1" "[$a] [$b]"
}
same_do "a worker: line" "worker: worker-execute-demo	a1a1a1a1	execute	demo	idle	-	none	$T/a b" "worker: worker-execute-demo a1a1a1a1 execute demo idle - none $T/a b" status
same_do "an outside-entry: line" "outside-entry: worker-execute-demo	a1a1a1a1	2b2b2b2b	lead gone	$A" "outside-entry: worker-execute-demo a1a1a1a1 2b2b2b2b lead gone $A" status
same_do "an unrecorded: line" "unrecorded: worker-x	a1a1a1a1	$T/a b	$A	-" "unrecorded: worker-x a1a1a1a1 $T/a b $A -" status
inp "unrecorded: worker-x a1a1a1a1 $T/a b $A pending"; ad status 0
[ "$(do_of "unrecorded: worker-x a1a1a1a1 $T/a b $A pending")" = "nothing, context" ] && ok "transcription: an unrecorded: line whose cwd holds a space keeps its pending mark" || no "transcription: cwd space" "$(dump)"
inp "Exit code 3" "error: boom"; ad spawn 3
{ is ADVISED && ! has "line: Exit code 3" && [ "$(last)" = "lines 1 blocks 1" ]; } && ok "transcription: a first line Exit code 3 at --exit 3 is dropped" || no "transcription: wrapper" "$(dump)"
inp "Exit code 1" "error: boom"; ad spawn 3
is USAGE && ok "transcription: a first line Exit code 1 at --exit 3 gives USAGE" || no "transcription: wrapper mismatch" "$(dump)"

# Line forms.
printf 'CWD %s\r\nSTARTED a1a1a1a1 worker-execute-demo\r\n' "$T" > "$IN"; ad spawn 0
{ is ADVISED && hasx "line: CWD $T" && [ "$(last)" = "lines 2 blocks 2" ]; } && ok "lines: CRLF line ends are dropped" || no "lines: CRLF" "$(dump)"
printf 'CWD %s\n\n   \nSTARTED a1a1a1a1 worker-execute-demo\n\n' "$T" > "$IN"; ad spawn 0
[ "$(last)" = "lines 2 blocks 2" ] && ok "lines: blank lines are skipped" || no "lines: blank" "$(dump)"
inp "UNKNOWN 0123abcd" "UNKNOWN 0123abcd"; ad remove 12
[ "$(nline)" -eq 1 ] && ok "lines: duplicate lines give one block" || no "lines: duplicate" "$(dump)"
q="REFUSED worker-execute-demo 0123abcd it's \"locked\" by 'x'"
inp "$q"; ad remove 11
hasx "line: $q" && ok "lines: a REFUSED line holding a single and a double quote is echoed verbatim" || no "lines: quotes" "$(dump)"
long="CWD $(printf 'x%.0s' $(seq 1 396))"
inp "$long"; ad spawn 0
hasx "line: ${long:0:300}" && ok "lines: a 400-character line is cut to 300 when echoed" || no "lines: long" "$(printf '%s' "$OUT" | head -2 | cut -c1-80)"

# A scratchpad path holding a single quote.
QSP="$T/it's/$L/scratchpad"; mkdir -p "$QSP"
printf 'STARTED a1a1a1a1 worker-execute-demo\n' > "$QSP/lead-next.in"
adv --source spawn --exit 0 --scratchpad "$QSP"
cmd=$(do_of "STARTED a1a1a1a1 worker-execute-demo" | sed -n 's/^[^`]*`\([^`]*\)`.*/\1/p')
old="$S/worker-watch.sh"; new="$T/stubwatch.sh"; cmd=${cmd/"$old"/$new}
rm -f "$T/watch.arg"; bash -c "$cmd" </dev/null >/dev/null 2>&1
[ "$(cat "$T/watch.arg" 2>/dev/null)" = "$QSP" ] && ok "a scratchpad path holding a single quote reaches the printed watch command intact" || no "quoted scratchpad" "[$cmd] [$(cat "$T/watch.arg" 2>/dev/null)]"

# Argument refusals.
case_
inp "CWD x"; adv --source bogus --exit 0 --scratchpad "$SP"; is USAGE && ok "args: a bad --source gives USAGE" || no "args: source" "$(dump)"
inp "CWD x"; adv --source spawn --exit 1.5 --scratchpad "$SP"; is USAGE && ok "args: a non-integer --exit gives USAGE" || no "args: exit" "$(dump)"
inp "CWD x"; adv --source spawn --scratchpad "$SP"; is USAGE && ok "args: no --exit without --task gives USAGE" || no "args: no exit" "$(dump)"
inp "CWD x"; ad spawn 0 --busy-ms abc; { is USAGE && [[ $STATUS == *"--busy-ms abc is not a whole number"* ]]; } && ok "args: a non-integer --busy-ms gives USAGE" || no "args: busy-ms" "$(dump)"
inp "CWD x"; ad spawn 0 --busy-ms 0; is USAGE && ok "args: --busy-ms 0 gives USAGE" || no "args: busy-ms 0" "$(dump)"
inp "CWD x"; ad spawn 0 --busy-ms 60000; is USAGE && ok "args: a --busy-ms at the 60 s status timeout gives USAGE" || no "args: busy-ms 60000" "$(dump)"
mkdir -p "$T/$L/notpad"; inp "CWD x"; adv --source spawn --exit 0 --scratchpad "$T/$L/notpad"; is USAGE && ok "args: a scratchpad not named scratchpad gives USAGE" || no "args: notpad" "$(dump)"
CLAUDE_CODE_SESSION_ID=$OTHER adv --source spawn --exit 0 --scratchpad "$SP"; is USAGE && ok "args: a CLAUDE_CODE_SESSION_ID that differs from the scratchpad's parent gives USAGE" || no "args: session" "$(dump)"
rm -f "$IN"

# No state file.
case_
inp "STARTED a1a1a1a1 worker-execute-demo"; ad spawn 0
is ADVISED && dsub "STARTED a1a1a1a1 worker-execute-demo" "$ARM" && ok "no state file: STARTED gives the arm command" || no "no state: started" "$(dump)"
inp "IDLE worker-execute-demo a1a1a1a1 done"; ad watch 0
is NO_RECORD && ok "no state file: IDLE gives NO_RECORD" || no "no state: idle" "$(dump)"
inp NONE; ad watch 11
is ADVISED && ok "no state file: NONE gives ADVISED" || no "no state: none" "$(dump)"
[ ! -e "$TOOLKIT_STATE_DIR/state.db" ] && ok "no state file: no state file is created" || no "no state: created" "state.db exists"

# Several repos.
case_; mkdir -p "$T/sr"
if several_repos_fixture "$T/sr"; then
  rec "$E" worker-execute-example-feature execute example-feature "$SR_WT1"
  rec "$F" worker-ship-example-feature ship example-feature "$SR_WT2"
  inp "IDLE worker-execute-example-feature e5e5e5e5 done" "IDLE worker-ship-example-feature f6f6f6f6 done"; ad watch 0
  d1=$(do_of "IDLE worker-execute-example-feature e5e5e5e5 done"); d2=$(do_of "IDLE worker-ship-example-feature f6f6f6f6 done")
  { is ADVISED && [[ $d1 == *"--id e5e5e5e5\`"* ]] && [[ $d1 == *"continue message"* ]] && [[ $d1 != *"run the ship flow"* ]] \
    && [[ $d2 == *"--id f6f6f6f6\`"* ]] && [[ $d2 == *"run the ship flow"* ]]; } \
    && ok "several repos: an IDLE line for each of two workers of one plan in two repos names that worker's own type advice and short id" || no "several repos" "$(dump)"
else
  no "several repos" "the fixture could not be built"
fi

# Never acts.
case_
{ [ -s "$T/claude.log" ] && [ -z "$(grep -vxF 'agents --json --all' "$T/claude.log")" ]; } && ok "never acts: the stub claude log holds only agents calls across every lead-next call" || no "never acts: claude" "$(sort -u "$T/claude.log" | head -5)"
[ ! -s "$T/git.log" ] && ok "never acts: no lead-next call ran git" || no "never acts: git" "$(head -3 "$T/git.log")"
! grep -qF 'record --lead' "$ALL" && ok "no output line in any case names record --lead" || no "record --lead" "$(grep -F 'record --lead' "$ALL" | head -2)"

run python3 -I "$LN" --outcomes advise
[ "$OUT" = "advise ADVISED 0
advise USAGE 2
advise ENV 3
advise UNMATCHED 10
advise NO_RECORD 11
advise RECORDS_UNREAD 12
advise NO_EVENT 13
advise ENV_OLD 18" ] && ok "--outcomes advise lists the eight codes" || no "outcomes" "$OUT"

fi

# Offer cases: a vault config under the temporary HOME and fixture notes under its notes root.
NROOT="$T/vault/AI"
mkdir -p "$HOME/.claude" "$NROOT"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
# onote <plan> <ticket> [frontmatter plan key] [repos block]: a fixture plan note under the notes root, its path in NOTE.
onote() {
  NOTE="$NROOT/$1/plan - $1.md"; mkdir -p "${NOTE%/*}"
  printf -- '---\ntype: plan\nplan: %s\nstatus: planning\nticket: %s\nrepos:%s\n---\n\n## Objective\nx\n' "${3:-$1}" "$2" "${4:-}" > "$NOTE"
}
off() { run env PATH="$T/gbin:$PATH" python3 -I "$LN" offer "$@" </dev/null 2>"$T/err"; }
offp() { local n=$1 c=$2; shift 2; off --route plan-guide --note "$NOTE" --plan "$n" --check "$c" --own-name "$@"; }
RENAME='Optional: run `/rename lead-<name>`, with a name for the whole job this session leads, so session lists show this session as the lead. Skipping it changes nothing.'
# wform <key>: the worker form with the key filled.
wform() {
  printf '%s\n' "The plan note is scaffolded. Start worker-plan-$1 to plan it?" \
    "- \`start the worker\` or \`yes\`: starts worker-plan-$1 in the background to run the plan flow on the note with the crawl's evidence, and to stop for your approval here (recommended). I tell you here when it needs you or finishes." \
    '- `no`: the plan note stays scaffolded and nothing starts. Say `start the worker` when you are ready.'
}
TWO='The plan note is scaffolded. Run the plan flow on it now?
- `run the plan flow` or `yes`: plans the note in this session with the plan-builder workflow and stops for your approval (recommended).
- `plan by hand` or `no`: planning continues in this session under plan-guide.'
NONAME='This session has no name I can read, so I cannot start a worker under it yet. Run `/rename lead-<name>`, with a name for the whole job this session leads, or tell me this session'"'"'s name when `/rename` is not available.'
odump() { printf '%s (exit %s) | %s' "$STATUS" "$CODE" "$(printf '%s' "$OUT" | tr '\n' '|' | cut -c1-400)"; }

if suite_case offer; then
case_; : > "$T/git.log"
onote demo-offer ABC-12; offp demo-offer READY lead-x
{ is OFFER && [ "$OUT" = "OFFER worker key abc-12
$(wform abc-12)" ]; } && ok "offer: READY with a lead- name and ticket ABC-12 prints the worker form for abc-12 with no rename line" || no "offer: ready" "$(odump)"
offp demo-offer READY worker-x
[ "$OUT" = "OFFER worker key abc-12
$RENAME

$(wform abc-12)" ] && ok "offer: an own name that does not start lead- puts the rename line above the worker form" || no "offer: rename" "$(odump)"
offp demo-offer NOBG lead-x
{ is OFFER && [ "$OUT" = "OFFER two-option
$TWO" ]; } && ok "offer: NOBG prints the two-option form" || no "offer: nobg" "$(odump)"
offp demo-offer READY -
{ is OFFER && [ "$OUT" = "OFFER no-own-name
$NONAME" ]; } && ok "offer: own name - with READY prints only the no-own-name form" || no "offer: no name" "$(odump)"
onote demo-blank ""; offp demo-blank READY lead-x
[ "$STATUS" = "OFFER worker key demo-blank" ] && ok "offer: a blank ticket keys the worker by the plan value" || no "offer: blank ticket" "$(odump)"
onote demo-issue issue-48; offp demo-issue READY lead-x
[ "$STATUS" = "OFFER worker key issue-48" ] && ok "offer: ticket issue-48 keys the worker as issue-48" || no "offer: issue" "$(odump)"
off --route wayfinder --own-name lead-x
{ is OFFER && [ "$OUT" = "OFFER none" ]; } && ok "offer: wayfinder with a lead- name prints OFFER none and no line" || no "offer: wayfinder none" "$(odump)"
off --route wayfinder --own-name -
[ "$OUT" = "OFFER rename
$RENAME" ] && ok "offer: wayfinder with no own name prints the rename line" || no "offer: wayfinder rename" "$(odump)"
off --route wayfinder --own-name "bob's"
[ "$OUT" = "OFFER rename
$RENAME" ] && ok "offer: wayfinder with a single quote in the own name prints the rename line" || no "offer: wayfinder quote" "$(odump)"
off --route wayfinder --own-name lead-x --plan demo-offer
is USAGE && ok "offer: wayfinder with --plan prints USAGE" || no "offer: wayfinder usage" "$(odump)"
onote demo-offer ABC-12; offp demo-offer NOBG worker-x
[ "$OUT" = "OFFER two-option
$RENAME

$TWO" ] && ok "offer: NOBG with an own name that does not start lead- puts the rename line above the two-option form" || no "offer: nobg rename" "$(odump)"
offp demo-offer NOBG "bob's"
is OFFER && ok "offer: NOBG with a single quote in the own name prints the two-option form" || no "offer: nobg quote" "$(odump)"
off --route plan-guide --note "$NOTE" --plan demo-offer --own-name lead-x
is USAGE && ok "offer: plan-guide with no --check prints USAGE" || no "offer: plan-guide usage" "$(odump)"
offp demo-offer READY "lead-it's"
is REFUSED_VALUE && ok "offer: a single quote in the own name prints REFUSED_VALUE" || no "offer: quote" "$(odump)"
NOTE="$NROOT/gone/plan - gone.md"; offp gone READY lead-x
is NOTE_UNREADABLE && ok "offer: a missing note prints NOTE_UNREADABLE" || no "offer: missing" "$(odump)"
mkdir -p "$T/elsewhere"; NOTE="$T/elsewhere/plan - demo-out.md"; printf -- '---\nplan: demo-out\n---\n' > "$NOTE"; offp demo-out READY lead-x
is REFUSED_VALUE && ok "offer: a note outside the notes root prints REFUSED_VALUE" || no "offer: outside" "$(odump)"
onote demo-key ABC-12 other-plan; offp demo-key READY lead-x
is REFUSED_NOTE && ok "offer: a note whose plan key differs prints REFUSED_NOTE" || no "offer: plan key" "$(odump)"
printf 'kept\n' > "$IN"; onote demo-offer ABC-12; offp demo-offer READY lead-x
[ "$(cat "$IN" 2>/dev/null)" = kept ] && ok "offer: an existing lead-next.in survives an offer call" || no "offer: input file" "lead-next.in gone or changed"
rm -f "$IN"
[ ! -s "$T/git.log" ] && ok "offer: no offer call ran git" || no "offer: git" "$(head -3 "$T/git.log")"
run python3 -I "$LN" --outcomes offer
[ "$OUT" = "offer OFFER 0
offer USAGE 2
offer ENV 3
offer ENV_OLD 18
offer NOTE_UNREADABLE 19
offer REFUSED_VALUE 20
offer REFUSED_NOTE 21" ] && ok "--outcomes offer lists the seven offer codes" || no "outcomes offer" "$OUT"
fi

if suite_case several-offer; then
case_
onote demo-several ABC-12 "" $'\n  - repo: one\n    branch: b1\n  - repo: two\n    branch: b2'; offp demo-several READY lead-x
[ "$OUT" = "OFFER worker key abc-12
$(wform abc-12)" ] && ok "several repos: a several-repos note prints the same worker form" || no "several offer" "$(odump)"
fi

suite_end
