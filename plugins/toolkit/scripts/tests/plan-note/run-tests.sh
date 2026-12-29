#!/usr/bin/env bash
# Behavior suite for plan-note.py. Every case runs the script for real under a temporary HOME, against a scratch vault, a temp state
# folder, fixture run summaries under a temp projects root, temp work repos and a local bare repo as origin, so no case needs the network.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
PN="$TOOLKIT/scripts/plan-note.py"
RF="$TOOLKIT/scripts/run-files.py"
VP="$TOOLKIT/scripts/validate-plan.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$PN"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CONFIG_DIR JIRA_CONFIG_FILE TOOLKIT_TEST_SEAMS TOOLKIT_NOTE_RECORD_TEST_BETWEEN TOOLKIT_NOTE_RECORD_TEST_HELD TOOLKIT_NOTE_RECORD_TEST_WAIT GIT_DIR GIT_WORK_TREE
SID="d4d4d4d4-0000-4000-8000-$(printf '%012d' 4)"
OTHER="e5e5e5e5-0000-4000-8000-$(printf '%012d' 5)"
export HOME="$T/home" TOOLKIT_PROJECTS_DIR="$T/projects" TOOLKIT_STATE_DIR="$T/state" CLAUDE_CODE_SESSION_ID="$SID" GIT_CONFIG_NOSYSTEM=1
ROOT="$T/vault/AI"
PAD="$T/$SID/scratchpad"
VCFG="$HOME/.claude/toolkit-vault.json"
mkdir -p "$HOME/.claude" "$ROOT/Projects" "$PAD" "$T/projects"
vault_cfg() { printf '{"vault_path": "%s", "root_folder": "AI", "plan_folder_template": "%s"}\n' "$T/vault" "$1" > "$VCFG"; }
TEMPLATE="AI/Projects/{repo_name}/{date}-{plan_name}"
vault_cfg "$TEMPLATE"
D=2026-06-15
SLUG=-example-repo
printf 'The brief text.\n' > "$PAD/brief.md"
printf 'none\n' > "$PAD/recall.md"
printf 'Evidence from the crawl.\n' > "$PAD/evidence.md"
printf 'Agreed in the grill:\n\n- First answer.\n' > "$PAD/grill-a.md"
printf 'Agreed in the grill:\n\n- Second answer.\n' > "$PAD/grill-b.md"
GATE_NOTES="$T/gate-notes"
FIRST="$(python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("m", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); print(m.FIRST_CHILD_LINE)' "$PN")"
: > "$GATE_NOTES"

g() { git -c commit.gpgsign=false -c user.name=t -c user.email=t@t.invalid "$@" >/dev/null 2>&1; }
repo() {
  g init -q -b main "$1" && g -C "$1" commit -q --allow-empty --no-verify -m init || return 1
  [ -z "${2:-}" ] || g -C "$1" remote add origin "$2"
}
W="$T/work"; O="$T/origin.git"; U="$T/unreachable"; RS="$T/script-root"
{ g init -q --bare -b main "$O" && repo "$W" "$O" && g -C "$W" push -q origin main && repo "$U" "$T/missing.git"; } \
  || { echo "FATAL: repo fixture failed" >&2; exit 3; }
# A resolve-models.sh planted in the work repo, which args must never run.
mkdir -p "$W/plugins/toolkit/scripts" && printf ': > "%s"\nprintf %s\n' "$T/planted-ran" "'{\"agents\":{\"x\":{}}}'" > "$W/plugins/toolkit/scripts/resolve-models.sh"
mkdir -p "$RS/plugins/toolkit/workflows" && : > "$RS/plugins/toolkit/workflows/plan-builder.js"

FX="$T/fx.py"
cat > "$FX" <<'PY'
import datetime, importlib.util, json, re, sys

def load(path):
    s = importlib.util.spec_from_file_location("m", path); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m

def patch(obj, extra):
    for k, v in extra.items():
        if v == "__drop__":
            obj.pop(k, None)
        else:
            obj[k] = v
    return obj

def iso(offset):
    t = datetime.datetime.now(datetime.timezone.utc) + datetime.timedelta(seconds=offset)
    return t.strftime("%Y-%m-%dT%H:%M:%S.") + "%03dZ" % (t.microsecond // 1000)

cmd, a = sys.argv[1], sys.argv[2:]
if cmd == "result":
    out, plan = a[0], a[1]
    titles = {"objective": "Objective", "plainLanguageSummary": "Plain Language Summary", "currentContext": "Current Context",
              "assumptions": "Assumptions", "affectedFiles": "Affected Files", "implementationSteps": "Implementation Steps",
              "validationSteps": "Validation Steps", "risks": "Risks", "rollbackNotes": "Rollback Notes", "openQuestions": "Open Questions",
              "relatedTopics": "Related Topics"}
    sections = {k: "%s text for %s." % (t, plan) for k, t in titles.items()}
    sections["implementationSteps"] = "1. Build the change for %s." % plan
    sections["validationSteps"] = "1. Run the suite for %s." % plan
    result = {"plan": sections, "branch": "feat/" + plan, "relatedTopics": ["topic-one"], "tripwires": ["Trip one."], "walkAway": ["Walk one."],
              "openObjections": [], "coldObjections": [], "critiqueStale": False,
              "approveIf": {"meets": True, "reasons": [], "unmetGoals": []}, "blocked": [], "incomplete": [],
              "discovery": {"areas": ["code"], "uncovered": []}, "finalVerdict": "pass", "coldVerdict": "pass", "rounds": 1}
    patch(result, json.loads(a[2]) if len(a) > 2 else {})
    patch(result["plan"], json.loads(a[3]) if len(a) > 3 else {})
    json.dump(result, open(out, "w"))
elif cmd == "fallback":
    obj = {"result": json.load(open(a[2]))}
    if a[1] != "-":
        obj["planName"] = a[1]
    json.dump(obj, open(a[0], "w"))
elif cmd == "summary":
    out, args, result = a[0], json.load(open(a[1])), json.load(open(a[2]))
    extra = json.loads(a[3]) if len(a) > 3 else {}
    args["runtimeAdded"] = "a key outside the plan flow's args"
    patch(args, extra.pop("argsPatch", {}))
    patch(result, extra.pop("resultPatch", {}))
    obj = {"status": "completed", "timestamp": iso(300), "scriptPath": "/plugins/toolkit/workflows/plan-builder.js", "args": args,
           "result": result}
    json.dump(patch(obj, extra), open(out, "w"))
elif cmd == "get":
    v = json.load(open(a[0])).get(a[1])
    print(v if isinstance(v, str) else json.dumps(v))
elif cmd == "same-but":
    x, y = json.load(open(a[0])), json.load(open(a[1]))
    x.pop(a[2], None); y.pop(a[2], None)
    print("same" if x == y else "differ")
elif cmd == "tail":
    tail = load(a[1]).GRILL_TAIL
    print("yes" if json.load(open(a[0]))["grill"].split("\n")[-len(tail):] == list(tail) else "no")
elif cmd == "sec":
    vp = load(a[2])
    text = open(a[0]).read()
    print((vp.section(text, a[1]) or "").strip("\n"))
elif cmd == "fm":
    print(re.match(r"---\n(.*?)\n---\n", open(a[0]).read(), re.S).group(1))
elif cmd == "iso":
    print(iso(float(a[0])))
PY

N=0
# Starts a case: folder C and a fresh plan slug P.
case_() { N=$((N + 1)); C="$T/c$N"; P="plan-$N"; mkdir -p "$C"; }
pn() { run python3 -I "$PN" "$@"; }
# scaffold [new flags]: creates the case's plan note with new and sets NOTE.
scaffold() {
  pn new --repo example-repo --plan "$P" --date "$D" "$@"
  [ "${STATUS%% *}" = CREATED ] || { echo "FATAL: new for $P printed $STATUS" >&2; exit 3; }
  NOTE="${STATUS#CREATED }"
}
# mk_args [flags]: writes the case's args file and sets ARGS.
mk_args() {
  pn args --scratchpad "$PAD" --plan "$P" --repo-root "$W" --repo-name example-repo --brief-file "$PAD/brief.md" --recall-file "$PAD/recall.md" \
    --ticket none --type feat --worker-model opus --verifier-model opus --verifier-effort high "$@"
  ARGS="$(python3 -I "$RF" path --family plan-flow --plan "$P" --scratchpad "$PAD" --file args)"; ARGS="${ARGS#PATH }"
}
# result [top overrides] [plan overrides]: writes the case's result object to RES.
result() { RES="$C/result.json"; python3 -I "$FX" result "$RES" "$P" "$@"; }
fallback() {
  RESF="$(python3 -I "$RF" path --family plan-flow --plan "$P" --scratchpad "$PAD" --file result)"; RESF="${RESF#PATH }"
  python3 -I "$FX" fallback "$RESF" "${1:-$P}" "$RES"
}
# ready [top overrides] [plan overrides]: a new case with a scaffold, an args file, a result and the run id RUN.
ready() { case_; scaffold; mk_args; result "$@"; RUN="wf_c$N-run"; }
rec_() {
  python3 -I "$RF" record --family plan-flow --plan "$P" --scratchpad "$PAD" --run-id "$RUN" --script toolkit:plan-builder >/dev/null \
    || { echo "FATAL: run-files record failed" >&2; exit 3; }
}
# summary_ [overrides] [projects root] [session]: the run summary for RUN from ARGS and RES.
summary_() {
  local dir="${2:-$T/projects}/$SLUG/${3:-$SID}/workflows" o="${1:-}"
  [ -n "$o" ] || o='{}'
  mkdir -p "$dir" && python3 -I "$FX" summary "$dir/$RUN.json" "$ARGS" "$RES" "$o"
}
launch_() { rec_; summary_ "$@"; }
fill_() { pn fill --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" --repo-root "${FILL_ROOT:-$W}" "$@"; }
gate_() { pn gate --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" "$@"; printf '%s\n' "$NOTE" >> "$GATE_NOTES"; }
sec() { python3 -I "$FX" sec "$1" "$2" "$VP"; }
fm() { python3 -I "$FX" fm "$1"; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
keep() { SHA0="$(sha "$NOTE")"; }
kept() { [ "$(sha "$NOTE")" = "$SHA0" ] && ok "$1" || no "$1" "the note changed"; }
valid() { python3 -I "$VP" "$1" >/dev/null 2>&1 && ok "$2" || no "$2" "$(python3 -I "$VP" "$1" 2>&1 | head -3)"; }
# setfm <key> <value>: a hand edit of the note's first frontmatter line for the key.
setfm() {
  K="$1" V="$2" awk 'BEGIN { n = 0 } n < 2 && $0 == "---" { n++ } n == 1 && !done && index($0, ENVIRON["K"] ":") == 1 {
    print ENVIRON["K"] ":" (ENVIRON["V"] == "" ? "" : " " ENVIRON["V"]); done = 1; next } { print }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"
}
# after_line <line> <text>: a hand edit that puts the text right after the first line equal to the given line.
after_line() { L="$1" E="$2" awk '{ print } !done && $0 == ENVIRON["L"] { print ENVIRON["E"]; done = 1 }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }
line_in() { grep -qxF -- "$3" "$2" && ok "$1" || no "$1" "$2 has no line [$3]"; }
no_line() { grep -qxF -- "$3" "$2" && no "$1" "$2 has the line [$3]" || ok "$1"; }
cd "$T" || exit 3

if suite_case args; then

case_; mk_args --ticket issue-48 --e2e-required
code_ok "args: writes the args file" WRITTEN
BRIEF="$(python3 -I "$FX" get "$ARGS" brief)"
has "args: the brief carries the ticket branch line" "$BRIEF" "Ticket: issue-48. The branch is feat/issue-48-$P."
has "args: the brief carries the e2e line" "$BRIEF" "End-to-end tests are required:"
has "args: the launch target is the name with the plugin-root fallback when the repo holds no plan-builder.js" "$STATUS" \
  "launch name toolkit:plan-builder fallback $TOOLKIT/workflows/plan-builder.js"
pn args --scratchpad "$PAD" --plan "$P" --repo-root "$RS" --repo-name example-repo --brief-file "$PAD/brief.md" --recall-file "$PAD/recall.md" \
  --ticket none --type feat --worker-model opus --verifier-model opus --verifier-effort high
has "args: the launch target is the repo's plan-builder.js when the repo holds one" "$STATUS" "launch script $RS/plugins/toolkit/workflows/plan-builder.js"
has "args: no ticket gives the no-ticket branch line" "$(python3 -I "$FX" get "$ARGS" brief)" "No ticket. The branch is feat/$P."

case_; PARENT_P="$P"
printf 'Parent context.\n\nAgreed in the grill check:\n\n- Parent point.\n' > "$PAD/parent-context.md"
scaffold --scratchpad "$PAD" --context-file "$PAD/parent-context.md"; PARENT="$NOTE"
P="$P-child"; scaffold --parent-note "$PARENT"
printf 'Child context.\n' > "$C/cc"; after_line "## Current Context" "$(cat "$C/cc")"
printf -- '---\ntype: work\n---\n## Grill\n\nAgreed in the grill check:\n\n- Work point.\n' > "${NOTE%/*}/work - example.md"
mk_args --note "$NOTE" --crawl-sections --evidence-file "$PAD/evidence.md"
KE="$(python3 -I "$FX" get "$ARGS" knownEvidence)"
ORDER="$(printf '%s\n' "$KE" | grep -nE '^(Evidence from the crawl|Crawl checked the brief|### Current Context|Child context|### Assumptions|### Open Questions|The parent plan|- Parent point|The expedition|- Work point)' | cut -d: -f2- | cut -c1-12 | tr '\n' '|')"
check "args: knownEvidence holds the evidence file, the crawl line and sections, the parent block and the work note block in that order" "$ORDER" \
  "Evidence fro|Crawl checke|### Current |Child contex|### Assumpti|### Open Que|The parent p|- Parent poi|The expediti|- Work point|"
printf -- '---\ntype: work\n---\nAgreed in the grill check:\n\n- Other point.\n' > "${NOTE%/*}/work - other.md"
rm -f "$ARGS"
mk_args --note "$NOTE"
code_ok "args: two work notes beside the note give NOTE_UNREADABLE" NOTE_UNREADABLE
[ ! -e "$ARGS" ] && ok "args: two work notes write no args file" || no "args: two work notes" "an args file was written"

case_; mk_args
[ ! -e "$T/planted-ran" ] && ok "args: a resolve-models.sh inside --repo-root is never run" || no "args: planted resolver" "$T/planted-ran exists"
has "args: models comes from the plugin's own resolver" "$(python3 -I "$FX" get "$ARGS" models)" '"code-reviewer"'

case_; ARGS="$(python3 -I "$RF" path --family plan-flow --plan "$P" --scratchpad "$PAD" --file args)"; ARGS="${ARGS#PATH }"
run env TOOLKIT_MODELS_TEMPLATE="$C/missing.json" python3 -I "$PN" args --scratchpad "$PAD" --plan "$P" --repo-root "$W" --repo-name example-repo \
  --brief-file "$PAD/brief.md" --recall-file "$PAD/recall.md" --ticket none --type feat --worker-model opus --verifier-model opus --verifier-effort high
code_ok "args: a failing resolver gives MODELS_FAILED" MODELS_FAILED
[ ! -e "$ARGS" ] && ok "args: MODELS_FAILED writes no file" || no "args: MODELS_FAILED" "an args file was written"

case_; mk_args --approve-if 'tests pass' --max-rounds 2
check "args: --approve-if reaches the args file as approveIf" "$(python3 -I "$FX" get "$ARGS" approveIf)" "tests pass"
check "args: --max-rounds reaches the args file as maxRounds" "$(python3 -I "$FX" get "$ARGS" maxRounds)" 2
case_; mk_args --approve-if "$(printf 'a\nb')"
code_ok "args: an --approve-if holding a line break gives REFUSED_VALUE" REFUSED_VALUE
[ ! -e "$ARGS" ] && ok "args: a refused --approve-if writes no file" || no "args: refused --approve-if" "an args file was written"
case_; mk_args --max-rounds -1
code_ok "args: a negative --max-rounds gives REFUSED_VALUE" REFUSED_VALUE
case_; mk_args --skip-discovery
code_ok "args: --skip-discovery with no known evidence gives REFUSED_VALUE" REFUSED_VALUE
[ ! -e "$ARGS" ] && ok "args: a refused --skip-discovery writes no file" || no "args: refused --skip-discovery" "an args file was written"
case_; pn args --scratchpad "$PAD" --plan "$P"
code_ok "args: a call with no inputs gives ARGS_MISSING" ARGS_MISSING
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-a.md"
code_ok "args: --add-grill with no args file gives ARGS_MISSING" ARGS_MISSING

case_; mk_args; S1="$(sha "$ARGS")"; mk_args
check "args: a rerun with the same inputs is byte-identical" "$(sha "$ARGS")" "$S1"
printf 'Another line:\n\n- First answer.\n' > "$PAD/grill-bad.md"
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-bad.md"
code_ok "args: a grill file that does not open with the grill line gives REFUSED_VALUE" REFUSED_VALUE
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-absent.md"
code_ok "args: a grill file that cannot be read gives NOTE_UNREADABLE" NOTE_UNREADABLE
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-a.md" --ticket none
code_ok "args: --add-grill with another input flag is usage" USAGE
check "args: the refused --add-grill calls leave the args file byte-identical" "$(sha "$ARGS")" "$S1"
cp "$ARGS" "$C/before.json"
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-a.md"
code_ok "args: --add-grill rewrites the args file" WRITTEN
check "args: --add-grill changes only grill" "$(python3 -I "$FX" same-but "$C/before.json" "$ARGS" grill)" same
check "args: the args file's grill ends with the three fixed grill lines" "$(python3 -I "$FX" tail "$ARGS" "$PN")" yes

case_; mkdir -p "$T/$OTHER/scratchpad"
pn args --scratchpad "$T/$OTHER/scratchpad" --plan "$P" --repo-root "$W" --repo-name example-repo --brief-file "$PAD/brief.md" \
  --recall-file "$PAD/recall.md" --ticket none --type feat --worker-model opus --verifier-model opus --verifier-effort high
code_ok "args: a scratchpad of another session gives REFUSED_SCRATCHPAD" REFUSED_SCRATCHPAD
[ -z "$(ls -A "$T/$OTHER/scratchpad")" ] && ok "args: REFUSED_SCRATCHPAD writes no file" || no "args: REFUSED_SCRATCHPAD" "a file was written"
printf 'none\n' > "$C/recall.md"
mk_args --recall-file "$C/recall.md"
code_ok "args: a recall file outside the scratchpad gives REFUSED_PATH" REFUSED_PATH
[ ! -e "$ARGS" ] && ok "args: REFUSED_PATH writes no file" || no "args: REFUSED_PATH" "an args file was written"

fi

if suite_case new; then

case_; pn new --repo example-repo --plan "$P" --date "$D"
code_ok "new: a fresh plan gives CREATED" CREATED
NOTE="${STATUS#CREATED }"
check "new: the note sits in a fresh folder the template names" "$NOTE" "$ROOT/Projects/example-repo/$D-$P/plan - $P.md"
valid "$NOTE" "new: the created note passes validate-plan.py"
keep; pn new --repo example-repo --plan "$P" --date "$D"
code_ok "new: a second new of the same plan is refused" TAKEN
kept "new: the refused new leaves the existing note byte-identical"

case_; scaffold --ticket issue-48
line_in "new: --ticket issue-48 writes ticket: issue-48" "$NOTE" "ticket: issue-48"

case_; OLD="$(( ${D%%-*} - 1 ))-${D#*-}"
mkdir -p "$ROOT/Projects/example-repo/$OLD-$P" && : > "$ROOT/Projects/example-repo/$OLD-$P/plan - $P.md"
pn new --repo example-repo --plan "$P" --date "$D"
code_ok "new: the slug of a plan in a folder dated a year earlier gives TAKEN" TAKEN
has "new: TAKEN names the colliding note" "$STATUS" "$OLD-$P/plan - $P.md"
[ ! -e "$ROOT/Projects/example-repo/$D-$P" ] && ok "new: TAKEN creates nothing" || no "new: TAKEN" "a folder was created"

case_; DEST="$ROOT/Projects/example-repo/$D-$P/plan - $P.md"
printf ': > "$NEW_NOTE"\n' > "$C/make.sh"
run env NEW_NOTE="$DEST" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash $C/make.sh" python3 -I "$PN" new --repo example-repo --plan "$P" --date "$D"
code_ok "new: a note created between the check and the move gives NOTE_EXISTS" NOTE_EXISTS
check "new: NOTE_EXISTS leaves the other writer's file as it was" "$(wc -c < "$DEST" | tr -d ' ')" 0

case_; PARENT_P="$P"; scaffold --ticket CR-7; PARENT="$NOTE"
after_line "plan: $PARENT_P" "ceiling: mr"
after_line "ceiling: mr" "e2e:"
P="$PARENT_P-a"; scaffold --parent-note "$PARENT"
line_in "new: a child copies a non-blank run option key of the parent" "$NOTE" "ceiling: mr"
no_line "new: a child writes no run option key the parent holds blank" "$NOTE" "e2e:"
line_in "new: a child names its parent" "$NOTE" "parent: $PARENT_P"
line_in "new: a child of a parent with a ticket leaves its ticket blank" "$NOTE" "ticket:"
no_line "new: with no grill check block in the parent a child gets no first-child line" "$NOTE" "$FIRST"
P="$PARENT_P-b"; pn new --repo example-repo --plan "$P" --date "$D" --parent-note "$PARENT" --ticket CR-7
code_ok "new: a child given the parent's ticket gives REFUSED_VALUE" REFUSED_VALUE
[ ! -e "${PARENT%/*}/plan - $P.md" ] && ok "new: the refused child creates no note" || no "new: refused child" "a note was created"

case_; PARENT_P="$P"
printf 'Agreed in the grill check:\n\n- Parent point.\n' > "$PAD/block.md"
scaffold --scratchpad "$PAD" --context-file "$PAD/block.md"; PARENT="$NOTE"
P="$PARENT_P-a"; scaffold --parent-note "$PARENT" --first-child
line_in "new: --first-child with a parent grill check block writes the first-child line" "$NOTE" "$FIRST"
valid "$NOTE" "new: a child stub passes validate-plan.py"
P="$PARENT_P-b"; scaffold --parent-note "$PARENT"
no_line "new: without --first-child a child gets no first-child line" "$NOTE" "$FIRST"
printf 'Close issue A1.\n' > "$PAD/objective.md"; printf -- '- The register is current.\n' > "$PAD/assumptions.md"
printf 'Issue A1.\n\n## Sub heading\n' > "$PAD/child-context.md"
P="$PARENT_P-c"; scaffold --parent-note "$PARENT" --scratchpad "$PAD" --objective-file "$PAD/objective.md" --assumptions-file "$PAD/assumptions.md" \
  --context-file "$PAD/child-context.md"
check "new: --objective-file fills Objective" "$(sec "$NOTE" Objective)" "Close issue A1."
check "new: --assumptions-file fills Assumptions" "$(sec "$NOTE" Assumptions)" "- The register is current."
line_in "new: an unfenced ## line in a section file becomes ###" "$NOTE" "### Sub heading"
has "new: the demotion is a note line" "$OUT" "note: heading demoted"

case_; pn new --repo example-repo --plan "$P" --date "$D" --scratchpad "$PAD" --objective-file "$PAD/objective-absent.md"
code_ok "new: an --objective-file that cannot be read gives NOTE_UNREADABLE" NOTE_UNREADABLE
[ -z "$(find "$ROOT" -name "plan - $P.md")" ] && ok "new: an unreadable --objective-file creates no note" || no "new: unreadable --objective-file" "a note was created"

case_; pn new --repo example-repo --plan Bad_Slug --date "$D"
code_ok "new: a slug failing SLUG_RE gives REFUSED_VALUE" REFUSED_VALUE

case_; pn new --repo "$(printf 'example-repo\nstatus: approved')" --plan "$P" --date "$D"
code_ok "new: a --repo value holding a newline then status: approved gives REFUSED_VALUE" REFUSED_VALUE
[ -z "$(find "$ROOT" -name "plan - $P.md")" ] && ok "new: the injected --repo creates no note" || no "new: injected --repo" "a note was created"
MULTI="$(grep -rc '^status:' "$ROOT" | awk -F: '$NF > 1')"
check "new: no note in the vault holds a second status: line" "$MULTI" ""

case_; pn new --repo example-repo --plan "$P" --date 2026-02-30
code_ok "new: a --date of 2026-02-30 gives REFUSED_VALUE" REFUSED_VALUE

case_; vault_cfg "AI/Elsewhere/{repo_name}/{date}-{plan_name}"
pn new --repo example-repo --plan "$P" --date "$D"
vault_cfg "$TEMPLATE"
code_ok "new: a template that expands outside the notes root's Projects folder gives REFUSED_PATH" REFUSED_PATH
[ ! -e "$ROOT/Elsewhere" ] && ok "new: REFUSED_PATH creates no folder and no file" || no "new: REFUSED_PATH" "$(find "$ROOT/Elsewhere")"

fi

if suite_case fill-run; then

ready; launch_; fill_ --run "$RUN"
code_ok "fill run: a current summary fills the note" FILLED
valid "$NOTE" "fill run: the filled note passes validate-plan.py"
check "fill run: Objective holds the result text" "$(sec "$NOTE" Objective)" "Objective text for $P."
check "fill run: Implementation Steps holds the result text" "$(sec "$NOTE" "Implementation Steps")" "1. Build the change for $P."
check "fill run: Open Questions holds the result text" "$(sec "$NOTE" "Open Questions")" "Open Questions text for $P."
line_in "fill run: Validation Steps gets one line per tripwire" "$NOTE" "- Trip one."
line_in "fill run: Risks gets one line per walk-away check" "$NOTE" "- Walk-away check: Walk one."
line_in "fill run: the note stays at planning" "$NOTE" "status: planning"

ready; OTHER_ARGS="$ARGS"; ready; launch_; keep
pn fill --note "$NOTE" --scratchpad "$PAD" --args "$OTHER_ARGS" --repo-root "$W" --run "$RUN"
code_ok "fill run: an args file of another plan gives PLAN_MISMATCH" PLAN_MISMATCH
kept "fill run: PLAN_MISMATCH leaves the note byte-identical"

ready; launch_ '{"scriptPath": "/plugins/toolkit/workflows/plan-builder-wrapped.js"}'; keep; fill_ --run "$RUN"
code_ok "fill run: a summary of another script gives SUMMARY_REFUSED" SUMMARY_REFUSED
kept "fill run: a foreign script leaves the note byte-identical"

ready; launch_; summary_ '{}' "$T/projects" "$OTHER"; keep; fill_ --run "$RUN"
code_ok "fill run: the same run id under two sessions gives SUMMARY_REFUSED" SUMMARY_REFUSED
has "fill run: the two matches are named ambiguous" "$STATUS" ambiguous
kept "fill run: an ambiguous summary leaves the note byte-identical"

ready; launch_ '{"status": "killed", "result": null}'; keep; fill_ --run "$RUN"
code_ok "fill run: a killed summary newer than the launch with matching args gives SUMMARY_REFUSED" SUMMARY_REFUSED
kept "fill run: a killed summary leaves the note byte-identical"

ready; rec_; keep; fill_ --run "$RUN"
code_ok "fill run: no summary gives SUMMARY_MISSING" SUMMARY_MISSING
check "fill run: SUMMARY_MISSING exits 29" "$CODE" 29
kept "fill run: SUMMARY_MISSING leaves the note byte-identical"

ready; summary_; keep; fill_ --run "$RUN"
code_ok "fill run: a summary with no recorded launch gives SUMMARY_MISSING, which takes the fallback" SUMMARY_MISSING
kept "fill run: no recorded launch leaves the note byte-identical"

ready; cp "$TOOLKIT/workflows/plan-builder.js" "$PAD/plan-builder.js"
python3 -I "$RF" record --family plan-flow --plan "$P" --scratchpad "$PAD" --run-id "$RUN" --script "$PAD/plan-builder.js" >/dev/null \
  || { echo "FATAL: run-files record failed" >&2; exit 3; }
printf '// changed\n' >> "$PAD/plan-builder.js"; summary_; fill_ --run "$RUN"
rm -f "$PAD/plan-builder.js"
code_ok "fill run: a launch whose recorded script changed since its record still fills from its summary" FILLED

ready; launch_; keep; fill_ --run "wf_../$RUN"
code_ok "fill run: a run id holding ../ gives REFUSED_VALUE" REFUSED_VALUE
kept "fill run: a bad run id leaves the note byte-identical"
fill_ --run "wf_c$N-other"
code_ok "fill run: a run id other than the recorded launch gives REFUSED_VALUE" REFUSED_VALUE
kept "fill run: an unrecorded run id leaves the note byte-identical"

fi

if suite_case stale; then

ready; launch_ '{"argsPatch": {"discoveryOnly": true}}'; keep; fill_ --run "$RUN"
code_ok "stale: a discoveryOnly summary gives SUMMARY_STALE" SUMMARY_STALE
check "stale: SUMMARY_STALE exits 31" "$CODE" 31
has "stale: the discovery case is named" "$STATUS" "discovery run"
kept "stale: a discovery summary leaves the note byte-identical"

ready; pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-a.md"; launch_
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-b.md"; keep; fill_ --run "$RUN"
code_ok "stale: an earlier draft summary whose grill differs from the args file gives SUMMARY_STALE" SUMMARY_STALE
has "stale: the other args case is named" "$STATUS" "other args"
kept "stale: an earlier draft summary leaves the note byte-identical"

ready; launch_ '{"status": "killed", "result": null, "timestamp": "2000-01-01T00:00:00.000Z"}'; keep; fill_ --run "$RUN"
code_ok "stale: a killed summary not later than the launch gives SUMMARY_STALE, not SUMMARY_REFUSED" SUMMARY_STALE
has "stale: the older case is named" "$STATUS" "older than this launch"
kept "stale: an older summary leaves the note byte-identical"

ready; rec_; AT="$(python3 -I "$RF" show --family plan-flow --plan "$P" --format json | python3 -I -c 'import json,sys; print(json.load(sys.stdin)["records"][0]["at"])')"
summary_ "{\"timestamp\": \"${AT%Z}.000Z\"}"; keep; fill_ --run "$RUN"
code_ok "stale: a summary that ended in the same second as the recorded launch gives SUMMARY_STALE" SUMMARY_STALE
has "stale: the same-second case is named older than this launch" "$STATUS" "older than this launch"
kept "stale: a same-second summary leaves the note byte-identical"

case_; scaffold; mk_args --skip-discovery --evidence-file "$PAD/evidence.md"; result; RUN="wf_c$N-run"
check "stale: --skip-discovery writes skipDiscovery into the args file" "$(python3 -I "$FX" get "$ARGS" skipDiscovery)" true
launch_; fill_ --run "$RUN"
code_ok "stale: a skipDiscovery summary with an extra unknown key fills the note" FILLED

fi

if suite_case resumed; then

ready; rec_; sleep 1; summary_ "{\"timestamp\": \"$(python3 -I "$FX" iso 0)\"}"; sleep 1; rec_; keep
fill_ --run "$RUN"
code_ok "resumed: the earlier launch's summary reads as stale once a later launch is recorded" SUMMARY_STALE
kept "resumed: the earlier launch's summary leaves the note byte-identical"
result '{}' '{"objective": "The changed objective."}'; summary_
fill_ --run "$RUN"
code_ok "resumed: the newer summary fills the note" FILLED
check "resumed: the note holds the changed Objective" "$(sec "$NOTE" Objective)" "The changed objective."

fi

if suite_case shape; then

ready; launch_ '{"args": "__drop__", "summary": "a summary text"}'; keep; fill_ --run "$RUN"
code_ok "shape: a summary with a summary key and no args key gives SUMMARY_SHAPE" SUMMARY_SHAPE
check "shape: SUMMARY_SHAPE exits 30" "$CODE" 30
kept "shape: SUMMARY_SHAPE leaves the note byte-identical"
fallback; fill_ --result "$RESF"
code_ok "shape: the fallback file with the same result then fills the note" FILLED
check "shape: the fallback fill maps Objective" "$(sec "$NOTE" Objective)" "Objective text for $P."

ready; launch_ '{"resultPatch": {"plan": "__drop__"}}'; keep; fill_ --run "$RUN"
code_ok "shape: a summary whose result lacks plan gives SUMMARY_SHAPE" SUMMARY_SHAPE
kept "shape: a result with no plan leaves the note byte-identical"

fi

if suite_case projects-root; then

ready; rec_; summary_ '{}' "$T/cfg/projects"
run env -u TOOLKIT_PROJECTS_DIR CLAUDE_CONFIG_DIR="$T/cfg" python3 -I "$PN" fill --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" \
  --repo-root "$W" --run "$RUN"
code_ok "projects root: a summary under the CLAUDE_CONFIG_DIR projects folder fills the note" FILLED

fi

if suite_case fill-result; then

ready; fallback; fill_ --result "$RESF"
code_ok "fill result: a fallback file fills the note" FILLED
check "fill result: Risks maps the result text" "$(sec "$NOTE" Risks | head -1)" "Risks text for $P."
valid "$NOTE" "fill result: the filled note passes validate-plan.py"

ready; fallback other-plan; keep; fill_ --result "$RESF"
code_ok "fill result: a fallback planName of another plan gives PLAN_MISMATCH" PLAN_MISMATCH
kept "fill result: PLAN_MISMATCH leaves the note byte-identical"

ready; fallback -; keep; fill_ --result "$RESF"
code_ok "fill result: a fallback file with no planName gives RESULT_UNREADABLE" RESULT_UNREADABLE
kept "fill result: no planName leaves the note byte-identical"

ready '{"tripwires": "not a list"}'; fallback; keep; fill_ --result "$RESF"
code_ok "fill result: a malformed result gives RESULT_UNREADABLE" RESULT_UNREADABLE
kept "fill result: a malformed result leaves the note byte-identical"

fi

if suite_case status; then

for s in approved in-progress completed blocked abandoned; do
  ready; fallback; setfm status "$s"; keep; fill_ --result "$RESF"
  code_ok "status: fill on a note at $s gives REFUSED_STATUS" REFUSED_STATUS
  kept "status: fill on a note at $s leaves it byte-identical"
done

ready; fallback; setfm status review; fill_ --result "$RESF"
code_ok "status: fill on a note at review fills it" FILLED
line_in "status: fill sets the note back to planning" "$NOTE" "status: planning"

ready; fallback; after_line "## Implementation Steps" "1. A step already written."; keep; fill_ --result "$RESF"
code_ok "status: a planning note whose Implementation Steps are filled gives REFUSED_NOTE" REFUSED_NOTE
kept "status: REFUSED_NOTE leaves the note byte-identical"

ready; fallback; after_line "## Implementation Steps" "$(printf -- '- TBD\n<!-- steps go here -->')"; fill_ --result "$RESF"
code_ok "status: a note whose Implementation Steps hold only template text fills" FILLED
check "status: the template text is replaced by the result's steps" "$(sec "$NOTE" "Implementation Steps")" "1. Build the change for $P."

ready; fallback; grep -vxF '## Rollback Notes' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; keep; fill_ --result "$RESF"
code_ok "status: a note that lacks a required heading gives REFUSED_NOTE" REFUSED_NOTE
kept "status: a missing heading leaves the note byte-identical"

ready; fallback; after_line "## Risks" "$(printf '\n## Risks')"; keep; fill_ --result "$RESF"
code_ok "status: a note that holds a heading twice gives REFUSED_NOTE" REFUSED_NOTE
kept "status: a doubled heading leaves the note byte-identical"

ready; fallback; mkdir -p "$ROOT/Elsewhere"; cp "$NOTE" "$ROOT/Elsewhere/plan - $P.md"; COPY="$ROOT/Elsewhere/plan - $P.md"; CS="$(sha "$COPY")"
pn fill --note "$COPY" --scratchpad "$PAD" --args "$ARGS" --repo-root "$W" --result "$RESF"
code_ok "status: a --note outside the notes root's Projects folder gives REFUSED_PATH" REFUSED_PATH
check "status: the copy outside Projects stays byte-identical" "$(sha "$COPY")" "$CS"
cp "$RESF" "$C/result-out.json"; keep; RS0="$(sha "$C/result-out.json")"; AS0="$(sha "$ARGS")"
fill_ --result "$C/result-out.json"
code_ok "status: a --result file outside the scratchpad gives REFUSED_PATH" REFUSED_PATH
kept "status: REFUSED_PATH on --result leaves the note byte-identical"
check "status: REFUSED_PATH leaves the result and args files byte-identical" "$(sha "$C/result-out.json") $(sha "$ARGS")" "$RS0 $AS0"

fi

if suite_case ticket; then

ready '{"branch": "feat/example-change"}'; fallback; fill_ --result "$RESF" --ticket issue-48
code_ok "ticket: a blank ticket and --ticket issue-48 fills the note" FILLED
line_in "ticket: the note holds ticket: issue-48" "$NOTE" "ticket: issue-48"
line_in "ticket: the branch gets issue-48- after the type prefix" "$NOTE" "branch: feat/issue-48-example-change"
has "ticket: the write is a notice" "$STATUS" "ticket written"

ready; fallback; setfm ticket issue-7; keep; fill_ --result "$RESF" --ticket issue-48
code_ok "ticket: a note with ticket issue-7 and --ticket issue-48 gives TICKET_DIFFERS" TICKET_DIFFERS
kept "ticket: TICKET_DIFFERS leaves the note byte-identical"
fill_ --result "$RESF" --ticket issue-7
code_ok "ticket: the same note with --ticket issue-7 fills" FILLED

case_; scaffold --ticket CR-7; mk_args; result '{"branch": "feat/example-change"}'; fallback; fill_ --result "$RESF"
line_in "ticket: with no --ticket the note's own ticket goes into the branch" "$NOTE" "branch: feat/CR-7-example-change"

fi

if suite_case origin; then

ready; fallback; setfm branch feat/scaffold-change
FILL_ROOT="$U" fill_ --result "$RESF" --ticket issue-48
code_ok "origin: an unreachable origin still fills the note" FILLED
has "origin: FILLED carries the origin notice" "$STATUS" "origin unreachable, branch kept without ticket"
line_in "origin: the scaffold branch is unchanged" "$NOTE" "branch: feat/scaffold-change"

fi

if suite_case headings; then

ready '{}' '{"currentContext": "Intro.\n\n```\n## Fenced heading\n# fenced comment\n```\n\n# A comment line\n\n## Sub heading\n\nText."}'
fallback; fill_ --result "$RESF"
code_ok "headings: a result with headings fills the note" FILLED
line_in "headings: a fenced ## line stays verbatim" "$NOTE" "## Fenced heading"
line_in "headings: a # line stays verbatim" "$NOTE" "# A comment line"
line_in "headings: an unfenced ## line becomes ###" "$NOTE" "### Sub heading"
has "headings: the demotion is a notice" "$STATUS" "heading demoted"
valid "$NOTE" "headings: the note passes validate-plan.py"
check "headings: the Current Context heading appears once" "$(grep -c '^## Current Context$' "$NOTE")" 1

ready '{}' '{"implementationSteps": "1. Run it.\n\n```bash\necho never closed"}'; fallback; fill_ --result "$RESF"
code_ok "headings: an unclosed fence fills the note" FILLED
has "headings: the closed fence is a notice" "$STATUS" "fence closed"
valid "$NOTE" "headings: validate-plan.py finds every later required heading"

ready '{}' '{"validationSteps": "1. Run the suite.\nCovers: /abs/path/file.py"}'; fallback; keep; fill_ --result "$RESF"
code_ok "headings: a Covers line with an absolute entry gives RENDER_INVALID" RENDER_INVALID
kept "headings: RENDER_INVALID leaves the note byte-identical"

fi

if suite_case injection; then

ready '{"relatedTopics": ["topic-one", "bad\nstatus: approved", "[[Projects/x/topic-two]]"]}'; fallback; fill_ --result "$RESF"
code_ok "injection: a topic with a newline fills the note" FILLED
has "injection: the dropped topic is a notice" "$STATUS" "topic dropped"
has "injection: the cleaned topic is a notice" "$STATUS" "topics cleaned"
check "injection: the frontmatter holds exactly one status: line" "$(fm "$NOTE" | grep -c '^status:')" 1
FM="$(fm "$NOTE")"
has "injection: the first good topic is written" "$FM" "  - topic-one"
has "injection: the cleaned topic is written by its last segment" "$FM" "  - topic-two"

ready '{"relatedTopics": ["Example: indexers", "Topic #2", "topic-one"]}'; fallback; fill_ --result "$RESF"
FM="$(fm "$NOTE")"
lacks "injection: a topic holding a YAML key separator is dropped" "$FM" "Example: indexers"
lacks "injection: a topic holding a YAML comment marker is dropped" "$FM" "Topic #2"
has "injection: the plain topic beside them is written" "$FM" "  - topic-one"

ready; fallback; after_line "related_topics:" "  - kept-topic"; fill_ --result "$RESF"
FM="$(fm "$NOTE")"
has "injection: a related_topics list the note holds is kept" "$FM" "  - kept-topic"
lacks "injection: the builder's topics do not replace a held list" "$FM" "topic-one"

fi

if suite_case misc; then

ready; fallback; setfm branch feat/scaffold-wins; fill_ --result "$RESF" --ticket issue-48
line_in "misc: the scaffold branch wins and gets the ticket inserted" "$NOTE" "branch: feat/issue-48-scaffold-wins"

ready '{"branch": "Feat/Bad_Shape"}'; fallback; fill_ --result "$RESF"
line_in "misc: a result branch failing the shape gives feat/<plan>" "$NOTE" "branch: feat/$P"

ready '{"branch": "Feat/Bad_Shape"}'; fallback; fill_ --result "$RESF" --ticket CR-12
line_in "misc: a replaced branch still takes the ticket after the type prefix" "$NOTE" "branch: feat/CR-12-$P"

ready; pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-a.md"; fallback; fill_ --result "$RESF"
has "misc: a result with no grill block gets the args file's block appended" "$STATUS" "grill block appended"
line_in "misc: the appended block holds the grill answer" "$NOTE" "- First answer."
no_line "misc: the appended block holds none of the fixed grill lines" "$NOTE" "Where a grill answer changes the brief or the known evidence above, the answer holds."
ready '{}' '{"currentContext": "Context.\n\nAgreed in the grill:\n\n- First answer."}'
pn args --scratchpad "$PAD" --plan "$P" --add-grill --grill-file "$PAD/grill-a.md"; fallback; fill_ --result "$RESF"
check "misc: a result that already holds the grill block keeps it once" "$(grep -c '^Agreed in the grill:$' "$NOTE")" 1

ready '{"critiqueStale": true}'; fallback; fill_ --result "$RESF"
STALE_TEXT="Written against an earlier draft, re-check against the final plan."
line_in "misc: a stale critique appends STALE to each tripwire" "$NOTE" "- Trip one. $STALE_TEXT"
line_in "misc: a stale critique appends STALE to each walk-away check" "$NOTE" "- Walk-away check: Walk one. $STALE_TEXT"
ready; fallback; fill_ --result "$RESF"
if grep -qF "$STALE_TEXT" "$NOTE"; then no "misc: a current critique appends no STALE" "found"; else ok "misc: a current critique appends no STALE"; fi

ready '{"openObjections": [{"section": "Risks", "claim": "Open claim.", "fix": "Open fix."}], "coldObjections": [{"section": "Risks", "claim": "Material claim.", "material": true}, {"section": "Assumptions", "claim": "Minor\nclaim.", "material": false}]}'
fallback; fill_ --result "$RESF"
line_in "misc: each open objection gets its line" "$NOTE" "- Open objection (Risks): Open claim. Fix: Open fix."
line_in "misc: a cold objection that is not material gets its line with newlines as spaces" "$NOTE" "- Cold objection, not material (Assumptions): Minor claim."
if grep -qF "Material claim." "$NOTE"; then no "misc: a material cold objection is not listed" "found"; else ok "misc: a material cold objection is not listed"; fi

ready; fallback
after_line "sessions:" "$(printf '  - date: 2026-06-15\n    summary: "plan-flow run"\n    id: s-1')"
after_line "plan: $P" "ceiling: mr"
BEFORE="$(fm "$NOTE" | sed -n '/^sessions:/,/^tags:/p'; fm "$NOTE" | grep '^ceiling:')"
fill_ --result "$RESF"
code_ok "misc: a note with a sessions entry and a run option fills" FILLED
check "misc: the sessions block and run option keys stay byte-identical" "$(fm "$NOTE" | sed -n '/^sessions:/,/^tags:/p'; fm "$NOTE" | grep '^ceiling:')" "$BEFORE"

ready; fallback
printf 'printf "%%s\\n" "hand edit" >> "$EDIT_NOTE"\n' > "$C/edit.sh"
run env EDIT_NOTE="$NOTE" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash $C/edit.sh" python3 -I "$PN" fill --note "$NOTE" --scratchpad "$PAD" \
  --args "$ARGS" --repo-root "$W" --result "$RESF"
code_ok "misc: a note edited between the read and the write gives NOTE_CHANGED" NOTE_CHANGED
check "misc: NOTE_CHANGED keeps the other writer's edit and writes no fill" "$(grep -c '^hand edit$' "$NOTE") $(grep -c '^Objective text' "$NOTE")" "1 0"

ready '{"tripwires": ["Run `rm` and $(touch pwned)."]}' '{"objective": "Watch `$(touch pwned)` and `id`."}'; fallback
(cd "$C" && python3 -I "$PN" fill --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" --repo-root "$W" --result "$RESF" >/dev/null)
check "misc: result text with a command substitution and backticks is written verbatim" "$(sec "$NOTE" Objective)" 'Watch `$(touch pwned)` and `id`.'
[ -z "$(find "$T" -name pwned)" ] && ok "misc: result text creates no file" || no "misc: result text" "$(find "$T" -name pwned)"

fi

if suite_case approval; then

ready; fallback; fill_ --result "$RESF"
line_in "approval: an all-clean result leaves the filled note at planning" "$NOTE" "status: planning"
line_in "approval: the approved: line stays blank" "$NOTE" "approved:"
keep; gate_ --result "$RESF"
code_ok "approval: gate on an all-clean result prints GATE_APPROVE" GATE_APPROVE
kept "approval: GATE_APPROVE leaves the note byte-identical"

fi

if suite_case review; then

ready '{"approveIf": null}'; fallback; fill_ --result "$RESF"; cp "$NOTE" "$C/filled.md"
gate_ --result "$RESF"
code_ok "review: approveIf null gives GATE_REVIEW" GATE_REVIEW
has "review: GATE_REVIEW names approveIf null" "$STATUS" "approveIf null"
line_in "review: the note then reads status: review" "$NOTE" "status: review"
check "review: every other line except updated: is byte-identical" "$(diff "$C/filled.md" "$NOTE" | grep '^[<>]' | grep -cv '^[<>] \(status\|updated\):')" 0
keep; gate_ --result "$RESF"
code_ok "review: a second gate prints GATE_REVIEW" GATE_REVIEW
kept "review: a second gate leaves the note byte-identical"

ready '{"blocked": ["A blocked item."]}'; fallback; fill_ --result "$RESF"; gate_ --result "$RESF"
code_ok "review: meets true with a blocked entry gives GATE_REVIEW" GATE_REVIEW
line_in "review: a blocked entry moves the note to review" "$NOTE" "status: review"

fi

if suite_case gate; then

ready '{"blocked": ["B one."], "incomplete": ["I one."], "discovery": {"areas": [], "uncovered": ["U one."]}, "coldVerdict": null, "approveIf": {"meets": false, "reasons": ["R one."], "unmetGoals": ["G one."]}}'
fallback; fill_ --result "$RESF"; gate_ --result "$RESF"
code_ok "gate: non-empty lists give GATE_REVIEW" GATE_REVIEW
for want in "blocked: B one." "incomplete: I one." "uncovered: U one." "coldVerdict: none" "discovery areas: none (crawl evidence)" \
  "reasons: R one." "unmetGoals: G one."; do
  has "gate: the report holds $want" "$OUT" "$want"
done
for want in "blocked" "incomplete" "discovery uncovered" "approveIf not met"; do
  has "gate: GATE_REVIEW names $want" "$STATUS" "$want"
done

ready; fallback; fill_ --result "$RESF"; gate_ --result "$RESF"
for want in "blocked: none" "incomplete: none" "uncovered: none"; do
  has "gate: an empty list reports $want" "$OUT" "$want"
done

ready; launch_; gate_ --run "$RUN"
code_ok "gate: a current summary of an all-clean result gives GATE_APPROVE" GATE_APPROVE

ready '{"approveIf": {"meets": "no", "reasons": [], "unmetGoals": []}}'; fallback; keep; gate_ --result "$RESF"
code_ok "gate: an approveIf whose meets is not a boolean gives RESULT_UNREADABLE" RESULT_UNREADABLE
kept "gate: a non-boolean meets leaves the note byte-identical"
ready '{"approveIf": "__drop__"}'; fallback; keep; gate_ --result "$RESF"
code_ok "gate: a result with no approveIf key gives RESULT_UNREADABLE" RESULT_UNREADABLE
kept "gate: a missing approveIf leaves the note byte-identical"
ready '{"blocked": "__drop__"}'; fallback; keep; gate_ --result "$RESF"
code_ok "gate: a result with no blocked key gives RESULT_UNREADABLE" RESULT_UNREADABLE
kept "gate: a missing blocked leaves the note byte-identical"

ready; launch_ '{"args": "__drop__", "summary": "a summary text"}'; keep; gate_ --run "$RUN"
code_ok "gate: a summary with no args key gives SUMMARY_SHAPE" SUMMARY_SHAPE
kept "gate: SUMMARY_SHAPE leaves the note byte-identical"

ready; launch_ '{"argsPatch": {"discoveryOnly": true}}'; keep; gate_ --run "$RUN"
code_ok "gate: a discoveryOnly summary gives SUMMARY_STALE" SUMMARY_STALE
kept "gate: SUMMARY_STALE leaves the note byte-identical"

ready; OTHER_ARGS="$ARGS"; ready; fallback; keep
pn gate --note "$NOTE" --scratchpad "$PAD" --args "$OTHER_ARGS" --result "$RESF"; printf '%s\n' "$NOTE" >> "$GATE_NOTES"
code_ok "gate: an args file of another plan gives PLAN_MISMATCH" PLAN_MISMATCH
kept "gate: PLAN_MISMATCH from the args file leaves the note byte-identical"
fallback other-plan; gate_ --result "$RESF"
code_ok "gate: a fallback planName of another plan gives PLAN_MISMATCH" PLAN_MISMATCH
kept "gate: PLAN_MISMATCH from the fallback file leaves the note byte-identical"

for s in approved in-progress completed blocked abandoned; do
  ready '{"approveIf": null}'; fallback; setfm status "$s"; keep
  pn gate --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" --result "$RESF"
  code_ok "gate: gate on a note at $s gives REFUSED_STATUS" REFUSED_STATUS
  kept "gate: gate on a note at $s leaves it byte-identical"
done

ready '{"approveIf": null}'; fallback; mkdir -p "$ROOT/Elsewhere"; COPY="$ROOT/Elsewhere/plan - $P.md"; cp "$NOTE" "$COPY"; CS="$(sha "$COPY")"
pn gate --note "$COPY" --scratchpad "$PAD" --args "$ARGS" --result "$RESF"
code_ok "gate: a --note outside the notes root's Projects folder gives REFUSED_PATH" REFUSED_PATH
check "gate: REFUSED_PATH leaves the copy byte-identical" "$(sha "$COPY")" "$CS"

APPROVED="$(while read -r f; do grep -lE '^(status: approved|approved: .|approved_by:)' "$f"; done < "$GATE_NOTES")"
check "gate: no gate case leaves status: approved, an approved date or approved_by in a note" "$APPROVED" ""

fi

if suite_case lock; then

NEW_BUSY="another call holds this plan name or its note, nothing was written, run the same call again"
NRP="$TOOLKIT/scripts/note-record.py"
# hold <note|name> <target>: a process, PID HP, that holds the target's lock until the case touches $T/release$N.
hold() {
  python3 -I -c 'import importlib.util, os, sys, time
def load(n, p):
    s = importlib.util.spec_from_file_location(n, p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
nr = load("nr", sys.argv[1]); nr.ST = load("st", sys.argv[2])
try:
    (nr.lock_note if sys.argv[3] == "note" else nr.lock_plan_name)(sys.argv[4])
except BaseException as e:
    raise SystemExit("hold: %s: %s" % (type(e).__name__, e))
open(sys.argv[5], "w").close()
end = time.monotonic() + 60
while not os.path.exists(sys.argv[6]) and time.monotonic() < end:
    time.sleep(0.05)' "$NRP" "$TOOLKIT/scripts/state.py" "$1" "$2" "$T/held$N" "$T/release$N" &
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

# Two new calls of one plan name from two project folders: the second starts while the first holds its temp file.
case_; S="$T/sig$N"; mkdir -p "$S"
spawn "$S/a.out" env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk a "touch '$S/a-paused'; w '$S/b-paused'")" \
  python3 -I "$PN" new --repo example-repo --plan "$P" --date "$D"; A_PID=$SP_PID
seen "$S/a-paused" "$A_PID"
spawn "$S/b.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk bh "touch '$S/b-held$N' '$S/b-paused'; w '$S/a-done'")" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk bb "touch '$S/b-paused'")" \
  python3 -I "$PN" new --repo other-repo --plan "$P" --date "$D"; B_PID=$SP_PID
reap "$A_PID" "$S/a.out"; A_STATUS="$STATUS"; touch "$S/a-done"
reap "$B_PID" "$S/b.out"
check "plan name: the second new waited on the name lock" "$(yes_no "$S/b-held$N" waited none)" waited
check "plan name: two new calls of one name from two project folders leave one note" "$(find "$ROOT" -name "plan - $P.md" | grep -c .)" 1
check "plan name: the first new prints CREATED and the second TAKEN naming the first one's note" "${A_STATUS%% *} $STATUS" \
  "CREATED TAKEN $P $ROOT/Projects/example-repo/$D-$P/plan - $P.md"

# Two new calls of different names at once both create, and the second never waits on the first.
case_; S="$T/sig$N"; mkdir -p "$S"
spawn "$S/a.out" env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk a "touch '$S/a-paused'; w '$S/b-done'")" \
  python3 -I "$PN" new --repo example-repo --plan "$P" --date "$D"; A_PID=$SP_PID
seen "$S/a-paused" "$A_PID"
run env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk bh "touch '$S/b-waited' '$S/b-done'")" python3 -I "$PN" new --repo other-repo --plan "$P-other" --date "$D"
B_STATUS="${STATUS%% *}"; touch "$S/b-done"
reap "$A_PID" "$S/a.out"
check "plan name: two new calls of different names at once both print CREATED and the second does not wait" \
  "${STATUS%% *} $B_STATUS $(yes_no "$S/b-waited" waited none)" "CREATED CREATED none"

# A new that waits out the name lock wait, shortened through the wait seam, stops with ENV and the fixed detail, writes nothing, and the same call run again creates.
case_; hold name "$P"
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 pn new --repo example-repo --plan "$P" --date "$D"
check "plan name: a new that waits past the name lock timeout prints ENV with the fixed detail" "$STATUS" "ENV $NEW_BUSY"
check "plan name: the timed out new creates no folder and no file" "$(yes_no "$ROOT/Projects/example-repo/$D-$P" made none)" none
release
pn new --repo example-repo --plan "$P" --date "$D"
code_ok "plan name: the same call run again after the release prints CREATED" CREATED

# A new killed part-way leaves nothing that makes the next call fail.
case_
spawn "$T/k$N.out" env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk k "echo \$PPID > '$T/kpid$N.tmp'; mv '$T/kpid$N.tmp' '$T/kpid$N'; w '$T/kgo$N'")" \
  python3 -I "$PN" new --repo example-repo --plan "$P" --date "$D"; K_PID=$SP_PID
seen "$T/kpid$N" "$K_PID"
kill -9 "$(cat "$T/kpid$N")"; wait "$K_PID" 2>/dev/null; touch "$T/kgo$N"
pn new --repo example-repo --plan "$P" --date "$D"
code_ok "leftovers: a new after a new killed at its write prints CREATED" CREATED
check "leftovers: that new leaves no tmp file beside the note" "$(ls "$ROOT/Projects/example-repo/$D-$P" | grep -c tmp)" 0

# fill and gate read only after they hold the lock: the holder appends a line while each waits, so one that read first would stop or drop it.
ready; fallback; hold note "$NOTE"
spawn "$T/w$N.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk wh "touch '$T/waited$N'; w '$T/free$N'")" \
  python3 -I "$PN" fill --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" --repo-root "$W" --result "$RESF"; W_PID=$SP_PID
seen "$T/waited$N" "$W_PID"
check "callers: fill started while the note is locked waits on the lock" "$(yes_no "$T/waited$N" waited none)" waited
printf 'Holder line %s\n' "$N" >> "$NOTE"
release; reap "$W_PID" "$T/w$N.out"
check "callers: fill lands once the lock is released and keeps the line the holder added" \
  "${STATUS%% *} $(grep -c '^Objective text' "$NOTE") $(grep -cx "Holder line $N" "$NOTE")" "FILLED 1 1"
ready '{"approveIf": null}'; fallback; fill_ --result "$RESF"; hold note "$NOTE"
spawn "$T/w$N.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk wh "touch '$T/waited$N'; w '$T/free$N'")" \
  python3 -I "$PN" gate --note "$NOTE" --scratchpad "$PAD" --args "$ARGS" --result "$RESF"; W_PID=$SP_PID
seen "$T/waited$N" "$W_PID"
check "callers: gate started while the note is locked waits on the lock" "$(yes_no "$T/waited$N" waited none)" waited
printf 'Holder line %s\n' "$N" >> "$NOTE"
release; reap "$W_PID" "$T/w$N.out"
check "callers: gate moves the note to review once the lock is released and keeps the line the holder added" \
  "${STATUS%% *} $(grep -c '^status: review$' "$NOTE") $(grep -cx "Holder line $N" "$NOTE")" "GATE_REVIEW 1 1"

# A fill that waits out the lock wait, shortened through the wait seam, stops with NOTE_CHANGED and the fixed lock detail, and writes no byte of the note.
ready; fallback; keep; hold note "$NOTE"
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 fill_ --result "$RESF"
check "lock stop: a fill that waits past the lock timeout prints NOTE_CHANGED with the fixed lock detail" "$STATUS" \
  "NOTE_CHANGED another writer holds the note, nothing was written, run the same call again"
want_code NOTE_CHANGED && ok "lock stop: that stop exits with fill's NOTE_CHANGED code" || no "lock stop: that stop exits with fill's NOTE_CHANGED code" "exit $CODE"
kept "lock stop: the timed out fill leaves the note untouched"
release

# A state folder inside the vault gets no lock folder: fill stops with ENV and the fixed detail before it writes.
ready; fallback; keep
TOOLKIT_STATE_DIR="$T/vault/state$N" fill_ --result "$RESF"
check "lock safety: fill with a state folder inside the vault prints ENV with the fixed detail" "$STATUS" "ENV the toolkit state folder sits inside the vault, nothing was written"
code_ok "lock safety: that stop exits with fill's ENV code" ENV
kept "lock safety: that fill leaves the note untouched"
check "lock safety: that fill makes no folder inside the vault" "$(yes_no "$T/vault/state$N" made none)" none

fi

if suite_case outcomes; then

run python3 -I "$PN" --outcomes
[ "$OUT" = "args WRITTEN 0
args USAGE 2
args ENV 3
args ARGS_MISSING 10
args NOTE_UNREADABLE 11
args MODELS_FAILED 12
args REFUSED_VALUE 13
args REFUSED_SCRATCHPAD 14
args REFUSED_PATH 15
args ENV_OLD 18
new CREATED 0
new USAGE 2
new ENV 3
new NOTE_UNREADABLE 11
new REFUSED_VALUE 13
new REFUSED_SCRATCHPAD 14
new REFUSED_PATH 15
new TAKEN 16
new NOTE_EXISTS 17
new ENV_OLD 18
new PARENT_UNREADABLE 19
new VAULT_UNREADABLE 20
fill FILLED 0
fill USAGE 2
fill ENV 3
fill NOTE_UNREADABLE 11
fill REFUSED_VALUE 13
fill REFUSED_SCRATCHPAD 14
fill REFUSED_PATH 15
fill ENV_OLD 18
fill SUMMARY_REFUSED 21
fill RESULT_UNREADABLE 22
fill PLAN_MISMATCH 23
fill TICKET_DIFFERS 24
fill REFUSED_STATUS 25
fill REFUSED_NOTE 26
fill RENDER_INVALID 27
fill NOTE_CHANGED 28
fill SUMMARY_MISSING 29
fill SUMMARY_SHAPE 30
fill SUMMARY_STALE 31
gate GATE_APPROVE 0
gate GATE_REVIEW 0
gate USAGE 2
gate ENV 3
gate NOTE_UNREADABLE 11
gate REFUSED_VALUE 13
gate REFUSED_SCRATCHPAD 14
gate REFUSED_PATH 15
gate ENV_OLD 18
gate SUMMARY_REFUSED 21
gate RESULT_UNREADABLE 22
gate PLAN_MISMATCH 23
gate REFUSED_STATUS 25
gate NOTE_CHANGED 28
gate SUMMARY_MISSING 29
gate SUMMARY_SHAPE 30
gate SUMMARY_STALE 31" ] && ok "outcomes: --outcomes lists each subcommand's codes as <subcommand> <CODE> <exit> lines" || no "outcomes" "$OUT"
run python3 -I "$PN" --outcomes nope
code_ok "outcomes: --outcomes with an unknown subcommand is usage" USAGE

fi

if suite_case several-repos; then

case_; several_repos_fixture "$C" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }
ready; fallback; setfm branch "$SR_BRANCH1"
after_line "repos:" "$(printf '  - repo: %s\n    branch: %s\n    mr:\n  - repo: %s\n    branch: %s\n    mr:' "$SR_REPO1" "$SR_BRANCH1" "$SR_REPO2" "$SR_BRANCH2")"
FILL_ROOT="$SR_MAIN1" fill_ --result "$RESF" --ticket issue-48
code_ok "several-repos: a note naming two repos fills" FILLED
line_in "several-repos: a scaffold branch that exists only in the named root is kept" "$NOTE" "branch: $SR_BRANCH1"

fi

suite_end
