#!/usr/bin/env bash
# Behavior suite for direct-steps.py. Every case runs the script for real on a fixture plan note under a scratch vault root folder,
# with HOME, CLAUDE_CONFIG_DIR and TOOLKIT_STATE_DIR in temporary folders and facts written through the script itself.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
DS="$TOOLKIT/scripts/direct-steps.py"
NR="$TOOLKIT/scripts/note-record.py"
STATE="$TOOLKIT/scripts/state.py"
VP="$TOOLKIT/scripts/validate-plan.py"
FXN="$TOOLKIT/scripts/tests/validate-plan/fixtures/2026-01-01-example-feature/plan - example-feature.md"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
SUITE_SCRIPT="$DS"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset TOOLKIT_TEST_SEAMS TOOLKIT_STATE_TEST_KINDS TOOLKIT_STATE_TEST_STAMP TOOLKIT_NOTE_RECORD_TEST_BETWEEN TOOLKIT_NOTE_RECORD_TEST_HELD TOOLKIT_NOTE_RECORD_TEST_WAIT TZ
export CLAUDE_CODE_SESSION_ID=d4d4d4d4-0000-4000-8000-000000000004
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/unused-state"
ROOT="$T/vault/AI"
SP="$T/$CLAUDE_CODE_SESSION_ID/scratchpad"
mkdir -p "$HOME/.claude" "$CLAUDE_CONFIG_DIR" "$ROOT" "$SP"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
SEEN="$T/seen"
: > "$SEEN"

P=example-feature
N=0 C="" NOTE=""

# mk [route] [status]: a fresh case folder under the root folder, its own state folder, empty scratchpad input files, and the fixture note
# with that route (execute when absent, none when empty), that status (in-progress when absent) and the ceiling mr.
mk() {
  N=$((N + 1)); C="$ROOT/c$N"
  mkdir -p "$C"
  export TOOLKIT_STATE_DIR="$T/state$N"
  rm -f "$SP/direct-step-text-$P.md" "$SP/direct-step-paths-$P.md" "$SP/direct-step-capture-$P.md"
  NOTE="$C/plan - $P.md"
  sed -e "s/^status: planning\$/status: ${2-in-progress}/" -e 's/^approved:$/approved: 2026-01-01/' "$FXN" \
    | R="${1-execute}" awk '{ print } /^approved:/ { if (ENVIRON["R"] != "") print "route: " ENVIRON["R"]; print "ceiling: mr" }' > "$NOTE"
}
# several: a hand Edit that gives the note two repos entries.
several() { awk '/^repos:$/ { print; print "  - repo: one"; print "    branch: b1"; print "  - repo: two"; print "    branch: b2"; next } { print }' \
  "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# after_changes <line>: a hand Edit that puts the line right after the Plan Changes During Execution heading.
after_changes() { E="$1" awk '{ print } /^## Plan Changes During Execution$/ { print ENVIRON["E"] }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# in_objective <line>: a hand Edit that puts the line in the Objective section.
in_objective() { E="$1" awk '{ print } /^## Objective$/ { print ENVIRON["E"] }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; }
# ds <subcommand> [args]: runs direct-steps.py and records "<subcommand> <outcome code>" in SEEN.
ds() { run python3 -I "$DS" "$@"; printf '%s %s\n' "$1" "${STATUS%% *}" >> "$SEEN"; }
put_() { ds put --note "$NOTE" --plan "$P" --scratchpad "$SP" "$@"; }
rd() { ds read --note "$NOTE" --plan "$P" "$@"; }
sq() { ds ship-question --note "$NOTE" --plan "$P"; }
# step <step> <state> [words]: one put through a fresh text file.
step() { [ -z "${3:-}" ] || printf '%s\n' "$3" > "$SP/direct-step-text-$P.md"; put_ --step "$1" --state "$2"; }
paths() { printf '%s\n' "$@" > "$SP/direct-step-paths-$P.md"; put_ --paths; }
capture() { printf '%s\n' "$@" > "$SP/direct-step-capture-$P.md"; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }
line_of() { printf '%s\n' "$OUT" | grep "^$1" || true; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
facts_n() { python3 -I "$STATE" get --plan "${2:-$P}" --kind "$1" --history | sed 1d | grep -c . || true; }
changes() { awk '/^## Plan Changes During Execution$/ { f = 1; next } f && /^## / { exit } f' "$NOTE"; }
block() { awk '/^## Run status$/ { f = 1; next } f && /^## / { exit } f' "$NOTE"; }
frontmatter() { awk 'NR == 1 || !/^---$/ { print } /^---$/ && NR > 1 { exit }' "$NOTE"; }
count() { printf '%s\n' "$1" | grep -cxF "$2" || true; }
# seam <script body>: a test seam script that note-record.py's writer runs between its temporary file and its hash check.
seam() { printf '%s\n' "$1" > "$T/seam$N.sh"; printf 'bash %s' "$T/seam$N.sh"; }

if suite_case put; then
mk; step build done "3 files"
code_ok "put: done on build prints WROTE" WROTE
check "put: done on build writes one direct-step fact" "$(facts_n direct-step)" 1
check "put: done on build adds no Plan Changes line" "$(changes | grep -c .)" 0
has "put: the Run status block shows the straight to execute step" "$(block)" "- Straight to execute step: step build, state done, text 3 files"
mk; step docs skipped "no docs this time"
check "put: skipped writes the fact" "$(facts_n direct-step)" 1
has "put: skipped writes the Step skipped line with the user's words" "$(changes)" 'Step skipped: docs: "no docs this time"'
mk; put_ --step check --state skipped --e2e-skip
code_ok "put: --e2e-skip prints WROTE" WROTE
has "put: --e2e-skip writes the e2e skip line" "$(changes)" "Step skipped: check (e2e: skip)"
mk; step "red team" later "after lunch"
check "put: later writes the fact" "$(facts_n direct-step)" 1
check "put: later writes no Plan Changes line" "$(changes | grep -c .)" 0
mk; put_ --step tests --state deferred
code_ok "put: deferred tests prints WROTE" WROTE
has "put: deferred tests writes the Validation deferred line" "$(changes)" "Validation deferred: tests (needs the seat)"
mk; before="$(sha "$NOTE")"; put_ --step build --state deferred
code_ok "put: deferred on build prints REFUSED_VALUE" REFUSED_VALUE
check "put: deferred on build writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
put_ --step build --state reopened
code_ok "put: --state reopened prints USAGE" USAGE
put_ --step build
code_ok "put: --step with no --state prints USAGE" USAGE
put_ --step docs --state done --e2e-skip
code_ok "put: --e2e-skip outside a check skip prints REFUSED_VALUE" REFUSED_VALUE
put_ --reopen --step build --state done
code_ok "put: --reopen with --step prints REFUSED_VALUE" REFUSED_VALUE
put_ --reopen --paths
code_ok "put: --reopen with --paths prints REFUSED_VALUE" REFUSED_VALUE
mk; step remember skipped "not worth a page"
has "put: skipped remember writes the Step skipped line" "$(changes)" 'Step skipped: remember: "not worth a page"'
has "put: skipped remember writes the Remember line in the same write" "$(changes)" 'Remember: skipped by the user: "not worth a page"'
fi

if suite_case paths; then
mk; paths src/a.sh src/b.sh src/a.sh
code_ok "paths: put --paths prints WROTE" WROTE
check "paths: one fact per distinct path" "$(facts_n direct-changed-path)" 2
check "paths: --paths adds no Plan Changes line" "$(changes | grep -c .)" 0
mk; paths src/a.sh ../outside.sh
code_ok "paths: a path with .. prints REFUSED_VALUE" REFUSED_VALUE
check "paths: the refused list writes no fact" "$(facts_n direct-changed-path)" 0
paths /etc/hosts
code_ok "paths: a path with a leading slash prints REFUSED_VALUE" REFUSED_VALUE
paths .claude/worktrees/x/a.sh
code_ok "paths: a path under the worktrees folder prints REFUSED_VALUE" REFUSED_VALUE
paths "$(printf 'a\tb.sh')"
code_ok "paths: a path with a control character prints REFUSED_VALUE" REFUSED_VALUE
: > "$SP/direct-step-paths-$P.md"; put_ --paths
code_ok "paths: an empty paths file prints REFUSED_VALUE" REFUSED_VALUE
check "paths: no refused list wrote a fact" "$(facts_n direct-changed-path)" 0
fi

if suite_case inputs; then
mk; before="$(sha "$NOTE")"
printf 'one\ntwo\n' > "$SP/direct-step-text-$P.md"; put_ --step build --state done
code_ok "inputs: a text file with two lines prints REFUSED_VALUE" REFUSED_VALUE
rm -f "$SP/direct-step-text-$P.md"; printf 'words\n' > "$SP/other.md"; put_ --step build --state done
code_ok "inputs: a text file under another name prints REFUSED_VALUE" REFUSED_VALUE
mkdir -p "$T/not-a-session/scratchpad"; printf 'words\n' > "$T/not-a-session/scratchpad/direct-step-text-$P.md"
ds put --note "$NOTE" --plan "$P" --scratchpad "$T/not-a-session/scratchpad" --step build --state done
code_ok "inputs: a scratchpad not named for a session id prints REFUSED_VALUE" REFUSED_VALUE
printf 'words\n' > "$T/elsewhere"; ln -s "$T/elsewhere" "$SP/direct-step-text-$P.md"; put_ --step build --state done
code_ok "inputs: a text file that is a link prints REFUSED_VALUE" REFUSED_VALUE
rm -f "$SP/direct-step-text-$P.md"
mkdir -p "$T/real-pad" "$T/link$N/$CLAUDE_CODE_SESSION_ID"; printf 'words\n' > "$T/real-pad/direct-step-text-$P.md"
ln -s "$T/real-pad" "$T/link$N/$CLAUDE_CODE_SESSION_ID/scratchpad"
ds put --note "$NOTE" --plan "$P" --scratchpad "$T/link$N/$CLAUDE_CODE_SESSION_ID/scratchpad" --step build --state done
code_ok "inputs: a scratchpad that is a link prints REFUSED_VALUE" REFUSED_VALUE
check "inputs: each refused input leaves the note bytes and the fact count unchanged" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
fi

if suite_case refusals; then
for case in "none|" "direct-drive|direct-drive" "direct-chain|direct-chain"; do
  mk "${case#*|}"; before="$(sha "$NOTE")"; step build done "3 files"
  code_ok "refusals: put on a note with route ${case%%|*} prints REFUSED_NOTE" REFUSED_NOTE
  check "refusals: put on a note with route ${case%%|*} writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
done
mk execute approved; step build done "3 files"
code_ok "refusals: put on an approved note prints REFUSED_NOTE" REFUSED_NOTE
mk; mkdir -p "$T/outside"; cp "$NOTE" "$T/outside/plan - $P.md"
ds put --note "$T/outside/plan - $P.md" --plan "$P" --scratchpad "$SP" --step build --state done
code_ok "refusals: a note outside the notes root prints REFUSED_VALUE" REFUSED_VALUE
mk; step build done "3 files"
awk '{ print } /^## Run status$/ { print "a hand line" }' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"
before="$(sha "$NOTE")"; step tests done "exit 0"
code_ok "refusals: put on a note whose Run status section holds its own text prints REFUSED_NOTE" REFUSED_NOTE
check "refusals: that refused put writes no fact and leaves the note unchanged" "$(sha "$NOTE") $(facts_n direct-step)" "$before 1"
fi

if suite_case several; then
mk; several; before="$(sha "$NOTE")"; step build done "3 files"
code_ok "several: put on a several-repos note prints REFUSED_NOTE" REFUSED_NOTE
check "several: the refused put writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
rd
code_ok "several: read on a several-repos note prints REFUSED_NOTE" REFUSED_NOTE
fi

if suite_case old-version; then
mk; after_changes "Step done: build: 3 files"; before="$(sha "$NOTE")"; step tests done "make test exit 0"
code_ok "old-version: put on a note with an older Step done line and no step fact prints REFUSED_NOTE" REFUSED_NOTE
has "old-version: the refusal names finishing on the older version" "$STATUS" "finish it on that version"
has "old-version: the refusal names starting again through crawl" "$STATUS" "start the work again through crawl"
check "old-version: the refused put writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
rd
code_ok "old-version: read on that note prints REFUSED_NOTE" REFUSED_NOTE
sq
code_ok "old-version: ship-question on that note prints REFUSED_NOTE" REFUSED_NOTE
mk; after_changes 'Step later: docs: "tomorrow"'; rd
code_ok "old-version: read on a note with only an older Step later line prints REFUSED_NOTE" REFUSED_NOTE
mk; after_changes "Changed path: src/a.sh"; rd
code_ok "old-version: read on a note with only an older Changed path line prints REFUSED_NOTE" REFUSED_NOTE
mk; in_objective "Step done: build: 3 files"; rd
check "old-version: a Step done line outside Plan Changes refuses nothing" "$STATUS" "OWED next build"
mk; step build done "3 files"; after_changes "Step done: tests: by hand"; rd
check "old-version: a hand-written Step done line on a note with a step fact refuses nothing" "$STATUS" "OWED next tests"
fi

if suite_case dual-write; then
mk; step build done "3 files"
run env EDIT_NOTE="$NOTE" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(seam 'printf "x\n" >> "$EDIT_NOTE"')" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --step tests --state deferred
printf 'put %s\n' "${STATUS%% *}" >> "$SEEN"
code_ok "dual-write: a note changed during the line write prints NOTE_CHANGED" NOTE_CHANGED
check "dual-write: the changed note gets no fact" "$(facts_n direct-step)" 1
rd; has "dual-write: after the changed note tests reads owed" "$(line_of Owed:)" "tests"

mk; step build done "3 files"
run env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(seam 'chmod 400 "$TOOLKIT_STATE_DIR/state.db"; chmod 500 "$TOOLKIT_STATE_DIR"')" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --step tests --state deferred
printf 'put %s\n' "${STATUS%% *}" >> "$SEEN"
chmod 700 "$TOOLKIT_STATE_DIR"; chmod 600 "$TOOLKIT_STATE_DIR/state.db"
code_ok "dual-write: a refused fact after the line prints STATE_REFUSED" STATE_REFUSED
has "dual-write: the refusal says the line is written and the fact is not" "$STATUS" "the note line is written and the fact is not"
check "dual-write: the note holds the Validation deferred line" "$(count "$(changes)" "Validation deferred: tests (needs the seat)")" 1
rd
has "dual-write: with the fact refused tests reads owed" "$(line_of Owed:)" "tests"
check "dual-write: with the fact refused the read is not SETTLED" "$STATUS" "OWED next tests"
put_ --step tests --state deferred
code_ok "dual-write: the same call after the permission returns prints WROTE" WROTE
check "dual-write: the rerun leaves the line once" "$(count "$(changes)" "Validation deferred: tests (needs the seat)")" 1

mk; : > "$T/count$N"
run env EDIT_NOTE="$NOTE" COUNT="$T/count$N" \
  TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(seam 'n=$(($(wc -l < "$COUNT") + 1)); echo x >> "$COUNT"; [ "$n" -lt 2 ] || printf "x\n" >> "$EDIT_NOTE"')" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --step tests --state deferred
printf 'put %s\n' "${STATUS%% *}" >> "$SEEN"
code_ok "dual-write: a note changed only on the second write prints NOTE_CHANGED" NOTE_CHANGED
has "dual-write: the second-write refusal says the fact is written" "$STATUS" "the fact is written and the status block is not refreshed"
check "dual-write: the note holds the line after a second-write refusal" "$(count "$(changes)" "Validation deferred: tests (needs the seat)")" 1
rd; check "dual-write: after a second-write refusal tests reads deferred to the seat" "$(line_of Deferred)" "Deferred to the seat: tests"
fi

if suite_case session; then
mk; before="$(sha "$NOTE")"
run env -u CLAUDE_CODE_SESSION_ID python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --step tests --state deferred
printf 'put %s\n' "${STATUS%% *}" >> "$SEEN"
code_ok "session: put with no CLAUDE_CODE_SESSION_ID prints STATE_REFUSED" STATE_REFUSED
check "session: that put leaves the note bytes unchanged and writes no fact" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
ds put --note "$NOTE" --plan "$P" --scratchpad "$T/e5e5e5e5-0000-4000-8000-000000000005/scratchpad" --step tests --state deferred
code_ok "session: another session's scratchpad prints REFUSED_VALUE" REFUSED_VALUE
fi

if suite_case frontmatter; then
mk; before="$(frontmatter)"
bad=""
step build done "3 files"; [ "${STATUS%% *}" = WROTE ] || bad="$bad build:$STATUS"
step docs skipped "none needed"; [ "${STATUS%% *}" = WROTE ] || bad="$bad docs:$STATUS"
put_ --step tests --state deferred; [ "${STATUS%% *}" = WROTE ] || bad="$bad tests:$STATUS"
paths a.sh; [ "${STATUS%% *}" = WROTE ] || bad="$bad paths:$STATUS"
put_ --reopen; [ "${STATUS%% *}" = WROTE ] || bad="$bad reopen:$STATUS"
rs="$STATUS"
check "frontmatter: every put in the chain prints WROTE" "$bad" ""
check "frontmatter: puts leave every frontmatter byte unchanged" "$(frontmatter)" "$before"
check "frontmatter: the reopen status names build and the docs step it kept skipped" "$rs" "WROTE reopened build (kept skipped: docs)"
rd
check "frontmatter: after the reopen docs stays skipped and is marked as skipped before the seat fix" "$(line_of Done:)" "Done: docs (skipped before the seat fix)"
check "frontmatter: after the reopen build, red team, check and remember are owed" "$(line_of Owed:)" "Owed: build, red team, check, remember"
check "frontmatter: after the reopen tests stays deferred to the seat" "$(line_of Deferred)" "Deferred to the seat: tests"
fi

if suite_case argv; then
mk; ds put --note "$TOOLKIT/scripts/state.py" --plan "$P" --scratchpad "$SP" --step build --state done
code_ok "argv: an argument holding a toolkit script path prints USAGE" USAGE
fi

if suite_case read; then
mk; rd
code_ok "read: read with no facts prints OWED" OWED
check "read: with no facts the next step is build" "$STATUS" "OWED next build"
check "read: with no facts every step is owed" "$(line_of Owed:)" "Owed: build, tests, red team, check, docs, remember"
check "read: with no facts nothing is done" "$(line_of Done:)" "Done: none"
mk; step docs done "README"; step build done "3 files"; step tests skipped "no tests here"; step check later "after the demo"
rd
check "read: Done lists done and skipped steps in step order" "$(line_of Done:)" "Done: build, tests (skipped), docs"
check "read: Owed lists owed and later steps in step order" "$(line_of Owed:)" "Owed: red team, check (later), remember"
check "read: the next step is the first owed one" "$STATUS" "OWED next red team"
step "red team" done "panel 3"; step remember done "Remember: x"
rd
code_ok "read: only later steps left prints LATER" LATER
check "read: LATER names no next step" "$STATUS" "LATER next none"
step check skipped "no browser"; put_ --step tests --state deferred
rd
code_ok "read: every step done, deferred or skipped prints SETTLED" SETTLED
check "read: the deferred step sits on the Deferred line" "$(line_of Deferred)" "Deferred to the seat: tests"
step tests done "seat run exit 0"; rd
check "read: a done fact after a deferred one reads done" "$(line_of Deferred)" "Deferred to the seat: none"
has "read: tests reads done after its deferred fact" "$(line_of Done:)" "build, tests, red team"
mk; step docs later "tomorrow"; step docs done "README"; rd
has "read: a done fact after a later fact reads done" "$(line_of Done:)" "docs"
lacks "read: the later step leaves the Owed line once done" "$(line_of Owed:)" "docs"
fi

if suite_case reopen; then
mk; for s in build tests "red team" docs remember; do step "$s" done "evidence"; done; put_ --step check --state deferred
put_ --reopen
code_ok "reopen: put --reopen prints WROTE" WROTE
check "reopen: --reopen writes no Plan Changes line" "$(changes | grep . | grep -vxc 'Validation deferred: check (needs the seat)')" 0
rd
check "reopen: the next step is build" "$STATUS" "OWED next build"
check "reopen: build, tests, red team and docs are owed" "$(line_of Owed:)" "Owed: build, tests, red team, docs"
check "reopen: check stays deferred" "$(line_of Deferred)" "Deferred to the seat: check"
for s in build tests "red team" docs; do step "$s" done "again"; done; rd
code_ok "reopen: done facts after the reopen read SETTLED" SETTLED
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; put_ --reopen
for s in build tests "red team"; do step "$s" done "again"; done; step docs skipped "skip it"; rd
code_ok "reopen: a skipped fact for docs and done facts for the rest read SETTLED" SETTLED
has "reopen: the skipped docs step sits on the Done line" "$(line_of Done:)" "docs (skipped)"
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; put_ --reopen
for s in build tests docs; do step "$s" done "again"; done; step "red team" later "after lunch"; rd
code_ok "reopen: a later fact for red team and done facts for the others read LATER" LATER
mk; for s in build "red team" check docs remember; do step "$s" done "evidence"; done; put_ --step tests --state deferred; put_ --reopen; rs="$STATUS"; rd
check "reopen: with tests deferred --reopen leaves tests deferred" "$(line_of Deferred)" "Deferred to the seat: tests"
check "reopen: with tests deferred tests is not owed" "$(line_of Owed:)" "Owed: build, red team, docs"
check "reopen: with tests deferred the status line names build, red team and docs" "$rs" "WROTE reopened build, red team, docs"
mk; paths old.sh; step build done "x"; put_ --reopen; paths new.sh; capture old.sh new.sh
rd --scratchpad "$SP" --capture --since-reopen
code_ok "reopen: --capture --since-reopen with a path recorded before the reopen prints UNRECORDED" UNRECORDED
check "reopen: the path recorded before the reopen is unrecorded" "$(printf '%s\n' "$OUT" | grep '^unrecorded:')" "unrecorded: old.sh"
capture new.sh; rd --scratchpad "$SP" --capture --since-reopen
code_ok "reopen: a path recorded after the reopen counts as recorded" OWED
fi

if suite_case reopen-read; then
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; put_ --reopen; rd
for s in build tests "red team" docs; do has "reopen-read: reopened $s reads owed" "$(line_of Owed:)" "$s"; done
fi

if suite_case reopen-one; then
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; put_ --reopen; step build done "fixed"; rd
lacks "reopen-one: a done fact closes the reopened build step" "$(line_of Owed:)" "build"
check "reopen-one: the other reopened steps stay owed" "$(line_of Owed:)" "Owed: tests, red team, docs"
fi

if suite_case reopen-keeps-skips; then
mk; step build done "x"; step tests done "x"; step "red team" skipped "no panel"; step check done "x"; step docs skipped "no docs"
step remember done "x"; put_ --reopen
check "reopen-keeps-skips: the status line names the reopened steps and the steps kept skipped" "$STATUS" \
  "WROTE reopened build, tests (kept skipped: red team, docs)"
rd
check "reopen-keeps-skips: skipped red team and docs stay off the Owed line" "$(line_of Owed:)" "Owed: build, tests"
check "reopen-keeps-skips: the next step is build" "$STATUS" "OWED next build"
has "reopen-keeps-skips: the Done line marks red team as skipped before the seat fix" "$(line_of Done:)" "red team (skipped before the seat fix)"
has "reopen-keeps-skips: the Done line marks docs as skipped before the seat fix" "$(line_of Done:)" "docs (skipped before the seat fix)"
fi

if suite_case reopen-skipped-build; then
mk; step build skipped "no code"; step tests done "x"; step "red team" skipped "no panel"; step docs skipped "no docs"
step check done "x"; step remember done "x"; put_ --reopen
check "reopen-skipped-build: the status line names build as was skipped and the steps kept skipped" "$STATUS" \
  "WROTE reopened build (was skipped), tests (kept skipped: red team, docs)"
rd
check "reopen-skipped-build: the next step is build" "$STATUS" "OWED next build"
check "reopen-skipped-build: a skipped build is owed again" "$(line_of Owed:)" "Owed: build, tests"
check "reopen-skipped-build: the Done line holds the earlier skips and the done steps the reopen left" "$(line_of Done:)" \
  "Done: red team (skipped before the seat fix), check, docs (skipped before the seat fix), remember"
fi

if suite_case reopen-later-build; then
mk; step build later "after lunch"; step tests done "x"; put_ --reopen
check "reopen-later-build: a later build gets no was skipped mark" "$STATUS" "WROTE reopened build, tests"
fi

if suite_case reopen-done-owed; then
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; put_ --reopen
check "reopen-done-owed: the status line names build, tests, red team and docs" "$STATUS" "WROTE reopened build, tests, red team, docs"
fi

if suite_case reopen-keeps-later; then
mk; step build done "x"; step tests done "x"; step "red team" later "after lunch"; step docs done "x"; step check done "x"
step remember done "x"; put_ --reopen
check "reopen-keeps-later: the status line leaves out the later red team step" "$STATUS" "WROTE reopened build, tests, docs"
rd
check "reopen-keeps-later: the Owed line lists the reopened steps and red team as later" "$(line_of Owed:)" "Owed: build, tests, red team (later), docs"
check "reopen-keeps-later: the Done line holds only the steps the reopen left done" "$(line_of Done:)" "Done: check, remember"
check "reopen-keeps-later: the read stays OWED with build next" "$STATUS" "OWED next build"
fi

if suite_case reopen-rerun; then
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done
run env EDIT_NOTE="$NOTE" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(seam 'printf "x\n" >> "$EDIT_NOTE"')" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --reopen
printf 'put %s\n' "${STATUS%% *}" >> "$SEEN"
code_ok "reopen-rerun: a note changed during the reopen's note write prints NOTE_CHANGED" NOTE_CHANGED
has "reopen-rerun: that refusal says the facts are written" "$STATUS" "the fact is written and the status block is not refreshed"
put_ --reopen
check "reopen-rerun: the same call again names every step the first call reopened" "$STATUS" "WROTE reopened build, tests, red team, docs"
fi

if suite_case reopen-rerun-skipped-build; then
mk; step build skipped "no code"; for s in tests "red team" check docs remember; do step "$s" done "evidence"; done
run env EDIT_NOTE="$NOTE" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(seam 'printf "x\n" >> "$EDIT_NOTE"')" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --reopen
printf 'put %s\n' "${STATUS%% *}" >> "$SEEN"
put_ --reopen
check "reopen-rerun-skipped-build: the same call again still marks build as was skipped" "$STATUS" \
  "WROTE reopened build (was skipped), tests, red team, docs"
mk; step build skipped "no code"; put_ --reopen; step build done "fixed"; put_ --reopen
check "reopen-rerun-skipped-build: a build done after a reopen gets no was skipped mark on the next reopen" "$STATUS" "WROTE reopened build"
fi

if suite_case reopen-owed-stays; then
mk; step build done "x"; put_ --reopen
check "reopen-owed-stays: the status line names only build" "$STATUS" "WROTE reopened build"
rd
check "reopen-owed-stays: every step is owed after the reopen" "$(line_of Owed:)" "Owed: build, tests, red team, check, docs, remember"
fi

if suite_case reopen-skip-after; then
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; put_ --reopen
for s in build tests "red team"; do step "$s" done "again"; done; step docs skipped "skip it"; rd
check "reopen-skip-after: a skip recorded after the reopen keeps the plain skipped mark" "$(line_of Done:)" \
  "Done: build, tests, red team, check, docs (skipped), remember"
fi

if suite_case reopen-check-skip-plain; then
mk; for s in build tests "red team" docs; do step "$s" done "evidence"; done; put_ --step check --state skipped --e2e-skip
step remember skipped "nothing to keep"; put_ --reopen; rd
check "reopen-check-skip-plain: skipped check and remember keep the plain skipped mark after a reopen" "$(line_of Done:)" \
  "Done: check (skipped), remember (skipped)"
fi

if suite_case reopen-ship-question; then
mk; for s in build "red team" check remember; do step "$s" done "evidence"; done; step docs skipped "no docs"
put_ --step tests --state deferred; put_ --reopen; step build done "fixed"; step "red team" done "panel"; sq
code_ok "reopen-ship-question: a settled note after the reopen prints QUESTION" QUESTION
check "reopen-ship-question: the question's Done line marks docs as skipped before the seat fix" "$(printf '%s\n' "$OUT" | sed -n 2p)" \
  "Done: build, red team, check, docs (skipped before the seat fix), remember"
fi

if suite_case reopen-refusals; then
for case in "none|" "direct-drive|direct-drive" "approved|"; do
  if [ "${case%%|*}" = approved ]; then mk execute approved; else mk "${case#*|}"; fi
  before="$(sha "$NOTE")"; put_ --reopen
  code_ok "reopen-refusals: --reopen on a ${case%%|*} note prints REFUSED_NOTE" REFUSED_NOTE
  check "reopen-refusals: --reopen on a ${case%%|*} note writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
done
mk; several; before="$(sha "$NOTE")"; put_ --reopen
code_ok "reopen-refusals: --reopen on a several-repos note prints REFUSED_NOTE" REFUSED_NOTE
check "reopen-refusals: --reopen on a several-repos note writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
mk; after_changes "Step done: build: 3 files"; before="$(sha "$NOTE")"; put_ --reopen
code_ok "reopen-refusals: --reopen on an old-version note prints REFUSED_NOTE" REFUSED_NOTE
check "reopen-refusals: --reopen on an old-version note writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
mk; mkdir -p "$T/outside$N"; cp "$NOTE" "$T/outside$N/plan - $P.md"
ds put --note "$T/outside$N/plan - $P.md" --plan "$P" --scratchpad "$SP" --reopen
code_ok "reopen-refusals: --reopen on a note outside the notes root prints REFUSED_VALUE" REFUSED_VALUE
check "reopen-refusals: --reopen outside the notes root writes no fact" "$(facts_n direct-step)" 0
before="$(sha "$NOTE")"; ds put --note "$NOTE" --plan "$P" --scratchpad "$T/not-a-session/scratchpad" --reopen
code_ok "reopen-refusals: --reopen with a scratchpad not named for a session id prints REFUSED_VALUE" REFUSED_VALUE
check "reopen-refusals: --reopen with a bad scratchpad writes nothing" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
fi

# The 11c order itself lives in execute-flow prose, which no suite runs. This case proves the state that order relies on:
# a done put on a deferred step followed by a refused outcome record leaves the step done and the seat cap in place.
if suite_case seat-done-then-refused-record; then
mk; for s in build "red team" check docs remember; do step "$s" done "evidence"; done
put_ --step tests --state deferred; step tests done "seat run exit 0"
run python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary "not an outcome" --session "$CLAUDE_CODE_SESSION_ID"
check "seat-done-then-refused-record: the outcome record is refused" "${STATUS%% *}" REFUSED_VALUE
rd
check "seat-done-then-refused-record: the done fact stands with nothing deferred" "$(line_of Deferred)" "Deferred to the seat: none"
check "seat-done-then-refused-record: the note still holds the Validation deferred line" "$(count "$(changes)" "Validation deferred: tests (needs the seat)")" 1
lacks "seat-done-then-refused-record: the note holds no Seat run passed line, so the seat cap holds" "$(changes)" "Seat run passed:"
fi

if suite_case capture; then
mk; paths a.sh; capture a.sh b.sh; rd --scratchpad "$SP" --capture
code_ok "capture: a capture path with no fact prints UNRECORDED" UNRECORDED
check "capture: UNRECORDED names the path" "$(printf '%s\n' "$OUT" | grep '^unrecorded:')" "unrecorded: b.sh"
rd --capture
code_ok "capture: --capture with no --scratchpad prints USAGE" USAGE
fi

if suite_case other-plan; then
mk; step build done "3 files"
P2=other-plan; mkdir -p "$C/o"
sed -e "s/^plan: $P\$/plan: $P2/" "$NOTE" > "$C/o/plan - $P2.md"
for s in tests "red team" check docs remember; do printf 'x\n' > "$SP/direct-step-text-$P2.md"
  ds put --note "$C/o/plan - $P2.md" --plan "$P2" --scratchpad "$SP" --step "$s" --state done; done
rd
check "other-plan: facts of another plan change nothing" "$(line_of Owed:)" "Owed: tests, red team, check, docs, remember"
fi

if suite_case ship-question; then
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done; sq
code_ok "ship-question: a settled note prints QUESTION" QUESTION
has "ship-question: the question names the ceiling" "$OUT" "Go into the ship flow now, up to the ceiling mr?"
has "ship-question: the question prints Owed none" "$OUT" "Owed: none"
has "ship-question: the question prints the yes line" "$OUT" '- `run the ship flow` or `yes`: ships the slice up to that ceiling (recommended).'
has "ship-question: the question prints the no line" "$OUT" '- `no`: nothing ships. Ask for the ship flow by name when you are ready.'
mk; step build done "x"; sq
code_ok "ship-question: an owed step prints STEPS_OWED" STEPS_OWED
mk; for s in build tests check docs remember; do step "$s" done "evidence"; done; step "red team" later "after lunch"; sq
code_ok "ship-question: a step left for later prints STEPS_OWED" STEPS_OWED
mk; for s in build tests "red team" check docs remember; do step "$s" done "evidence"; done
sed 's/^ceiling: mr$/ceiling:/' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; sq
code_ok "ship-question: a blank ceiling prints NO_CEILING" NO_CEILING
sed 's/^ceiling:$/ceiling: push/' "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; sq
code_ok "ship-question: a ceiling outside none, mr and merge prints NO_CEILING" NO_CEILING
fi

if suite_case real-use; then
mk; bad=""
for s in build tests "red team" docs remember; do
  step "$s" done "evidence for $s"; [ "${STATUS%% *}" = WROTE ] || bad="$bad $s:$STATUS"
  python3 -I "$VP" "$NOTE" >/dev/null 2>&1 || bad="$bad validate-after-$s"
done
put_ --step check --state skipped --e2e-skip; [ "${STATUS%% *}" = WROTE ] || bad="$bad check:$STATUS"
paths src/a.sh docs/b.md; [ "${STATUS%% *}" = WROTE ] || bad="$bad paths:$STATUS"
check "real-use: every put prints WROTE and the note validates after each" "$bad" ""
rd; code_ok "real-use: the chain reads SETTLED" SETTLED
sq; code_ok "real-use: the chain prints the ship question" QUESTION
python3 -I "$VP" "$NOTE" >/dev/null 2>&1; check "real-use: validate-plan.py passes on the note" "$?" 0
rd; code_ok "real-use: a second read after the chain still reads SETTLED" SETTLED
fi

if suite_case lock; then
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
# hold <path>: a process, PID HP, that holds the note's lock until the case touches $T/release$N.
hold() {
  nr_py 'import os, time
try:
    nr.lock_note(A[0])
except BaseException as e:
    raise SystemExit("hold: %s: %s" % (type(e).__name__, e))
open(A[1], "w").close()
end = time.monotonic() + 60
while not os.path.exists(A[2]) and time.monotonic() < end:
    time.sleep(0.05)' "$1" "$T/held$N" "$T/release$N" &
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

# A note-record record and a direct-steps put on one note, made to meet at the write: the put starts while the record holds its temp file.
mk; S="$T/sig$N"; mkdir -p "$S"
spawn "$S/a.out" env TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk a "touch '$S/a-paused'; w '$S/b-paused'")" \
  python3 -I "$NR" record --note "$NOTE" --plan "$P" --summary 'execute-flow run started'; A_PID=$SP_PID
seen "$S/a-paused" "$A_PID"
spawn "$S/b.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk bh "touch '$S/b-held$N' '$S/b-paused'; w '$S/a-done'")" \
  TOOLKIT_NOTE_RECORD_TEST_BETWEEN="$(sk bb "touch '$S/b-paused'; w '$S/a-done'")" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --step tests --state deferred; B_PID=$SP_PID
reap "$A_PID" "$S/a.out"; A_STATUS="${STATUS%% *}"; touch "$S/a-done"
reap "$B_PID" "$S/b.out"
check "lock: a record that reports RECORDED beside an interleaved put keeps its sessions entry in the note" \
  "$A_STATUS $(grep -c 'summary: "execute-flow run started"' "$NOTE")" "RECORDED 1"
check "lock: the interleaved put waited on the lock" "$(yes_no "$S/b-held$N" waited none)" waited
check "lock: the interleaved put lands its Validation deferred line once on its first call" \
  "${STATUS%% *} $(count "$(changes)" "Validation deferred: tests (needs the seat)")" "WROTE 1"

# put reads only after it holds the lock: the holder appends a line while put waits, so a put that read first would stop or drop it.
mk; hold "$NOTE"
spawn "$T/w$N.out" env TOOLKIT_NOTE_RECORD_TEST_HELD="$(sk wh "touch '$T/waited$N'; w '$T/free$N'")" \
  python3 -I "$DS" put --note "$NOTE" --plan "$P" --scratchpad "$SP" --step tests --state deferred; W_PID=$SP_PID
seen "$T/waited$N" "$W_PID"
check "callers: put started while the note is locked waits on the lock" "$(yes_no "$T/waited$N" waited none)" waited
printf 'Holder line %s\n' "$N" >> "$NOTE"
release; reap "$W_PID" "$T/w$N.out"
check "callers: put lands its line and its fact once the lock is released and keeps the line the holder added" \
  "${STATUS%% *} $(count "$(changes)" "Validation deferred: tests (needs the seat)") $(facts_n direct-step) $(grep -cx "Holder line $N" "$NOTE")" "WROTE 1 1 1"

# A put that waits out the lock wait, shortened through the wait seam, stops with NOTE_CHANGED and the fixed lock detail, and writes no fact and no byte of the note.
mk; before="$(sha "$NOTE")"; hold "$NOTE"
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 put_ --step tests --state deferred
check "lock stop: a put that waits past the lock timeout prints NOTE_CHANGED with the fixed lock detail" "$STATUS" \
  "NOTE_CHANGED another writer holds the note, nothing was written, run the same call again"
want_code NOTE_CHANGED && ok "lock stop: that stop exits with put's NOTE_CHANGED code" || no "lock stop: that stop exits with put's NOTE_CHANGED code" "exit $CODE"
check "lock stop: the timed out put leaves the note untouched and writes no fact" "$(sha "$NOTE") $(facts_n direct-step)" "$before 0"
release

# A state folder inside the vault gets no lock folder: put stops with the STATE_REFUSED it printed before the lock.
mk; before="$(sha "$NOTE")"; export TOOLKIT_STATE_DIR="$T/vault/state$N"
put_ --step tests --state deferred
if [ "$STATUS" = "STATE_REFUSED REFUSED_LOCATION state folder $T/vault/state$N is inside the vault $T/vault" ] && want_code STATE_REFUSED; then
  ok "lock safety: put with a state folder inside the vault prints STATE_REFUSED with REFUSED_LOCATION"
else
  no "lock safety: put with a state folder inside the vault prints STATE_REFUSED with REFUSED_LOCATION" "$STATUS (exit $CODE)"
fi
check "lock safety: that put leaves the note untouched and makes no folder there" "$(sha "$NOTE") $(yes_no "$T/vault/state$N" made none)" "$before none"
fi

if suite_case outcomes; then
listed="$(python3 -I "$DS" --outcomes)"
missing="$(sort -u "$SEEN" | while read -r sub code; do grep -qE "^$sub $code [0-9]+\$" <<<"$listed" || echo "$sub:$code"; done | tr '\n' ' ')"
check "outcomes: --outcomes lists each observed subcommand and code pair" "$missing" ""
for sub in put read ship-question; do
  check "outcomes: --outcomes $sub lists USAGE, ENV and ENV_OLD" "$(python3 -I "$DS" --outcomes "$sub" | awk '$2 == "USAGE" || $2 == "ENV" || $2 == "ENV_OLD"' | wc -l | tr -d ' ')" 3
done
check "outcomes: --outcomes lists the UNRECORDED exit" "$(printf '%s\n' "$listed" | grep '^read UNRECORDED ')" "read UNRECORDED 19"
fi

suite_end
