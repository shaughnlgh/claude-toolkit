#!/usr/bin/env bash
# Behavior tests for validate-brief.py. Hermetic: reads only the fixtures beside this file.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V="$HERE/../../validate-brief.py"
FX="$HERE/fixtures"
PASS=0; FAIL=0

ok() { printf '  PASS  %s\n' "$1"; PASS=$((PASS+1)); }
no() { printf '  FAIL  %s\n        %s\n' "$1" "$2"; FAIL=$((FAIL+1)); }

run() { # $1 name, $2 case dir, $3 expected exit, $4 output substring or -
  local out actual
  out="$(python3 -I "$V" "$FX/$2/brief - $2.md" 2>&1)"; actual=$?
  if [ "$actual" -eq "$3" ] && { [ "$4" = "-" ] || case "$out" in *"$4"*) true;; *) false;; esac; }; then
    ok "$1"
  else
    no "$1 (exit $actual, wanted $3)" "$(printf '%s' "$out" | head -3)"
  fi
}

run "01 no frontmatter passes" no-frontmatter 0 -
run "02 full valid desk note passes" valid-desk 0 -
run "03 desk note with a bad status fails" bad-status 1 "status:"
run "04 desk note whose brief does not match its name fails" name-mismatch 1 "brief:"
run "05 two Lead's notes headings fail" two-notes 1 "more than one"
run "06 parts out of order fail" out-of-order 1 "in that order"
run "07 bad direction fails" bad-direction 1 "direction"
run "08 grant without quoted words fails" grant-no-quote 1 "standing grant"
run "09 legacy type brief note with date, repo, plan, ticket and tags passes" legacy-brief 0 -
run "10 legacy type Story note with status To Do passes" legacy-story 0 -
run "11 a frontmatter block with no closing line fails" unclosed-frontmatter 1 "frontmatter:"
run "12 an Items bullet with four fields fails" items-four-fields 1 "Items bullet"
run "13 a standing grant with no 'for <items>' fails" grant-no-for 1 "standing grant"
run "14 a bullet and heading under a later ## section are not checked" section-end 0 -

out="$(python3 -I "$V" --text "$FX/text-fenced/brief - text-fenced.md" 2>&1)"
case "$out" in
  *"Words after the fence."*) case "$out" in *"### Items"*) no "15 --text ignores a fenced Lead's notes heading" "$out";; *) ok "15 --text ignores a fenced Lead's notes heading";; esac;;
  *) no "15 --text ignores a fenced Lead's notes heading" "$out";;
esac

out="$(python3 -I "$V" --desk "$FX/desk" 2>&1)"
if [ "$out" = "$FX/desk/open/brief - open-one.md" ]; then ok "16 --desk lists only the open desk note"; else no "16 --desk output" "$out"; fi

out="$(python3 -I "$V" --desk "$FX/desk-evicted" 2>/dev/null)"; err="$(python3 -I "$V" --desk "$FX/desk-evicted" 2>&1 >/dev/null)"
if [ "$out" = "$FX/desk-evicted/open/brief - open-one.md" ] && [ "$err" = "validate-brief.py: not downloaded, so the desk cannot read its status: $FX/desk-evicted/gone/.brief - gone-one.md.icloud" ]; then ok "21 --desk names a brief note that iCloud evicted to a placeholder"; else no "21 --desk evicted placeholder" "out: $out err: $err"; fi

out="$(python3 -I "$V" --text "$FX/text-lead-notes/brief - text-lead-notes.md" 2>&1)"
case "$out" in
  *"The user's words."*) case "$out" in *"Lead's notes"*|*"Items"*) no "17 --text stops above Lead's notes" "$out";; *) ok "17 --text stops above Lead's notes";; esac;;
  *) no "17 --text keeps the brief text" "$out";;
esac

out="$(python3 -I "$V" --text "$FX/text-lead-section/brief - text-lead-section.md" 2>&1)"
case "$out" in
  *"The user's words."*) case "$out" in *"lead's section"*|*"Old-style"*) no "18 --text stops above The lead's section" "$out";; *) ok "18 --text stops above The lead's section";; esac;;
  *) no "18 --text keeps the brief text" "$out";;
esac

python3 -I "$V" >/dev/null 2>&1; code=$?
if [ "$code" -eq 2 ]; then ok "19 no argument is a usage error"; else no "19 usage error" "exit $code"; fi

python3 -I "$V" "$FX/nonexistent/brief - nonexistent.md" >/dev/null 2>&1; code=$?
if [ "$code" -eq 2 ]; then ok "20 unreadable path is exit 2"; else no "20 unreadable path" "exit $code"; fi

printf '\nRESULT: %s passed, %s failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
