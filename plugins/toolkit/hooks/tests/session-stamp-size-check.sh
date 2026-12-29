#!/usr/bin/env bash
# Bounds the CPU time of block-dangerous-commands.sh on long commands that load the session id check, and its time budget, which JSON fixtures cannot express.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters.

SZ_HOOK="$ROOT/block-dangerous-commands.sh"
SZ_LONG="too long for the session id check"
SZ_SET="may not set or clear CLAUDE_CODE_SESSION_ID"

_sz_pass() { printf '  PASS  session-stamp-size :: %s\n' "$1"; PASS=$((PASS+1)); }
_sz_fail() { printf '  FAIL  session-stamp-size :: %s\n' "$1"; FAIL=$((FAIL+1)); FAILED_NAMES+=("session-stamp-size::$1"); }

# Runs the hook on command $4 and passes when it exits $2 with output holding $3 within 5 seconds of CPU time, user plus system of the call and every process it waited for, under name $1.
# CPU time leaves out the time spent waiting for a core, and the test holds the watchdog's timer in every case but the time-budget case, which sets SZ_TIMER=real, so for up to 120 s only the check's own result decides. Bash 5 prints times with the locale's decimal mark.
_sz_case() {
  local name=$1 want=$2 text=$3 rc took out p path="$SZ_DIR/hold:$PATH"
  [ "${SZ_TIMER:-}" = real ] && path=$PATH
  printf '%s' "$4" > "$SZ_DIR/cmd"
  took=$( (jq -cn --rawfile c "$SZ_DIR/cmd" '{tool_input:{command:$c}}' | PATH=$path bash "$SZ_HOOK" > "$SZ_DIR/out" 2>&1; echo $? > "$SZ_DIR/rc"; times) \
    | python3 -I -c 'import re,sys; print(int(1000 * sum(int(m) * 60 + float(s) for m, s in re.findall(r"(\d+)m([\d.]+)s", sys.stdin.read().replace(",", ".")))))')
  while read -r p; do case $(ps -p "$p" -o command= 2>/dev/null) in *"$SZ_DIR/hold/sleep"*) kill "$p" 2>/dev/null ;; esac; done < "$SZ_DIR/held"
  : > "$SZ_DIR/held"
  rc=$(cat "$SZ_DIR/rc"); out=$(cat "$SZ_DIR/out")
  if [ "$rc" = "$want" ] && [[ $out == *"$text"* ]] && [ "${took:-99999}" -le 5000 ]; then _sz_pass "$name"; else _sz_fail "$name (exit $rc, want $want, $took ms, output ${out:0:120})"; fi
}

# Prints $1 copies of $2. A caller adds back a trailing newline, which command substitution drops.
_sz_rep() { local s="" i; for ((i = 0; i < $1; i++)); do s+=$2; done; printf '%s' "$s"; }

run_session_stamp_size_checks() {
  local pad line lines body para i
  SZ_DIR=$(mktemp -d) || { _sz_fail "mktemp -d failed"; return; }
  # The hook's watchdog finds this sleep first on PATH. It records its PID for _sz_case to stop, holds the timer for up to 120 s and ends when the watchdog is gone.
  mkdir -p "$SZ_DIR/hold" && : > "$SZ_DIR/held" || { _sz_fail "timer stub setup failed"; return; }
  printf '#!/bin/sh\necho $$ >> '"'%s'"'\ni=0\nwhile [ "$i" -lt 120 ] && kill -0 "$PPID" 2>/dev/null\ndo\n  '"'%s'"' 1\n  i=$((i+1))\ndone\n' \
    "$SZ_DIR/held" "$(command -v sleep)" > "$SZ_DIR/hold/sleep" && chmod +x "$SZ_DIR/hold/sleep" || { _sz_fail "timer stub setup failed"; return; }
  pad=$(_sz_rep 20000 "true;")
  _sz_case "a 100 KB padded command that sets the session id is denied as too long within 5 seconds of CPU time" 2 "$SZ_LONG" "${pad}CLAUDE_CODE_SESSION_ID=abc echo hi"
  _sz_case "a long command that names neither word but globs beside a scripts/ path is denied as too long with only the size bounds as the reason" 2 \
    "$SZ_LONG, which reads up to 256 KB in all" "ls scripts/*.py && echo $(_sz_rep 5000 a)"
  line="echo$(_sz_rep 579 ' "$(a)"')"$'\n'
  _sz_case "a command just inside the size bounds that sets the session id is denied as setting it within 5 seconds of CPU time" 2 "$SZ_SET" "${line}CLAUDE_CODE_SESSION_ID=abc echo hi"
  _sz_case "a command over 4 KB outside here-document bodies that sets the session id is denied as too long" 2 "$SZ_LONG" "${line}CLAUDE_CODE_SESSION_ID=abc echo hi xxxx"
  pad="CLAUDE_CODE_SESSION_ID=abc echo "
  pad+=$(_sz_rep $((4096 - ${#pad})) x)
  _sz_case "a 4096-byte line that sets the session id is denied as setting it" 2 "$SZ_SET" "$pad"
  _sz_case "a 4097-byte line that sets the session id is denied as too long" 2 "$SZ_LONG" "${pad}x"
  body=$(_sz_rep 9000 "short line of a here-document body"$'\n')$'\n'
  _sz_case "a command over 256 KB in all that sets the session id is denied as too long" 2 "$SZ_LONG" "cat <<'EOF'"$'\n'"${body}EOF"$'\n'"CLAUDE_CODE_SESSION_ID=abc echo hi"
  body=$(_sz_rep 12000 '$(a) $(b) $(c) $(d)'$'\n')$'\n'
  SZ_TIMER=real _sz_case "a here-document body padded with command substitutions inside the size bounds is denied as too long when the time budget runs out, within 5 seconds of CPU time" 2 \
    "$SZ_LONG" "cat <<EOF"$'\n'"${body}EOF"$'\n'"echo CLAUDE_CODE_SESSION_ID"
  para="See read-back.py. $(_sz_rep 300 'one paragraph of a commit body. ')"
  _sz_case "a commit message with a paragraph over 4 KB that names read-back.py is denied with the advice to pass the message by a file" 2 \
    "pass a long commit message or PR body by a file" "git commit -m \"\$(cat <<'EOF'"$'\n'"Subject"$'\n\n'"${para}"$'\n'"EOF"$'\n'")\""
  lines=""
  for ((i = 0; i < 700; i++)); do lines+='for f in a b; do IFS=$'"'"'\n'"'"' read -r x y <<< "$f"; echo "$x"; done'$'\n'; done
  _sz_case "a 50 KB script whose only \$' strings hold a newline escape is allowed" 0 "" "$lines"
  rm -rf "$SZ_DIR"
}
