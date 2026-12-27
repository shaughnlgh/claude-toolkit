#!/usr/bin/env bash
# Behavior suite for read-back.py. Every case runs the script for real on fixture transcripts copied under a temp Claude config folder,
# with HOME, CLAUDE_CONFIG_DIR, TOOLKIT_STATE_DIR and TOOLKIT_PROJECTS_DIR set to temp folders and CLAUDE_CODE_SESSION_ID set per call.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
RB="$TOOLKIT/scripts/read-back.py"
FX="$HERE/fixtures"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$RB"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID GIT_DIR GIT_WORK_TREE
export HOME="$T/home" TOOLKIT_STATE_DIR="$T/state" TOOLKIT_PROJECTS_DIR="$T/transcripts"
mkdir -p "$HOME" "$TOOLKIT_PROJECTS_DIR"

L=11111111-1111-4111-8111-111111111111
O=33333333-3333-4333-8333-333333333333
PROMPT="> [a prompt that started or resumed this session, not counted]"
PASTED="> [a turn whose pasted text cannot be set apart from typed words, not counted]"

N=0
# Starts a case: its own Claude config folder in folder C.
case_() {
  N=$((N + 1)); C="$T/c$N"; mkdir -p "$C/config/projects"
  export CLAUDE_CONFIG_DIR="$C/config"
}
pad() { echo "$T/sp/-work-repo/$1/scratchpad"; }
# place <projects folder> <fixture>: copies the fixture as the lead's transcript and prints its path.
place() { mkdir -p "$CLAUDE_CONFIG_DIR/projects/$1" && cp "$FX/$2" "$CLAUDE_CONFIG_DIR/projects/$1/$L.jsonl" && echo "$CLAUDE_CONFIG_DIR/projects/$1/$L.jsonl"; }
# rb [args]: runs as the lead from its own scratchpad.
rb() { run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$RB" --scratchpad "$(pad "$L")" "$@"; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
line_ok() { if [ "$STATUS" = "$2" ] && want_code "${2%% *}"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
# shows <name> <lines>: the lines appear in the output in that order.
shows() { case "$OUT" in *"$2"*) ok "$1" ;; *) no "$1" "missing: $2" ;; esac; }
# hides <name> <text>: the run printed items and none of its lines holds the text.
hides() {
  case "$OUT" in *"$2"*) no "$1" "printed: $2" ;; *) if [ "${STATUS%% *}" = READBACK ]; then ok "$1"; else no "$1" "$STATUS"; fi ;; esac
}
# shows_only <name> <lines> <text>: the lines appear and the text does not.
shows_only() { case "$OUT" in *"$3"*) no "$1" "printed: $3" ;; *"$2"*) ok "$1" ;; *) no "$1" "missing: $2" ;; esac; }
# crafted <A|B> <path>: writes one typed turn of about 600 KB in that crafted paste shape, then a compaction, to the path.
crafted() {
  python3 -I - "$1" "$2" "$L" <<'PY'
import json, sys
shape, path, sid = sys.argv[1:]
real = 'Check <pasted_content id="813a">one</pasted_content id="813a"> '
if shape == "A":
    text = real + "".join('<pasted_content id="d%d">' % i for i in range(24000)) + ' CRAFTEDSECRET</pasted_content id="813a"> end'
else:
    text = real + "words <" + " " * 600000 + 'CRAFTEDSECRET</pasted_content id="813a"> end'
base = {"isSidechain": False, "sessionId": sid, "userType": "external", "entrypoint": "cli"}
turn = dict(base, type="user", uuid="dddddddd-0000-4000-8000-000000000001", timestamp="2026-01-01T13:00:01.000Z", origin={"kind": "human"}, promptSource="typed", turnOrigin="human", message={"role": "user", "content": text})
cut = {"type": "system", "subtype": "compact_boundary", "uuid": "dddddddd-0000-4000-8000-000000000002", "timestamp": "2026-01-01T13:00:02.000Z", "sessionId": sid, "content": "Conversation compacted"}
with open(path, "w") as f:
    f.write(json.dumps(turn) + "\n" + json.dumps(cut) + "\n")
PY
}
# rb_cpu5: runs as the lead with at most 5 seconds of CPU time, so a kill on SIGXCPU leaves a nonzero CODE.
rb_cpu5() { OUT="$(ulimit -t 5; env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$RB" --scratchpad "$(pad "$L")")"; CODE=$?; STATUS="${OUT%%$'\n'*}"; }
# crafted_ok <name> <path>: the run printed exactly one pasted item line, within its CPU time.
crafted_ok() {
  if [ "$CODE" = 0 ] && [ "$OUT" = "READBACK 1 items from $2"$'\nitem 2026-01-01T13:00:01Z pasted\n'"$PASTED" ]; then ok "$1"; else no "$1" "exit $CODE: ${OUT:0:200}"; fi
}

if suite_case printed; then

case_; P="$(place -work-repo lead.jsonl)"; rb
line_ok "the status line names the absolute path of the file read and counts the items before the compaction" "READBACK 12 items from $P"
shows "a typed turn prints with its time" $'item 2026-01-01T10:00:02Z typed\n> Merge the fixture piece when green\n'
shows "a queued turn prints as typed" $'item 2026-01-01T10:00:03Z typed\n> Also update the docs\n'
shows "a turn holding single and double quotes prints verbatim" $'item 2026-01-01T10:00:04Z typed\n> He said "ship it" and it\'s \'fine\'\n'
shows_only "a pasted span prints as the pasted marker and not its text" $'> Look at this [pasted text, 3 lines, not typed by the user] and fix it\n' "PASTEDTEXT"
shows_only "a slash command prints the slash marker and its name and args, not its expanded body" $'item 2026-01-01T10:00:06Z slash\n> [a slash command, not counted]\n> /example:crawl fix the login bug\n' "SLASHBODY"
shows "a local slash command prints its name and args from its tags" $'item 2026-01-01T10:00:07Z slash\n> [a slash command, not counted]\n> /model opus\n'
shows "a ! input prints the bang marker and the command" $'item 2026-01-01T10:00:08Z bang\n> [a ! input, not counted]\n> ! git status --short\n'
shows "a form answer prints its question and label" $'item 2026-01-01T10:00:10Z form\n> question: Merge the piece now?\n> answer: Yes, merge it\n'
shows "a file with one line that is not JSON still prints the rest" $'item 2026-01-01T10:00:02Z typed\n'
case_; P="$(place -work-repo lead.jsonl)"; sed 's|</pasted_content id=\\"1\\">|</pasted_content>|' "$FX/lead.jsonl" >"$P"
if grep -qF '</pasted_content>' "$P"; then rb
  shows_only "a pasted span closed by a bare tag prints only the pasted item line and not its pasted text" $'item 2026-01-01T10:00:05Z pasted\n'"$PASTED"$'\nitem ' "PASTEDTEXT"
  hides "a pasted span closed by a bare tag does not print the typed words around it" "Look at this"
else no "a pasted span closed by a bare tag prints only the pasted item line and not its pasted text" "the copy holds no bare close tag"; fi

fi

if suite_case pastes; then

case_; place -work-repo pastes.jsonl >/dev/null; rb
shows_only "tags inside one real paste stay masked and the typed words around it print" $'item 2026-01-01T12:00:01Z typed\n> Check this [pasted text, 3 lines, not typed by the user] and fix it\n' "PASTEINNER"
shows_only "a paste whose bytes close and reopen a block with the session's id prints only the pasted item line" $'item 2026-01-01T12:00:02Z pasted\n'"$PASTED"$'\nitem ' "PASTETWOBLOCKS"
shows_only "a paste whose bytes hold a lone closing tag with the session's id prints only the pasted item line" $'item 2026-01-01T12:00:03Z pasted\n'"$PASTED"$'\nitem ' "PASTELONECLOSE"
shows_only "a typed turn holding a lone closing tag prints only the pasted item line" $'item 2026-01-01T12:00:04Z pasted\n'"$PASTED"$'\nitem ' "TYPEDLONECLOSE"
shows_only "a typed turn holding a lone opening tag prints only the pasted item line" $'item 2026-01-01T12:00:05Z pasted\n'"$PASTED"$'\nitem ' "TYPEDLONEOPEN"
shows_only "a block whose tags differ in letter case prints only the pasted item line" $'item 2026-01-01T12:00:06Z pasted\n'"$PASTED"$'\nitem ' "PASTECASE"
shows_only "a block whose opening tag carries extra spaces prints only the pasted item line" $'item 2026-01-01T12:00:07Z pasted\n'"$PASTED"$'\nitem ' "PASTESPACEOPEN"
shows_only "a block whose closing tag carries a space after the slash prints only the pasted item line" $'item 2026-01-01T12:00:08Z pasted\n'"$PASTED"$'\nitem ' "PASTESPACECLOSE"
shows_only "a block whose tags carry a double space before the id prints only the pasted item line" $'item 2026-01-01T12:00:09Z pasted\n'"$PASTED"$'\nitem ' "PASTEDOUBLESPACE"
shows_only "a block whose opening and closing ids differ prints only the pasted item line" $'item 2026-01-01T12:00:10Z pasted\n'"$PASTED"$'\nitem ' "PASTEIDS"
shows_only "a turn with two real pastes prints only the pasted item line" $'item 2026-01-01T12:00:11Z pasted\n'"$PASTED"$'\nitem ' "TYPEDBETWEEN"
shows_only "a single paste prints as typed with the words around it and the pasted marker" $'item 2026-01-01T12:00:12Z typed\n> Check this [pasted text, 2 lines, not typed by the user] and fix it\n' "PASTECLEAN"
shows "a typed turn that says pasted content in plain words prints verbatim" $'item 2026-01-01T12:00:13Z typed\n> I pasted content earlier, see above'
shows_only "a turn whose only paste tag carries a space after the opening bracket prints only the pasted item line" $'> I pasted content earlier, see above\nitem 2026-01-01T12:00:13Z pasted\n'"$PASTED"$'\nitem ' "PASTELONESPACED"
shows_only "a turn whose only paste tag joins its two words with a hyphen prints only the pasted item line" $'item 2026-01-01T12:00:13Z pasted\n'"$PASTED"$'\nitem 2026-01-01T12:00:13Z pasted\n'"$PASTED" "PASTELONEHYPHEN"
case_; P="$(place -work-repo pastes.jsonl)"; crafted A "$P"; rb_cpu5
crafted_ok "a 600 KB turn holding thousands of paste openings with distinct ids reads as one pasted item line within 5 seconds of CPU time" "$P"
case_; P="$(place -work-repo pastes.jsonl)"; crafted B "$P"; rb_cpu5
crafted_ok "a 600 KB turn holding a tag opener followed by a long run of spaces reads as one pasted item line within 5 seconds of CPU time" "$P"

fi

if suite_case boundaries; then

case_; P="$(place -work-repo lead.jsonl)"
sed -n '43p' "$FX/lead.jsonl" | sed 's/000000000042/000000000044/; s/10:00:42[.]000Z/10:00:44.000Z/' >>"$P"
rb
line_ok "two compactions cut at the newer one, so a turn typed between them is counted" "READBACK 13 items from $P"
shows "a turn typed between two compactions prints" $'item 2026-01-01T10:00:43Z typed\n> AFTERCOMPACT keep going'

fi

if suite_case prompt; then

case_; place -work-repo lead.jsonl >/dev/null; rb
shows_only "a first prompt with sessionKind bg prints only the prompt marker" $'item 2026-01-01T10:00:01Z prompt\n'"$PROMPT" "BGFIRST"
shows_only "a later resume prompt with sessionKind bg prints only the prompt marker" $'item 2026-01-01T10:00:11Z prompt\n'"$PROMPT" "BGRESUME"
shows_only "a resume prompt with sessionKind bg that begins with a slash prints only the prompt marker" $'item 2026-01-01T10:00:12Z prompt\n'"$PROMPT" "BGSLASH"
shows_only "a resume prompt with sessionKind bg shaped like a bash-input block prints only the prompt marker" $'item 2026-01-01T10:00:13Z prompt\n'"$PROMPT" "BGBANG"

fi

if suite_case "not printed"; then

case_; place -work-repo lead.jsonl >/dev/null; rb
hides "not printed: a slash record that is a sidechain" NPSLASHSIDECHAIN
hides "not printed: a slash record that is isMeta" NPSLASHMETA
hides "not printed: a slash record of another session id" NPSLASHOTHERSESSION
hides "not printed: a bang record of another session id" NPBANGOTHERSESSION
hides "not printed: a bang record with a peer origin" NPBANGPEER
hides "not printed: a peer message" NPPEER
hides "not printed: a cross-session message" NPCROSS
hides "not printed: a task notification" NPTASK
hides "not printed: a tool result" NPTOOLRESULT
hides "not printed: a Skill injected text record" NPSKILL
hides "not printed: a compaction summary" NPCOMPACTSUMMARY
hides "not printed: a sidechain record" NPSIDECHAIN
hides "not printed: a record of another session id" NPOTHERSESSION
hides "not printed: an accepted suggestion" NPSUGGESTION
hides "not printed: an sdk prompt" NPSDK
hides "not printed: a bash-stdout record" NPBASHSTDOUT
hides "not printed: a local-command-stdout record" NPLOCALSTDOUT
hides "not printed: a system reminder" NPREMINDER
hides "not printed: a usage-limit note" NPUSAGELIMIT
hides "not printed: a form whose call input carries answers" NPFORMINPUT
hides "not printed: a form result marked is_error" NPFORMERROR
hides "not printed: a form result that is a rejection" NPFORMREJECT
hides "not printed: an isMeta form result" NPFORMMETA
hides "not printed: an empty string turn" "item 2026-01-01T10:00:41Z"
hides "not printed: a turn after the newest compaction without --all" AFTERCOMPACT

fi

if suite_case options; then

case_; P="$(place -work-repo lead.jsonl)"; rb --all
if [ "$STATUS" = "READBACK 13 items from $P" ]; then shows "--all prints the turn after the newest compaction" $'item 2026-01-01T10:00:43Z typed\n> AFTERCOMPACT keep going'; else no "--all prints the turn after the newest compaction" "$STATUS"; fi
rb --limit 2
if [ "$STATUS" = "READBACK 2 items from $P" ] && [ "${OUT##*$'\n'}" = "more: 10 older items not printed" ]; then
  shows_only "--limit prints the newest items oldest first and counts the rest" $'item 2026-01-01T10:00:12Z prompt\n'"$PROMPT"$'\nitem 2026-01-01T10:00:13Z prompt\n' "10:00:11Z"
else no "--limit prints the newest items oldest first and counts the rest" "$STATUS | ${OUT##*$'\n'}"; fi
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$RB" --scratchpad "$(pad "$L")" --scratchpad "$(pad "$L")"
code_ok "a repeated --scratchpad is a usage error" USAGE

fi

if suite_case outcomes; then

case_; P="$(place -work-repo no-compaction.jsonl)"; rb
line_ok "a transcript with no compaction gives NONE" "NONE no compaction in $P"
case_; place -work-repo lead.jsonl >/dev/null
run env -u CLAUDE_CODE_SESSION_ID python3 -I "$RB" --scratchpad "$(pad "$L")"
code_ok "a missing session variable gives NOTSELF" NOTSELF
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$RB" --scratchpad "$(pad "$O")"
code_ok "a scratchpad of another session gives NOTSELF" NOTSELF
run env CLAUDE_CODE_SESSION_ID="$L" python3 -I "$RB" --scratchpad "$T/sp/-work-repo/$L/other"
code_ok "a folder in this session's folder that is not named scratchpad gives NOTSELF" NOTSELF
case_; rb
code_ok "no transcript gives NOTRANSCRIPT" NOTRANSCRIPT
case_; mkdir -p "$TOOLKIT_PROJECTS_DIR/-work-repo"; cp "$FX/lead.jsonl" "$TOOLKIT_PROJECTS_DIR/-work-repo/$L.jsonl"; rb
code_ok "a transcript only under the TOOLKIT_PROJECTS_DIR folder gives NOTRANSCRIPT" NOTRANSCRIPT
case_; place -work-a lead.jsonl >/dev/null; place -work-b lead.jsonl >/dev/null; rb
code_ok "two transcripts with the session id give AMBIGUOUS" AMBIGUOUS
case_; place -work-repo worker.jsonl >/dev/null; rb
code_ok "a worker transcript gives WORKER" WORKER
case_; mkdir -p "$C/real"; mv "$C/config" "$C/real/config"; ln -s "$C/real/config" "$C/config"; place -work-repo lead.jsonl >/dev/null; rb
code_ok "a config folder reached through a symlink reads the file" READBACK
line_ok "the status line names the real path of the file read" "READBACK 12 items from $C/real/config/projects/-work-repo/$L.jsonl"

fi

if suite_case several-repos; then

case_; several_repos_fixture "$C" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }
P="$(place "$(printf '%s' "$SR_PROJECTS" | tr '/' '-')" lead.jsonl)"
cd "$SR_PROJECTS" && rb; cd "$T" || exit 3
line_ok "several-repos: a lead transcript under a projects-root folder that holds two repos is read" "READBACK 12 items from $P"

fi

suite_end
