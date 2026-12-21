#!/usr/bin/env bash
# Behavior suite for brief-items.py. Every case runs the script for real with HOME at a case folder whose .claude/toolkit-vault.json
# points vault_path at <case>/vault with root_folder AI, notes under <case>/vault/AI/Projects/, and a state folder per case. A stub
# claude first on PATH answers agents --json --all from $CASE/agents and logs every call, and a stub git that logs and exits 99 sits
# first on PATH for each brief-items call. Worker entries are written with worker-records.py record.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
S="$TOOLKIT/scripts"
BI="$S/brief-items.py"
WR="$S/worker-records.py"
FIXTURE="$S/tests/validate-brief/fixtures/valid-desk/brief - valid-desk.md"
. "$S/tests/lib/suite.sh"
. "$S/tests/lib/several-repos-fixture.sh"
suite_args "$@"
SUITE_SCRIPT="$BI"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset TOOLKIT_AGENTS_FILE CLAUDE_CONFIG_DIR CLAUDE_CODE_SESSION_ID TOOLKIT_TEST_SEAMS
export TOOLKIT_PROJECTS_DIR="$T/projects"
mkdir -p "$T/bin" "$T/gbin" "$T/projects"

L=1a1a1a1a-1111-4111-8111-111111111111
OTHER=2b2b2b2b-2222-4222-8222-222222222222
SP="$T/$L/scratchpad"
mkdir -p "$SP"
A=a1a1a1a1-0000-4000-8000-00000000000a B=b2b2b2b2-0000-4000-8000-00000000000b
E=e5e5e5e5-0000-4000-8000-00000000000e F=f6f6f6f6-0000-4000-8000-00000000000f
REL="Projects/demo/d/brief - valid-desk.md"
LAST="- Find the cause of the timeout | investigate | - | - | open"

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
# Waits until a reader opens the FIFO, appends a line to the note, then feeds the FIFO an empty agents list.
cat > "$T/feed.py" <<'FEED'
import errno, os, sys, time
fifo, note = sys.argv[1:3]
deadline = time.monotonic() + 30
while True:
    try:
        fd = os.open(fifo, os.O_WRONLY | os.O_NONBLOCK)
        break
    except OSError as e:
        if e.errno != errno.ENXIO or time.monotonic() > deadline:
            sys.exit(1)
        time.sleep(0.05)
with open(note, "a", encoding="utf-8") as f:
    f.write("- Changed by the test.\n")
os.set_blocking(fd, True)
os.write(fd, b"[]\n")
os.close(fd)
FEED

N=0
ROWS=""
# Starts a case: its own HOME with the vault config, state folder, empty agents list and a copy of the valid desk note at $NOTE.
case_() {
  N=$((N + 1)); export CASE="$T/c$N"; mkdir -p "$CASE/home/.claude" "$CASE/vault/AI/Projects/demo/d"
  export HOME="$CASE/home" TOOLKIT_STATE_DIR="$CASE/state"
  printf '{"vault_path": "%s", "root_folder": "AI"}\n' "$CASE/vault" > "$HOME/.claude/toolkit-vault.json"
  ROWS=""; echo '[]' > "$CASE/agents"
  NOTE="$CASE/vault/AI/$REL"
  cp "$FIXTURE" "$NOTE"
}
# rec <full id> <name> <type> <plan> [cwd] [lead]: a worker entry through worker-records.py record, with its row on the case's agents list.
rec() {
  ROWS="${ROWS:+$ROWS,}$(printf '{"id":"%s","sessionId":"%s","name":"%s","kind":"background","pid":4242,"status":"idle","state":"done"}' "${1:0:8}" "$1" "$2")"
  printf '[%s]\n' "$ROWS" > "$CASE/agents"
  TOOLKIT_AGENTS_FILE="$CASE/agents" python3 -I "$WR" record --lead "${6:-$L}" --short "${1:0:8}" --name "$2" --type "$3" --plan "$4" --cwd "${5:-$T}" \
    >/dev/null 2>&1 || no "seed: record $2" "worker-records.py record failed"
}
# deskf <abs path> <Items part text>: a desk note named for its file, the Items part text placed between the heading line and the next heading.
deskf() {
  local n; n=$(basename "$1" .md); n=${n#brief - }
  mkdir -p "$(dirname "$1")"
  printf -- "---\ntype: brief\nbrief: %s\nstatus: open\n---\n\n# Brief: %s\n\nThe words.\n\n## Lead's notes\n\n### Items\n%s### Decisions made for the user\n\n- None.\n\n### Waiting on the user\n\n- Nothing.\n" "$n" "$n" "$2" > "$1"
}
RESIDUE_BAD=0 INVALID_BAD=0 WRITES=0
# bi <rel note> <args>: one brief-items write call, then the residue check and, after a write, validate-brief on the note.
bi() {
  local rel=$1 left; shift
  run env PATH="$T/gbin:$PATH" CLAUDE_LOG="$CASE/claude.log" python3 -I "$BI" write --note "$rel" "$@" </dev/null 2>"$T/err"
  left=$(find "$CASE" \( -name '.*.brief-items.tmp' -o -name '*.tmp.md' \) 2>/dev/null | head -n 1)
  if [ -n "$left" ]; then RESIDUE_BAD=$((RESIDUE_BAD + 1)); no "residue after $STATUS" "$left"; fi
  if [ "${STATUS%% *}" = WROTE ]; then
    WRITES=$((WRITES + 1))
    python3 -I "$S/validate-brief.py" "$CASE/vault/AI/$rel" >/dev/null 2>&1 || { INVALID_BAD=$((INVALID_BAD + 1)); no "validate-brief after write" "$rel"; }
  fi
}
is() { [ "${STATUS%% *}" = "$1" ] && want_code "$1"; }
hasl() { grep -qxF -- "$2" "$1"; }
cnt() { grep -cF -- "$2" "$1"; }
after() { grep -A1 -xF -- "$2" "$1" | sed -n 2p; }
dump() { printf '%s (exit %s) | %s | err: %s' "$STATUS" "$CODE" "$(printf '%s' "$OUT" | tr '\n' '|' | cut -c1-400)" "$(head -c 300 "$T/err")"; }
sha() { python3 -I -c 'import hashlib, sys; print(hashlib.sha256(open(sys.argv[1], "rb").read()).hexdigest())' "$1"; }
mtime() { python3 -I -c 'import os, sys; print(os.stat(sys.argv[1]).st_mtime_ns)' "$1"; }
mode() { python3 -I -c 'import os, sys; print(oct(os.stat(sys.argv[1]).st_mode & 0o777))' "$1"; }

if suite_case main; then

# Items splice.
case_
bi "$REL" --item "New item" --direction execute --plan - --state open
{ is WROTE && [ "$STATUS" = "WROTE added New item" ] && [ "$(after "$NOTE" "$LAST")" = "- New item | execute | - | - | open" ]; } \
  && ok "add: a new item goes after the last Items bullet" || no "add" "$(dump)"
bi "$REL" --item "Fix the login redirect" --direction plan --plan - --state done
{ is WROTE && [ "${STATUS% *}" = "WROTE replaced Fix the login" ] && hasl "$NOTE" "- Fix the login redirect | plan | - | - | done" \
  && [ "$(cnt "$NOTE" "- Fix the login redirect |")" = 1 ]; } && ok "replace: the line with the exact item text is replaced in place" || no "replace" "$(dump)"
b=$(sha "$NOTE"); m=$(mtime "$NOTE")
bi "$REL" --item "Fix the login redirect" --direction plan --plan - --state done
{ is SAME && [ "$STATUS" = "SAME Fix the login redirect" ]; } && ok "same: an identical line gives SAME" || no "same" "$(dump)"
{ [ "$(sha "$NOTE")" = "$b" ] && [ "$(mtime "$NOTE")" = "$m" ]; } && ok "same: the note's bytes and mtime are unchanged" || no "same: unchanged" "the note was written"
bi "$REL" --item "Fix the login" --direction - --plan - --state open
{ is WROTE && hasl "$NOTE" "- Fix the login | - | - | - | open" && hasl "$NOTE" "- Fix the login redirect | plan | - | - | done"; } \
  && ok "prefix: an item that is a prefix of another item adds a line and replaces nothing" || no "prefix" "$(dump)"

case_
deskf "$NOTE" $'\n- Twice | - | - | - | open\n- Twice | plan | - | - | open\n\n'
b=$(sha "$NOTE")
bi "$REL" --item "Twice" --direction - --plan - --state new
{ is DUPLICATE_ITEM && [ "$(sha "$NOTE")" = "$b" ]; } && ok "duplicate: two lines of one item give DUPLICATE_ITEM and the note bytes stay" || no "duplicate" "$(dump)"

case_
deskf "$NOTE" $'\n'
bi "$REL" --item "First" --direction - --plan - --state open
{ is WROTE && [ "$(after "$NOTE" '### Items')" = "" ] && [ "$(after "$NOTE" '- First | - | - | - | open')" = "" ] \
  && [ "$(grep -A4 -xF '### Items' "$NOTE" | sed -n 3p)" = "- First | - | - | - | open" ] \
  && [ "$(grep -A4 -xF '### Items' "$NOTE" | sed -n 5p)" = "### Decisions made for the user" ]; } \
  && ok "empty Items part with a blank line: heading, blank, bullet, blank, next heading" || no "empty with blank" "$(dump) | $(tr '\n' '|' < "$NOTE")"

case_
deskf "$NOTE" ""
bi "$REL" --item "First" --direction - --plan - --state open
{ is WROTE && [ "$(after "$NOTE" '### Items')" = "" ] \
  && [ "$(grep -A4 -xF '### Items' "$NOTE" | sed -n 3p)" = "- First | - | - | - | open" ] \
  && [ "$(grep -A4 -xF '### Items' "$NOTE" | sed -n 5p)" = "### Decisions made for the user" ]; } \
  && ok "empty Items part without a blank line: heading, blank, bullet, blank, next heading" || no "empty without blank" "$(dump) | $(tr '\n' '|' < "$NOTE")"

case_
deskf "$NOTE" $'\n- Other | - | - | - | open\n\n```text\n- Fenced item | - | - | - | open\n```\n\n'
bi "$REL" --item "Fenced item" --direction - --plan - --state open
{ is WROTE && [ "${STATUS% *}" = "WROTE added Fenced" ] && [ "$(cnt "$NOTE" "- Fenced item |")" = 2 ] \
  && [ "$(after "$NOTE" "- Other | - | - | - | open")" = "- Fenced item | - | - | - | open" ]; } \
  && ok "fence: an Items-shaped line inside a fenced block is not matched" || no "fence" "$(dump)"

# NOT_DESK.
case_
printf -- "---\ntype: brief\nstatus: open\n---\n\n## Lead's notes\n\n### Items\n\n### Decisions made for the user\n\n### Waiting on the user\n" > "$NOTE"
bi "$REL" --item "X" --direction - --plan - --state open
is NOT_DESK && ok "not desk: no brief: key" || no "not desk: no brief key" "$(dump)"
case_
printf -- "---\ntype: brief\nbrief: valid-desk\nstatus: open\n---\n\n## Lead's notes\n\n### Decisions made for the user\n\n### Items\n\n### Waiting on the user\n" > "$NOTE"
bi "$REL" --item "X" --direction - --plan - --state open
is NOT_DESK && ok "not desk: parts out of order" || no "not desk: order" "$(dump)"
case_
cat "$FIXTURE" "$FIXTURE" > "$NOTE"
printf -- "\n## Lead's notes\n\n### Items\n\n### Decisions made for the user\n\n### Waiting on the user\n" >> "$NOTE"
bi "$REL" --item "X" --direction - --plan - --state open
{ is NOT_DESK && [[ $STATUS == *"more than one"* ]]; } && ok "not desk: two Lead's notes headings" || no "not desk: two headings" "$(dump)"
case_
printf -- "---\ntype: brief\nbrief: valid-desk\nstatus: open\n\n## Lead's notes\n" > "$NOTE"
bi "$REL" --item "X" --direction - --plan - --state open
is NOT_DESK && ok "not desk: unclosed frontmatter" || no "not desk: unclosed" "$(dump)"
case_
printf '\377\n' >> "$NOTE"
bi "$REL" --item "X" --direction - --plan - --state open
{ is NOT_DESK && [[ $STATUS == *UTF-8* ]]; } && ok "not desk: non-UTF-8 bytes" || no "not desk: bytes" "$(dump)"

# Missing notes and the root folder.
case_
bi "Projects/demo/d/brief - missing.md" --item "X" --direction - --plan - --state open
is NO_NOTE && ok "no note: a missing note gives NO_NOTE" || no "no note" "$(dump)"
case_
: > "$CASE/vault/AI/Projects/demo/d/.brief - gone.md.icloud"
bi "Projects/demo/d/brief - gone.md" --item "X" --direction - --plan - --state open
is EVICTED && ok "evicted: a placeholder beside the path gives EVICTED" || no "evicted" "$(dump)"
case_
mkdir -p "$CASE/vault/Projects/demo/d"; cp "$FIXTURE" "$CASE/vault/Projects/demo/d/brief - only-outside.md"
bi "Projects/demo/d/brief - only-outside.md" --item "X" --direction - --plan - --state open
is NO_NOTE && ok "root folder: a note only under the vault's own Projects folder, outside root_folder, gives NO_NOTE" || no "root folder" "$(dump)"
case_
mv "$HOME/.claude/toolkit-vault.json" "$HOME/.claude/obsidian-sync.json"
bi "$REL" --item "Legacy" --direction - --plan - --state open
{ is WROTE && hasl "$NOTE" "- Legacy | - | - | - | open"; } && ok "root folder: the legacy obsidian-sync.json name resolves the same root" || no "legacy config" "$(dump)"

# Root rule: vault-fs.sh and brief-items.py find the same note, or refuse together, for each form of the vault config.
root_rule() { # $1 case name, $2 vault_path with @HOME@ for the case HOME, $3 root_folder, [$4 0 when both must find the note]
  local vf=1 bf=1
  case_
  mkdir -p "$HOME/vault/AI/Projects/demo/d"; cp "$FIXTURE" "$HOME/vault/AI/$REL"
  printf '{"vault_path": "%s", "root_folder": "%s"}\n' "${2//@HOME@/$HOME}" "$3" > "$HOME/.claude/toolkit-vault.json"
  (cd "$CASE" && bash "$S/vault-fs.sh" sha256 "$REL") >/dev/null 2>&1 && vf=0
  grep -qE '^(WROTE|SAME) ' <<<"$( (cd "$CASE" && env PATH="$T/gbin:$PATH" python3 -I "$BI" write --note "$REL" --item "Root" --direction - --plan - --state open </dev/null 2>/dev/null) \
    | head -n 1)" && bf=0
  { [ "$vf" = "$bf" ] && [ "${4:-$vf}" = "$vf" ]; } && ok "root rule: vault-fs.sh and brief-items.py agree on $1" || no "root rule: $1" "vault-fs.sh found=$((1 - vf)) brief-items.py found=$((1 - bf))"
}
root_rule "an absolute vault_path" "@HOME@/vault" AI 0
root_rule "a vault_path with a trailing slash" "@HOME@/vault/" AI 0
root_rule "a root_folder with a trailing slash" "@HOME@/vault" AI/ 0
root_rule "a vault_path that starts with ~" "~/vault" AI

# BAD_PATH.
case_
bi "/$REL" --item "X" --direction - --plan - --state open
is BAD_PATH && ok "bad path: an absolute path" || no "bad path: absolute" "$(dump)"
bi "Projects/demo/../demo/d/brief - valid-desk.md" --item "X" --direction - --plan - --state open
is BAD_PATH && ok "bad path: a .. component" || no "bad path: dotdot" "$(dump)"
mkdir -p "$CASE/vault/AI/Other/d"; cp "$FIXTURE" "$CASE/vault/AI/Other/d/brief - valid-desk.md"
bi "Other/d/brief - valid-desk.md" --item "X" --direction - --plan - --state open
is BAD_PATH && ok "bad path: a path outside Projects/" || no "bad path: outside Projects" "$(dump)"
cp "$FIXTURE" "$CASE/vault/AI/Projects/demo/d/notes.md"
bi "Projects/demo/d/notes.md" --item "X" --direction - --plan - --state open
is BAD_PATH && ok "bad path: a wrong file name" || no "bad path: file name" "$(dump)"
mkdir -p "$CASE/outside"; cp "$FIXTURE" "$CASE/outside/brief - valid-desk.md"
ln -s "$CASE/outside/brief - valid-desk.md" "$CASE/vault/AI/Projects/demo/d/brief - linked.md"
b=$(sha "$CASE/outside/brief - valid-desk.md")
bi "Projects/demo/d/brief - linked.md" --item "X" --direction - --plan - --state open
{ is BAD_PATH && [ "$(sha "$CASE/outside/brief - valid-desk.md")" = "$b" ]; } && ok "bad path: a note that is a symlink to a file outside the vault" || no "bad path: note symlink" "$(dump)"
ln -s "$CASE/outside" "$CASE/vault/AI/Projects/away"
bi "Projects/away/brief - valid-desk.md" --item "X" --direction - --plan - --state open
{ is BAD_PATH && [ "$(sha "$CASE/outside/brief - valid-desk.md")" = "$b" ]; } && ok "bad path: a folder under Projects/ that is a symlink to a folder outside the vault" || no "bad path: folder symlink" "$(dump)"

# Vault config.
case_
rm -f "$HOME/.claude/toolkit-vault.json"
bi "$REL" --item "X" --direction - --plan - --state open
{ is NO_VAULT && [[ $STATUS == *"/toolkit:setup"* ]]; } && ok "no vault: no vault config gives NO_VAULT naming /toolkit:setup" || no "no vault" "$(dump)"
printf '{"root_folder": "AI"}\n' > "$HOME/.claude/toolkit-vault.json"
bi "$REL" --item "X" --direction - --plan - --state open
{ is ENV && [[ $STATUS == *vault_path* ]]; } && ok "env: a config with no vault_path" || no "env: no vault_path" "$(dump)"
printf '{"vault_path": "%s"}\n' "$CASE/vault" > "$HOME/.claude/toolkit-vault.json"
bi "$REL" --item "X" --direction - --plan - --state open
{ is ENV && [[ $STATUS == *root_folder* ]]; } && ok "env: a config with no root_folder" || no "env: no root_folder" "$(dump)"
printf '{"vault_path": "%s", "root_folder": 5}\n' "$CASE/vault" > "$HOME/.claude/toolkit-vault.json"
bi "$REL" --item "X" --direction - --plan - --state open
{ is ENV && [[ $STATUS == *root_folder* ]]; } && ok "env: a root_folder that is not a string" || no "env: root_folder type" "$(dump)"
printf '{"vault_path": "%s", "root_folder": "Missing"}\n' "$CASE/vault" > "$HOME/.claude/toolkit-vault.json"
bi "$REL" --item "X" --direction - --plan - --state open
{ is ENV && [[ $STATUS == *"not a folder"* ]]; } && ok "env: a root folder that does not exist" || no "env: missing root" "$(dump)"

# USAGE.
case_
b=$(sha "$NOTE")
bi "$REL" --item "a | b" --direction - --plan - --state open
is USAGE && ok "usage: ' | ' in the item" || no "usage: separator" "$(dump)"
bi "$REL" --item "X" --direction - --plan - --state $'two\nlines'
is USAGE && ok "usage: a newline in the state" || no "usage: newline" "$(dump)"
bi "$REL" --item "  " --direction - --plan - --state open
is USAGE && ok "usage: an empty item" || no "usage: empty item" "$(dump)"
bi "$REL" --item $'Tab\titem' --direction - --plan - --state open
is USAGE && ok "usage: a control character in the item" || no "usage: control item" "$(dump)"
bi "$REL" --item "X" --direction - --plan - --state $'a\033[31mb'
is USAGE && ok "usage: a control character in the state" || no "usage: control state" "$(dump)"
bi "$REL" --item "X" --direction later --plan - --state open
is USAGE && ok "usage: a bad direction" || no "usage: direction" "$(dump)"
bi "$REL" --item "X" --direction plan --plan "Not A Slug" --state open --scratchpad "$SP"
is USAGE && ok "usage: a plan that is not a slug" || no "usage: slug" "$(dump)"
bi "$REL" --item "X" --direction plan --plan demo --state open
is USAGE && ok "usage: a plan without --scratchpad" || no "usage: no scratchpad" "$(dump)"
bi "$REL" --item "X" --direction plan --plan demo --state open --scratchpad "$SP" --worker a1a1a1a1
is USAGE && ok "usage: --worker with a plan" || no "usage: worker with plan" "$(dump)"
[ "$(sha "$NOTE")" = "$b" ] && ok "usage: no refusal changed the note" || no "usage: note changed" "the note bytes differ"

# Verbatim text.
case_
it="It's a \"quoted\" café item"; st="naïve 'state' \"here\" ✓"
bi "$REL" --item "$it" --direction - --plan - --state "$st"
{ is WROTE && hasl "$NOTE" "- $it | - | - | - | $st"; } && ok "verbatim: single and double quotes and non-ASCII text are written as given" || no "verbatim" "$(dump)"

# Worker field.
case_
bi "$REL" --item "X" --direction - --plan - --state open
{ is WROTE && hasl "$NOTE" "- X | - | - | - | open" && [ ! -s "$CASE/claude.log" ]; } \
  && ok "worker: --plan - gives - and makes no agents call" || no "worker: plan dash" "$(dump) | $(head -3 "$CASE/claude.log" 2>/dev/null)"
case_
rec "$A" worker-execute-demo execute demo
bi "$REL" --item "X" --direction execute --plan demo --state building --scratchpad "$SP"
{ is WROTE && hasl "$NOTE" "- X | execute | worker-execute-demo | [[plan - demo]] | building"; } && ok "worker: a live worker of the plan gives its name" || no "worker: live" "$(dump)"
case_
rec "$A" worker-execute-demo execute demo
TOOLKIT_AGENTS_FILE="$CASE/agents" python3 -I "$WR" removed --lead "$L" --worker "$A" >/dev/null 2>&1 || no "seed: removed" "worker-records.py removed failed"
bi "$REL" --item "X" --direction execute --plan demo --state building --scratchpad "$SP"
{ is WROTE && hasl "$NOTE" "- X | execute | - | [[plan - demo]] | building"; } && ok "worker: a removed worker gives -" || no "worker: removed" "$(dump)"
case_
rec "$B" worker-execute-demo execute demo "$T" "$OTHER"
bi "$REL" --item "X" --direction execute --plan demo --state building --scratchpad "$SP"
{ is WROTE && hasl "$NOTE" "- X | execute | - | [[plan - demo]] | building"; } && ok "worker: another lead's worker of the plan gives -" || no "worker: other lead" "$(dump)"
case_
rec "$A" worker-investigate-demo investigate -
rec "$B" worker-investigate-other investigate -
bi "$REL" --item "X" --direction investigate --plan - --state looking --scratchpad "$SP" --worker a1a1a1a1
{ is WROTE && hasl "$NOTE" "- X | investigate | worker-investigate-demo | - | looking"; } && ok "worker: --plan - --worker <short> gives that worker's name" || no "worker: short" "$(dump)"
case_
bi "$REL" --item "X" --direction plan --plan demo --state planning --scratchpad "$SP"
{ is WROTE && hasl "$NOTE" "- X | plan | - | [[plan - demo]] | planning"; } && ok "worker: no state file gives - and WROTE" || no "worker: no state" "$(dump)"
case_
rec "$A" worker-execute-alpha execute alpha
rec "$B" worker-execute-beta execute beta
bi "$REL" --item "X" --direction execute --plan alpha --state building --scratchpad "$SP"
{ is WROTE && hasl "$NOTE" "- X | execute | worker-execute-alpha | [[plan - alpha]] | building"; } \
  && ok "worker: a plan's worker is named when another plan's worker was recorded after it" || no "worker: plan filter" "$(dump)"
case_
rec "$A" worker-investigate-demo investigate -
b=$(sha "$NOTE")
bi "$REL" --item "X" --direction investigate --plan - --state looking --scratchpad "$SP" --worker b2b2b2b2
{ is RECORDS_UNREAD && [[ $STATUS == *b2b2b2b2* ]] && [ "$(sha "$NOTE")" = "$b" ]; } \
  && ok "worker: --worker naming no live worker gives RECORDS_UNREAD and the note stays" || no "worker: short unlisted" "$(dump)"
case_
rec "$A" worker-investigate-demo investigate -
bi "$REL" --item "Inv" --direction investigate --plan - --state looking --scratchpad "$SP" --worker a1a1a1a1
TOOLKIT_AGENTS_FILE="$CASE/agents" python3 -I "$WR" removed --lead "$L" --worker "$A" >/dev/null 2>&1 || no "seed: removed" "worker-records.py removed failed"
bi "$REL" --item "Inv" --direction investigate --plan - --state looking --scratchpad "$SP" --worker a1a1a1a1
{ is RECORDS_UNREAD && [[ $STATUS == *"without --worker"* ]]; } \
  && ok "worker: --worker naming a removed worker gives RECORDS_UNREAD that names the call without --worker" || no "worker: short removed" "$(dump)"
bi "$REL" --item "Inv" --direction investigate --plan - --state closed
{ is WROTE && hasl "$NOTE" "- Inv | investigate | - | - | closed" && [ "$(cnt "$NOTE" "- Inv |")" = 1 ]; } \
  && ok "worker: after its worker is removed, the item's write without --worker replaces its line with worker -" || no "worker: after removal" "$(dump)"

# Several repos.
case_; mkdir -p "$T/sr"
if several_repos_fixture "$T/sr"; then
  rec "$F" worker-execute-example-feature execute example-feature "$SR_WT2"
  rec "$E" worker-execute-example-feature-2 execute example-feature "$SR_WT1"
  bi "$REL" --item "X" --direction execute --plan example-feature --state building --scratchpad "$SP"
  { is WROTE && hasl "$NOTE" "- X | execute | worker-execute-example-feature-2 | [[plan - example-feature]] | building"; } \
    && ok "several repos: of two live workers of one plan in two repo worktrees, the later-recorded one's name is written" || no "several repos" "$(dump)"
else
  no "several repos" "the fixture could not be built"
fi

# RECORDS_UNREAD under a held lock.
case_
rec "$A" worker-execute-demo execute demo
b=$(sha "$NOTE")
python3 -I "$T/xhold.py" "$TOOLKIT_STATE_DIR/state.db" "$CASE/ready" "$CASE/release" &
hp=$!
if wait_for "$CASE/ready" 100; then
  bi "$REL" --item "X" --direction execute --plan demo --state building --scratchpad "$SP"
  { is RECORDS_UNREAD && [[ $STATUS == *BUSY* ]] && [ "$(sha "$NOTE")" = "$b" ]; } \
    && ok "records unread: a held write lock gives RECORDS_UNREAD and the note stays" || no "records unread" "$(dump)"
else
  no "records unread" "the lock holder did not start"
fi
: > "$CASE/release"; wait "$hp" 2>/dev/null

# NOTE_CHANGED.
case_
mkfifo "$CASE/fifo"
env TOOLKIT_AGENTS_FILE="$CASE/fifo" PATH="$T/gbin:$PATH" python3 -I "$BI" write --note "$REL" --item "X" --direction plan --plan demo \
  --state planning --scratchpad "$SP" </dev/null >"$CASE/out" 2>"$T/err" &
bp=$!
python3 -I "$T/feed.py" "$CASE/fifo" "$NOTE"; frc=$?
wait "$bp"; CODE=$?
OUT=$(cat "$CASE/out"); STATUS="${OUT%%$'\n'*}"
left=$(find "$CASE" -name '.*.brief-items.tmp' | head -n 1)
{ [ "$frc" = 0 ] && is NOTE_CHANGED && grep -qxF -- "- Changed by the test." "$NOTE" && ! grep -qF -- "- X |" "$NOTE" && [ -z "$left" ]; } \
  && ok "note changed: a note changed during the status call gives NOTE_CHANGED, keeps the change and leaves no temp file" || no "note changed" "feed $frc | $(dump) | $left"

# Line endings, mode and residue.
case_
python3 -I -c 'import sys; p = sys.argv[1]; d = open(p, "rb").read(); open(p, "wb").write(d.replace(b"\n", b"\r\n"))' "$NOTE"
bi "$REL" --item "Crlf item" --direction - --plan - --state open
{ is WROTE && python3 -I -c 'import sys; d = open(sys.argv[1], "rb").read(); sys.exit(0 if d.count(b"\n") == d.count(b"\r\n") and b"- Crlf item | - | - | - | open\r\n" in d and d.endswith(b"\r\n") else 1)' "$NOTE"; } \
  && ok "crlf: a CRLF note keeps CRLF on every line" || no "crlf" "$(dump)"
case_
chmod 640 "$NOTE"
bi "$REL" --item "Mode item" --direction - --plan - --state open
{ is WROTE && [ "$(mode "$NOTE")" = 0o640 ]; } && ok "mode: the note's mode is kept" || no "mode" "$(dump) | $(mode "$NOTE")"

[ "$RESIDUE_BAD" = 0 ] && ok "residue: no .*.brief-items.tmp or *.tmp.md file after any refusal or write" || no "residue" "$RESIDUE_BAD calls left a temp file"
{ [ "$INVALID_BAD" = 0 ] && [ "$WRITES" -gt 10 ]; } && ok "validate-brief exits 0 on every written note ($WRITES writes)" || no "validate-brief" "$INVALID_BAD of $WRITES written notes failed"
[ ! -s "$T/git.log" ] && ok "no brief-items call ran git" || no "git" "$(head -3 "$T/git.log")"

run python3 -I "$BI" --outcomes write
[ "$OUT" = "write WROTE 0
write SAME 0
write USAGE 2
write ENV 3
write NO_VAULT 10
write BAD_PATH 11
write NO_NOTE 12
write EVICTED 13
write NOT_DESK 14
write DUPLICATE_ITEM 15
write RECORDS_UNREAD 16
write NOTE_CHANGED 17
write ENV_OLD 18" ] && ok "--outcomes write lists the thirteen codes" || no "outcomes" "$OUT"

fi

suite_end
