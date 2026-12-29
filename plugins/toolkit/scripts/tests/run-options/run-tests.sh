#!/usr/bin/env bash
# Behavior suite for run-options.py. Every case runs the script for real on a fixture plan note under a scratch vault root folder,
# with HOME, CLAUDE_CONFIG_DIR and TOOLKIT_STATE_DIR in temporary folders and each case's scratchpad at <tmp>/pads/<n>/<session id>/scratchpad.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
RO="$TOOLKIT/scripts/run-options.py"
FXN="$TOOLKIT/scripts/tests/validate-plan/fixtures/2026-01-01-example-feature/plan - example-feature.md"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
SUITE_SCRIPT="$RO"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID TOOLKIT_TEST_SEAMS TOOLKIT_NOTE_RECORD_TEST_BETWEEN TOOLKIT_NOTE_RECORD_TEST_HELD TOOLKIT_NOTE_RECORD_TEST_WAIT TOOLKIT_MODELS_FILE TOOLKIT_MODELS_TEMPLATE GIT_DIR GIT_WORK_TREE
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/state"
ROOT="$T/vault/AI"
mkdir -p "$HOME/.claude" "$CLAUDE_CONFIG_DIR" "$ROOT"
printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"

A=aaaaaaaa-1111-4111-8111-111111111111
B=bbbbbbbb-2222-4222-8222-222222222222
P=example-feature
KEYS_RE='ceiling|worker_model|verifier_model|verifier_effort|session_model|session_effort|nits|tests|e2e|tag_merge|thread_mode|draft_mr'
# The twelve run option keys in the script's KEYS order, holding the values that ANSWERS writes.
ALL12='ceiling: mr
worker_model: opus
verifier_model: opus
verifier_effort: high
session_model: opus
session_effort: high
nits: fix
tests: required
e2e: skip
tag_merge: false
thread_mode: manual
draft_mr: false'
ENUM5='ceiling: mr
nits: fix
tests: required
e2e: skip
tag_merge: false'
ANSWERS=(--answer stop=mr --answer testing=unit --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer session=opus-high
  --answer threads=ready-manual)
OWED_ALL='OWED 7 in 2 calls, the cache filled no key
1 stop none mr merge merge-tag
1 testing unit unit-e2e manual
1 nits fix skip
1 worker default opus sonnet fable
2 verifier default opus-xhigh opus-high sonnet-high
2 session opus-high opus-xhigh sonnet-high fable-high
2 threads ready-manual draft-manual ready-auto draft-auto'
N=0 C="" NOTE="" PAD="" CACHE=""

# mk [run option lines]: a fresh case folder under the root folder, a fresh scratchpad with no cache, and the fixture note with those
# lines before its tags key.
mk() {
  N=$((N + 1)); C="$ROOT/c$N"; PAD="$T/pads/$N/$A/scratchpad"; CACHE="$PAD/flow-run-options"
  mkdir -p "$C" "$PAD"
  NOTE="$C/plan - $P.md"
  E="${1:-}" awk '/^tags:/ && ENVIRON["E"] != "" { print ENVIRON["E"] } { print }' "$FXN" > "$NOTE"
}
# without <key>...: the ALL12 lines without the named keys.
without() { local IFS='|'; printf '%s\n' "$ALL12" | grep -vE "^($*):"; }
ro() { run env CLAUDE_CODE_SESSION_ID="$A" python3 -I "$RO" "$@"; }
owed_() { ro owed --plan "$P" --note "$NOTE" --scratchpad "$PAD" "$@"; }
wr() { ro write --note "$NOTE" --plan "$P" --scratchpad "$PAD" "$@"; }
# rk: the note's run option lines, in file order.
rk() { awk 'NR == 1 && /^---$/ { f = 1; next } f && /^---$/ { exit } f' "$NOTE" | grep -E "^($KEYS_RE):"; }
sorted_rk() { rk | LC_ALL=C sort; }
sorted() { printf '%s\n' "$1" | LC_ALL=C sort; }
cache_() { if [ -e "$CACHE" ]; then cat "$CACHE"; else echo "no cache"; fi; }
sha() { shasum -a 256 "$1" | cut -d' ' -f1; }
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
line_ok() { if [ "$STATUS" = "$2" ] && want_code "${2%% *}"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
check() { if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "got [$2] want [$3]"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
starts() { case "$2" in "$3"*) ok "$1" ;; *) no "$1" "[$2] does not start with [$3]" ;; esac; }

if suite_case all-keys; then

mk "$ALL12"; owed_
line_ok "all-keys: a note with all twelve keys owes nothing" "NOTHING_OWED the cache filled no key"
mk "$ALL12"; before="$(sha "$NOTE")"; wr
code_ok "all-keys: write with no answers prints WRITTEN" WRITTEN
check "all-keys: write with no answers leaves the note byte for byte" "$(sha "$NOTE")" "$before"
check "all-keys: the cache lines match the note" "$(cache_)" "plan: $P
$ALL12"

fi

if suite_case no-keys; then

mk; owed_
check "no-keys: a note with no run option key owes every question, placed in two calls" "$OUT" "$OWED_ALL"
want_code OWED && ok "no-keys: OWED exits with its listed code" || no "no-keys: OWED exit" "$CODE"
mk; wr "${ANSWERS[@]}"
line_ok "no-keys: write with every answer writes twelve note keys" "WRITTEN 12 note keys, cache $CACHE: ceiling, worker_model, verifier_model, verifier_effort, session_model, session_effort, nits, tests, e2e, tag_merge, thread_mode, draft_mr"
check "no-keys: the note holds each answered key in key order" "$(rk)" "$ALL12"
check "no-keys: the cache holds each answered key" "$(cache_)" "plan: $P
$ALL12"

fi

if suite_case cache-only; then

mk; before="$(sha "$NOTE")"; wr --cache-only "${ANSWERS[@]}"
code_ok "cache-only: write --cache-only with every answer prints WRITTEN" WRITTEN
line_ok "cache-only: write --cache-only counts and names no note key" "WRITTEN 0 note keys, cache $CACHE: no key"
check "cache-only: the note stays byte for byte" "$(sha "$NOTE")" "$before"
check "cache-only: the cache holds every answer" "$(cache_)" "plan: $P
$ALL12"
wr
code_ok "cache-only: a later plain write with no answers prints WRITTEN" WRITTEN
check "cache-only: the later plain write puts every answered key on the note" "$(rk)" "$ALL12"
owed_
code_ok "cache-only: owed then owes nothing" NOTHING_OWED

mk "$ALL12"; printf 'plan: %s\nceiling: none\n' "$P" > "$CACHE"; before="$(sha "$NOTE")"; wr --cache-only
code_ok "cache-only resume: write --cache-only on a note with all twelve keys prints WRITTEN" WRITTEN
check "cache-only resume: the note stays byte for byte" "$(sha "$NOTE")" "$before"
check "cache-only resume: the cache is rewritten from the note" "$(cache_)" "plan: $P
$ALL12"

mk; wr --cache-only --answer stop=mr --answer testing=unit --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer session=opus-high
line_ok "cache-only: a missing answer is STILL_OWED" "STILL_OWED no answer for threads"
check "cache-only: STILL_OWED writes no cache" "$(cache_)" "no cache"
mk; wr --cache-only --partial --answer tests=unit
code_ok "cache-only: --cache-only with --partial is usage" USAGE

mk; before="$(sha "$NOTE")"; wr --cache-only "${ANSWERS[@]}"
code_ok "cache lost: write --cache-only with every answer prints WRITTEN" WRITTEN
rm -f "$CACHE"; wr
line_ok "cache lost: a plain write with no answers names every question id" "STILL_OWED no answer for stop, testing, nits, session, worker, verifier, threads"
check "cache lost: the STILL_OWED write leaves the note byte for byte" "$(sha "$NOTE")" "$before"
wr "${ANSWERS[@]}"
code_ok "cache lost: the same plain write with the same answers prints WRITTEN" WRITTEN
check "cache lost: the plain write puts every answered key on the note" "$(rk)" "$ALL12"

fi

if suite_case stop; then

mk "$(without tag_merge)"; owed_
check "stop: a held ceiling with no tag_merge owes stop alone" "$OUT" "OWED 1 in 1 calls, the cache filled no key
1 stop none mr merge merge-tag"
wr --answer stop=merge-tag
code_ok "stop: --answer stop=merge-tag prints WRITTEN" WRITTEN
check "stop: the note gains tag_merge true and keeps ceiling mr" "$(rk | grep -E '^(ceiling|tag_merge):')" "ceiling: mr
tag_merge: true"

fi

if suite_case variants; then

mk "$(without tests e2e)"; owed_
check "variants: a note with neither tests nor e2e owes testing" "$OUT" "OWED 1 in 1 calls, the cache filled no key
1 testing unit unit-e2e manual"
mk "$(without tests)"; owed_
check "variants: a note with e2e and no tests owes tests" "$OUT" "OWED 1 in 1 calls, the cache filled no key
1 tests unit manual"
mk "$(without e2e)"; owed_
check "variants: a note with tests and no e2e owes e2e" "$OUT" "OWED 1 in 1 calls, the cache filled no key
1 e2e skip e2e"
mk "$(without nits thread_mode draft_mr)"; owed_
check "variants: a note with neither thread key owes threads" "$OUT" "OWED 2 in 1 calls, the cache filled no key
1 nits fix skip
1 threads ready-manual draft-manual ready-auto draft-auto"
mk "$(without nits thread_mode)"; owed_
check "variants: a note with draft_mr and no thread_mode owes thread-mode" "$OUT" "OWED 2 in 1 calls, the cache filled no key
1 nits fix skip
1 thread-mode manual automatic"
mk "$(without nits draft_mr)"; owed_
check "variants: a note with thread_mode and no draft_mr owes draft-mr" "$OUT" "OWED 2 in 1 calls, the cache filled no key
1 nits fix skip
1 draft-mr ready draft"

fi

if suite_case enum-gate; then

mk "$(without worker_model verifier_model verifier_effort thread_mode draft_mr)"; owed_
line_ok "enum-gate: worker, verifier and thread questions are not owed while every enum key is held" "NOTHING_OWED the cache filled no key"
mk "$(without nits worker_model)
worker_model:"; owed_
check "enum-gate: a bare worker_model line counts as answered" "$OUT" "OWED 1 in 1 calls, the cache filled no key
1 nits fix skip"

mk "$ENUM5"; owed_
line_ok "enum-gate: all five enum keys and no session pair owe nothing without --session" "NOTHING_OWED the cache filled no key"
before="$(sha "$NOTE")"; wr
code_ok "enum-gate: a plain write with no answers on that note prints WRITTEN" WRITTEN
check "enum-gate: that write leaves the note byte for byte" "$(sha "$NOTE")" "$before"
mk "$ENUM5"; owed_ --session
check "enum-gate: --session owes the session question alone" "$OUT" "OWED 1 in 1 calls, the cache filled no key
1 session opus-high opus-xhigh sonnet-high fable-high"
wr --cache-only --session --answer session=opus-high
code_ok "enum-gate: write --cache-only --session with the session answer prints WRITTEN" WRITTEN
check "enum-gate: the cache holds the session pair" "$(grep -E '^session_' "$CACHE")" "session_model: opus
session_effort: high"
mk "$(without nits session_model session_effort)"; owed_
check "enum-gate: a note that lacks nits and the session pair owes nits and session without --session" "$OUT" "OWED 2 in 1 calls, the cache filled no key
1 nits fix skip
1 session opus-high opus-xhigh sonnet-high fable-high"

fi

if suite_case bare; then

mk 'ceiling:
session_model:
session_effort:
nits:
tests:
e2e:
tag_merge:
thread_mode:
draft_mr:
worker_model: opus
verifier_model: opus
verifier_effort: high'; owed_
check "bare: bare enum, session and thread keys count as absent" "$OUT" "OWED 5 in 2 calls, the cache filled no key
1 stop none mr merge merge-tag
1 testing unit unit-e2e manual
1 nits fix skip
1 session opus-high opus-xhigh sonnet-high fable-high
2 threads ready-manual draft-manual ready-auto draft-auto"
wr --answer stop=mr --answer testing=unit --answer nits=fix --answer session=opus-high --answer threads=ready-manual
code_ok "bare: write with those answers prints WRITTEN" WRITTEN
check "bare: each bare line is replaced in place and no key is written twice" "$(rk)" "ceiling: mr
session_model: opus
session_effort: high
nits: fix
tests: required
e2e: skip
tag_merge: false
thread_mode: manual
draft_mr: false
worker_model: opus
verifier_model: opus
verifier_effort: high"

fi

if suite_case cache-fill; then

mk; printf 'plan: %s\n%s\n' "$P" "$ALL12" > "$CACHE"; owed_
line_ok "cache-fill: a cache for the same plan fills every gap" "NOTHING_OWED the cache filled ceiling, worker_model, verifier_model, verifier_effort, session_model, session_effort, nits, tests, e2e, tag_merge, thread_mode, draft_mr"
mk; printf 'plan: other-plan\n%s\n' "$ALL12" > "$CACHE"; owed_
check "cache-fill: a cache for another plan fills nothing" "$OUT" "$OWED_ALL"
mk; printf 'plan:\ntests: required\nsession_model: opus\nsession_effort: high\n' > "$CACHE"; owed_
check "cache-fill: a blank-plan cache fills nothing" "$OUT" "$OWED_ALL"

fi

if suite_case held; then

for pair in ceiling=merge tag_merge=true nits=skip tests=manual e2e=required worker_model=sonnet; do
  mk "$ALL12"; before="$(sha "$NOTE")"; wr --partial --set "$pair"
  line_ok "held: --set $pair on a note that holds ${pair%%=*} is NOT_OWED" "NOT_OWED the note or this plan's cache already holds ${pair%%=*}"
  check "held: --set $pair leaves the note byte for byte" "$(sha "$NOTE")" "$before"
done
mk "$(without worker_model verifier_model verifier_effort)
worker_model:
verifier_model:
verifier_effort:"; before="$(sha "$NOTE")"; wr --partial --set worker_model=opus
line_ok "held: --partial --set worker_model on a note holding a blank worker_model is NOT_OWED" "NOT_OWED the note or this plan's cache already holds worker_model"
check "held: that refusal leaves the note byte for byte" "$(sha "$NOTE")" "$before"

fi

if suite_case refusals; then

mk; wr --answer stop=mr --answer testing=unit --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer session=opus-high
line_ok "refusals: a missing answer is STILL_OWED" "STILL_OWED no answer for threads"
mk "$(without nits)"; before="$(sha "$NOTE")"; wr --answer nits=fix --answer stop=mr
line_ok "refusals: an answer to a question that is not owed is NOT_OWED" "NOT_OWED the question stop is not owed for this plan"
check "refusals: NOT_OWED leaves the note byte for byte" "$(sha "$NOTE")" "$before"
mk "$(without nits)"; wr --answer nits=maybe
code_ok "refusals: an unknown option id is REFUSED_VALUE" REFUSED_VALUE
mk "$(without nits worker_model)"; wr --answer nits=fix --set worker_model=haiku
code_ok "refusals: --set worker_model=haiku is REFUSED_VALUE" REFUSED_VALUE
mk "$(without nits)"; before="$(sha "$NOTE")"; wr --set nits=
code_ok "refusals: an empty --set nits= is REFUSED_VALUE" REFUSED_VALUE
check "refusals: the empty --set leaves the note byte for byte and writes no cache" "$(sha "$NOTE") $(cache_)" "$before no cache"
mk "$(without ceiling)"; printf 'plan: %s\nceiling: always\n' "$P" > "$CACHE"; owed_
code_ok "refusals: a cache value outside the vocabulary is REFUSED_VALUE" REFUSED_VALUE
mk "$(without nits)
nits: maybe"; owed_
code_ok "refusals: a note value outside the vocabulary is REFUSED_VALUE" REFUSED_VALUE

mk "$ALL12"; mkdir -p "$T/outside$N"; cp "$NOTE" "$T/outside$N/plan - $P.md"; ro owed --plan "$P" --note "$T/outside$N/plan - $P.md" --scratchpad "$PAD"
code_ok "refusals: owed on a note outside the notes root is REFUSED_VALUE" REFUSED_VALUE
mk "$ALL12"; sed "s/^plan: $P\$/plan: other-plan/" "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"; wr --cache-only
code_ok "refusals: write --cache-only on a note whose plan key differs is REFUSED_VALUE" REFUSED_VALUE
check "refusals: that refusal writes no cache" "$(cache_)" "no cache"
mk; cp "$NOTE" "$C/plan - other-plan.md"; ro write --note "$C/plan - other-plan.md" --plan "$P" --scratchpad "$PAD" --cache-only "${ANSWERS[@]}"
code_ok "refusals: write --cache-only on a note with another file name is REFUSED_VALUE" REFUSED_VALUE

REST=(--answer testing=unit --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer threads=ready-manual)
mk; wr "${REST[@]}" --answer session=opus-high --set ceiling=merge
line_ok "refusals: --set ceiling alone leaves the stop question STILL_OWED" "STILL_OWED no answer for stop"
check "refusals: that STILL_OWED write puts no key on the note" "$(rk | grep -c .)" "0"
mk; wr "${REST[@]}" --answer session=opus-high --set ceiling=merge --set tag_merge=true
code_ok "refusals: --set for both stop keys in place of the answer prints WRITTEN" WRITTEN
check "refusals: the note holds both free-text stop keys" "$(rk | grep -E '^(ceiling|tag_merge):')" "ceiling: merge
tag_merge: true"
mk; wr --answer stop=mr --answer testing=unit --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer threads=ready-manual \
  --set session_model=sonnet
line_ok "refusals: --set session_model alone leaves the session question STILL_OWED" "STILL_OWED no answer for session"
mk; wr --answer stop=mr --answer testing=unit --answer nits=fix --answer worker=opus --answer session=opus-high --answer threads=ready-manual \
  --set verifier_model=opus
line_ok "refusals: --set verifier_model alone leaves the verifier question STILL_OWED" "STILL_OWED no answer for verifier"
mk; wr --answer stop=mr --answer testing=unit --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer session=opus-high \
  --set thread_mode=manual
line_ok "refusals: --set thread_mode alone leaves the threads question STILL_OWED" "STILL_OWED no answer for threads"
mk; wr --answer stop=mr --answer nits=fix --answer worker=opus --answer verifier=opus-high --answer session=opus-high --answer threads=ready-manual \
  --set tests=required
line_ok "refusals: --set tests alone leaves the testing question STILL_OWED" "STILL_OWED no answer for testing"

mk "$ENUM5"; before="$(sha "$NOTE")"; wr --session --answer session=opus-high --set session_effort=max
code_ok "refusals: --set session_effort beside the session answer is NOT_OWED for the doubled key" NOT_OWED
has "refusals: the doubled key refusal names session_effort" "$STATUS" "session_effort"
check "refusals: the doubled key refusal leaves the note byte for byte" "$(sha "$NOTE")" "$before"
mk "$ENUM5"; wr --session --set session_model=opus --set session_effort=max
code_ok "refusals: --set for both session keys in place of the answer prints WRITTEN" WRITTEN
check "refusals: the note holds both free-text session keys" "$(rk | grep -E '^session_' | LC_ALL=C sort)" "session_effort: max
session_model: opus"

fi

if suite_case partial; then

mk "$(without tests nits worker_model)"; wr --partial --answer tests=unit
line_ok "partial: the testing-gate shape writes tests alone" "WRITTEN 1 note keys, cache untouched: tests"
check "partial: the note holds tests required and still lacks nits and worker_model" "$(rk | grep -cE '^(nits|worker_model):') $(rk | grep -E '^tests:')" "0 tests: required"
check "partial: a scratchpad that held no cache still holds none" "$(cache_)" "no cache"
mk "$(without tests e2e nits worker_model)"; wr --partial --answer tests=unit
check "partial: with e2e also absent it writes tests and leaves e2e absent" "$(rk | grep -cE '^e2e:') $(rk | grep -E '^tests:')" "0 tests: required"
mk "$(without tests nits worker_model)
tests: manual"; before="$(sha "$NOTE")"; wr --partial --answer tests=unit
code_ok "partial: the testing-gate shape on a note holding tests manual is NOT_OWED" NOT_OWED
check "partial: that refusal leaves the note byte for byte" "$(sha "$NOTE")" "$before"

mk; wr --partial --answer stop=mr --answer nits=fix
code_ok "partial: the wayfinder shape prints WRITTEN" WRITTEN
check "partial: the wayfinder shape writes ceiling, tag_merge and nits only" "$(sorted_rk)" "$(sorted 'ceiling: mr
nits: fix
tag_merge: false')"
mk; wr --partial --answer stop=mr --answer nits=fix --answer session=opus-high
check "partial: the wayfinder shape with the session answer writes the session pair as well" "$(sorted_rk)" "$(sorted 'ceiling: mr
nits: fix
tag_merge: false
session_model: opus
session_effort: high')"

mk "$(without tests nits worker_model)"; printf 'plan: other-plan\n%s\n' "$ALL12" > "$CACHE"; before="$(sha "$CACHE")"
wr --partial --answer tests=unit
check "partial: another plan's cache keeps its sha256 and the note holds tests required" "$(sha "$CACHE") $(rk | grep -E '^tests:')" "$before tests: required"
mk "$(without tests nits worker_model)"; printf 'plan:\nticket: none\nticket_work: fix-thing\n' > "$CACHE"; before="$(sha "$CACHE")"
wr --partial --answer tests=unit
check "partial: a blank-plan cache keeps its sha256 and the note holds tests required" "$(sha "$CACHE") $(rk | grep -E '^tests:')" "$before tests: required"

fi

if suite_case note-changed; then

mk; printf '%s\n' 'printf -- "- Edited by hand\n" >> "$EDIT_NOTE"' > "$T/edit.sh"
run env CLAUDE_CODE_SESSION_ID="$A" EDIT_NOTE="$NOTE" TOOLKIT_NOTE_RECORD_TEST_BETWEEN="bash $T/edit.sh" python3 -I "$RO" write --note "$NOTE" \
  --plan "$P" --scratchpad "$PAD" --partial --answer stop=mr
code_ok "note-changed: a note changed between the read and the write prints NOTE_CHANGED" NOTE_CHANGED
check "note-changed: the note keeps the changed text and gains no key" "$(grep -c '^- Edited by hand$' "$NOTE") $(rk | grep -c .)" "1 0"

fi

if suite_case lock; then

# hold_ro: starts a process, PID HP, that holds the note's lock until the case touches RELEASE_FILE, and returns once it holds it.
hold_ro() {
python3 -I -c 'import importlib.util, os, sys, time
def load(n, p):
    s = importlib.util.spec_from_file_location(n, p); m = importlib.util.module_from_spec(s); s.loader.exec_module(m); return m
nr = load("nr", sys.argv[1]); nr.ST = load("st", sys.argv[2])
try:
    nr.lock_note(sys.argv[3])
except BaseException as e:
    raise SystemExit("hold: %s: %s" % (type(e).__name__, e))
open(sys.argv[4], "w").close()
end = time.monotonic() + 60
while not os.path.exists(sys.argv[5]) and time.monotonic() < end:
    time.sleep(0.05)' "$TOOLKIT/scripts/note-record.py" "$TOOLKIT/scripts/state.py" "$NOTE" "$HELD_FILE" "$RELEASE_FILE" &
HP=$!
until [ -e "$HELD_FILE" ] || ! kill -0 "$HP" 2>/dev/null; do sleep 0.1; done
}

# write reads only after it holds the lock: the holder appends a line while write waits, so a write that read first would stop or drop it.
mk; HELD_FILE="$T/held$N" RELEASE_FILE="$T/release$N"; hold_ro
printf 'touch "%s"; i=0; while [ ! -e "%s" ] && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i + 1)); done\n' "$T/waited$N" "$T/free$N" > "$T/held-seam$N.sh"
env CLAUDE_CODE_SESSION_ID="$A" TOOLKIT_NOTE_RECORD_TEST_HELD="bash $T/held-seam$N.sh" python3 -I "$RO" write --note "$NOTE" --plan "$P" \
  --scratchpad "$PAD" --partial --answer stop=mr > "$T/w$N.out" &
W_PID=$!
until [ -e "$T/waited$N" ] || ! kill -0 "$W_PID" 2>/dev/null; do sleep 0.1; done
check "callers: run-options write started while the note is locked waits on the lock" "$([ -e "$T/waited$N" ] && echo waited || echo none)" waited
printf 'Holder line %s\n' "$N" >> "$NOTE"
touch "$RELEASE_FILE"; wait "$HP"; touch "$T/free$N"; wait "$W_PID"; CODE=$?; OUT="$(cat "$T/w$N.out")"; STATUS="${OUT%%$'\n'*}"
check "callers: run-options write lands its key once the lock is released and keeps the line the holder added" \
  "${STATUS%% *} $(rk | grep -E '^ceiling:') $(grep -cx "Holder line $N" "$NOTE")" "WRITTEN ceiling: mr 1"

# A write that waits out the lock wait, shortened through the wait seam, stops with NOTE_CHANGED and the fixed lock detail, and writes no byte of the note and no cache.
mk; HELD_FILE="$T/held$N" RELEASE_FILE="$T/release$N"; hold_ro; before="$(sha "$NOTE")"
TOOLKIT_NOTE_RECORD_TEST_WAIT=200 wr "${ANSWERS[@]}"
line_ok "lock stop: a write that waits past the lock timeout prints NOTE_CHANGED with the fixed lock detail and write's exit code" \
  "NOTE_CHANGED another writer holds the note, nothing was written, run the same call again"
check "lock stop: the timed out write leaves the note untouched and writes no cache" "$(sha "$NOTE") $(cache_)" "$before no cache"
touch "$RELEASE_FILE"; wait "$HP"

# A state folder inside the vault gets no lock folder: write stops with ENV and the fixed detail before it writes.
mk; before="$(sha "$NOTE")"
TOOLKIT_STATE_DIR="$T/vault/state$N" wr --partial --answer stop=mr
line_ok "lock safety: write with a state folder inside the vault prints ENV with the fixed detail and write's exit code" \
  "ENV the toolkit state folder sits inside the vault, nothing was written"
check "lock safety: that write leaves the note untouched and makes no folder there" "$(sha "$NOTE") $([ -e "$T/vault/state$N" ] && echo made || echo none)" "$before none"

# write --cache-only writes no note, so it takes no lock: it runs while another process holds the note's lock and never waits.
mk; HELD_FILE="$T/held$N" RELEASE_FILE="$T/release$N"; hold_ro
TOOLKIT_NOTE_RECORD_TEST_HELD="touch $T/waited$N" wr --cache-only "${ANSWERS[@]}"
check "cache-only: a cache-only write beside a held note lock prints WRITTEN, fills the cache and never waits on the lock" \
  "$STATUS $(sed -n 2p "$CACHE") $([ -e "$T/waited$N" ] && echo waited || echo none)" "WRITTEN 0 note keys, cache $CACHE: no key ceiling: mr none"
touch "$RELEASE_FILE"; wait "$HP"

# With the state folder inside the vault, a cache-only write prints what it printed before the note lock and touches no folder there.
mk; before="$(sha "$NOTE")"
TOOLKIT_STATE_DIR="$T/vault/state$N" wr --cache-only "${ANSWERS[@]}"
line_ok "cache-only: a cache-only write with a state folder inside the vault prints WRITTEN with no note key" "WRITTEN 0 note keys, cache $CACHE: no key"
check "cache-only: that write leaves the note untouched, fills the cache and makes no folder in the vault" \
  "$(sha "$NOTE") $(sed -n 2p "$CACHE") $([ -e "$T/vault/state$N" ] && echo made || echo none)" "$before ceiling: mr none"

fi

if suite_case readers; then

mk; wr --cache-only --answer stop=mr --answer testing=unit --answer nits=fix --answer worker=sonnet --answer verifier=opus-high \
  --answer session=opus-high --answer threads=ready-manual
code_ok "readers: write --cache-only with worker sonnet prints WRITTEN" WRITTEN
LIST="$(bash "$TOOLKIT/scripts/resolve-models.sh" --list --options "$CACHE" 2>/dev/null)"
has "readers: resolve-models.sh --list reads the chosen worker model from the cache" "$LIST" "toolkit:implementer: model sonnet,"
RO_FILE="$CACHE"
eval "$(grep -E '^[[:space:]]*ro_line\(\) \{' "$TOOLKIT/hooks/session-start.sh")"
check "readers: session-start's ro_line reads ceiling and plan from the cache" "$(ro_line ceiling) $(ro_line plan)" "mr $P"

fi

if suite_case blank; then

mk; ro blank --scratchpad "$PAD" --set tests=required
code_ok "blank: blank with no cache prints WRITTEN" WRITTEN
check "blank: it creates a blank-plan cache" "$(cache_)" "plan:
tests: required"
mk; printf 'plan:\nticket: none\nticket_work: fix-thing\n' > "$CACHE"; ro blank --scratchpad "$PAD" --set tests=manual
check "blank: setting tests keeps the ticket lines" "$(cache_)" "plan:
ticket: none
ticket_work: fix-thing
tests: manual"
mk; printf 'plan:\ntests: required\nticket: none\n' > "$CACHE"; ro blank --scratchpad "$PAD" --set tests=manual
check "blank: tests is replaced in place" "$(cache_)" "plan:
tests: manual
ticket: none"
mk; printf 'plan: %s\nceiling: mr\n' "$P" > "$CACHE"; before="$(sha "$CACHE")"; ro blank --scratchpad "$PAD" --set tests=manual
code_ok "blank: a plan cache is PLAN_CACHE" PLAN_CACHE
check "blank: PLAN_CACHE leaves the cache byte for byte" "$(sha "$CACHE")" "$before"
mk; printf 'keep\n' > "$T/target$N"; ln -s "$T/target$N" "$CACHE.tmp"; ro blank --scratchpad "$PAD" --set tests=manual
code_ok "blank: with a link at the cache's temp name it prints WRITTEN" WRITTEN
check "blank: the link's target keeps its text and the cache is a regular file" "$(cat "$T/target$N") $([ -L "$CACHE" ] && echo link || echo file)" "keep file"
SIDE() { ro blank --scratchpad "$PAD" --set "ticket=$1" --set "ticket_work=$2"; }
side_() { if [ -e "$PAD/side-fix-ticket" ]; then cat "$PAD/side-fix-ticket"; else echo "no side-fix file"; fi; }
mk; printf 'plan: %s\nceiling: mr\n' "$P" > "$CACHE"; before="$(sha "$CACHE")"; SIDE CR-12 fix-thing
line_ok "side fix: ticket lines on a plan cache print SIDE_FIX with the side-fix-ticket path" "SIDE_FIX $PAD/side-fix-ticket"
check "side fix: the side-fix-ticket file holds the ticket and ticket_work lines" "$(side_)" "ticket: CR-12
ticket_work: fix-thing"
check "side fix: SIDE_FIX leaves the plan cache byte for byte" "$(sha "$CACHE")" "$before"
mk; printf 'plan:\n' > "$CACHE"; SIDE CR-12 fix-thing
check "side fix: ticket lines on a blank-plan cache go to the cache and write no side-fix-ticket file" "${STATUS%% *} $(cache_ | paste -s -d '|' -) $(side_)" "WRITTEN plan:|ticket: CR-12|ticket_work: fix-thing no side-fix file"
mk; printf 'plan: %s\n' "$P" > "$CACHE"; SIDE CR-12 fix-thing; SIDE none other-fix
check "side fix: a rerun replaces both side-fix-ticket lines" "$(side_)" "ticket: none
ticket_work: other-fix"
mk; printf 'plan: %s\n' "$P" > "$CACHE"; ro blank --scratchpad "$PAD" --set ticket=CR-12 --set ticket_work=fix-thing --set tests=manual
check "side fix: a set that names more than the ticket lines on a plan cache stays PLAN_CACHE and writes no side-fix-ticket file" "${STATUS%% *} $(side_)" "PLAN_CACHE no side-fix file"
mk; printf 'ceiling: mr\n' > "$CACHE"; SIDE CR-12 fix-thing
check "side fix: ticket lines on a cache whose first line is no plan line stay PLAN_CACHE and write no side-fix-ticket file" "${STATUS%% *} $(side_)" "PLAN_CACHE no side-fix file"

fi

if suite_case several-repos; then

mk; awk '/^repos:$/ { print; print "  - repo: shop\n    branch: feature/shop\n    mr:\n  - repo: payments\n    branch: feature/payments\n    mr:"; next } { print }' \
  "$NOTE" > "$NOTE.edit" && mv "$NOTE.edit" "$NOTE"
mkdir -p "$T/nogit"
cd "$T/nogit" || exit 3
if git rev-parse --git-dir >/dev/null 2>&1; then skip "several-repos: owed and write from a folder outside any checkout" "the temp folder sits inside a checkout"; else
  owed_
  check "several-repos: owed from a folder outside any checkout on a two-repo note owes every question" "$OUT" "$OWED_ALL"
  wr "${ANSWERS[@]}"
  code_ok "several-repos: write from a folder outside any checkout prints WRITTEN" WRITTEN
  check "several-repos: the note keeps both repos entries and holds every answered key" "$(grep -c '^  - repo: ' "$NOTE") $(rk | grep -c .)" "2 12"
fi
cd "$T" || exit 3

fi

if suite_case scratchpad; then

mk; mkdir -p "$T/pads/other/$B/scratchpad"; ro owed --plan "$P" --note "$NOTE" --scratchpad "$T/pads/other/$B/scratchpad"
code_ok "scratchpad: another session's scratchpad is REFUSED_SCRATCHPAD" REFUSED_SCRATCHPAD
OTHER="$T/pads/other/$B/scratchpad"
mk; before="$(sha "$NOTE")"; ro write --note "$NOTE" --plan "$P" --scratchpad "$OTHER" "${ANSWERS[@]}"
code_ok "scratchpad: write with another session's scratchpad is REFUSED_SCRATCHPAD" REFUSED_SCRATCHPAD
check "scratchpad: that refusal leaves the note byte for byte and writes no cache" "$(sha "$NOTE") $(ls -A "$OTHER" | grep -c .)" "$before 0"
mk; ro write --note "$NOTE" --plan "$P" --scratchpad "$OTHER" --cache-only "${ANSWERS[@]}"
code_ok "scratchpad: write --cache-only with another session's scratchpad is REFUSED_SCRATCHPAD" REFUSED_SCRATCHPAD
check "scratchpad: that refusal writes no cache" "$(ls -A "$OTHER" | grep -c .)" "0"
ro blank --scratchpad "$OTHER" --set tests=required
code_ok "scratchpad: blank with another session's scratchpad is REFUSED_SCRATCHPAD" REFUSED_SCRATCHPAD
check "scratchpad: that refusal writes no cache" "$(ls -A "$OTHER" | grep -c .)" "0"
mkdir -p "$T/link/$A"; ln -s "$OTHER" "$T/link/$A/scratchpad"; ro blank --scratchpad "$T/link/$A/scratchpad" --set tests=required
code_ok "scratchpad: blank on a folder named for this session that links to another session's scratchpad is REFUSED_SCRATCHPAD" REFUSED_SCRATCHPAD
check "scratchpad: that refusal writes no cache in the linked folder" "$(ls -A "$OTHER" | grep -c .)" "0"
TREE="$T/tree"; mkdir -p "$TREE/scripts" "$TREE/hooks/lib"
cp "$TOOLKIT/scripts/run-options.py" "$TOOLKIT/scripts/state.py" "$TOOLKIT/scripts/validate-plan.py" "$TOOLKIT/scripts/note-record.py" "$TREE/scripts/"
mk; run env CLAUDE_CODE_SESSION_ID="$A" python3 -I "$TREE/scripts/run-options.py" blank --scratchpad "$PAD" --set tests=required
code_ok "scratchpad: a plugin tree with no session-scratchpad.sh is ENV" ENV
has "scratchpad: that ENV line names session-scratchpad.sh" "$STATUS" "session-scratchpad.sh"
printf 'RUN_OPTIONS_FILE=other-run-options\n' > "$TREE/hooks/lib/session-scratchpad.sh"
mk; run env CLAUDE_CODE_SESSION_ID="$A" python3 -I "$TREE/scripts/run-options.py" blank --scratchpad "$PAD" --set tests=required
check "scratchpad: a tree whose session-scratchpad.sh names another cache file gets its cache under that name" "$(cat "$PAD/other-run-options" 2>&1) $(cache_)" "plan:
tests: required no cache"

fi

suite_end
