#!/usr/bin/env bash
# Fills a worker type's template, records a placeholder entry in the plan note's sessions list, starts the worker session with claude --bg and records its worker entry in the state file, or wakes a recorded worker with --wake. Exit codes in docs/scripts.md.
set -uo pipefail

die() { printf 'error: %s\n' "$1" >&2; exit 2; }
fail() { printf 'error: %s\n' "$1" >&2; exit 3; }
finish() { printf '%s\n' "$2"; exit "$1"; }
WRITES_REPO_TYPES="build execute ship"  # worker types that write repo files, which verify.sh reads from this line
USAGE="usage: worker-spawn.sh --scratchpad <dir> --type <investigate|plan|execute|ship|build> --key <key> --plan <planName|-> --note <plan note path|-> --lead-name <name> --model <model> --effort <level> --task-file <path> [--cwd <dir>] [--seat] [--main] [--merge]"$'\n'"       worker-spawn.sh --wake <worker full session id> --scratchpad <dir> --task-file <path>"$'\n'"       worker-spawn.sh --check --cwd <dir>"

claude_config() { printf '%s/.claude.json\n' "${CLAUDE_CONFIG_DIR:-$HOME}"; }
# claude --bg reads hasTrustDialogAccepted from the main checkout's own entry, never a parent's. A submodule names its checkout in core.worktree, a repo whose git dir is not <checkout>/.git has it at the top of the work tree the caller is in, and any other repo keeps its git dir at <checkout>/.git. Returns 1 and prints nothing for a path that is not a directory.
main_root() {
  [ -d "$1" ] || return 1
  local c w r
  if c=$(git -C "$1" rev-parse --git-common-dir 2>/dev/null); then
    case $c in /*) ;; *) c=$(cd "$1" && cd "$c" && pwd -P) || return 1 ;; esac  # git before 2.31 has no --path-format, and prints the dir relative to the cwd
    w=$(git --git-dir="$c" config --get core.worktree 2>/dev/null)
    case $w in
      '') if [ "$(basename "$c")" = .git ]; then r=$(dirname "$c"); else r=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || r=$(dirname "$c"); fi ;;
      /*) r=$w ;;
      *) r=$c/$w ;;
    esac
  else
    r=$1
  fi
  (cd "$r" 2>/dev/null && pwd -P) || (cd "$1" && pwd -P)
}
# True when this Claude Code can start a background session and the session is no launcher's: TOOLKIT_LEAD_FLOWS=1 marks a session that runs one flow itself, which is not a lead.
lead_capable() { [ "${TOOLKIT_LEAD_FLOWS:-0}" != 1 ] && claude --help 2>/dev/null | grep -e '--bg' >/dev/null; }
trusted() { [ "$(jq -r --arg p "$1" '.projects[$p].hasTrustDialogAccepted == true' "$(claude_config)" 2>/dev/null)" = true ]; }
if [ "${1:-}" = --check ]; then
  [ $# -eq 3 ] && [ "$2" = --cwd ] || die "usage: worker-spawn.sh --check --cwd <dir>"
  command -v jq >/dev/null 2>&1 || die "jq not found"
  command -v git >/dev/null 2>&1 || die "git not found"
  root=$(main_root "$3") && [ -n "$root" ] || die "bad --cwd: $3 is not a directory"
  lead_capable || finish 12 NOBG
  trusted "$root" && finish 0 "READY $root" || finish 16 "UNTRUSTED $root"
fi

HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)
ROOT=$(cd "$HERE/.." && pwd -P)
. "$ROOT/hooks/lib/merge-grant.sh" 2>/dev/null || die "hooks/lib/merge-grant.sh not found"
# Sets self to the lead's full session id, which is the scratchpad's parent folder and which every worker entry carries.
lead_of() {
  [ -d "$1" ] && [ "$(basename "$1")" = scratchpad ] || die "bad --scratchpad: $1. $USAGE"
  self=$(basename "$(dirname "$1")")
  [[ $self =~ $UUID_RE ]] || die "bad --scratchpad: its parent folder is not the lead's full session id"
}
task_ok() { [ -f "$1" ] && [ -s "$1" ] && [ "$(wc -c < "$1")" -le 4000 ] && ! grep -qF '{{' "$1" || die "bad --task-file: a non-empty file of at most 4000 bytes with no {{"; }
# The start line reads "backgrounded · <id> · <name>".
start_id() { tr -s ' \t' '\n\n' <<<"$1" | grep -m1 -xE '[0-9a-f]{8}'; }
# Records the worker entry and sets full to the worker's full session id when the record names it. The worker already runs, so a record that fails is a notice on stderr and never a failed spawn.
record_worker() {
  local why rc sid
  full=""
  if command -v python3 >/dev/null 2>&1; then
    why=$(python3 -I "$HERE/worker-records.py" record --lead "$self" --short "$id" --name "$name" --type "$type" --plan "$plan" --cwd "$cwd" --busy-ms 2000 "$@" 2>&1); rc=$?
  else
    why="python3 not found, so worker records are unavailable on this machine"; rc=127
  fi
  # The notice goes to stderr before the last two lines, because merge-grant.sh reads them as the tool result's last two lines.
  case $rc in
    0) [[ ${why%%$'\n'*} =~ ^RECORDED\ [0-9a-f]{8}\ [^\ ]+\ ([^\ ]+)$ ]] && sid=${BASH_REMATCH[1]} && [[ $sid =~ $UUID_RE && $sid == "$id"* ]] && full=$sid ;;
    18 | 127) printf 'pending: %s %s: %s\n' "$id" "$name" "${why%%$'\n'*}" >&2 ;;
    *) printf 'pending: %s %s: %s, the worker watch records it on a later round\n' "$id" "$name" "${why%%$'\n'*}" >&2 ;;
  esac
}

wake=0
for a in "$@"; do [ "$a" != --wake ] || wake=1; done
if [ "$wake" -eq 1 ]; then
  wid="" scratchpad="" task_file=""
  while [ $# -gt 0 ]; do
    case $1 in
      --wake | --scratchpad | --task-file) [ $# -ge 2 ] || die "$1 needs a value" ;;
      *) die "--wake takes only --scratchpad and --task-file, not $1" ;;
    esac
    case $1 in --wake) wid=$2 ;; --scratchpad) scratchpad=$2 ;; *) task_file=$2 ;; esac
    shift 2
  done
  [[ $wid =~ $UUID_RE ]] || die "bad --wake: $wid is not a worker's full session id"
  lead_of "$scratchpad"
  # --wake runs only in the session of the lead that --scratchpad names, so it needs that session's own id in CLAUDE_CODE_SESSION_ID.
  [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ "$CLAUDE_CODE_SESSION_ID" = "$self" ] || finish 17 NOTLEAD
  task_ok "$task_file"
  command -v jq >/dev/null 2>&1 || die "jq not found"
  command -v python3 >/dev/null 2>&1 || fail "python3 not found, so worker records are unavailable on this machine"
  res=$(python3 -I "$HERE/worker-records.py" resolve --lead "$self" --id "$wid" --format json --live 2>/dev/null)
  outcome=$(jq -r '.outcome // empty' <<<"$res" 2>/dev/null)
  case $outcome in
    RESOLVED) ;;
    UNKNOWN) finish 17 "UNKNOWN ${wid:0:8}" ;;
    NOT_OWNED) detail=$(jq -r '.detail' <<<"$res"); finish 17 "NOTOWNED ${detail##* }" ;;
    AGENTS_FAILED) finish 17 "NOLIST ${wid:0:8}" ;;
    *) fail "worker-records.py resolve gave ${outcome:-no outcome}: $(jq -r '.detail // empty' <<<"$res" 2>/dev/null)" ;;
  esac
  # No clock_init, so the wake always reads the real clock.
  . "$HERE/lib/test-clock.sh" 2>/dev/null || die "scripts/lib/test-clock.sh not found"
  . "$HERE/lib/usage-limit.sh" 2>/dev/null || die "scripts/lib/usage-limit.sh not found"
  . "$ROOT/hooks/lib/session-scratchpad.sh" 2>/dev/null || die "hooks/lib/session-scratchpad.sh not found"
  l=$(limit_of "$wid" "$(projects_root)") at=0 key=""
  if [ -n "$l" ]; then
    lim=$(jq -rRn "input | $LIMIT_OBJ | \"\\(.at) \\(.key)\"" <<<"$l") && read -r at key <<<"$lim" && [[ $at =~ ^[0-9]+$ ]] || fail "cannot read the worker's usage limit"
  fi
  # A limit counts as passed only once the watch stored its key, and a running row is refused whatever the limit reads, because a worker resumed a moment ago still ends on the old limit record.
  state=$(jq -r '.live.state' <<<"$res")
  if [ -n "$l" ] && { [ "$(now)" -lt $((at + 60)) ] || [ "$key" != "$(jq -r '.live.reset' <<<"$res")" ]; }; then
    finish 17 "LIMITED ${wid:0:8} $at"
  fi
  case "$state" in
    running) finish 17 "ACTIVE ${wid:0:8}" ;;
    waiting) [ -n "$l" ] || finish 17 "WAITING ${wid:0:8}" ;;
  esac
  name=$(jq -r '.records[0].name' <<<"$res") type=$(jq -r '.records[0].type' <<<"$res")
  plan=$(jq -r '.records[0].plan' <<<"$res") cwd=$(jq -r '.records[0].cwd' <<<"$res")
  [ -d "$cwd" ] || fail "the worker's directory is gone, start a fresh worker"
  lead_capable || finish 12 NOBG
  # Taken before the resume, so the sent time is never later than the resumed prompt record.
  sent_at=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  out=$(cd "$cwd" && claude --bg --resume "$wid" "$(cat "$task_file")" 2>&1) || { if grep -q 'Workspace not trusted' <<<"$out"; then root=$(main_root "$cwd") || root=$cwd; finish 16 "UNTRUSTED $root"; fi; fail "claude --bg --resume exited non-zero: $(grep -v '^Starting background service' <<<"$out" | head -1)"; }
  id=$(start_id "$out")
  [ -n "$id" ] || { printf 'error: claude --bg printed no 8-hex id\n' >&2; finish 14 "UNRECORDED $name"; }
  record_worker --woken-from "$wid" --sent-at "$sent_at"
  [ "$id" = "${wid:0:8}" ] && finish 0 "WOKEN $id $name"
  finish 0 "COPIED $id $name"
fi

scratchpad="" type="" key="" plan="" note="" lead_name="" model="" effort="" task_file="" cwd=. cwd_set=0 seat=0 main_ok=0 merge=0
while [ $# -gt 0 ]; do
  [ "$1" != --seat ] || { seat=1; shift; continue; }
  [ "$1" != --main ] || { main_ok=1; shift; continue; }  # --type ship only: the closing cleanup
  [ "$1" != --merge ] || { merge=1; shift; continue; }
  [ "$1" != --worktree ] || die "--worktree is not an option: no worker session owns a worktree, pass --cwd <worktree>"
  [ $# -ge 2 ] || die "$1 needs a value"
  case $1 in
    --scratchpad) scratchpad=$2 ;;
    --type) type=$2 ;;
    --key) key=$2 ;;
    --plan) plan=$2 ;;
    --note) note=$2 ;;
    --lead-name) lead_name=$2 ;;
    --model) model=$2 ;;
    --effort) effort=$2 ;;
    --task-file) task_file=$2 ;;
    --cwd) cwd=$2 cwd_set=1 ;;
    *) die "unknown option: $1" ;;
  esac
  shift 2
done

lead_of "$scratchpad"
case $type in chain) type=build ;; esac  # old records and older leads name the build worker chain
case $type in investigate | plan | execute | ship | build) ;; *) die "bad --type: $type. $USAGE" ;; esac
[ "$seat" -eq 0 ] || [ "$type" = execute ] || die "--seat is for --type execute only"
[ "$main_ok" -eq 0 ] || { [ "$type" = ship ] && [ "$seat" -eq 0 ]; } || die "--main is for --type ship only and takes no --seat"
[ "$merge" -eq 0 ] || { [ "$type" = ship ] && [ "$main_ok" -eq 0 ]; } || die "--merge is for --type ship only and takes no --main, because only a ship worker merges and the closing cleanup worker never merges"
[[ $key =~ ^[a-z0-9][a-z0-9-]{0,62}$ ]] || die "bad --key: $key"
[ "$plan" = - ] || [[ $plan =~ ^[a-z0-9][a-z0-9-]{0,99}$ ]] || die "bad --plan: $plan"
case $type:$plan in execute:- | ship:- | build:-) die "--type $type takes a plan name in --plan" ;; esac  # the lead finds a plan's worker by the plan field of its worker entry
if [ "$type" = investigate ]; then
  [ "$note" = - ] || die "an investigate worker takes --note -"
else
  [ -f "$note" ] && [[ $(basename "$note") =~ ^plan\ -\ [a-z0-9][a-z0-9-]*\.md$ ]] && ! [[ $note =~ [[:cntrl:]] ]] || die "bad --note: $note"
  note="$(cd "$(dirname "$note")" && pwd)/$(basename "$note")"  # the worker's working directory differs from the lead's
fi
NAME_BAD='["\[:cntrl:]]'  # a backslash inside an ERE bracket is literal
[ "${#lead_name}" -ge 1 ] && [ "${#lead_name}" -le 80 ] && ! [[ $lead_name =~ $NAME_BAD ]] && [[ $lead_name != *'{{'* ]] || die "bad --lead-name: 1 to 80 characters with no double quote, backslash, control character or {{"
MODEL_RE='^[A-Za-z][A-Za-z0-9.:_-]{0,79}(\[1m\])?$'  # the model_ok rule of resolve-models.sh, capped at 80 characters
[ -n "$model" ] || die "missing --model: the worker sessions' model is the user's answer, never a default"
[[ $model =~ $MODEL_RE ]] && [ "$model" != inherit ] && [[ $model != *[Hh][Aa][Ii][Kk][Uu]* ]] || die "bad --model: $model"
[ -n "$effort" ] || die "missing --effort: the worker sessions' effort is the user's answer, never a default"
[[ $effort =~ ^(low|medium|high|xhigh|max)$ ]] || die "bad --effort: $effort"
cwd=$(cd "$cwd" 2>/dev/null && pwd -P) || die "bad --cwd: not a directory"
[[ $cwd != *[[:cntrl:]]* ]] || die "bad --cwd: its real path holds a control character"
task_ok "$task_file"
command -v jq >/dev/null 2>&1 || die "jq not found"
command -v git >/dev/null 2>&1 || die "git not found"

. "$HERE/lib/agents-list.sh" 2>/dev/null || die "scripts/lib/agents-list.sh not found"
. "$ROOT/hooks/lib/session-scratchpad.sh" 2>/dev/null || die "hooks/lib/session-scratchpad.sh not found"
. "$ROOT/hooks/lib/vault-config.sh" 2>/dev/null || die "hooks/lib/vault-config.sh not found"
# The carry's own line names folders, which never reach this script's output, because merge-guard.sh reads that output.
case $(lead_records_carry "$scratchpad" "$(projects_root)/$(basename "$(dirname "$(dirname "$scratchpad")")")/$self.jsonl") in
  '') ;;
  'Scratchpad moved:'*) printf 'Scratchpad moved: this session id changed, so the toolkit copied the flow run options of an earlier session of this lead into --scratchpad.\n' >&2 ;;
  *) printf 'Scratchpad carry failed: a record of an earlier session of this lead could not be copied into --scratchpad.\n' >&2 ;;
esac
shopt -u patsub_replacement 2>/dev/null   # bash 5.2 reads & in a ${x//p/r} replacement as the match
tmpl="$ROOT/templates/worker-$type.md"
[ -s "$tmpl" ] || fail "templates/worker-$type.md not found"
ceiling="" run_opts="" note_text=none
if [ "$note" != - ]; then
  note_text=$note
  fm=$(awk '{ sub(/\r$/, "") } NR == 1 && $0 == "---" { f = 1; next } f && $0 == "---" { exit } f' "$note")
  fmv() {  # strips and unquotes as validate-plan.py's unquote does
    local v; v=$(sed -n "s/^$1:[[:space:]]*//p" <<<"$fm" | head -1); v=${v%"${v##*[![:space:]]}"}
    [[ $v =~ ^\"(.*)\"$ || $v =~ ^\'(.*)\'$ ]] && v=${BASH_REMATCH[1]}
    printf '%s' "$v"
  }
  ceiling=$(fmv ceiling)
  for k in ceiling nits tests e2e tag_merge thread_mode draft_mr worker_model verifier_model verifier_effort session_model session_effort; do
    v=$(fmv "$k"); [ -n "$v" ] && run_opts+="${run_opts:+, }$k: $v"
  done
fi
case $type in plan | investigate) ceiling=${ceiling:-none} ;; esac
# The ceiling is the user's permission given in advance, so a worker never starts without one.
case $ceiling in none | mr | merge) ;; *) die "the plan note records no ceiling of none, mr or merge" ;; esac
if [ "$type" = ship ] && [ "$main_ok" -eq 0 ]; then
  [ "$ceiling" != merge ] || [ "$merge" -eq 1 ] || die "the plan note records ceiling merge and no --merge was passed. Pass --merge only when the user typed the merge word, the run-option answer or the standing grant in your own session, else ask the user one question and pass no --merge until the user answers. When the user declines the merge, report that the run needs a lower ceiling, which only the user sets, and never lower the note's ceiling yourself"
  [ "$merge" -eq 0 ] || [ "$ceiling" = merge ] || die "--merge was passed and the plan note records ceiling $ceiling. Pass --merge only on the user's own word, and set the note's ceiling to merge to match"
  # The ship worker's folder bounds its merge, so it comes only from the worktree fact of the lead's chain, or the projects root on a several-repos note.
  command -v python3 >/dev/null 2>&1 || fail "python3 not found, so the plan's worktree fact cannot be read"
  wf=$(python3 -I "$HERE/worktree-fact.py" of --scratchpad "$scratchpad" --plan "$plan" --note "$note" --cwd "$cwd" --format json 2>/dev/null)
  wo=$(jq -r '.outcome // empty' <<<"$wf" 2>/dev/null) wd=$(jq -r '.detail // empty' <<<"$wf" 2>/dev/null)
  case $wo in
    WORKTREE) [ "$cwd_set" -eq 0 ] || [ "$cwd" = "$wd" ] || finish 19 "CWDDIFFERS $wd"; cwd=$wd ;;
    ROOT) cwd=$wd ;;
    NO_FACT) printf '%s\n' "$wd" >&2; finish 19 "NOWORKTREE $plan" ;;
    STALE) printf '%s\n' "$wd" >&2; case $wd in /*) wd=${wd%%: *} ;; *) wd=$plan ;; esac; finish 19 "STALEWORKTREE $wd" ;;
    WRONG_PLACE) finish 19 "NOTROOT $cwd" ;;
    *) fail "worktree-fact.py of gave ${wo:-no outcome}: $wd" ;;
  esac
fi
prompt=$(cat "$tmpl")
fill() { prompt=${prompt//"{{$1}}"/$2}; }
fill lead_name "$lead_name"; fill lead_session_id "$self"; fill key "$key"
fill plan_note "$note_text"; fill ceiling "$ceiling"; fill run_options "${run_opts:-ceiling: $ceiling}"
fill plugin_root "$ROOT"; fill task "$(cat "$task_file")"
# No filled value may hold {{, so a placeholder left now is one the template misnames.
left=$(grep -oE '\{\{[a-z_]+\}\}' <<<"$prompt" | grep -vx '{{worker_name}}' | head -1)
[ -z "$left" ] || die "unfilled placeholder $left in templates/worker-$type.md"
# Claude Code refuses a background session's file writes in a repo's main checkout, so such a worker starts in a linked worktree. The seat run and the closing --main cleanup need the main checkout by design.
if [[ " $WRITES_REPO_TYPES " == *" $type "* ]] && [ "$seat" -eq 0 ] && [ "$main_ok" -eq 0 ]; then
  gd=$(git -C "$cwd" rev-parse --git-dir 2>/dev/null) && gc=$(git -C "$cwd" rev-parse --git-common-dir 2>/dev/null) \
    && gd=$(cd "$cwd" && cd "$gd" && pwd -P) && gc=$(cd "$cwd" && cd "$gc" && pwd -P) \
    && [ "$gd" = "$gc" ] && { printf 'a worker of type %s writes repo files and %s is inside a main checkout or a bare repo, so start it in a linked worktree\n' "$type" "$cwd" >&2; finish 15 "INMAIN $cwd"; }
fi
# grep reads all of the help text, so claude never takes a SIGPIPE that pipefail would report.
lead_capable || finish 12 NOBG
# The closing cleanup runs in the main checkout, so it starts only while no session is seated there.
if [ "$main_ok" -eq 1 ]; then
  main=$(main_root "$cwd") || fail "cannot resolve the main checkout of $cwd"
  held=$(bash "$HERE/seat-queue.sh" list "$main" 2>/dev/null) || fail "seat-queue.sh list $main failed"
  grep -q '^seated: ' <<<"$held" && finish 18 "SEATED $main"
fi
rec="$scratchpad/$WORKER_SPAWN_MODE_FILE"
# The lead writes the task file before each spawn call, so a record older than it came from an earlier spawn.
[ -f "$rec" ] && ! [ "$task_file" -nt "$rec" ] || finish 13 NOMODE
mode=$(sed -n 's/^permission_mode: //p' "$rec")
case $mode in default) mode=manual ;; plan | acceptEdits | auto | dontAsk | bypassPermissions) ;; *) finish 13 NOMODE ;; esac
rows=""
for try in 1 2 3; do   # a single claude agents call can stall past the 3 s cap
  # input errors on empty stdin, so a stalled call that printed nothing counts as a failed read.
  rows=$(agents_json --all | jq -cn 'input | if type == "array" then . else error("not an array") end' 2>/dev/null) && break
  rows=""; [ "$try" -eq 3 ] || sleep 1
done
[ -n "$rows" ] || fail "agents source gave no JSON array in 3 reads"
base="worker-$type-$key" name=$base n=1
# A stopped worker keeps its row and name until claude rm, and a reply in agent view restarts it.
while jq -e --arg n "$name" 'any(.[]; .name == $n)' <<<"$rows" >/dev/null; do
  n=$((n + 1)); [ "$n" -le 9 ] || fail "no free name after $base-9"; name="$base-$n"
done
fill worker_name "$name"
today=$(date +%F)
# Adds or removes the worker's placeholder entry on the note's sessions list through vault-fs.sh. Returns 0 when the note changed, 4 when it stayed as it was.
sessions_edit() {
  local op=$1 cfg root dir sub rel tmp arc
  cfg=$(vault_config_file) || { echo "no vault config" >&2; return 1; }
  root=$(jq -r '(.vault_path | rtrimstr("/")) + "/" + .root_folder' "$cfg" 2>/dev/null) && root=$(cd "$root" 2>/dev/null && pwd -P) || { echo "cannot resolve the vault root" >&2; return 1; }
  dir=$(cd "$(dirname "$note")" 2>/dev/null && pwd -P) || { echo "note directory not found" >&2; return 1; }
  [[ $dir/ == "$root"/* ]] || { echo "note is outside the vault root" >&2; return 1; }
  sub=${dir#"$root"}; sub=${sub#/}; rel=${sub:+$sub/}$(basename "$note") tmp=${sub:+$sub/}$(basename "$note" .md).spawn.tmp.md
  rm -f "$root/$tmp"
  if [ "$op" = add ]; then
    (set -C; awk -v d="$today" -v nm="$name" '
      function unq(v) { sub(/^[ \t]+/, "", v); sub(/[ \t]+$/, "", v); if (length(v) >= 2 && substr(v, 1, 1) == substr(v, length(v), 1) && index("\"\047", substr(v, 1, 1))) v = substr(v, 2, length(v) - 2); return v }
      function same(cid, cn) { return cid == "" && cn == nm }
      function flush(   i, n, l, k, cid, cn, ind, st) {
        ind = "  "
        for (i = 1; i <= nb; i++) {
          l = buf[i]; sub(/\r$/, "", l)
          if (l ~ /^[ \t]*- /) { if (st) dup = dup || same(cid, cn); else { ind = l; sub(/-.*/, "", ind) }; st = 1; cid = ""; cn = "" }
          k = l; sub(/^[ \t]*(- )?/, "", k)
          if (k ~ /^id:/) cid = unq(substr(k, 4))
          if (k ~ /^name:/) cn = unq(substr(k, 6))
        }
        if (st) dup = dup || same(cid, cn)
        n = nb; while (n > 0 && buf[n] ~ /^[ \t\r]*$/) n--
        for (i = 1; i <= n; i++) print buf[i]
        if (!dup) { print ind "- date: " d cr; print ind "  summary: \"" nm ": in progress\"" cr; print ind "  id:" cr; print ind "  name: \"" nm "\"" cr }
        for (i = n + 1; i <= nb; i++) print buf[i]
        ins = 0; done = 1
      }
      NR == 1 && $0 ~ /^---\r?$/ { fm = 1; cr = ($0 ~ /\r$/) ? "\r" : ""; print; next }
      fm == 1 && $0 ~ /^---\r?$/ { if (ins) flush(); fm = 2; print; next }
      fm == 1 && ins && $0 ~ /^[A-Za-z_]/ { flush() }
      fm == 1 && ins { buf[++nb] = $0; next }
      fm == 1 && $0 ~ /^sessions:/ { if ($0 !~ /^sessions:[ \t]*(\[\])?[ \t]*\r?$/) exit 3; print "sessions:" cr; ins = 1; next }
      { print }
      END { if (!done) exit 3; if (dup) exit 4 }
    ' "$root/$rel" > "$root/$tmp") && arc=0 || arc=$?
    [ "$arc" -ne 4 ] || { rm -f "$root/$tmp"; return 4; }
    [ "$arc" -eq 0 ] || { rm -f "$root/$tmp"; echo "the note has no block-list sessions key in its frontmatter" >&2; return 1; }
  else
    (set -C; awk -v d="$today" -v nm="$name" '
      function bare(l) { sub(/\r$/, "", l); sub(/^[ \t]*/, "", l); return l }
      { a[++n] = $0 }
      END {
        for (i = 2; i <= n && !fm; i++) if (a[i] ~ /^---\r?$/) fm = i
        for (i = fm - 4; i >= 2 && !drop; i--)
          if (bare(a[i]) == "- date: " d && bare(a[i + 1]) == "summary: \"" nm ": in progress\"" && bare(a[i + 2]) == "id:" && bare(a[i + 3]) == "name: \"" nm "\"") drop = i
        for (i = 1; i <= n; i++) if (!drop || i < drop || i > drop + 3) print a[i]
      }
    ' "$root/$rel" > "$root/$tmp") || { rm -f "$root/$tmp"; echo "cannot rewrite the note" >&2; return 1; }
  fi
  if cmp -s "$root/$rel" "$root/$tmp"; then rm -f "$root/$tmp"; return 4; fi
  bash "$HERE/vault-fs.sh" mv "$tmp" "$rel" >/dev/null || { rm -f "$root/$tmp"; return 1; }
}
# The entry goes in before the worker starts, so the worker's own writes to the note never race the script's.
wrote=0
if [ "$note" != - ]; then
  why=$(sessions_edit add 2>&1 >/dev/null); rc=$?
  case $rc in
    0) wrote=1 ;;
    4) ;;
    *) printf 'warning: no sessions entry written on %s (%s), the worker records itself\n' "$note" "${why%%$'\n'*}" >&2 ;;
  esac
fi
# A worker that never started must not leave its placeholder behind. A failed removal warns and changes no exit code.
drop_placeholder() {
  [ "$wrote" -eq 1 ] || return 0
  why=$(sessions_edit remove 2>&1 >/dev/null); rc=$?
  case $rc in 0 | 4) ;; *) printf 'warning: the placeholder entry on %s was not removed (%s)\n' "$note" "${why%%$'\n'*}" >&2 ;; esac
}
args=(--bg -n "$name" --permission-mode "$mode" --model "$model" --effort "$effort")
cache=$(cd "$HOME/.claude/plugins/cache" 2>/dev/null && pwd -P)
# A lead that loaded this plugin by path gets a worker on the same copy.
[ -n "$cache" ] && [[ $ROOT/ == "$cache"/* ]] || args+=(--plugin-dir "$ROOT")
out=$(cd "$cwd" && claude "${args[@]}" "$prompt" 2>&1) || { drop_placeholder; if grep -q 'Workspace not trusted' <<<"$out"; then root=$(main_root "$cwd") || root=$cwd; finish 16 "UNTRUSTED $root"; fi; fail "claude --bg exited non-zero: $(grep -v '^Starting background service' <<<"$out" | head -1)"; }
id=$(start_id "$out")
# claude --bg exited 0, so the worker runs even when it cannot be recorded, and a failed spawn would invite a second run.
[ -n "$id" ] || { drop_placeholder; printf 'error: claude --bg printed no 8-hex id\n' >&2; finish 14 "UNRECORDED $name"; }
if [ "$merge" -eq 1 ]; then record_worker --tries 3; else record_worker; fi
[ "$merge" -eq 0 ] || [ -n "$full" ] || printf "notice: the worker's full session id could not be read, so this worker holds no merge grant and stops at mr\n" >&2
finish 0 "CWD $cwd"$'\n'"STARTED $id $name${full:+ $full}"  # hooks/lib/merge-grant.sh reads the CWD line and the STARTED line with its full id only as the last two
