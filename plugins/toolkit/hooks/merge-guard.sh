#!/bin/bash
# PreToolUse hook (Bash): merge guard. A merge command passes only as the one pinned line, alone in its call or behind a cd to a checkout that the lead recorded for the plan, from a worker session
# whose first prompt grants the ceiling merge and whose lead's own transcript records the worker-spawn.sh --merge call that started this
# session, for a PR or MR whose head, base, checks, threads and requested review the host confirms.
# When that spawn call printed the canonical folder it started the worker in on a CWD line, the merge folder of either form must equal or sit under it, and inside that bound the lead's record names where to read and never grants.
# A lead never merges, and a session that is neither lead nor worker is asked. Every read is time-bounded and a failed read denies.
# Without jq it denies any input that holds a merge command in the leading-word shape and passes the rest.

START=$(date +%s)
RAWRE='("command" *: *"|[;&|(]|[\]n) *([A-Za-z_][A-Za-z0-9_]*=[^ ]* +)*((env|command|exec) +)?(gh +pr +merge|glab +mr +merge)( |"|$)'
PIN_GH='^gh pr merge [0-9]+ --merge --match-head-commit [0-9a-f]{7,64}$'
PIN_GL='^glab mr merge [0-9]+ --sha [0-9a-f]{7,64} --auto-merge=false --yes$'
# The bracket excludes line breaks, because a bash bracket negation matches a newline.
PIN_CD=$'^cd \'(/[^\'\\\\\n\r]*)\' && (.*)$'
SHAPE='^(gh +pr +merge|glab +mr +merge)( |$)'
READ=${MERGE_GUARD_READ_SECONDS:-8}
case $READ in '' | *[!0-9]*) READ=8 ;; esac
TOTAL=${MERGE_GUARD_TOTAL_SECONDS:-20}
case $TOTAL in '' | *[!0-9]*) TOTAL=20 ;; esac
FACT=${MERGE_GUARD_FACT_SECONDS:-5}
case $FACT in '' | *[!0-9]*) FACT=5 ;; esac
# The fact read stays one second under the per-read bound, or one second when that bound is one second, because a bound takes whole seconds.
((FACT >= READ)) && FACT=$((READ > 1 ? READ - 1 : 1))

INPUT=$(cat 2>/dev/null)
case $INPUT in *merge*) ;; *) exit 0 ;; esac
if ! command -v jq >/dev/null 2>&1; then
  printf '%s' "$INPUT" | grep -Eq "$RAWRE" || exit 0
  printf '%s\n' '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"Merge guard: jq is missing, so a merge command cannot be checked. Run the merge yourself with ! in your own session."}}'
  exit 0
fi

emit() { jq -n --arg d "$1" --arg r "Merge guard: $2" '{hookSpecificOutput:{hookEventName:"PreToolUse",permissionDecision:$d,permissionDecisionReason:$r}}'; exit 0; }
deny() { emit deny "$1"; }
field() { printf '%s' "$INPUT" | jq -r "$1 // empty" 2>/dev/null; }

CMD=$(field .tool_input.command)
if [ -z "$CMD" ]; then
  printf '%s' "$INPUT" | grep -Eq "$RAWRE" && deny "the call could not be read, so a merge command in it cannot be checked."
  exit 0
fi
case $CMD in *merge*) ;; *) exit 0 ;; esac

. "$(dirname "${BASH_SOURCE[0]}")/lib/merge-grant.sh" 2>/dev/null || deny "hooks/lib/merge-grant.sh could not be read, so a merge command cannot be checked. Run the merge yourself with ! in your own session."

# Returns 0 when the segment runs a merge after its wrappers, shell groupers, quotes, an absolute path and gh or glab global flags.
# A bash -c or eval payload is scanned on its own, which counts its merges and returns 1 for the segment.
is_merge() {
  local -a a; local i=0 k w v p
  read -ra a <<<"$1"
  while [ "$i" -lt "${#a[@]}" ]; do
    w=${a[i]//[\'\"\\]/}
    case $w in
      '!' | '{' | then | do | else | if | while | until | elif | env | command | exec | builtin | time | nohup | nice | timeout | xargs | sudo | -* | [0-9.]* | [A-Za-z_]*=*) i=$((i + 1)) ;;
      *) break ;;
    esac
  done
  [ "$i" -lt "${#a[@]}" ] || return 1
  w=${a[i]//[\'\"\\]/}; w=${w##*/}
  p=${a[*]:i+1}
  case $w in
    bash | sh | zsh) [[ $p =~ ^-c[[:space:]]+(.*)$ ]] || return 1; p=${BASH_REMATCH[1]} ;;
    eval) ;;
    gh | glab) ;;
    *) return 1 ;;
  esac
  if [ "$w" != gh ] && [ "$w" != glab ]; then
    case $p in \'* | \"*) v=${p:0:1}; p=${p:1}; p=${p%"$v"} ;; esac
    [ "$DEPTH" -lt 3 ] || return 0
    DEPTH=$((DEPTH + 1)); scan "$p"; DEPTH=$((DEPTH - 1))
    return 1
  fi
  k=$((i + 1))
  while [ "$k" -lt "${#a[@]}" ]; do
    v=${a[k]//[\'\"\\]/}
    case $v in -R | --repo | -H | --hostname) k=$((k + 2)) ;; -*) k=$((k + 1)) ;; *) break ;; esac
  done
  v=${a[k]//[\'\"\\]/}; p=${a[k+1]//[\'\"\\]/}
  case "$w $v $p" in "gh pr merge" | "glab mr merge") return 0 ;; esac
  [ "$v" = api ] && [[ " ${a[*]:k+1} " =~ /merge([^A-Za-z0-9_-]|$) ]]
}

SEGS=0 MERGES=0 MERGE="" CUR="" DEPTH=0
seg() {
  local s=$1
  s=${s#"${s%%[![:space:]]*}"}; s=${s%"${s##*[![:space:]]}"}
  [ -n "$s" ] || return 0
  [ "$DEPTH" -gt 0 ] || { SEGS=$((SEGS + 1)); CUR=$s; }
  if is_merge "$s"; then MERGES=$((MERGES + 1)); MERGE=$CUR; fi
}

# Splits at ; & | ( ) backticks and newlines outside quotes, and at a backtick or $( inside double quotes, which a shell runs.
scan() {
  local t=$1 c q="" cur="" i n=${#1}
  for ((i = 0; i < n; i++)); do
    c=${t:i:1}
    if [ "$q" = "'" ]; then cur+=$c; [ "$c" = "'" ] && q=""; continue; fi
    if [ "$c" = '\' ]; then cur+=$c${t:i+1:1}; i=$((i + 1)); continue; fi
    if [ "$q" = '"' ]; then
      case $c in
        '"') q=""; cur+=$c ;;
        '`') seg "$cur"; cur="" ;;
        '$') if [ "${t:i+1:1}" = '(' ]; then seg "$cur"; cur=""; i=$((i + 1)); else cur+=$c; fi ;;
        *) cur+=$c ;;
      esac
      continue
    fi
    case $c in
      "'" | '"') q=$c; cur+=$c ;;
      ';' | '&' | '|' | '(' | ')' | '`' | $'\n') seg "$cur"; cur="" ;;
      *) cur+=$c ;;
    esac
  done
  seg "$cur"
}
scan "$(strip_heredocs "$CMD")"
[ "$MERGES" -gt 0 ] || exit 0
command -v perl >/dev/null 2>&1 || deny "perl is missing, so the host reads cannot be time-bounded."

PINNED="gh pr merge <number> --merge --match-head-commit <sha>' or 'glab mr merge <number> --sha <sha> --auto-merge=false --yes"
DIR=""
if [[ $CMD =~ $PIN_CD ]]; then
  d=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]}
  { [[ $r =~ $PIN_GH ]] || [[ $r =~ $PIN_GL ]]; } && DIR=$d MERGE=$r SEGS=1
fi
if [ "$SEGS" -gt 1 ] || ! { [[ $MERGE =~ $PIN_GH ]] || [[ $MERGE =~ $PIN_GL ]]; }; then
  deny "a merge runs only as '$PINNED', alone in its call, with no other command, prefix or flag, or as cd '<checkout>' && that line, with a checkout that the lead recorded for the plan."
fi
CANON="must be written as its canonical path, with no . or .. component, no symlink component, no trailing slash and no double slash, so a merge cannot run there."
case $DIR/ in */./* | */../*) deny "the checkout $DIR $CANON" ;; esac
case $MERGE in gh\ *) KIND=gh ;; *) KIND=glab ;; esac
read -r _ _ _ NUM _ W6 _ <<<"$MERGE"
SHA=${MERGE##* }
[ "$KIND" = glab ] && SHA=$W6

OUT=$(mktemp) || deny "no temporary file could be made."
trap 'rm -f "$OUT" "$OUT.a" "$OUT.b" "$OUT.r" "$OUT.g/raw" "$OUT.g/head" "$OUT.g/top" "$OUT.g/win" "$OUT.g/probe"; rmdir "$OUT.g" 2>/dev/null' EXIT
# The output goes to a file, because a child that outlives the alarm would hold a pipe open and stall the substitution.
# $1 the cap in seconds of this read, which the total deadline can shorten.
rd_in() {
  local left=$((START + TOTAL - $(date +%s))) cap=$1
  shift
  [ "$left" -gt "$cap" ] && left=$cap
  [ "$left" -gt 0 ] || return 124
  perl -e 'alarm shift; exec @ARGV' "$left" "$@" >"$OUT" 2>/dev/null
}
rd() { rd_in "$READ" "$@"; }
jo() { jq "$@" "$OUT" 2>/dev/null; }

LIB="$(dirname "${BASH_SOURCE[0]}")/lib/session-scratchpad.sh"
T=$(field .transcript_path)
JT=$T
case $T in */subagents/*) JT="${T%%/subagents/*}.jsonl" ;; esac
ROLE=other
if [ -n "$JT" ]; then
  rd bash -c '. "$1" && transcript_is_worker "$2"' _ "$LIB" "$JT"
  case $? in 0) ROLE=worker ;; 1) ;; *) deny "the session transcript could not be read in time." ;; esac
fi
if [ "$ROLE" != worker ] && [ "${TOOLKIT_LEAD_FLOWS:-}" != 1 ]; then
  rd claude --help || deny "claude --help could not be read in time, so the session kind is unknown."
  grep -q -e --bg "$OUT" && ROLE=lead
fi

PLUGIN_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)
[ "$ROLE" != lead ] || deny "a lead session never merges. The ship worker merges: start it as one plain call, bash $PLUGIN_ROOT/scripts/worker-spawn.sh --type ship, the other arguments the ship flow offer gives and, on the user's typed merge word or standing grant, --merge, or run '$MERGE' yourself with ! in your own session."
[ "$ROLE" = worker ] || emit ask "this session is neither a lead nor a worker, so the merge '$MERGE' needs your yes."

FIRST_USER='[inputs | fromjson? | select(.type == "user")] | first // {} | (.message.content | if type == "string" then . elif type == "array" then (map(select(.type == "text") | .text) | first // "") else "" end)'
NOTE="" FLOWS="" LEADID="" OFFSET="" n=0
LEAD_RE='session id ([0-9a-f-]{36})[.]$'
SID=$(basename "$JT" .jsonl)
rd bash -c 'head -n 200 "$2" | jq -r -n -R "$1"' _ "$FIRST_USER" "$JT" || deny "the worker's first prompt could not be read in time."
# The last match wins: the template writes both lines after the lead's task text, which can hold a line of the same shape.
while IFS= read -r line; do
  [[ $n -eq 0 && $line =~ $LEAD_RE ]] && LEADID=${BASH_REMATCH[1]}
  n=$((n + 1))
  [[ $line == "Plan note: "* ]] && NOTE=${line#Plan note: }
  [[ $line == "Flows granted:"* ]] && FLOWS=$line
  [[ $line == "Lead transcript offset: "* ]] && OFFSET=${line#Lead transcript offset: }
done <"$OUT"
# $1 a frontmatter key of the plan note. Prints its value, or nothing when the note has no such key.
note_key() {
  rd awk -v key="$1" 'NR == 1 && $0 != "---" { exit } NR > 1 && $0 == "---" { exit } index($0, key ":") == 1 { $0 = substr($0, length(key) + 2); gsub(/["\047 \t\r]/, ""); print; exit }' "$NOTE" || return 1
  cat "$OUT"
}
HAVE_NOTE=0
{ [ -n "$NOTE" ] && [ "$NOTE" != none ]; } && HAVE_NOTE=1

GRANT="$(dirname "${BASH_SOURCE[0]}")/lib/merge-grant.sh"
# Denies unless the first prompt grants the ceiling merge and the lead's own --merge spawn call started this session, keeps the CWD line of that call's result in BOUND, the call's --plan and --note values in GPLAN and GNOTE and the cwd of its record in GCWD.
BOUND="" GPLAN="" GNOTE="" GCWD=""
grant() {
  [[ $FLOWS =~ up\ to\ the\ ceiling\ merge([^A-Za-z]|$) ]] || deny "the run grants no merge: the worker's first prompt reads no 'up to the ceiling merge'. To merge, the lead starts a fresh ship worker with worker-spawn.sh --merge on the user's typed merge word or the user's standing grant, or the user runs '$MERGE' with ! in their own session."
  # The grant read's folder belongs to this hook, so a read that the alarm stops leaves nothing behind.
  mkdir "$OUT.g" 2>/dev/null || deny "no temporary folder could be made."
  rd bash -c '. "$1" && . "$2" && lead_granted_merge "$3" "$4" "$5" "$6"' _ "$LIB" "$GRANT" "$LEADID" "$SID" "$OFFSET" "$OUT.g"
  case $? in
    0)
      BOUND=$(grep '^CWD ' "$OUT") GPLAN=$(sed -n 's/^PLAN //p' "$OUT") GNOTE=$(sed -n 's/^NOTE //p' "$OUT") GCWD=$(sed -n 's/^LEADCWD //p' "$OUT")
      [ -z "$BOUND" ] || [[ $BOUND =~ ^CWD\ (/[^[:cntrl:]]*)$ ]] || deny "the result of the lead's worker-spawn.sh --merge call that started this session holds no single absolute CWD line directly before its STARTED line, so the merge folder cannot be bounded. Run '$MERGE' yourself with ! in your own session."
      BOUND=${BOUND#CWD }
      ;;
    1) deny "no worker-spawn.sh --merge call of the lead started this session, so the run grants no merge. The lead starts a fresh ship worker with --merge on the user's typed merge word or standing grant, or the user runs '$MERGE' with ! in their own session." ;;
    4) deny "the session that the worker's first prompt names as its lead reads as a worker session, and only a lead's worker-spawn.sh --merge call grants a merge. Run '$MERGE' yourself with ! in your own session." ;;
    5) deny "the worker's first prompt names no lead session id that is a uuid, so the lead's transcript cannot be found. Run '$MERGE' yourself with ! in your own session." ;;
    124 | 142) deny "the read budget ran out before the lead's transcript was read, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    3) deny "no readable transcript of the lead that the worker's first prompt names was found, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    6) deny "more than one transcript carries the session id of the lead that the worker's first prompt names, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    7) deny "the lead's transcript could not be parsed, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    8) deny "the worker's first prompt holds no lead transcript offset that is a whole number, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    9) deny "the lead's transcript is shorter than the offset recorded at spawn, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    10) deny "the lead's transcript holds no first user record that ends inside its first 200 lines and the fixed read, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    11) deny "the lead's transcript could not be read, so the merge grant cannot be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
    *) deny "the merge grant could not be confirmed. Run '$MERGE' yourself with ! in your own session." ;;
  esac
}
# Denies unless the worker's first prompt names the plan note that the granting call passed as --note, made absolute as worker-spawn.sh makes it: a leading ~/ read as the shell expands it, a relative path read from the lead's cwd at that call, and the folder read as its logical path.
same_note() {
  local why="so the plan cannot be confirmed. Run '$MERGE' yourself with ! in your own session."
  [ "$GNOTE" != - ] || GNOTE=none
  [[ $GNOTE != "~/"* ]] || GNOTE=$HOME/${GNOTE#"~/"}
  if [ -n "$GNOTE" ] && [ "$GNOTE" != none ]; then
    [[ $GNOTE == /* ]] || [[ $GCWD == /* ]] || deny "the --note of the lead's worker-spawn.sh --merge call that started this session is a relative path and the lead's transcript records no working directory for that call, $why"
    [[ $GNOTE == /* ]] || GNOTE=$GCWD/$GNOTE
    rd bash -c 'cd -- "$(dirname -- "$1")" && printf "%s/%s" "$PWD" "$(basename -- "$1")"' _ "$GNOTE" || deny "the --note of the lead's worker-spawn.sh --merge call that started this session could not be read as the path of a note, $why"
    GNOTE=$(<"$OUT")
  fi
  { [ -n "$GNOTE" ] && [ "$GNOTE" = "$NOTE" ]; } || deny "the plan note in the worker's first prompt is not the --note of the lead's worker-spawn.sh --merge call that started this session, $why"
}

# The cd form names its checkout, which a current record of the granting lead for the granted plan must name and which must sit in the bound, because a worker can write the note. Every read below runs there.
REC=""
if [ -n "$DIR" ]; then
  [ "$HAVE_NOTE" = 1 ] || deny "the worker's first prompt names no plan note, so the checkout $DIR cannot be checked."
  grant
  [ -n "$BOUND" ] || deny "the lead's worker-spawn.sh --merge call that started this session printed no CWD line, so the checkout $DIR cannot be bounded. Run '$MERGE' yourself with ! in your own session."
  same_note
  BY="Run cd '$DIR' && $MERGE yourself with ! in your own session."
  PLAN=$GPLAN
  [ "$PLAN" != - ] || deny "the lead's worker-spawn.sh --merge call that started this session names no plan, so the checkout $DIR cannot be checked. $BY"
  command -v python3 >/dev/null 2>&1 || deny "python3 is missing, so the lead's record of the checkout $DIR cannot be read. $BY"
  # The script runs from this plugin's own root, never from the checkout under review.
  rd_in "$FACT" python3 -I "$PLUGIN_ROOT/scripts/worktree-fact.py" of --exact --lead "$LEADID" --plan "$PLAN" --note "$NOTE" --path "$DIR" --format json
  rc=$? O=""
  case $rc in 124 | 142) ;; *) O=$(jo -r '.outcome // empty') ;; esac
  case $rc:$O in
    0:WORKTREE) REC=seat ;;
    0:MODULE) REC=module ;;
    124:* | 142:*) deny "the read of the lead's record of the checkout $DIR did not finish in time, so a merge cannot run there. $BY" ;;
    *:NO_FACT) deny "the lead recorded no worktree or module checkout of plan $PLAN at $DIR, so a merge cannot run there. $BY" ;;
    *:OTHER_SESSION) deny "the current record of $DIR for plan $PLAN was written by a session other than the lead that started this session, so a merge cannot run there. $BY" ;;
    *:STALE) deny "the lead's record of $DIR for plan $PLAN no longer matches the checkout there, so a merge cannot run there. $BY" ;;
    *:READ_FAILED) deny "a git read failed while the lead's record of $DIR was checked, so a merge cannot run there. $BY" ;;
    *) deny "the lead's record of $DIR for plan $PLAN could not be read (${O:-no outcome}, exit $rc), so a merge cannot run there. $BY" ;;
  esac
  CWD=$DIR
else
  grant
  same_note
  CWD=$(field .cwd)
fi
# Without a CWD line, from a spawn of an older plugin, the plain form runs where the session sits.
if [ -n "$BOUND" ]; then
  WD=${CWD:-$PWD}
  # One child resolves the folder and judges it, so no path text crosses a line boundary, and prints only the resolved folder.
  # The cd form's dir must already be its resolved path, because the shell's own cd reads .. as text.
  rd bash -c 'cd -P -- "$1" || exit 3; case $PWD$2 in *[[:cntrl:]]*) exit 4 ;; esac; [ "$PWD" = "$2" ] || case $PWD in "${2%/}"/*) ;; *) exit 5 ;; esac; [ -z "$3" ] || [ "$PWD" = "$3" ] || exit 6; printf %s "$PWD"' _ "$WD" "$BOUND" "$DIR"
  case $? in
    0) CWD=$(<"$OUT") ;;
    6) deny "the checkout $DIR $CANON" ;;
    3) deny "$WD does not exist or cannot be entered, so a merge cannot run there." ;;
    4) deny "$WD resolves to a path that holds a control character, so a merge cannot run there." ;;
    5)
      [ -z "$DIR" ] || deny "$DIR is outside $BOUND, the folder that the lead's worker-spawn.sh --merge call started this session in, so a merge cannot run there."
      deny "the working directory $WD is outside $BOUND, the folder that the lead's worker-spawn.sh --merge call started this session in, so a merge cannot run there. A merge in another checkout runs as cd '<checkout>' && $MERGE, with a checkout under that folder that the lead recorded for the plan."
      ;;
    124 | 142) deny "$WD could not be resolved in time." ;;
    *) deny "$WD could not be resolved." ;;
  esac
fi
[ -z "$CWD" ] || cd "$CWD" 2>/dev/null || deny "the working directory $CWD could not be entered."
rd git branch --show-current
case $? in
  0) ;;
  128)
    [ -n "$DIR" ] && deny "the lead's record names $DIR, which is no checkout, so the checked-out branch could not be read."
    deny "the working directory $CWD is no checkout, so the checked-out branch could not be read. On a several-repos note the merge runs as cd '<checkout>' && $MERGE, with a checkout that the lead recorded for the plan."
    ;;
  *) deny "the checked-out branch could not be read." ;;
esac
BRANCH=$(<"$OUT")
rd git symbolic-ref --short refs/remotes/origin/HEAD || deny "origin/HEAD could not be read, so the default branch is unknown."
REF=$(<"$OUT"); BASE=${REF#origin/}

# The review bot and the base line come from the default branch's CLAUDE.md, never the working tree copy, because the PR can edit that file.
# The bot stays there even when the plan note names the base, because a worker can write the note.
BOT="" CFGBASE=""
rd git show "$REF:CLAUDE.md"
case $? in
  0)
    BOT=$(grep -m1 '^MR review bot:' "$OUT"); BOT=${BOT#MR review bot:}; BOT=${BOT//[[:space:]]/}
    CFGBASE=$(grep -m1 '^Base branch:' "$OUT"); CFGBASE=${CFGBASE#Base branch:}; CFGBASE=${CFGBASE//[[:space:]]/}
    ;;
  128) ;;
  *) deny "CLAUDE.md of $REF could not be read in time." ;;
esac
# The expected base is the plan note's base_branch, which on the cd form binds only a recorded worktree of the note's repo, else the committed Base branch: line, else the default branch.
NOTEBASE="" OWN=1
if [ "$REC" = module ]; then OWN=0
elif [ "$REC" = seat ]; then
  NOTEREPO=$(note_key repo) || deny "the plan note $NOTE could not be read in time."
  rd bash -c 'g=$(git rev-parse --git-common-dir) && cd -P -- "$g" && pwd -P' || deny "the main checkout of $DIR could not be read in time."
  GC=$(<"$OUT"); MAINCO=${GC%/.git}
  { [ -n "$NOTEREPO" ] && [ "$MAINCO" != "$GC" ] && [ "${MAINCO##*/}" = "$NOTEREPO" ]; } || OWN=0
fi
[ "$HAVE_NOTE" = 0 ] || [ "$OWN" = 0 ] || NOTEBASE=$(note_key base_branch) || deny "the plan note $NOTE could not be read in time."
if [ -n "$NOTEBASE" ]; then BASE=$NOTEBASE; elif [ -n "$CFGBASE" ]; then BASE=$CFGBASE; fi

# $1 what was read, $2 value read, $3 value expected
same() { [ "$2" = "$3" ] || deny "$1 of $KIND #$NUM is '$2', expected '$3'."; }
unreadable() { deny "the host read for $KIND #$NUM $1 failed or timed out."; }

if [ "$KIND" = gh ]; then
  FIELDS=headRefName,headRefOid,baseRefName,isCrossRepository,statusCheckRollup
  [ -z "$BOT" ] || FIELDS=$FIELDS,commits
  rd gh pr view "$NUM" --json "$FIELDS" || unreadable "view"
  cp "$OUT" "$OUT.a"
  V=$(jo -r '[.headRefName, .headRefOid, .baseRefName, (.isCrossRepository | tostring)] | @tsv') || unreadable "view"
  IFS=$'\t' read -r H OID B X <<<"$V"
  same "the head branch" "$H" "$BRANCH"
  [[ $OID == "$SHA"* ]] || deny "the head commit of $KIND #$NUM is $OID, which does not start with the pinned $SHA."
  same "the base branch" "$B" "$BASE"
  same "isCrossRepository" "$X" false
  V=$(jo -r '[.statusCheckRollup[]? | (if (.conclusion // "") != "" then .conclusion else (.state // "PENDING") end) | select(. as $c | ["SUCCESS","NEUTRAL","SKIPPED"] | index($c) | not)] | first // empty') || unreadable "view"
  [ -z "$V" ] || deny "a check of $KIND #$NUM is $V, so it is not green."
  rd gh api graphql -F owner='{owner}' -F name='{repo}' -F number="$NUM" -f query='query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){pullRequest(number:$number){reviewThreads(first:100){pageInfo{hasNextPage}nodes{isResolved}}}}}' || unreadable "review threads"
  V=$(jo -r '.data.repository.pullRequest.reviewThreads | if .pageInfo.hasNextPage then "more than 100 review threads" elif any(.nodes[]; .isResolved != true) then "an unresolved review thread" else empty end') || unreadable "review threads"
  [ -z "$V" ] || deny "$KIND #$NUM has $V."
else
  rd glab mr view "$NUM" -F json || unreadable "view"
  V=$(jo -r '[.source_branch, .sha, .target_branch, (.source_project_id | tostring), (.target_project_id | tostring)] | @tsv') || unreadable "view"
  IFS=$'\t' read -r H OID B SRC PID <<<"$V"
  same "the source branch" "$H" "$BRANCH"
  [[ $OID == "$SHA"* ]] || deny "the head commit of $KIND #$NUM is $OID, which does not start with the pinned $SHA."
  same "the target branch" "$B" "$BASE"
  same "the source project" "$SRC" "$PID"
  rd glab api "projects/$PID/merge_requests/$NUM" || unreadable "merge status"
  V=$(jo -r '.detailed_merge_status // "unknown"') || unreadable "merge status"
  same "the detailed merge status" "$V" mergeable
  rd glab api --paginate "projects/$PID/merge_requests/$NUM/discussions?per_page=100" || unreadable "discussions"
  cp "$OUT" "$OUT.b"
  V=$(jo -s '[.[][]?.notes[]? | select(.resolvable == true and .resolved == false)] | length') || unreadable "discussions"
  [ "$V" = 0 ] || deny "$KIND #$NUM has an unresolved discussion."
fi

# The ship runner's landed-review rule, bound to the commits of the PR read at the pinned head.
# A login ending [bot] matches only a Bot account and a plain login only a User, case-insensitively with [bot] removed on both sides.
# A User's reviews do not count while that User's latest verdict is CHANGES_REQUESTED, nor on a read past one page, which cannot show the latest verdict.
# Prints landed, else mismatch with the line's account type and the type of a same-name review on a commit of the PR or receipt comment naming one, as the runner's MISMATCH reads them, else none.
REVIEWS_Q='query($owner:String!,$name:String!,$number:Int!,$endCursor:String){repository(owner:$owner,name:$name){pullRequest(number:$number){reviews(first:100,after:$endCursor){pageInfo{hasNextPage hasPreviousPage endCursor} nodes{databaseId state body commit{oid} author{login __typename} comments(first:100){nodes{replyTo{databaseId}}}}}}}}'
RECEIPT='<!-- codex-review-receipt:v1 -->'
COMPLETION='["<!-- codex-review-receipt:v1 -->"]'
PROOF='
def refused: ((.body // "") | .[0:1000] | gsub("\\s+"; " ") | test("^ ?copilot [^.]{0,40}(was unable to review|wasn.t able to review any files in) this pull request"; "i")) or ((.body // "") | contains("rate limited by coderabbit.ai"));
def prose: ascii_downcase | gsub("<!--[\\s\\S]*?-->"; "") | sub("<!--[\\s\\S]*$"; "") | split("\n") | map(select(test("\\|") | not)) | join("\n");
($bot | ascii_downcase) as $w | ($w | rtrimstr("[bot]")) as $name | (if ($w | endswith("[bot]")) then "Bot" else "User" end) as $type
| ([$a[0].headRefOid] + [$a[0].commits[]?.oid] | map(select(type == "string" and test("^[0-9a-fA-F]{7,64}$")) | ascii_downcase)) as $c
| def by(l): ((l // "") | ascii_downcase | rtrimstr("[bot]")) == $name;
  def hit: ((. // "") | ascii_downcase) as $h | ($h | length) >= 7 and any($c[]; . as $x | ($x | startswith($h)) or ($h | startswith($x)));
  def marked: ((.body // "") | contains($receipt)) and any((.body // "") | prose | scan("[0-9a-z]+") | select(test("^[0-9a-f]{7,40}$")); hit);
  def live: .state != "PENDING" and .state != "DISMISSED" and (.commit.oid | hit);
  [$r[] | .data.repository.pullRequest.reviews] as $pages | [$pages[].nodes[]?] as $nodes
| (($pages | length) > 1 or any($pages[]; .pageInfo.hasNextPage == true or .pageInfo.hasPreviousPage == true)
    or ([$nodes[] | select(by(.author.login) and .author.__typename == "User" and (.state == "APPROVED" or .state == "CHANGES_REQUESTED"))] | last | .state) == "CHANGES_REQUESTED") as $held
| (any($nodes[]; by(.author.login) and .author.__typename == $type and live
    and ((.author.__typename == "User" and $held) | not) and (refused | not)
    and (([.comments.nodes[]? | select(.replyTo == null)] | length) > 0
      or (.author.__typename == "User" and .state == "APPROVED")
      or (.author.__typename == "User" and ((.body // "") | gsub("[[:space:]]"; "") | length) > 0)
      or (.author.__typename == "Bot" and ((.body // "") as $t | any($completion[]; . as $m | $t | contains($m))))))
  or any(($b | add // [])[]; by(.user.login) and .user.type == $type and marked)) as $landed
| if $landed then "landed" else (first(($nodes[] | select(by(.author.login) and .author.__typename != $type and live) | .author.__typename),
    (($b | add // [])[] | select(by(.user.login) and .user.type != $type and marked) | .user.type)) | "mismatch \($type) \(tostring | gsub("[^A-Za-z]"; ""))") // "none" end'
if [ -n "$BOT" ]; then
  if [ "$KIND" = gh ]; then
    rd gh api graphql --paginate -F owner='{owner}' -F name='{repo}' -F number="$NUM" -f query="$REVIEWS_Q" || unreadable "reviews"
    cp "$OUT" "$OUT.r"
    rd gh api 'repos/{owner}/{repo}/issues/'"$NUM"'/comments?per_page=100' --paginate || unreadable "comments"
    V=$(jq -r -n --arg bot "$BOT" --arg receipt "$RECEIPT" --argjson completion "$COMPLETION" --slurpfile a "$OUT.a" --slurpfile r "$OUT.r" --slurpfile b "$OUT" "$PROOF" 2>/dev/null) || unreadable "review proof"
    case $V in
      landed) rc=0 ;;
      none) rc=1 ;;
      mismatch\ *)
        read -r _ WT OT <<<"$V"
        deny "no finished review or receipt comment from $BOT has landed on a commit of $KIND #$NUM, and CLAUDE.md asks for one. A ${OT:-other} account of that name has one on a commit of the PR, while the MR review bot line names a $WT account. A review bot line names an app account as the host spells it, on GitHub with the [bot] suffix."
        ;;
      *) unreadable "review proof" ;;
    esac
  else
    rd glab api --paginate "projects/$PID/merge_requests/$NUM/commits?per_page=100" || unreadable "commits"
    cp "$OUT" "$OUT.a"
    rd glab api "projects/$PID/merge_requests/$NUM/approvals" || unreadable "approvals"
    jq -e -n --arg bot "${BOT%\[bot\]}" --slurpfile c "$OUT.a" --slurpfile n "$OUT.b" --slurpfile p "$OUT" '
      def nb: (. // "") | sub("\\[bot\\]$"; "");
      ([$c[][]?.id]) as $ids
      | (($p[0].approved_by // []) | any(.[]; (.user.username | nb) == $bot))
        or ([$n[][]?.notes[]?] | any(.[]; (.system | not) and (.author.username | nb) == $bot and ((.body // "") as $t | $ids | any(.[]; . as $o | $t | contains($o[0:7])))))' >/dev/null 2>&1
    rc=$?
  fi
  case $rc in 0) ;; 1) deny "no finished review or receipt comment from $BOT has landed on a commit of $KIND #$NUM, and CLAUDE.md asks for one." ;; *) unreadable "review proof" ;; esac
fi

[ "$HAVE_NOTE" = 1 ] || deny "the worker's first prompt names no plan note, so no merge was authorized. To merge, run '$MERGE' yourself with ! in your own session."
exit 0
