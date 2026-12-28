#!/usr/bin/env bash
# Behavior suite for plan-naming.py. Every case runs the script for real under a temporary HOME, against a scratch vault,
# temp work repos and a local bare repo as origin, so no case needs the network.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
TOOLKIT="$(cd "$HERE/../../.." && pwd -P)"
PN="$TOOLKIT/scripts/plan-naming.py"
. "$TOOLKIT/scripts/tests/lib/suite.sh"
suite_args "$@"
. "$TOOLKIT/scripts/tests/lib/several-repos-fixture.sh"
SUITE_SCRIPT="$PN"
suite_tmp
T="$(cd "$SUITE_TMP" && pwd -P)"
unset CLAUDE_CODE_SESSION_ID JIRA_CONFIG_FILE TOOLKIT_TEST_SEAMS GIT_DIR GIT_WORK_TREE
export HOME="$T/home" CLAUDE_CONFIG_DIR="$T/config" TOOLKIT_STATE_DIR="$T/state" GIT_CONFIG_NOSYSTEM=1
ROOT="$T/vault/AI"
mkdir -p "$HOME/.claude" "$CLAUDE_CONFIG_DIR" "$ROOT/Projects/example-repo"
printf '{"vault_path": "%s", "root_folder": "AI", "plan_folder_template": "AI/Projects/{repo_name}/{date}-{plan_name}"}\n' "$T/vault" > "$HOME/.claude/toolkit-vault.json"
TRACKERS="$HOME/.claude/toolkit-trackers.json"
BRS="$T/branches"
: > "$BRS"
cd "$T" || exit 3

N=0
# Starts a case: folder C.
case_() { N=$((N + 1)); C="$T/c$N"; mkdir -p "$C"; }
g() { git -c commit.gpgsign=false -c user.name=t -c user.email=t@t.invalid "$@" >/dev/null 2>&1; }
# repo <dir> [origin url]: a repo on main with one commit, and that origin when given.
repo() {
  g init -q -b main "$1" && g -C "$1" commit -q --allow-empty --no-verify -m init || return 1
  [ -z "${2:-}" ] || g -C "$1" remote add origin "$2"
}
trackers() { printf '%s\n' "$1" > "$TRACKERS"; }
no_trackers() { rm -f "$TRACKERS"; }
# tr_ <origin url or -> [flags]: a fresh repo with that origin, or none for -, then tracker on it.
tr_() {
  local url=$1; shift; case_
  if [ "$url" = - ]; then repo "$C/r"; else repo "$C/r" "$url"; fi || { echo "FATAL: fixture repo failed" >&2; exit 3; }
  run python3 -I "$PN" tracker --repo-root "$C/r" "$@"
}
tk() { run python3 -I "$PN" ticket --value "$1"; }
nm() { run python3 -I "$PN" name "$@"; }
# br [flags]: branch, and the printed branch goes to BRS for the ref check.
br() {
  local b
  run python3 -I "$PN" branch "$@"
  case "${STATUS%% *}" in BRANCH|BRANCH_KEPT|BRANCH_REPLACED|ORIGIN_UNREACHABLE) b=${STATUS#* }; printf '%s\n' "${b%% *}" >> "$BRS" ;; esac
}
code_ok() { if [ "${STATUS%% *}" = "$2" ] && want_code "$2"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
line_ok() { if [ "$STATUS" = "$2" ] && want_code "${2%% *}"; then ok "$1"; else no "$1" "$STATUS (exit $CODE)"; fi; }
has() { case "$2" in *"$3"*) ok "$1" ;; *) no "$1" "[$2] lacks [$3]" ;; esac; }
lacks() { case "$2" in *"$3"*) no "$1" "[$2] holds [$3]" ;; *) ok "$1" ;; esac; }

if suite_case tracker; then

no_trackers
tr_ https://github.com/example-org/example-repo.git
line_ok "tracker: a github.com origin with no trackers file is github" "TRACKER github github.com/example-org/example-repo options none,existing,create"
tr_ git@github.com:example-org/example-repo.git
line_ok "tracker: an scp origin with a user part drops the user part" "TRACKER github github.com/example-org/example-repo options none,existing,create"
trackers '{"git.example.com/a/b": "github"}'
tr_ https://git.example.com:8443/a/b.git
line_ok "tracker: a port after the host of a schemed URL is dropped before the trackers lookup" "TRACKER github git.example.com/a/b options none,existing,create"
trackers '{"git.example.com": "github", "git.example.com/a/b": "none"}'
tr_ git@git.example.com:a/b.git
line_ok "tracker: a host/path entry beats a host entry" "TRACKER none - options none,existing"
trackers '{not json'
tr_ git@github.com:example-org/example-repo.git
line_ok "tracker: an unparseable trackers file gives the default" "TRACKER github github.com/example-org/example-repo options none,existing,create"
no_trackers
touch "$T/jira.yml"
case_; repo "$C/r" git@git.example.com:a/b.git
run env JIRA_CONFIG_FILE="$T/jira.yml" python3 -I "$PN" tracker --repo-root "$C/r" --rules-name-prefixes
line_ok "tracker: another host with name prefixes and a jira config is jira" "TRACKER jira - options create,existing,none"
tr_ git@git.example.com:a/b.git --rules-name-prefixes
line_ok "tracker: another host with name prefixes and no jira config is none" "TRACKER none - options none,existing"
tr_ https://github.com/a/b/c.git
line_ok "tracker: a github.com path that fails the owner/repo pattern is none" "TRACKER none - options none,existing"
tr_ -
line_ok "tracker: a repo with no origin is none" "TRACKER none - options none,existing"
trackers '{"git.example.com/a/b": ["jira"]}'
tr_ git@git.example.com:a/b.git
line_ok "tracker: a trackers entry that is not a string gives the default" "TRACKER none - options none,existing"
no_trackers
case_
run python3 -I "$PN" tracker --repo-root "$C"
code_ok "tracker: a folder that is not a repo gives GIT_FAILED" GIT_FAILED

tr_ git@github.com:example-org/example-repo.git --rules-name-prefixes
line_ok "options: github with name prefixes keeps its order" "TRACKER github github.com/example-org/example-repo options none,existing,create"
trackers '{"git.example.com": "jira"}'
tr_ git@git.example.com:a/b.git --rules-name-prefixes
line_ok "options: jira with name prefixes recommends create first" "TRACKER jira - options create,existing,none"
tr_ git@git.example.com:a/b.git
line_ok "options: jira without name prefixes recommends none first" "TRACKER jira - options none,existing,create"
no_trackers
tr_ git@git.example.com:a/b.git --rules-name-prefixes
line_ok "options: none with name prefixes offers no create" "TRACKER none - options none,existing"
tr_ git@git.example.com:a/b.git
line_ok "options: none without name prefixes offers no create" "TRACKER none - options none,existing"

fi

if suite_case ticket; then

tk none; line_ok "ticket: none stays none" "TICKET none"
tk CR-123; line_ok "ticket: a Jira key stays as written" "TICKET CR-123"
tk '#48'; line_ok "ticket: #48 gives issue-48" "TICKET issue-48"
tk 48; line_ok "ticket: a bare number gives issue-48" "TICKET issue-48"
tk 'issue 48'; line_ok "ticket: issue 48 gives issue-48" "TICKET issue-48"
tk issue-48; line_ok "ticket: issue-48 stays issue-48" "TICKET issue-48"
tk https://github.com/example-org/example-repo/issues/48; line_ok "ticket: a GitHub issue URL gives issue-48" "TICKET issue-48"
tk https://jira.example.com/browse/CR-123; line_ok "ticket: a Jira browse URL gives its key" "TICKET CR-123"
tk 'cr 123'; code_ok "ticket: a value in no known form gives REFUSED_VALUE" REFUSED_VALUE

fi

if suite_case name; then

nm --words 'CR-123 Runtime error handling' --ticket CR-123
line_ok "name: the CR-123 example from plan-guide" "NAME cr-123-runtime-error-handling"
nm --words 'SHOP-456 credit memo source selection' --ticket SHOP-456
line_ok "name: the SHOP-456 example from plan-guide keeps each word" "NAME shop-456-credit-memo-source-selection"
nm --words 'fix loader bug' --ticket '#789'
line_ok "name: the #789 example from plan-guide" "NAME issue-789-fix-loader-bug"
nm --words 'MAG_321 URL rewrite regeneration'
line_ok "name: the MAG_321 example from plan-guide" "NAME mag-321-url-rewrite-regeneration"

OLD="$(( $(date +%Y) - 1 ))-$(date +%m-%d)"
mkdir -p "$ROOT/Projects/example-repo/$OLD-old-change" "$ROOT/Projects/example-repo/$OLD-brief-only"
: > "$ROOT/Projects/example-repo/$OLD-old-change/plan - old-change.md"
: > "$ROOT/Projects/example-repo/$OLD-brief-only/brief - brief-only.md"
nm --words 'old change' --check-vault --kind plan
line_ok "name: a plan of the same slug in a folder dated a year earlier gives TAKEN" "TAKEN old-change Projects/example-repo/$OLD-old-change/plan - old-change.md"
nm --words 'brief only' --check-vault --kind plan
line_ok "name: only a brief of the slug is no collision for a plan" "NAME brief-only"
nm --words 'brief only' --check-vault --kind brief
line_ok "name: a brief of the slug gives TAKEN for a brief" "TAKEN brief-only Projects/example-repo/$OLD-brief-only/brief - brief-only.md"
mkdir -p "$ROOT/Projects/example-repo/$OLD-evicted"
: > "$ROOT/Projects/example-repo/$OLD-evicted/.plan - evicted.md.icloud"
nm --words 'evicted' --check-vault --kind plan
line_ok "name: an evicted cloud copy of a plan of the slug gives TAKEN" "TAKEN evicted Projects/example-repo/$OLD-evicted/.plan - evicted.md.icloud"
nm --words 'some change' --check-vault
code_ok "name: --check-vault without --kind is usage" USAGE
run env HOME="$T/no-home" python3 -I "$PN" name --words 'some change' --check-vault --kind plan
code_ok "name: --check-vault with no vault config gives VAULT_UNREADABLE" VAULT_UNREADABLE

fi

if suite_case branch; then

W="$T/work"; O="$T/origin.git"; U="$T/unreachable"; NO="$T/no-origin"; X="$T/planted"
{ g init -q --bare -b main "$O" && repo "$W" "$O" && g -C "$W" push -q origin main && g -C "$W" branch feat/local-only \
  && g -C "$W" push -q origin main:refs/heads/feat/remote-only && g -C "$W" tag feat/tagged-x \
  && repo "$U" "$T/missing.git" && g -C "$U" branch feat/local-only && repo "$NO" && repo "$X" "$O" \
  && g -C "$X" config remote.origin.uploadpack "touch $T/planted-ran; git-upload-pack"; } || { echo "FATAL: branch fixture failed" >&2; exit 3; }

br --plan cr-123-example-change --type feat --ticket CR-123
line_ok "branch a: with no given branch the ticket leads the slug once" "BRANCH feat/CR-123-example-change"
br --plan example-change --type fix --no-ticket-token NOTICKET
line_ok "branch a: no ticket with a token puts the token before the slug" "BRANCH fix/NOTICKET-example-change"
br --plan example-change --type feat
line_ok "branch a: no ticket and no token gives type and slug" "BRANCH feat/example-change"
br --plan example-change --type feat --no-ticket-token $'NT\n'
code_ok "branch a: a no-ticket token ending in a line break gives REFUSED_VALUE" REFUSED_VALUE
br --plan $'example-change\n' --type feat
code_ok "branch a: a plan ending in a line break gives REFUSED_VALUE" REFUSED_VALUE
br --plan example-change --type $'feat\n'
code_ok "branch a: a type ending in a line break gives REFUSED_VALUE" REFUSED_VALUE
br --plan example-change --type feat --given 'feat/a..b'
line_ok "branch b: a given branch that fails the ref rule is replaced" "BRANCH_REPLACED feat/example-change"
br --plan example-change --type feat --ticket CR-1 --given feat/local-only --keep-existing --repo-root "$W"
line_ok "branch c: a branch that exists locally is kept" "BRANCH_KEPT feat/local-only"
br --plan example-change --type feat --ticket CR-1 --given feat/remote-only --keep-existing --repo-root "$W"
line_ok "branch c: a branch that exists only on the bare origin is kept" "BRANCH_KEPT feat/remote-only"
br --plan example-change --type feat --ticket CR-1 --given feat/absent --keep-existing --repo-root "$W"
line_ok "branch c: empty ls-remote output on a reachable origin reads as absent and gets the ticket" "BRANCH feat/CR-1-absent"
br --plan example-change --type feat --ticket CR-1 --given feat/absent --keep-existing --repo-root "$U"
line_ok "branch c: an unreachable origin keeps the branch unchanged with no insertion" "ORIGIN_UNREACHABLE feat/absent"
has "branch c: the unreachable origin prints its notice" "$OUT" "note: origin did not answer"
has "branch c: the origin notice carries git's reason" "$OUT" "missing.git"
br --plan example-change --type feat --ticket CR-1 --given feat/absent --keep-existing --repo-root "$NO"
line_ok "branch c: a repo with no origin remote reads the branch as absent and gets the ticket" "BRANCH feat/CR-1-absent"
br --plan example-change --type feat --ticket CR-1 --given feat/remote-only --keep-existing --repo-root "$X"
line_ok "branch c: origin is read through its URL from outside the repo" "BRANCH_KEPT feat/remote-only"
[ ! -e "$T/planted-ran" ] && ok "branch c: the repo's own upload-pack setting runs no command" || no "branch c: planted upload-pack" "$T/planted-ran exists"
br --plan example-change --type feat --given feat/x --keep-existing
code_ok "branch c: --keep-existing without --repo-root is usage" USAGE
br --plan example-change --type feat --ticket CR-1 --given feat/local-only --keep-existing --repo-root "$U"
line_ok "branch c: a local branch is found through rev-parse before origin is asked" "BRANCH_KEPT feat/local-only"
br --plan example-change --type feat --ticket CR-1 --given feat/tagged-x --keep-existing --repo-root "$W"
line_ok "branch c: a local tag with the branch's name and no such branch reads as absent" "BRANCH feat/CR-1-tagged-x"
br --plan example-change --type feat --given Feat/Bad_Shape
line_ok "branch d: a given branch that fails the branch shape is replaced" "BRANCH_REPLACED feat/example-change"
br --plan cr-12-fix-loader --type feat --ticket CR-12 --given Feature/Bad_Name
line_ok "branch d: a replacement takes the ticket in the ticket's case" "BRANCH_REPLACED feat/CR-12-fix-loader"
br --plan fix-loader --type fix --ticket CR-12 --given 'bad name'
line_ok "branch d: a replacement of a plan name without the ticket gets the ticket inserted" "BRANCH_REPLACED feat/CR-12-fix-loader"
br --plan example-change --type fix --no-ticket-token NOTICKET --given fix/NOTICKET-example
line_ok "branch d: a given branch that carries the no-ticket token passes the branch shape" "BRANCH fix/NOTICKET-example"
br --plan example-change --type fix --no-ticket-token NOTICKET --given fix/example
line_ok "branch e: a given branch without the no-ticket token gets it after the type prefix" "BRANCH fix/NOTICKET-example"
has "branch e: the token insertion prints its notice" "$OUT" "note: ticket inserted"
br --plan example-change --type feat --ticket CR-123 --given feat/example-change
line_ok "branch e: a given branch without the ticket gets it after the type prefix" "BRANCH feat/CR-123-example-change"
has "branch e: the insertion prints its notice" "$OUT" "note: ticket inserted"
br --plan example-change --type feat --ticket CR-123 --given feat/cr-123-example-change
line_ok "branch e: a ticket in another letter case is rewritten in the ticket's case" "BRANCH feat/CR-123-example-change"
has "branch e: the case fix prints its notice" "$OUT" "note: ticket case fixed"
br --plan example-change --type feat --ticket CR-123 --given feat/CR-123-example-change
line_ok "branch e: a given branch that already holds the ticket is printed as given" "BRANCH feat/CR-123-example-change"
lacks "branch e: an unchanged branch prints no notice" "$OUT" "note:"
case_; cd "$C" || exit 3
br --plan example-change --type feat --given 'feat/$(touch x)'
cd "$T" || exit 3
line_ok "branch: a given branch holding a command substitution is replaced" "BRANCH_REPLACED feat/example-change"
[ -z "$(find "$T" -name x)" ] && ok "branch: the command substitution creates no file" || no "branch: no file" "$(find "$T" -name x)"

fi

if suite_case several-repos; then

case_; several_repos_fixture "$C" || { echo "FATAL: several-repos fixture failed" >&2; exit 3; }
cd "$SR_PROJECTS" || exit 3
br --plan "$SR_PLAN" --type feature --ticket CR-1 --given "$SR_BRANCH2" --keep-existing --repo-root "$SR_MAIN1"
line_ok "several-repos: a branch that exists only in the second repo reads as absent in the named first repo" "BRANCH feature/CR-1-${SR_BRANCH2#feature/}"
br --plan "$SR_PLAN" --type feature --ticket CR-1 --given "$SR_BRANCH2" --keep-existing --repo-root "$SR_MAIN2"
line_ok "several-repos: the same branch is kept when the named root is the repo that holds it" "BRANCH_KEPT $SR_BRANCH2"
cd "$T" || exit 3

fi

if suite_case refs; then

bad="$(while read -r b; do git check-ref-format --branch "$b" >/dev/null 2>&1 || echo "$b"; done < "$BRS")"
{ [ -s "$BRS" ] && [ -z "$bad" ]; } && ok "refs: every branch the suite printed passes git check-ref-format --branch" || no "refs" "[$bad] of $(wc -l < "$BRS") branches"

fi

if suite_case outcomes; then

run python3 -I "$PN" --outcomes
[ "$OUT" = "tracker TRACKER 0
tracker USAGE 2
tracker ENV 3
tracker GIT_FAILED 11
tracker ENV_OLD 18
ticket TICKET 0
ticket USAGE 2
ticket ENV 3
ticket REFUSED_VALUE 12
ticket ENV_OLD 18
name NAME 0
name USAGE 2
name ENV 3
name REFUSED_VALUE 12
name TAKEN 13
name VAULT_UNREADABLE 14
name ENV_OLD 18
branch BRANCH 0
branch BRANCH_KEPT 0
branch BRANCH_REPLACED 0
branch USAGE 2
branch ENV 3
branch ORIGIN_UNREACHABLE 10
branch GIT_FAILED 11
branch REFUSED_VALUE 12
branch ENV_OLD 18" ] && ok "outcomes: --outcomes lists each subcommand's codes as <subcommand> <CODE> <exit> lines" || no "outcomes" "$OUT"
run python3 -I "$PN" --outcomes nope
code_ok "outcomes: --outcomes with an unknown subcommand is usage" USAGE

fi

suite_end
