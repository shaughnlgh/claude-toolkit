#!/usr/bin/env bash
# Behavior suite for note-record.py. Every case runs the script for real on a fixture plan note under a scratch vault root folder,
# with HOME, CLAUDE_CONFIG_DIR and TOOLKIT_STATE_DIR in temporary folders and facts written through state.py.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
NR="$TOOLKIT/scripts/note-record.py"
STATE="$TOOLKIT/scripts/state.py"
RF="$TOOLKIT/scripts/run-files.py"
VP="$TOOLKIT/scripts/validate-plan.py"
FXN="$TOOLKIT/scripts/tests/validate-plan/fixtures/2026-01-01-example-feature/plan - example-feature.md"
TEST_KINDS="$TOOLKIT/scripts/tests/state/test-kinds.json"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
SUITE_SCRIPT="$NR"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID TOOLKIT_TEST_SEAMS TOOLKIT_STATE_TEST_KINDS TOOLKIT_STATE_TEST_STAMP TOOLKIT_NOTE_RECORD_TEST_BETWEEN TOOLKIT_NOTE_RECORD_TEST_HELD TOOLKIT_NOTE_RECORD_TEST_WAIT TZ
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/unused-state"
ROOT="$T/vault/AI"
mkdir -p "$HOME/.claude" "$CLAUDE_CONFIG_DIR" "$ROOT" "$T/projects"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
SEEN="$T/seen"
: > "$SEEN"

P=example-feature
SHA_A=aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa
SHA_B=bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb
UA=a1a1a1a1-0000-4000-8000-000000000001
UB=b2b2b2b2-0000-4000-8000-000000000002
UL=c3c3c3c3-0000-4000-8000-000000000003
D=2026-06-15
MARK="$(python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("vp", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
print(m.STATUS_HASH_LINE.split(" ")[1])' "$VP")"
N=0 C="" NOTE="" SID=s-1

# mk [status] [sessions lines]: a fresh case folder under the root folder, its own state folder, and the fixture note with that status
# and those sessions entries.
mk() {
  N=$((N + 1)); C="$ROOT/c$N"; SID=s-1
  mkdir -p "$C"
  export TOOLKIT_STATE_DIR="$T/state$N"
  NOTE="$C/plan - $P.md"
  sed -e "s/^status: planning\$/status: ${1:-approved}/" -e 's/^approved:$/approved: 2026-01-01/' "$FXN" \
    | E="${2:-}" awk '{ print } /^sessions:$/ && ENVIRON["E"] != "" { print ENVIRON["E"] }' > "$NOTE"
}
# ent <date> <summary> <id or empty> <name or empty>: one sessions entry as a flow writes it.
ent() {
  printf '  - date: %s\n    summary: "%s"\n    id:%s' "$1" "$2" "${3:+ $3}"
  [ -z "$4" ] || printf '\n    name: "%s"' "$4"
}
# edit <sed script>: a hand Edit of the note.
edit() { sed "$1" "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# add_entry <entry lines>: a hand Edit that appends one sessions entry.
add_entry() { E="$1" awk '/^tags:/ { print ENVIRON["E"] } { print }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# before_changes <lines>: a hand Edit that puts the lines right before the Plan Changes During Execution heading.
before_changes() { E="$1" awk '/^## Plan Changes During Execution$/ { print ENVIRON["E"] } { print }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# after_changes <line>: a hand Edit that puts the line right after the Plan Changes During Execution heading.
after_changes() { E="$1" awk '{ print } /^## Plan Changes During Execution$/ { print ENVIRON["E"] }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# nr <subcommand> [args]: runs note-record.py and records "<subcommand> <outcome code>" in SEEN.
nr() { run python3 -I "$NR" "$@"; printf '%s %s\n' "$1" "${STATUS%% *}" >> "$SEEN"; }
# rec <summary> [args]: record on the case note as session SID.
rec() { local s=$1; shift; nr record --note "$NOTE" --plan "$P" --summary "$s" --session "$SID" "$@"; }
outcome() { nr outcome --note "$NOTE" --plan "$P"; }
print_() { nr print --note "$NOTE" --plan "$P"; }
in_dir() { (cd "$1" && shift && "$@"); }
# lf: a fresh scratchpad for the case, with LF the record lines file the outcome record rule names in it.
lf() { SP="$T/sp$N"; mkdir -p "$SP"; LF="$SP/record-lines-$P.md"; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }
starts() { case "$2" in "$3"*) ok "$1" ;; *) no "$1" "[$2] does not start with [$3]" ;; esac; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
st() { python3 -I "$STATE" "$@" >/dev/null; }
fo() { st put --writer script --plan "$P" --kind flow-outcome --value "{\"code\":\"$1\"}"; }
# fo_at <UTC time> <code>: a flow-outcome put through state.py's own main in process, with its clock fixed at the given time.
fo_at() {
  python3 -I - "$STATE" "$1" "$P" "$2" <<'PY2' >/dev/null
import importlib.util, sys
s = importlib.util.spec_from_file_location("st", sys.argv[1]); st = importlib.util.module_from_spec(s); s.loader.exec_module(st)
st.now_ts = lambda: sys.argv[2]
st.main(["put", "--writer", "script", "--plan", sys.argv[3], "--kind", "flow-outcome", "--value", '{"code":"%s"}' % sys.argv[4]])
PY2
}
facts_n() { python3 -I "$STATE" get --plan "$P" --kind flow-outcome --history | sed 1d | grep -c .; }
fact_value() { python3 -I "$STATE" get --plan "$P" --kind flow-outcome | sed -n 2p | cut -f9; }
# fact_day: the local date, under the caller's TZ, of the latest flow-outcome fact's own at.
fact_day() {
  python3 -I -c 'import calendar, sys, time
print(time.strftime("%Y-%m-%d", time.localtime(calendar.timegm(time.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ")))))' \
    "$(python3 -I "$STATE" get --plan "$P" --kind flow-outcome | sed -n 2p | cut -f2)"
}
# wr <family> <run id> [session uuid] [script]: a workflow-run fact as run-files.py record writes it at a launch, from that session's scratchpad.
wr() {
  local u="${3:-$UA}" out
  mkdir -p "$T/$u/scratchpad"
  out="$(CLAUDE_CODE_SESSION_ID="$u" python3 -I "$RF" record --family "$1" --plan "$P" --scratchpad "$T/$u/scratchpad" --run-id "$2" \
    --script "${4:-toolkit:execute-runner}")"
  starts "setup: run-files.py record writes the $1 $2 fact" "$out" RECORDED
}
sc() { st put --writer script --plan "$P" --kind ship-commit --repo "$1" --value "{\"name\":\"main\",\"sha\":\"$2\"}"; }
heads() { grep -c '^## Run status$' "$NOTE"; }
vp() { python3 -I "$VP" "$NOTE" 2>&1; }
changes() { awk '/^## Plan Changes During Execution$/ { f = 1; next } f && /^## / { exit } f' "$NOTE"; }
# blk: the printed lines between the block's opening marker and its hash marker.
blk() {
  python3 -I - "$VP" "$NOTE" <<'PY'
import importlib.util, sys
s = importlib.util.spec_from_file_location("vp", sys.argv[1]); vp = importlib.util.module_from_spec(s); s.loader.exec_module(vp)
lines = open(sys.argv[2], encoding="utf-8").read().split("\n")
o = lines.index(vp.STATUS_OPEN)
h = next(i for i in range(o + 1, len(lines)) if vp.STATUS_HASH_RE.match(lines[i]))
print("\n".join(lines[o + 1:h]))
PY
}
# sessions: one "<id>|<name>|<summary>" line per sessions entry, as the validator's own parser reads them.
sessions() {
  python3 -I - "$VP" "$NOTE" <<'PY'
import importlib.util, re, sys
s = importlib.util.spec_from_file_location("vp", sys.argv[1]); vp = importlib.util.module_from_spec(s); s.loader.exec_module(vp)
text = open(sys.argv[2], encoding="utf-8").read()
fm = vp.parse_frontmatter(re.match(r"---\n(.*?)\n---\n", text, re.S).group(1).split("\n"))
for e in fm.get("sessions") or []:
    print("%s|%s|%s" % (e.get("id", ""), e.get("name", ""), e.get("summary", "")))
PY
}

if suite_case main; then

# record on a released-shape note
mk approved
[ ! -e "$TOOLKIT_STATE_DIR" ] && ok "setup: the case's state folder does not exist before record" || no "setup: state folder exists" "$TOOLKIT_STATE_DIR"
rec 'execute-flow run started'
code_ok "record: an approved released-shape note with no block prints RECORDED" RECORDED
check "record: the block sits right before Plan Changes During Execution" "$(grep '^## ' "$NOTE" | grep -A1 -x '## Run status' | tr '\n' '|')" \
  "## Run status|## Plan Changes During Execution|"
out="$(vp)"
has "record: validate-plan prints OK on the recorded note" "$out" "OK:"
lacks "record: validate-plan prints no FINDING on the recorded note" "$out" "FINDING"
[ -f "$TOOLKIT_STATE_DIR/state.db" ] && ok "record: a fresh state folder is created by record" || no "record: fresh state folder" "no $TOOLKIT_STATE_DIR/state.db"
check "record: the block's first line says where the plan stands" "$(blk)" "An execute run started on $(fact_day)."

# print
mk; before="$(sha "$NOTE")"
print_
code_ok "print: an empty state folder prints NO_FACTS" NO_FACTS
check "print: NO_FACTS leaves the note's sha256 unchanged" "$(sha "$NOTE")" "$before"
[ ! -e "$TOOLKIT_STATE_DIR/state.db" ] && ok "print: NO_FACTS creates no state file" || no "print: NO_FACTS state file" "created $TOOLKIT_STATE_DIR/state.db"
mk; mkdir -p "$TOOLKIT_STATE_DIR"; printf 'not a database at all, only text\n' > "$TOOLKIT_STATE_DIR/state.db"; before="$(sha "$NOTE")"
print_
code_ok "print: a state file that is not a SQLite database prints STATE_UNREADABLE" STATE_UNREADABLE
outcome
code_ok "outcome: a state file that is not a SQLite database prints STATE_UNREADABLE" STATE_UNREADABLE
check "print and outcome: an unreadable state file leaves the note untouched" "$(sha "$NOTE")" "$before"
mk; fo execute-started; before="$(sha "$NOTE")"
python3 -I -c 'import sqlite3, sys; c = sqlite3.connect(sys.argv[1]); c.execute("PRAGMA user_version=99"); c.commit()' "$TOOLKIT_STATE_DIR/state.db"
rec 'execute-flow finished: done'
code_ok "record: a state file of a newer layout, whose put state.py refuses, prints STATE_REFUSED" STATE_REFUSED
check "record: STATE_REFUSED leaves the note untouched and adds no fact" "$(sha "$NOTE") $(facts_n)" "$before 1"
mk; rec 'execute-flow run started'
edit 's/^An execute run started on/An execute run ended on/'
has "hand edit: validate-plan prints a FINDING for an edited block" "$(vp)" "FINDING:"
print_
code_ok "hand edit: print after a hand edit prints PRINTED" PRINTED
lacks "hand edit: print restores the hash, so validate-plan prints no FINDING" "$(vp)" "FINDING"
check "hand edit: print restores the printed line" "$(blk)" "An execute run started on $(fact_day)."

# refused values
for s in 'execute-flow finished: a "quoted" word' 'execute-flow finished: a \ backslash' '' 'built the slice by hand' "execute-flow finished: it's done"; do
  mk; before="$(sha "$NOTE")"
  rec "$s"
  code_ok "refused summary: [$s] prints REFUSED_VALUE" REFUSED_VALUE
  check "refused summary: [$s] leaves the note untouched" "$(sha "$NOTE")" "$before"
  check "refused summary: [$s] writes no fact" "$(facts_n)" 0
done
mk; before="$(sha "$NOTE")"
rec 'execute-flow run started' --name "worker-o'neil"
code_ok "refused name: a --name holding a single quote prints REFUSED_VALUE" REFUSED_VALUE
check "refused name: the note is untouched and no fact is written" "$(sha "$NOTE") $(facts_n)" "$before 0"
rec 'execute-flow run started'
code_ok "refused name: the same call without --name prints RECORDED" RECORDED

# refused notes
mk; before_changes $'## Run status\n\n## Run status\n\nmy own words\n'; before="$(sha "$NOTE")"
rec 'execute-flow run started'
code_ok "refused note: a second Run status heading over a person's text prints REFUSED_NOTE" REFUSED_NOTE
check "refused note: the second heading over a person's text leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n)" "$before 0"
mk; before_changes $'## Run status\n\n## Run status\n'
rec 'execute-flow run started'
code_ok "empty second heading: a second Run status heading with no text prints RECORDED" RECORDED
check "empty second heading: the note holds one Run status heading" "$(heads)" 1
mk; edit '/^## Plan Changes During Execution$/d'
rec 'execute-flow run started'
code_ok "refused note: a note with no Plan Changes heading prints REFUSED_NOTE" REFUSED_NOTE
check "refused note: no Plan Changes heading writes no fact" "$(facts_n)" 0
mk; edit 's/^plan: example-feature$/plan: other-plan/'
rec 'execute-flow run started'
code_ok "refused note: a plan key that differs from --plan prints REFUSED_NOTE" REFUSED_NOTE
check "refused note: a plan key mismatch writes no fact" "$(facts_n)" 0
mk approved "$(ent 2026-01-01 'lead: one' s-1 lead-a)"$'\n'"$(ent 2026-01-01 'lead: two' s-1 lead-b)"
rec 'execute-flow run started'
code_ok "refused note: two entries with the caller's session id print REFUSED_NOTE" REFUSED_NOTE
check "refused note: a duplicate session id writes no fact" "$(facts_n)" 0
mk approved "$(ent 2026-01-01 'worker-execute-a: in progress' '' worker-execute-a)"$'\n'"$(ent 2026-01-01 'worker-execute-a: in progress' '' worker-execute-a)"
SID=s-9; rec 'execute-flow run started' --name worker-execute-a
code_ok "refused note: two blank-id entries with the caller's name print REFUSED_NOTE" REFUSED_NOTE
check "refused note: two blank-id entries with one name write no fact" "$(facts_n)" 0
mk; edit '/^updated:/d'
rec 'execute-flow run started'
code_ok "refused note: a note with no updated key prints REFUSED_NOTE" REFUSED_NOTE
check "refused note: a missing updated key writes no fact" "$(facts_n)" 0

# a pasted copy of the block
mk; rec 'execute-flow run started'
copy="$(awk '/^## Run status$/ { f = 1 } f && /^## Plan Changes/ { exit } f' "$NOTE")"
printf '\n%s\n' "$copy" >> "$NOTE"
ln="$(grep -n '^## Run status$' "$NOTE" | tail -n 1 | cut -d: -f1)"
rec 'execute-flow finished: done'
code_ok "pasted copy: record over a pasted copy of the block prints RECORDED" RECORDED
has "pasted copy: the status line names the removed section's line" "$STATUS" "removed a copied Run status section at line $ln"
check "pasted copy: the note holds one Run status heading" "$(heads)" 1
lacks "pasted copy: validate-plan prints no FINDING" "$(vp)" "FINDING"

# what the block shows
mk; st put --writer script --session s-m --plan "$P" --kind merge-permission-recorded --value '{"worker":"worker-ship-a","ceiling":"merge"}'
rec 'execute-flow run started'
check "block: a merge-permission-recorded fact prints no block line" "$(blk)" "An execute run started on $(fact_day)."
mk; R="$T/repos$N"; git init -q "$R/app" && git init -q "$R/web"; sc "$R/app" "$SHA_A"; sc "$R/web" "$SHA_B"
rec 'ship-flow stopped: at push'
check "block: a several-repos note groups repo facts under each repo's name" "$(blk | sed 1d)" \
  "$(printf -- '- app:\n  - Shipped commit: name main, sha aaaaaaaaaaaa\n- web:\n  - Shipped commit: name main, sha bbbbbbbbbbbb')"
mk; R="$T/repos$N"; git init -q "$R/one/app" && git init -q "$R/two/app"; sc "$R/one/app" "$SHA_A"; sc "$R/two/app" "$SHA_B"
rec 'ship-flow stopped: at push'
check "block: duplicate repo basenames are qualified by their parent folder" "$(blk | grep -v '^  ' | sed 1d | tr '\n' '|')" "- app (one):|- app (two):|"
mk
for s in "$SHA_A" "$SHA_B"; do CLAUDE_CODE_SESSION_ID=s-p st put --by-user --plan "$P" --kind reviewed-by-user --value "{\"shas\":[\"$s\"]}"; done
rec 'ship-flow stopped: at push'
check "block: a reviewed-by-user history of two facts prints one line with the union of their shas" \
  "$(blk | grep 'Commits the user reviewed')" "- Commits the user reviewed: shas aaaaaaaaaaaa, bbbbbbbbbbbb"
mk; R="$T/repos$N"; git init -q "$R/app" && git init -q "$R/web"; sc "$R/app" "$SHA_A"; sc "$R/web" "$SHA_B"
CLAUDE_CODE_SESSION_ID="$UB" st put --writer script --plan "$P" --kind run-ruling --value '{"run_id":"run-1","finding":"src/a.sh: gap","outcome":"intentional","reason":"by design"}'
CLAUDE_CODE_SESSION_ID="$UB" st put --by-user --plan "$P" --kind execute-cap-raised --value '{"reason":"the user raised it"}'
SID="$UA"; rec 'execute-flow run started' --name worker-execute-a
check "block shape: every line after the first starts with - or two spaces and -" "$(blk | sed 1d | grep -cvE '^(- |  - )')" 0
check "block shape: the first line is the first-line words" "$(blk | head -n 1)" "An execute run started on $(fact_day)."
check "block shape: the block holds no UUID" "$(blk | grep -ciE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')" 0
lacks "block shape: the block holds no session id" "$(blk)" "a1a1a1a1"
mk; TOOLKIT_STATE_TEST_KINDS="$TEST_KINDS" st put --writer script --plan "$P" --kind test-note-line --value '{"line_kind":"launch","text":"one line"}'
run env TOOLKIT_STATE_TEST_KINDS="$TEST_KINDS" python3 -I "$NR" print --note "$NOTE" --plan "$P"
code_ok "unlabeled kind: print with a test kind fact prints PRINTED" PRINTED
check "unlabeled kind: a kind with no label prints one line under its name" "$(blk | grep '^- test-note-line')" "- test-note-line: line_kind launch, text one line"

# note paths
mk; rm "$NOTE"
rec 'execute-flow run started'
code_ok "path: a missing note prints NOTE_UNREADABLE" NOTE_UNREADABLE
mk; mkdir -p "$T/outside"; cp "$NOTE" "$T/outside/"
nr record --note "$T/outside/plan - $P.md" --plan "$P" --summary 'execute-flow run started' --session s-1
code_ok "path: a note outside the vault prints REFUSED_VALUE" REFUSED_VALUE
mk; mkdir -p "$T/vault/Other"; cp "$NOTE" "$T/vault/Other/"; before="$(sha "$T/vault/Other/plan - $P.md")"
nr record --note "$T/vault/Other/plan - $P.md" --plan "$P" --summary 'execute-flow run started' --session s-1
code_ok "path: a note under vault_path but outside root_folder prints REFUSED_VALUE" REFUSED_VALUE
check "path: the note outside root_folder is untouched and no fact is written" "$(sha "$T/vault/Other/plan - $P.md") $(facts_n)" "$before 0"
mk; mkdir -p "$C/a/b"; mv "$NOTE" "$C/a/b/"; NOTE="$C/a/b/plan - $P.md"
rec 'execute-flow run started'
code_ok "path: a note in a nested folder under root_folder prints RECORDED" RECORDED
check "path: the nested note is written in its own folder and leaves no other file" "$(ls "$C/a/b" | tr '\n' '|') $(heads)" "plan - $P.md| 1"
mk
run in_dir "$T/projects" python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started' --session s-1
code_ok "cwd: record from a non-git folder prints RECORDED" RECORDED
run in_dir "$T/projects" python3 -I "$NR" outcome --note "$NOTE" --plan "$P"
code_ok "cwd: outcome from a non-git folder prints OUTCOME" OUTCOME

# sessions entries
mk approved "$(ent 2026-01-01 'worker-execute-a: in progress' '' worker-execute-a)"
rec 'execute-flow run started' --name worker-execute-a
check "entry: record claims the spawn placeholder entry" "$(sessions)" "s-1|worker-execute-a|execute-flow run started"
mk approved "$(ent 2026-01-01 'lead: plan approved' s-0 lead-a)"
rec 'execute-flow run started'
check "entry: record appends an entry for a new session" "$(sessions | tr '\n' '|')" "s-0|lead-a|lead: plan approved|s-1||execute-flow run started|"
check "entry: record sets the updated stamp" "$(grep '^updated:' "$NOTE")" "updated: $(fact_day)"
mk; edit 's/^sessions:$/sessions: []/'
rec 'execute-flow run started'
code_ok "entry: record on sessions: [] prints RECORDED" RECORDED
check "entry: sessions: [] becomes a list with the one entry" "$(sessions)" "s-1||execute-flow run started"
has "entry: the note with the new list validates" "$(vp)" "OK:"
mk approved "$(ent "$D" 'ship rulings read' s-ship ship-a)"
SID=s-ship; rec 'ship-flow finished: merged'
check "entry: a record replaces the ship rulings entry of the same id, leaving one entry" "$(sessions)" "s-ship|ship-a|ship-flow finished: merged"

# run ids
mk; wr execute run-7
rec 'execute-flow run started'
check "run id: run_id comes from the execute workflow-run fact" "$(fact_value)" '{"code":"execute-started","run_id":"run-7"}'
mk
rec 'execute-flow run started'
check "run id: no workflow-run fact gives no run_id" "$(fact_value)" '{"code":"execute-started"}'
mk; wr execute run-7; wr seat seat-3
rec 'seat-run started'
check "run id: a seat code takes the seat fact's run_id" "$(fact_value)" '{"code":"seat-started","run_id":"seat-3"}'
mk; wr execute run-7
rec 'seat-run started'
check "run id: a seat code never takes the execute fact's run_id" "$(fact_value)" '{"code":"seat-started"}'
mk; wr execute run-7; wr seat seat-3
rec 'ship-flow stopped: at push'
check "run id: a ship code takes no run_id" "$(fact_value)" '{"code":"ship-stopped"}'
mk; wr execute run-9 "$UB"; SID=s-fresh
rec 'execute-flow run started'
check "run id: a fact written under another session id still gives its run_id" "$(fact_value)" '{"code":"execute-started","run_id":"run-9"}'
mk; wr execute run-7
rec 'execute-flow finished: done'
check "run id: a finished outcome recorded after its own run's fact carries that run_id" "$(fact_value)" '{"code":"execute-finished","run_id":"run-7"}'
rec 'execute-flow stopped: by hand'
check "run id: a stop recorded after the run's finished outcome and before a new launch takes no run_id" "$(fact_value)" '{"code":"execute-stopped"}'
mk; wr execute run-7
rec 'execute-flow blocked: a finding'
check "run id: a blocked outcome carries its run's id" "$(fact_value)" '{"code":"execute-blocked","run_id":"run-7"}'
rec 'execute-flow stopped: by hand'
check "run id: a stop recorded while a blocked run is still open carries that run's id" "$(fact_value)" '{"code":"execute-stopped","run_id":"run-7"}'
mk
got="$(python3 -I - "$NR" "$P" "$UA" <<'PY3'
import importlib.util, json, os, sys
s = importlib.util.spec_from_file_location("nr", sys.argv[1]); nr = importlib.util.module_from_spec(s); s.loader.exec_module(nr)
nr.ST = nr.load("toolkit_state", "state.py")
nr.ST.now_ts = lambda: "2026-06-15T12:00:00Z"
os.environ["CLAUDE_CODE_SESSION_ID"] = sys.argv[3]
plan = sys.argv[2]
nr.ST.put([{"plan": plan, "kind": "flow-outcome", "value": {"code": "execute-finished", "run_id": "run-1"}}], "script", sys.argv[3], nr.ST.BUSY_MS)
nr.ST.put([{"plan": plan, "kind": "workflow-run", "value": {"family": "execute", "run_id": "run-2", "script": "toolkit:execute-runner"}}],
          "script", "", nr.ST.BUSY_MS)
outs = nr.ST.get({"plan": plan, "kind": "flow-outcome"}, True)[0]
runs = nr.ST.get({"plan": plan, "kind": "workflow-run"}, True)[0]
print(len({r["at"] for r in outs + runs}), len(outs) + len(runs))
PY3
)"
check "same second: the seeded finished outcome and the later run fact carry one equal at" "$got" "1 2"
rec 'execute-flow run started'
check "same second: the started outcome takes the run fact written after the finished outcome in the same second" "$(fact_value)" '{"code":"execute-started","run_id":"run-2"}'
mk; mkdir -p "$T/$UA/scratchpad"; cp "$TOOLKIT/workflows/execute-runner.js" "$T/$UA/scratchpad/execute-runner.js"; wr execute run-7 "$UA" "$T/$UA/scratchpad/execute-runner.js"
print_
code_ok "run status: a workflow-run fact with a scratchpad script path prints PRINTED" PRINTED
lacks "run status: the block holds no Workflow run line" "$(blk)" "Workflow run"
check "run status: no text of the note matches the session uuid form" "$(python3 -I - "$STATE" "$NOTE" <<'PY3'
import importlib.util, re, sys
s = importlib.util.spec_from_file_location("st", sys.argv[1]); st = importlib.util.module_from_spec(s); s.loader.exec_module(st)
print(len(re.compile(st.UUID_RE.pattern.replace("\\Z", ""), re.I).findall(open(sys.argv[2], encoding="utf-8").read())))
PY3
)" 0

# lines files
mk; lf; printf -- '- Launch: execute run, run run-1\n- Changed path: src/a.py\n' > "$LF"; before="$(sha "$NOTE")"
run env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="chmod 500 $C" python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started' \
  --session s-1 --lines-file "$LF" --scratchpad "$SP"
chmod 700 "$C"
code_ok "lines: a note write made to fail after the put prints ENV" ENV
has "lines: the failed note write says the fact is written and the call runs again" "$STATUS" "run the same call again"
has "lines: the failed note write names the refused move" "$STATUS" "vault-fs.sh mv refused the note write"
check "lines: the failed note write leaves the note untouched" "$(sha "$NOTE")" "$before"
rec 'execute-flow run started' --lines-file "$LF" --scratchpad "$SP"
code_ok "lines: the same call run again prints RECORDED" RECORDED
check "lines: the lines sit once under Plan Changes During Execution" "$(changes | grep -c '^- ')" 2
check "lines: the entry and the block land in the same write as the lines" "$(sessions) $(heads)" "s-1||execute-flow run started 1"
rec 'execute-flow run started' --lines-file "$LF" --scratchpad "$SP"
check "lines: a rerun of the same call appends nothing a second time" "$(changes | grep -c '^- ')" 2
for l in '# heading' '### heading' '```' '---' "a line naming $MARK"; do
  mk; lf; printf -- '- Launch: x\n%s\n' "$l" > "$LF"; before="$(sha "$NOTE")"
  rec 'execute-flow run started' --lines-file "$LF" --scratchpad "$SP"
  code_ok "lines: a lines file with [$l] prints REFUSED_VALUE" REFUSED_VALUE
  has "lines: the refusal of [$l] names its line" "$STATUS" "line 2"
  check "lines: [$l] leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n)" "$before 0"
done
mk; lf; : > "$LF"
rec 'execute-flow run started' --lines-file "$LF" --scratchpad "$SP"
code_ok "lines: an empty lines file prints RECORDED" RECORDED
check "lines: an empty lines file appends no line" "$(changes | grep -c .)" 0

# a note changed between the read and the write
mk; printf '%s\n' 'printf -- "- Edited by hand\n" >> "$EDIT_NOTE"' > "$T/edit.sh"
run env EDIT_NOTE="$NOTE" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash $T/edit.sh" python3 -I "$NR" record --note "$NOTE" --plan "$P" \
  --summary 'execute-flow run started' --session s-1
code_ok "changed note: a note changed between the read and the write prints NOTE_CHANGED" NOTE_CHANGED
check "changed note: the note keeps the changed text and gets no block" "$(grep -c '^- Edited by hand$' "$NOTE") $(heads)" "1 0"
check "changed note: the fact is written" "$(facts_n)" 1
rec 'execute-flow run started'
code_ok "changed note: the same call run again prints RECORDED" RECORDED
check "changed note: the rerun keeps the changed text and prints the block" "$(grep -c '^- Edited by hand$' "$NOTE") $(heads)" "1 1"

# lines written by Edit, then a refused record
mk; rec 'execute-flow run started'
after_changes '- Launch: execute run, run run-2'; edit 's/^ticket:$/ticket: none/'; printf -- '- [[some-artifact]]\n' >> "$NOTE"
rec 'execute-flow finished: "done"'
code_ok "lines without fact: a record refused for its summary prints REFUSED_VALUE" REFUSED_VALUE
check "lines without fact: the Edit lines, the frontmatter key and the link all stand" \
  "$(grep -c '^- Launch: execute run, run run-2$' "$NOTE") $(grep -c '^ticket: none$' "$NOTE") $(grep -c '^- \[\[some-artifact\]\]$' "$NOTE")" "1 1 1"
outcome
starts "lines without fact: outcome prints the older code" "$STATUS" "OUTCOME execute-started "
mk; after_changes '- Launch: execute run, run run-2'; edit 's/^ticket:$/ticket: none/'; printf -- '- [[some-artifact]]\n' >> "$NOTE"
rec 'execute-flow finished: "done"'
outcome
code_ok "lines without fact: on a plan with no fact outcome prints NONE" NONE

# outcome
mk in-progress "$(ent 2026-01-01 'execute-flow finished: done' s-old worker-execute-old)"
outcome
code_ok "outcome: a released-shape in-progress note with no fact prints NONE" NONE
has "outcome: NONE names the older version" "$STATUS" "older toolkit version"
has "outcome: NONE names the other machine" "$STATUS" "another machine"
has "outcome: NONE names the skipped record" "$STATUS" "without note-record.py record"
mk in-progress "$(ent "$D" 'start-work: launched' '' launcher)"
outcome
check "outcome: a start-work: entry with no fact prints START_WORK and its date" "$STATUS" "START_WORK $D"
mk in-progress "$(ent "$D" 'start-work: launched' '' launcher)"$'\n'"$(ent "$D" 'worker-execute-a: in progress' '' worker-execute-a)"
outcome
check "outcome: a placeholder entry after a start-work: entry is skipped" "$STATUS" "START_WORK $D"
mk in-progress "$(ent "$D" 'start-work: launched' '' launcher)"
fo_at "${D}T12:00:00Z" execute-started
run env TZ=UTC python3 -I "$NR" outcome --note "$NOTE" --plan "$P"
starts "outcome: a start-work: entry with a fact recorded the same day prints OUTCOME" "$STATUS" "OUTCOME execute-started "
mk in-progress "$(ent "$D" 'start-work: launched' '' launcher)"
fo_at "2026-06-14T23:30:00Z" execute-started
check "outcome: the fixed-clock put records the fact at the given UTC time" "$(python3 -I "$STATE" get --plan "$P" --kind flow-outcome | sed -n 2p | cut -f2)" "2026-06-14T23:30:00Z"
run env TZ=Etc/GMT-2 python3 -I "$NR" outcome --note "$NOTE" --plan "$P"
starts "outcome: under UTC+2 a fact at 23:30 UTC the day before is the entry's local day and prints OUTCOME" "$STATUS" "OUTCOME execute-started "
mk in-progress "$(ent "$D" 'start-work: launched' '' launcher)"
fo_at "${D}T06:00:00Z" execute-started
run env TZ=Etc/GMT+5 python3 -I "$NR" outcome --note "$NOTE" --plan "$P"
starts "outcome: under UTC-5 a fact at 06:00 UTC on the entry's day prints OUTCOME" "$STATUS" "OUTCOME execute-started "
mk in-progress "$(ent "$D" 'start-work: launched' '' launcher)"
fo_at "${D}T02:00:00Z" execute-started
run env TZ=Etc/GMT+5 python3 -I "$NR" outcome --note "$NOTE" --plan "$P"
check "outcome: under UTC-5 a fact at 02:00 UTC on the entry's day is the local day before and prints START_WORK" "$STATUS" "START_WORK $D"

# summary differs
mk in-progress; rec 'execute-flow run started'
add_entry "$(ent "$D" 'execute-flow finished: x' s-2 worker-execute-b)"
outcome
code_ok "differs: a summary ahead of the fact prints SUMMARY_DIFFERS" SUMMARY_DIFFERS
starts "differs: SUMMARY_DIFFERS names the summary's code, then the fact's" "$STATUS" "SUMMARY_DIFFERS execute-finished execute-started "
mk in-progress; rec 'execute-flow blocked: x'
edit 's/summary: "execute-flow blocked: x"/summary: "execute-flow finished: y"/'
outcome
starts "differs: a fact ahead of a summary a person edited prints SUMMARY_DIFFERS" "$STATUS" "SUMMARY_DIFFERS execute-finished execute-blocked "
mk in-progress; rec 'execute-flow finished: done'
outcome
starts "differs: equal codes print OUTCOME" "$STATUS" "OUTCOME execute-finished "
add_entry "$(ent "$D" 'worker-ship-b: in progress' '' worker-ship-b)"
outcome
starts "differs: a spawn placeholder entry last gives the code of the entry before it" "$STATUS" "OUTCOME execute-finished "
mk in-progress; rec 'execute-flow finished: done'
add_entry "$(ent "$D" 'lead: steering' "$UL" lead-a)"
outcome
starts "differs: a lead: entry last prints OUTCOME" "$STATUS" "OUTCOME execute-finished "
mk in-progress "$(ent "$D" 'execute-flow finished: done' s-1 worker-execute-a)"
outcome
code_ok "differs: a table-prefix summary with no fact at all prints NONE" NONE
mk in-progress; edit 's/^repos:$/repos:\
  - repo: app\
    branch: feat\/x\
  - repo: web\
    branch: feat\/x/'
rec 'ship-flow stopped: at commit (app)'
outcome
starts "differs: a several-repos note with an at-commit summary and its fact prints OUTCOME" "$STATUS" "OUTCOME ship-stopped-at-commit "

# adjudication resume
mk in-progress; SID="$UA"; rec 'execute-flow adjudicating: 2 findings'
add_entry "$(ent "$D" 'lead: settled one finding' "$UL" lead-a)"
outcome
starts "adjudication: a lead: entry after the adjudicating record prints OUTCOME execute-adjudicating" "$STATUS" "OUTCOME execute-adjudicating "
SID="$UB"; rec 'execute-flow adjudicating: resumed at section 8'
starts "adjudication: the resume record of session B prints RECORDED execute-adjudicating" "$STATUS" "RECORDED execute-adjudicating"
check "adjudication: session B's entry is appended after the lead entry" "$(sessions | cut -d'|' -f1 | tr '\n' ' ')" "$UA $UL $UB "

# ship codes
mk in-progress
rec 'ship-flow stopped: at commit'
starts "ship codes: ship-flow stopped: at commit records ship-stopped-at-commit" "$STATUS" "RECORDED ship-stopped-at-commit "
rec 'ship-flow stopped: at push'
starts "ship codes: ship-flow stopped: at push records ship-stopped" "$STATUS" "RECORDED ship-stopped "
rec 'ship-flow stopped: at commit (app)'
starts "ship codes: ship-flow stopped: at commit (app) records ship-stopped-at-commit" "$STATUS" "RECORDED ship-stopped-at-commit "

# the script itself
check "form: OUTCOME_WORDS keys equal the FLOW_OUTCOMES codes" "$(python3 -I -c 'import importlib.util,sys
def load(n, p):
    s = importlib.util.spec_from_file_location(n, p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
nr, st = load("nr", sys.argv[1]), load("st", sys.argv[2])
print(list(nr.OUTCOME_WORDS) == [c for _, c in st.FLOW_OUTCOMES])' "$NR" "$STATE")" True
python3 -I -c 'import ast,sys; ast.parse(open(sys.argv[1]).read(), feature_version=(3, 9))' "$NR" \
  && ok "form: the file parses at the Python 3.9 floor" || no "form: the file parses at the Python 3.9 floor" "ast.parse failed"
listed="$(python3 -I "$NR" --outcomes)"
missing="$(sort -u "$SEEN" | while read -r sub code; do grep -qE "^$sub $code [0-9]+\$" <<<"$listed" || echo "$sub:$code"; done | tr '\n' ' ')"
check "form: --outcomes lists each observed subcommand and code pair" "$missing" ""

fi

# Create mode cases

if suite_case create; then

# wn_create <rel>: write_note in create mode on <rel> under the root folder, printing WROTE or the refusal code and detail.
wn_create() {
  run python3 -I - "$NR" "$STATE" "$VP" "$1" <<'PY'
import importlib.util, os, sys
def load(n, p):
    s = importlib.util.spec_from_file_location(n, p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
nr = load("nr", sys.argv[1])
nr.ST, nr.VP = load("st", sys.argv[2]), load("vp", sys.argv[3])
try:
    nr.lock_note(os.path.join(nr.notes_root(), sys.argv[4]))
    nr.write_note({"rel": sys.argv[4], "sha": None}, "created text\n")
    print("WROTE")
except nr.Stop as e:
    print("%s %s" % (e.code, e.detail))
PY
}

N=$((N + 1)); mkdir -p "$ROOT/c$N"; NEW="$ROOT/c$N/plan - new-plan.md"
wn_create "c$N/plan - new-plan.md"
check "create: create mode on an absent path writes the file" "$STATUS $(cat "$NEW")" "WROTE created text"
check "create: create mode leaves no tmp file" "$(ls "$ROOT/c$N" | grep -c 'tmp')" 0
before="$(sha "$NEW")"
wn_create "c$N/plan - new-plan.md"
starts "create: create mode on an existing file prints NOTE_EXISTS" "$STATUS" "NOTE_EXISTS a note already sits at this path, nothing was written"
check "create: the refused create leaves the existing file byte-identical" "$(sha "$NEW")" "$before"
N=$((N + 1)); mkdir -p "$ROOT/c$N"; NEW="$ROOT/c$N/plan - new-plan.md"
printf '%s\n' 'printf "made by hand\n" > "$NEW_NOTE"' > "$T/make.sh"
NEW_NOTE="$NEW" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash $T/make.sh" wn_create "c$N/plan - new-plan.md"
starts "create: a file made between the check and the move prints NOTE_EXISTS" "$STATUS" "NOTE_EXISTS "
check "create: the file made between the check and the move keeps its text and no tmp file stays" "$(cat "$NEW") $(ls "$ROOT/c$N" | grep -c 'tmp')" "made by hand 0"

fi

# Helpers the lock and placeholder sections share.
BUSY="another writer holds the note, nothing was written, run the same call again"
# nr_py <code> [args]: runs the python code with nr, the loaded note-record.py with its state module, and the arguments in A.
nr_py() {
  local code=$1; shift
  python3 -I -c 'import importlib.util, sys
def load(n, p):
    s = importlib.util.spec_from_file_location(n, p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
nr = load("nr", sys.argv[1]); nr.ST, nr.VP = load("st", sys.argv[2]), load("vp", sys.argv[3])
A = sys.argv[5:]
exec(sys.argv[4])' "$NR" "$STATE" "$VP" "$code" "$@"
}
# hold <note|name> <target>: a process, PID HP, that holds the target's lock until the case touches $T/release$N.
hold() {
  nr_py 'import os, time
try:
    (nr.lock_note if A[0] == "note" else nr.lock_plan_name)(A[1])
except BaseException as e:
    raise SystemExit("hold: %s: %s" % (type(e).__name__, e))
open(A[2], "w").close()
end = time.monotonic() + 60
while not os.path.exists(A[3]) and time.monotonic() < end:
    time.sleep(0.05)' "$1" "$2" "$T/held$N" "$T/release$N" &
  HP=$!
  seen "$T/held$N" "$HP"
}
# release: lets the holder go, and once its process has exited touches $T/free$N, the signal a waiting writer's HELD seam blocks on.
release() { touch "$T/release$N"; wait "$HP"; touch "$T/free$N"; }
# seen <file> <pid>: waits until the file exists or the process has ended.
seen() { until [ -e "$1" ] || ! kill -0 "$2" 2>/dev/null; do sleep 0.1; done; }
# spawn <out file> <command...>: starts the command in the background with its stdout in the file and its PID in SP_PID.
spawn() { local o=$1; shift; "$@" > "$o" & SP_PID=$!; }
# reap <pid> <out file>: waits for a spawned command and sets OUT, STATUS and CODE as run does.
reap() { wait "$1"; CODE=$?; OUT="$(cat "$2")"; STATUS="${OUT%%$'\n'*}"; }
# sk <name> <body>: a seam script whose body may call w <file>, a wait of at most 30 s for a signal file, printed as its command.
sk() {
  printf 'w() { i=0; while [ ! -e "$1" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done; }\n%s\n' "$2" > "$T/sk-$1-$N.sh"
  printf 'bash %s' "$T/sk-$1-$N.sh"
}
yes_no() { [ -e "$1" ] && echo "$2" || echo "$3"; }
DOCS="$TOOLKIT/../../docs/scripts.md"
lock_name() { nr_py 'print(nr.note_lock_name(A[0]))' "$1" 2>/dev/null; }

# Note lock cases. Every interleave comes from a seam and a signal file, and each wait on a signal file is bounded only as a safety net.

if suite_case lock; then

# Two records on one note: B starts while A holds its temp file, and A goes on only once B is waiting or paused.
mk; S="$T/sig$N"; mkdir -p "$S"
spawn "$S/a.out" env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk a "touch '$S/a-paused'; w '$S/b-paused'")" \
  python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started' --session s-a; A_PID=$SP_PID
seen "$S/a-paused" "$A_PID"
spawn "$S/b.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk bh "touch '$S/b-held$N' '$S/b-paused'; w '$S/a-done'")" \
  TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk bb "touch '$S/b-paused'; w '$S/a-done'")" \
  python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'seat-run started' --session s-b; B_PID=$SP_PID
reap "$A_PID" "$S/a.out"; A_STATUS="${STATUS%% *}"; touch "$S/a-done"
reap "$B_PID" "$S/b.out"
check "lock: a record that reports RECORDED while a second record waits keeps its own entry in the note" \
  "$A_STATUS $(sessions | grep -c '^s-a||execute-flow run started$')" "RECORDED 1"
check "lock: the second record waited on the lock" "$(yes_no "$S/b-held$N" waited none)" waited
check "lock: the second record lands its entry once the first one is done" "${STATUS%% *} $(sessions | grep -c '^s-b||seat-run started$')" "RECORDED 1"

# A record that waits out the real lock wait, the one case on the real bound, stops with NOTE_CHANGED and writes nothing, and the same call run again lands once.
mk; before="$(sha "$NOTE")"
hold note "$NOTE"
rec 'execute-flow run started'
check "lock: a record that waits past the lock timeout prints NOTE_CHANGED with the fixed lock detail" "$STATUS" "NOTE_CHANGED $BUSY"
want_code NOTE_CHANGED && ok "lock: that stop exits with the NOTE_CHANGED code" || no "lock: that stop exits with the NOTE_CHANGED code" "exit $CODE"
check "lock: the timed out record leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n)" "$before 0"
release
rec 'execute-flow run started'
check "lock: the same call run again after the release lands its entry and its fact once" \
  "${STATUS%% *} $(sessions | grep -c '^s-1||execute-flow run started$') $(facts_n)" "RECORDED 1 1"

# The wait the Note lock paragraph states is the constant note-record.py waits by.
check "docs: the Note lock paragraph states the lock wait that note-record.py holds" \
  "$(grep -E '^Note lock\. ' "$DOCS" | grep -oE 'within [0-9]+ seconds')" "within $(nr_py 'print(nr.LOCK_WAIT_MS // 1000)' 2>&1) seconds"

# One process that locks one note twice does not wait on itself: a wait would run the HELD seam and end in a stop.
mk
check "lock: one process that locks one note twice does not wait on itself" \
  "$(TOOLKIT_NOTE_RECORD_TEST_HELD="touch $T/reentry$N" nr_py 'nr.lock_note(A[0]); nr.lock_note(A[0]); print("locked twice")' "$NOTE" 2>&1) $(yes_no "$T/reentry$N" waited none)" \
  "locked twice none"

# A writer that never took the note's lock is refused, so a caller that skips the lock fails rather than races.
mk; before="$(sha "$NOTE")"
check "lock: write_note from a process that holds no lock on the note refuses with ENV and leaves the note as it was" \
  "$(nr_py 'try:
    nr.write_note(nr.read_note(A[0], A[1]), "replaced\n")
    print("WROTE")
except nr.Stop as e:
    print(e.code, e.detail)' "$NOTE" "$P" 2>&1) $(sha "$NOTE")" "ENV this process holds no lock on the note c$N/plan - $P.md, nothing was written $before"

# Two spellings of one note contend for one lock.
mk; ln -s "$C" "$ROOT/link$N"
hold note "$NOTE"
spawn "$T/w$N.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk wh "touch '$T/waited$N'; w '$T/free$N'")" \
  python3 -I "$NR" record --note "$ROOT/link$N/plan - $P.md" --plan "$P" --summary 'execute-flow run started' --session s-1; W_PID=$SP_PID
seen "$T/waited$N" "$W_PID"
check "lock key: a note reached through a symlinked folder waits on the lock its real path holds" "$(yes_no "$T/waited$N" waited none)" waited
release; reap "$W_PID" "$T/w$N.out"
code_ok "lock key: the symlinked spelling records once the lock is released" RECORDED
mk
if [ -d "$ROOT/C$N" ]; then
  hold note "$NOTE"
  spawn "$T/w$N.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk wh "touch '$T/waited$N'; w '$T/free$N'")" \
    python3 -I "$NR" record --note "$ROOT/C$N/plan - $P.md" --plan "$P" --summary 'execute-flow run started' --session s-1; W_PID=$SP_PID
  seen "$T/waited$N" "$W_PID"
  check "lock key: on a case-insensitive volume a folder spelled in other letter case waits on the same lock" "$(yes_no "$T/waited$N" waited none)" waited
  release; reap "$W_PID" "$T/w$N.out"
else
  skip "lock key: on a case-insensitive volume a folder spelled in other letter case waits on the same lock" "the volume is case-sensitive"
fi
# The key folds the file name's letter case and Unicode form, and another note in the same folder gets its own key.
mk
check "lock key: a file name in other letter case and in decomposed form shares one key in one folder, and another note there gets its own" \
  "$(nr_py 'import unicodedata
k = [nr.note_lock_name(A[0] + "/" + n) for n in ("plan - café.md", unicodedata.normalize("NFD", "PLAN - CAFÉ.md"), "plan - other.md")]
print("same" if k[0] and k[0] == k[1] else "split", "differs" if k[2] and k[2] != k[0] else "same")' "$C" 2>&1)" "same differs"

# A state folder inside the vault gets no lock folder: record stops with the STATE_REFUSED it printed before the lock, print with ENV.
mk; before="$(sha "$NOTE")"; export TOOLKIT_STATE_DIR="$T/vault/state$N"
rec 'execute-flow run started'
if [ "$STATUS" = "STATE_REFUSED REFUSED_LOCATION state folder $T/vault/state$N is inside the vault $T/vault" ] && want_code STATE_REFUSED; then
  ok "lock safety: record with a state folder inside the vault prints STATE_REFUSED with REFUSED_LOCATION"
else
  no "lock safety: record with a state folder inside the vault prints STATE_REFUSED with REFUSED_LOCATION" "$STATUS (exit $CODE)"
fi
check "lock safety: that record leaves the note untouched and makes no folder there" "$(sha "$NOTE") $(yes_no "$T/vault/state$N" made none)" "$before none"
mk; before="$(sha "$NOTE")"; export TOOLKIT_STATE_DIR="$T/vault/state$N"
print_
if [ "$STATUS" = "ENV the toolkit state folder sits inside the vault, nothing was written" ] && want_code ENV; then
  ok "lock safety: print with a state folder inside the vault prints ENV with the fixed detail"
else
  no "lock safety: print with a state folder inside the vault prints ENV with the fixed detail" "$STATUS (exit $CODE)"
fi
check "lock safety: that print leaves the note untouched and makes no folder there" "$(sha "$NOTE") $(yes_no "$T/vault/state$N" made none)" "$before none"

# The lock folder and the lock file must be real: a symlink at either stops with ENV and writes nothing.
mk; mkdir -p "$TOOLKIT_STATE_DIR" "$T/elsewhere$N"; ln -s "$T/elsewhere$N" "$TOOLKIT_STATE_DIR/note-locks"; before="$(sha "$NOTE")"
rec 'execute-flow run started'
code_ok "lock safety: a symlink at the lock folder prints ENV" ENV
check "lock safety: the symlinked lock folder leaves the note untouched, writes no fact and puts nothing behind the link" \
  "$(sha "$NOTE") $(facts_n) $(ls -A "$T/elsewhere$N" | grep -c .)" "$before 0 0"
mk; name="$(lock_name "$NOTE")"; mkdir -p "$TOOLKIT_STATE_DIR/note-locks"; ln -s "$T/target$N" "$TOOLKIT_STATE_DIR/note-locks/${name:-none}"
before="$(sha "$NOTE")"
rec 'execute-flow run started'
code_ok "lock safety: a symlink at the lock file prints ENV" ENV
check "lock safety: the symlinked lock file leaves the note untouched, writes no fact and creates nothing at the link target" \
  "$(sha "$NOTE") $(facts_n) $(yes_no "$T/target$N" made none)" "$before 0 none"

# The lock fd stays out of every child: a process the BETWEEN seam starts finds no fd on the lock file.
mk; LOCKF="$TOOLKIT_STATE_DIR/note-locks/$(lock_name "$NOTE")"
cat > "$T/fds$N.py" <<'PY'
import os, sys
try:
    lock = os.stat(sys.argv[1])
except OSError as e:
    raise SystemExit(print("no lock file: %s" % e.strerror))
held = []
for fd in range(3, 256):
    try:
        s = os.fstat(fd)
    except OSError:
        continue
    if (s.st_dev, s.st_ino) == (lock.st_dev, lock.st_ino):
        held.append(fd)
print("lock fds %s" % (held or "none"))
PY
run env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk fd "python3 -I '$T/fds$N.py' '$LOCKF' > '$T/fds$N.out'")" \
  python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started' --session s-1
check "fd: a child of the writer holds no fd on the note's lock file" "$(cat "$T/fds$N.out" 2>&1)" "lock fds none"
starts "fd: the same probe sees a lock file fd handed to a child on purpose" "$(python3 -I -c 'import os, subprocess, sys
fd = os.open(sys.argv[1], os.O_RDONLY)
subprocess.run([sys.executable, "-I", sys.argv[2], sys.argv[1]], pass_fds=(fd,))' "$LOCKF" "$T/fds$N.py" 2>&1)" "lock fds ["

# A writer killed part-way leaves nothing that makes the next call fail.
mk
spawn "$T/k$N.out" env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk k "echo \$PPID > '$T/kpid$N.tmp'; mv '$T/kpid$N.tmp' '$T/kpid$N'; w '$T/kgo$N'")" \
  python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started' --session s-1; K_PID=$SP_PID
seen "$T/kpid$N" "$K_PID"
kill -9 "$(cat "$T/kpid$N")"; wait "$K_PID" 2>/dev/null; touch "$T/kgo$N"
rec 'execute-flow run started'
code_ok "leftovers: a record after a writer killed at its write prints RECORDED" RECORDED
check "leftovers: that record leaves no tmp file beside the note" "$(ls "$C" | grep -c tmp)" 0

# print reads only after it holds the lock: the holder appends a line while print waits, so a print that read first would stop or drop it.
mk; fo execute-started
hold note "$NOTE"
spawn "$T/w$N.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk wh "touch '$T/waited$N'; w '$T/free$N'")" python3 -I "$NR" print --note "$NOTE" --plan "$P"; W_PID=$SP_PID
seen "$T/waited$N" "$W_PID"
check "callers: print started while the note is locked waits on the lock" "$(yes_no "$T/waited$N" waited none)" waited
printf 'Holder line %s\n' "$N" >> "$NOTE"
release; reap "$W_PID" "$T/w$N.out"
check "callers: print lands its block once the lock is released and keeps the line the holder added" \
  "${STATUS%% *} $(heads) $(grep -cx "Holder line $N" "$NOTE")" "PRINTED 1 1"

fi

# Placeholder cases: the spawn's sessions entry edit under the note lock.

if suite_case placeholder; then

PH_BUSY="another writer held the note past the lock wait, no entry was written"
# ph <op> [name] [date]: the placeholder edit on the case note.
ph() { nr placeholder --op "$1" --note "$NOTE" --plan "$P" --name "${2-worker-execute-ex-1}" --date "${3-$D}"; }

mk; ph add
code_ok "placeholder: add on a note with no entry of that name prints PLACED" PLACED
check "placeholder: the added entry carries the name, the in progress summary and a blank id" "$(sessions)" "|worker-execute-ex-1|worker-execute-ex-1: in progress"
before="$(sha "$NOTE")"; ph add
code_ok "placeholder: add when the blank-id entry of that name is there prints UNCHANGED" UNCHANGED
check "placeholder: that add leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph remove
code_ok "placeholder: remove of the entry it wrote prints PLACED" PLACED
check "placeholder: that remove leaves no sessions entry" "$(sessions)" ""
before="$(sha "$NOTE")"; ph remove
code_ok "placeholder: remove with no placeholder of that name prints UNCHANGED" UNCHANGED
check "placeholder: that remove leaves the note byte-identical" "$(sha "$NOTE")" "$before"

mk; edit 's/^sessions:$/sessionz:/'; before="$(sha "$NOTE")"; ph add
code_ok "placeholder: a note with no sessions key prints REFUSED_NOTE" REFUSED_NOTE
has "placeholder: that refusal names the sessions key" "$STATUS" "the note has no block-list sessions key in its frontmatter"
check "placeholder: that refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"

mk; before="$(sha "$NOTE")"; ph add 'worker-execute-ex"1'
code_ok "placeholder: a name that holds a double quote prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the double quote refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph add $'worker-execute-ex-1\nname: x'
code_ok "placeholder: a name that holds a newline prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the newline refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph add 'worker-execute-ex 1'
code_ok "placeholder: a name that holds a space prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the space refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph add 'worker-execute-ex\1'
code_ok "placeholder: a name that holds a backslash prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the backslash refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph add worker-Execute-x
code_ok "placeholder: an uppercase name prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the uppercase refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph add worker-review-x
code_ok "placeholder: a name with an unknown worker type prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the unknown type refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
ph add worker-execute-ex-1 2026-02-30
code_ok "placeholder: a date that is no calendar date prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the date refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"

mk; before="$(sha "$NOTE")"; hold note "$NOTE"
TOOLKIT_NOTE_RECORD_TEST_HELD="touch $T/phheld$N" TOOLKIT_NOTE_RECORD_TEST_WAIT=200 ph add
release
check "placeholder: an add that waits past the lock wait prints NOTE_CHANGED with its own lock detail" "$STATUS" "NOTE_CHANGED $PH_BUSY"
check "placeholder: that add found the lock held and waited" "$(yes_no "$T/phheld$N" waited none)" waited
lacks "placeholder: that stop never asks for the same call again" "$STATUS" "run the same call again"
check "placeholder: that stop leaves the note byte-identical" "$(sha "$NOTE")" "$before"

mk; hold note "$NOTE"
TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk ph "printf 'edited while the lock was held\n' >> '$NOTE'; touch '$T/release$N'")" ph add
wait "$HP"
code_ok "placeholder: an add that waits on the lock reads the note once it holds the lock and prints PLACED" PLACED
check "placeholder: that add keeps the edit made while it waited and adds its entry" \
  "$(grep -c 'edited while the lock was held' "$NOTE") $(sessions | grep -c '^|worker-execute-ex-1|')" "1 1"

mk; before="$(sha "$NOTE")"
TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk pb "printf 'edited between the read and the write\n' >> '$NOTE'")" ph add
check "placeholder: a note that changes between the read and the write prints NOTE_CHANGED with its own change detail" \
  "$STATUS" "NOTE_CHANGED the note changed while the entry was being written, no entry was written"
check "placeholder: that stop writes no entry" "$(sessions | grep -c '^|worker-execute-ex-1|')" 0

mk; ph add worker-plan-x
code_ok "placeholder: add places an entry for a plan worker name" PLACED
ph add worker-build-x-2
code_ok "placeholder: add places an entry for a build worker name with a number suffix" PLACED
check "placeholder: both entries carry their own name" "$(sessions | cut -d'|' -f2 | tr '\n' ' ')" "worker-plan-x worker-build-x-2 "

mk; cp "$NOTE" "$T/want$N"; head -c "$(($(wc -c < "$NOTE") - 1))" "$T/want$N" > "$NOTE"; ph remove
check "placeholder: remove with no placeholder on a note lacking its final newline names the rewrite in its PLACED detail" "$STATUS" \
  "PLACED the note was rewritten with its final newline and no entry of worker-execute-ex-1 was there"
check "placeholder: that remove appends the final newline and changes no other byte" "$(sha "$NOTE")" "$(sha "$T/want$N")"

mk; ph add; mkdir "$C/plan - $P.record.tmp.md"; ph remove 2> "$T/pherr$N"
code_ok "placeholder: a remove whose temp path is a folder prints ENV" ENV
check "placeholder: that remove prints one status line" "$(printf '%s' "$OUT" | grep -c .) $(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" "1 1"
lacks "placeholder: that remove prints no Python traceback on its stderr" "$(cat "$T/pherr$N")" Traceback

mk; printf 'caf\377\n' >> "$NOTE"; before="$(sha "$NOTE")"; ph add
code_ok "placeholder: add on a note that is not UTF-8 prints NOTE_UNREADABLE" NOTE_UNREADABLE
check "placeholder: that add leaves the note that is not UTF-8 byte-identical" "$(sha "$NOTE")" "$before"

mk; before="$(sha "$NOTE")"; ph add worker-execute-ex-1 2026-1-05
code_ok "placeholder: a date with a one-digit month prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the one-digit month refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"
nr placeholder --op add --note "$NOTE" --plan other --name worker-execute-ex-1 --date "$D"
code_ok "placeholder: a --plan that the note's file name does not carry prints REFUSED_VALUE" REFUSED_VALUE
check "placeholder: the file name refusal leaves the note byte-identical" "$(sha "$NOTE")" "$before"

mk approved "$(ent "$D" 'worker-execute-ex-1: in progress' '' worker-execute-ex-1)
$(ent 2026-06-01 'lead plan' s-9 lead-x)
$(ent "$D" 'worker-execute-ex-1: in progress' '' worker-execute-ex-1)"; ph remove
code_ok "placeholder: remove with two identical placeholders prints PLACED" PLACED
check "placeholder: that remove keeps the first placeholder and drops the last" "$(sessions | tr '\n' ' ')" \
  "|worker-execute-ex-1|worker-execute-ex-1: in progress s-9|lead-x|lead plan "

check "placeholder: --outcomes lists each code placeholder prints with its exit" "$(python3 -I "$NR" --outcomes placeholder | tr '\n' ' ')" \
  "placeholder PLACED 0 placeholder UNCHANGED 0 placeholder USAGE 2 placeholder ENV 3 placeholder NOTE_UNREADABLE 10 placeholder REFUSED_VALUE 11 placeholder REFUSED_NOTE 12 placeholder NOTE_CHANGED 15 placeholder ENV_OLD 18 "

fi

# Review cases

if suite_case review; then

# a fact text that holds a uuid
mk; CLAUDE_CODE_SESSION_ID="$UB" st put --writer script --plan "$P" --kind run-ruling --value "{\"run_id\":\"run-1\",\"finding\":\"tests/$UA.json: gap\",\"outcome\":\"intentional\",\"reason\":\"lead $UB said so\"}"
rec 'execute-flow run started'
code_ok "uuid text: record over a fact whose text holds a uuid prints RECORDED" RECORDED
check "uuid text: the block holds no uuid" "$(blk | grep -ciE '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')" 0
has "uuid text: the block names each uuid in the fact text as a uuid" "$(blk)" "finding tests/(a uuid).json: gap"
check "uuid text: the summary is written with the one fact" "$(sessions) $(facts_n)" "s-1||execute-flow run started 1"
print_
code_ok "uuid text: print over a fact whose text holds a uuid prints PRINTED" PRINTED

# a printed line that breaks the line shape is refused before the put
mk; before="$(sha "$NOTE")"
run python3 -I - "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started' --session s-1 <<'PY'
import importlib.util, sys
s = importlib.util.spec_from_file_location("nr", sys.argv[1]); nr = importlib.util.module_from_spec(s); s.loader.exec_module(nr)
nr.OUTCOME_WORDS["execute-started"] += " by a1a1a1a1-0000-4000-8000-000000000001"
nr.main(sys.argv[2:])
PY
code_ok "line shape: a printed line that holds a uuid prints ENV" ENV
has "line shape: the refusal names the line" "$STATUS" "line 1 of the printed block breaks the block's line shape"
check "line shape: the refusal comes before the put, so the note is untouched and no fact is written" "$(sha "$NOTE") $(facts_n)" "$before 0"

# the block date is the fact's local day
mk; fo_at "${D}T02:00:00Z" execute-started
run env TZ=Etc/GMT+5 python3 -I "$NR" print --note "$NOTE" --plan "$P"
check "local day: under UTC-5 a fact at 02:00 UTC prints the local day before" "$(blk)" "An execute run started on 2026-06-14."
mk; fo_at "${D}T23:30:00Z" execute-started
run env TZ=Etc/GMT-2 python3 -I "$NR" print --note "$NOTE" --plan "$P"
check "midnight: under UTC+2 the block date of a fact at 23:30 UTC equals the local day of the fact's own at" "$(blk)" "An execute run started on $(TZ=Etc/GMT-2 fact_day)."

# person text in the first Run status section
for where in above below; do
  mk; rec 'execute-flow run started'
  if [ "$where" = above ]; then
    E="$MARK" awk 'index($0, "<!-- " ENVIRON["E"] " printed") == 1 { print "My own note about the run." } { print }' "$NOTE" > "$NOTE.edit"
  else
    E="$MARK" awk '{ print } index($0, "<!-- " ENVIRON["E"] " sha256:") == 1 { print "My own note about the run." }' "$NOTE" > "$NOTE.edit"
  fi
  mv "$NOTE.edit" "$NOTE"; before="$(sha "$NOTE")"
  rec 'execute-flow finished: done'
  code_ok "first section: person text $where the printed block prints REFUSED_NOTE" REFUSED_NOTE
  check "first section: person text $where the block leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n)" "$before 1"
done
mk; before_changes $'## Run status\n\nmy own words\n'; before="$(sha "$NOTE")"
rec 'execute-flow run started'
code_ok "first section: a hand-typed Run status section with person text prints REFUSED_NOTE" REFUSED_NOTE
check "first section: the hand-typed section leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n)" "$before 0"
mk; before_changes $'## Run status\n'
rec 'execute-flow run started'
code_ok "first section: an empty Run status section takes the block" RECORDED
check "first section: the empty section becomes the one block" "$(heads) $(blk)" "1 An execute run started on $(fact_day)."

# the session
mk; export CLAUDE_CODE_SESSION_ID=s-2
rec 'execute-flow run started'
code_ok "session: a --session that differs from CLAUDE_CODE_SESSION_ID prints REFUSED_VALUE" REFUSED_VALUE
check "session: the differing --session writes no fact" "$(facts_n)" 0
nr record --note "$NOTE" --plan "$P" --summary 'execute-flow run started'
code_ok "session: record with no --session takes CLAUDE_CODE_SESSION_ID" RECORDED
check "session: the entry carries the variable's session id" "$(sessions)" "s-2||execute-flow run started"
unset CLAUDE_CODE_SESSION_ID
mk; nr record --note "$NOTE" --plan "$P" --summary 'execute-flow run started'
code_ok "session: record with no --session and no CLAUDE_CODE_SESSION_ID prints USAGE" USAGE
SID='s 1'; rec 'execute-flow run started'
code_ok "session: a session id that is no token prints REFUSED_VALUE" REFUSED_VALUE
check "session: no session and a non-token session write no fact" "$(facts_n)" 0

# a note with CRLF line endings
mk; awk '{ printf "%s\r\n", $0 }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"
rec 'execute-flow run started'
code_ok "crlf: record on a note with CRLF line endings prints RECORDED" RECORDED
check "crlf: every line of the written note keeps its CRLF ending and the block is in" "$(grep -cv $'\r$' "$NOTE") $(grep -c $'^## Run status\r$' "$NOTE")" "0 1"

# outcome refusals
mk; edit 's/^plan: example-feature$/plan: other-plan/'
outcome
code_ok "outcome: a note whose plan key differs prints REFUSED_VALUE" REFUSED_VALUE
mk; nr outcome --note "$NOTE" --plan 'Not_A_Slug'
code_ok "outcome: a --plan that fails the slug rule prints REFUSED_VALUE" REFUSED_VALUE
has "outcome: the slug refusal names the plan" "$STATUS" "Not_A_Slug is not a plan slug"

# printed text and entry names
mk; CLAUDE_CODE_SESSION_ID="$UB" st put --writer script --plan "$P" --kind run-ruling --value '{"run_id":"run-1","finding":"src/a.sh: gap","outcome":"intentional","reason":"see <!-- this"}'
rec 'execute-flow run started'
has "escape: a fact text holding <!-- prints it escaped" "$(blk)" "reason see &lt;!-- this"
lacks "escape: the block holds no raw <!-- from a fact" "$(blk | sed 1d)" "<!--"
mk approved "$(ent 2026-01-01 'lead: plan approved' s-1 old-name)"
rec 'execute-flow run started' --name new-name
check "entry: record with --name renames the entry its session id matches" "$(sessions)" "s-1|new-name|execute-flow run started"

# the lines file
mk; lf; mkdir -p "$T/secret$N"; printf -- '- a line\n' > "$T/secret$N/credentials"; before="$(sha "$NOTE")"
rec 'execute-flow run started' --lines-file "$T/secret$N/credentials" --scratchpad "$SP"
code_ok "lines file: a lines file outside the scratchpad prints REFUSED_VALUE" REFUSED_VALUE
printf -- '- a line\n' > "$SP/other.md"
rec 'execute-flow run started' --lines-file "$SP/other.md" --scratchpad "$SP"
code_ok "lines file: a scratchpad file with another name prints REFUSED_VALUE" REFUSED_VALUE
printf -- '- a line\n' > "$LF"
rec 'execute-flow run started' --lines-file "$LF"
code_ok "lines file: a lines file with no --scratchpad prints REFUSED_VALUE" REFUSED_VALUE
check "lines file: each refused lines file leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n)" "$before 0"

listed="$(python3 -I "$NR" --outcomes)"
missing="$(sort -u "$SEEN" | while read -r sub code; do grep -qE "^$sub $code [0-9]+\$" <<<"$listed" || echo "$sub:$code"; done | tr '\n' ' ')"
check "review: --outcomes lists each observed subcommand and code pair" "$missing" ""

fi

suite_end
