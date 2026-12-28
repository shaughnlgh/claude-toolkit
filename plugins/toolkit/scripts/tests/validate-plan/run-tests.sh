#!/usr/bin/env bash
# Behavior tests for validate-plan.py. One line per case:
#   <fixture path relative to fixtures/> | <expected exit> | <expected output substring>
# A literal "-" substring means "no specific message asserted".
# Case 13 (nonexistent path) is invoked directly, not via a fixture file.
# A readback case asserts the sessions name that the validator's own parser reads.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
V="$HERE/../../validate-plan.py"
FX="$HERE/fixtures"
PASS=0; FAIL=0

run() { # $1 name, $2 path, $3 expected exit, $4 substring
  local out actual
  out="$(python3 -I "$V" "$2" 2>&1)"; actual=$?
  if [ "$actual" -eq "$3" ] && { [ "$4" = "-" ] || case "$out" in *"$4"*) true;; *) false;; esac; }; then
    printf '  PASS  %s\n' "$1"; PASS=$((PASS+1))
  else
    printf '  FAIL  %s (exit %s, wanted %s)\n        %s\n' "$1" "$actual" "$3" "$(printf '%s' "$out" | head -3)"
    FAIL=$((FAIL+1))
  fi
}

absent() { # $1 name, $2 path, $3 expected exit, $4 substring the output must not hold
  local out actual
  out="$(python3 -I "$V" "$2" 2>&1)"; actual=$?
  if [ "$actual" -eq "$3" ] && case "$out" in *"$4"*) false;; *) true;; esac; then
    printf '  PASS  %s\n' "$1"; PASS=$((PASS+1))
  else
    printf '  FAIL  %s (exit %s, wanted %s)\n        %s\n' "$1" "$actual" "$3" "$(printf '%s' "$out" | head -3)"
    FAIL=$((FAIL+1))
  fi
}

readback() { # $1 name, $2 path, $3 sessions entry index from 0, $4 expected name
  local out
  out="$(python3 -I - "$V" "$2" "$3" 2>&1 <<'PY'
import importlib.util, re, sys
spec = importlib.util.spec_from_file_location("validate_plan", sys.argv[1])
vp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(vp)
text = open(sys.argv[2], encoding="utf-8").read()
fm = vp.parse_frontmatter(re.match(r"^---\n(.*?)\n---\n", text, re.S).group(1).split("\n"))
print(fm["sessions"][int(sys.argv[3])].get("name", ""))
PY
)"
  if [ "$out" = "$4" ]; then
    printf '  PASS  %s\n' "$1"; PASS=$((PASS+1))
  else
    printf '  FAIL  %s (read %s, wanted %s)\n' "$1" "$out" "$4"; FAIL=$((FAIL+1))
  fi
}

run "01 valid normal plan (blank modules:/repos: present)" "$FX/2026-01-01-example-feature/plan - example-feature.md" 0 "OK:"
run "02a valid parent plan" "$FX/2026-01-02-example-parent/plan - example-parent.md" 0 "OK:"
run "02b valid child plan (slug differs from dir suffix)" "$FX/2026-01-02-example-parent/plan - example-child.md" 0 "OK:"
run "03 valid nested modules/repos/sessions" "$FX/2026-01-03-nested-feature/plan - nested-feature.md" 0 "OK:"
run "04 missing required frontmatter key" "$FX/2026-01-04-missing-key/plan - missing-key.md" 1 "missing required frontmatter key: status"
run "05 invalid slug" "$FX/2026-01-05-badslug/plan - Bad_Slug.md" 1 "must match"
run "06 filename/frontmatter mismatch" "$FX/2026-01-06-mismatch/plan - mismatch.md" 1 "does not match filename slug"
run "07 invalid status" "$FX/2026-01-07-badstatus/plan - badstatus.md" 1 "not a lifecycle value"
run "08 duplicate nonblank session id" "$FX/2026-01-08-dupsession/plan - dupsession.md" 1 "duplicate session id"
run "09 multiple blank session ids accepted" "$FX/2026-01-09-blankids/plan - blankids.md" 0 "OK:"
run "10 missing required heading" "$FX/2026-01-10-noheading/plan - noheading.md" 1 "missing required heading: ## Rollback Notes"
run "11 retired mr-description link" "$FX/2026-01-11-retired/plan - retired.md" 1 "retired mr-description artifact"
run "12 malformed/unsupported frontmatter" "$FX/2026-01-12-malformed/plan - malformed.md" 2 "block scalars are not supported"
run "13 nonexistent path" "$FX/does-not-exist/plan - nope.md" 2 "not an existing regular file"
run "14 unknown extra frontmatter keys accepted" "$FX/2026-01-14-extrakeys/plan - extrakeys.md" 0 "OK:"
run "15 unknown key with block scalar tolerated (MC worklogs)" "$FX/2026-01-15-worklogs/plan - worklogs.md" 0 "OK:"
run "16 missing modules key is a violation" "$FX/2026-01-16-nomodules/plan - nomodules.md" 1 "missing required frontmatter key: modules"
run "17 missing repos key is a violation" "$FX/2026-01-17-norepos/plan - norepos.md" 1 "missing required frontmatter key: repos"
run "18 headings only inside a code fence do not count" "$FX/2026-01-01-codefence/plan - codefence.md" 1 "missing required heading"
run "19 status as a list is rejected" "$FX/2026-01-01-statuslist/plan - statuslist.md" 1 "status: must be a single lifecycle value, not a list"
run "20 retired mr-description link with double space caught" "$FX/2026-01-01-mrdash/plan - mrdash.md" 1 "retired mr-description artifact"
run "21 distinct mr-description-notes artifact is allowed" "$FX/2026-01-01-mrnotes/plan - mrnotes.md" 0 "OK:"
run "22 headings in a fence with a LONGER closing fence do not count" "$FX/2026-01-01-longfence/plan - longfence.md" 1 "missing required heading"
run "23 headings after an UNCLOSED fence do not count" "$FX/2026-01-01-unclosedfence/plan - unclosedfence.md" 1 "missing required heading"
run "24 post-adoption plan with Plain Language Summary present" "$FX/2026-08-27-pls-present/plan - pls-present.md" 0 "OK:"
run "25 post-adoption plan missing only Plain Language Summary" "$FX/2026-08-27-pls-missing/plan - pls-missing.md" 1 "missing required heading: ## Plain Language Summary"
run "26 created == SINCE date is NOT grandfathered (boundary)" "$FX/2026-08-26-pls-boundary/plan - pls-boundary.md" 1 "missing required heading: ## Plain Language Summary"
run "27 created one day before SINCE date is grandfathered" "$FX/2026-08-25-pls-grandfathered/plan - pls-grandfathered.md" 0 "OK:"
run "28 blank created is NOT grandfathered" "$FX/2026-08-27-pls-unparseable-created/plan - pls-unparseable-created.md" 1 "missing required heading: ## Plain Language Summary"
run "29 Plain Language Summary only inside a fence (plus unfenced prose mention) does not count" "$FX/2026-08-27-pls-fenced/plan - pls-fenced.md" 1 "missing required heading: ## Plain Language Summary"
run "30 malformed non-blank created (sorts lexicographically low) is NOT grandfathered" "$FX/2026-08-27-pls-malformed-created/plan - pls-malformed-created.md" 1 "missing required heading: ## Plain Language Summary"
run "31 completed plan with a Remember: line" "$FX/2026-10-18-completed-remembered/plan - completed-remembered.md" 0 "OK:"
run "32 completed plan without a Remember: line" "$FX/2026-10-18-completed-unremembered/plan - completed-unremembered.md" 1 "status completed requires a Remember: line"
run "33 completed plan created before the Remember: line date is grandfathered" "$FX/2026-01-05-completed-grandfathered/plan - completed-grandfathered.md" 0 "OK:"
run "34 completed plan with a bare Remember: line (no bullet)" "$FX/2026-10-18-completed-bare/plan - completed-bare.md" 0 "OK:"
run "35 Remember: line only inside a fence does not count" "$FX/2026-10-18-completed-fenced/plan - completed-fenced.md" 1 "status completed requires a Remember: line"
run "36 Remember: line only under another heading does not count" "$FX/2026-10-18-completed-wrongsection/plan - completed-wrongsection.md" 1 "status completed requires a Remember: line"
run "37 all twelve run option keys with valid values" "$FX/2026-11-05-runopts-all/plan - runopts-all.md" 0 "OK:"
run "38 ceiling outside none, mr, merge is a violation" "$FX/2026-11-05-runopts-badceiling/plan - runopts-badceiling.md" 1 "ceiling: must be one of merge, mr, none"
run "39 haiku on a model key is a violation" "$FX/2026-11-05-runopts-haiku/plan - runopts-haiku.md" 1 "worker_model: haiku is not allowed on any role"
run "40 verifier_effort outside the set is a violation" "$FX/2026-11-05-runopts-badeffort/plan - runopts-badeffort.md" 1 "verifier_effort: must be blank or one of"
run "41 tag_merge: yes is a violation (true or false only)" "$FX/2026-11-05-runopts-tagyes/plan - runopts-tagyes.md" 1 "tag_merge: must be one of false, true"
run "42 all twelve run option keys bare read as absent and validate" "$FX/2026-11-05-runopts-bare/plan - runopts-bare.md" 0 "OK:"
run "43 a note with none of the run option keys validates" "$FX/2026-01-01-runopts-absent/plan - runopts-absent.md" 0 "OK:"
run "44 ticket: none (go without a ticket) validates" "$FX/2026-11-08-ticket-none/plan - ticket-none.md" 0 "OK:"
run "45 ticket: issue-12 (an issue number) validates" "$FX/2026-11-08-ticket-issue/plan - ticket-issue.md" 0 "OK:"
run "46 sessions entries with double-quoted name keys accepted" "$FX/2026-01-18-session-names/plan - session-names.md" 0 "OK:"
readback "47 a double-quoted session name with a space and a colon reads back unchanged" "$FX/2026-01-18-session-names/plan - session-names.md" 1 "PROJ-12 Fix checkout: totals"
run "48 session_model: inherit is a violation (a worker session never inherits)" "$FX/2026-11-18-runopts-session-inherit/plan - runopts-session-inherit.md" 1 "session_model: must be opus, sonnet, fable or a model id, never haiku or inherit"
run "49 session_model: haiku is a violation" "$FX/2026-11-18-runopts-session-haiku/plan - runopts-session-haiku.md" 1 "session_model: must be opus, sonnet, fable or a model id, never haiku or inherit"
run "50 session_effort: inherit is a violation" "$FX/2026-11-18-runopts-session-badeffort/plan - runopts-session-badeffort.md" 1 "session_effort: must be one of"
run "51 completed plan with only a Remember pass owed: line" "$FX/2026-10-18-completed-owed/plan - completed-owed.md" 1 "status completed requires a Remember: line"
run "52 completed plan with a Remember pass owed: line after an earlier Remember: line" "$FX/2026-10-18-completed-owed-after-remember/plan - completed-owed-after-remember.md" 1 "status completed requires a Remember: line"
run "53 direct route note in progress with no approved date" "$FX/2026-11-20-direct-route/plan - direct-route.md" 0 "OK:"
DR="$(mktemp -d)"; trap 'rm -rf "$DR"' EXIT; mkdir "$DR/2026-11-20-direct-route"
sed 's/^status: in-progress$/status: completed/' "$FX/2026-11-20-direct-route/plan - direct-route.md" > "$DR/2026-11-20-direct-route/plan - direct-route.md"
run "54 completed direct note whose only Remember: line is the user's skip" "$DR/2026-11-20-direct-route/plan - direct-route.md" 0 "OK:"
run "55 thread_mode: sometimes is a violation (manual or automatic only)" "$FX/2026-11-24-runopts-badthreadmode/plan - runopts-badthreadmode.md" 1 "thread_mode: must be one of automatic, manual"
run "56 draft_mr: maybe is a violation (true or false only)" "$FX/2026-12-01-runopts-baddraft/plan - runopts-baddraft.md" 1 "draft_mr: must be one of false, true"
run "57 base_branch with a .. segment is a violation" "$FX/2026-12-01-runopts-badbase/plan - runopts-badbase.md" 1 "base_branch: must match"
run "58 mr_reviewer with a leading hyphen is a violation" "$FX/2026-12-01-runopts-badreviewer/plan - runopts-badreviewer.md" 1 "mr_reviewer: must match"
run "99 review_comment with a leading hyphen is a violation" "$FX/2026-12-27-runopts-badcomment/plan - runopts-badcomment.md" 1 "review_comment: must match"
run "100 public_text: loose is a violation (strict only)" "$FX/2026-12-27-runopts-badpublictext/plan - runopts-badpublictext.md" 1 "public_text: must be one of strict, got 'loose'"
run "59 route: execute validates" "$FX/2026-12-05-route-execute/plan - route-execute.md" 0 "OK:"
run "60 a route outside execute, plan and the two old values is a violation" "$FX/2026-12-05-route-bad/plan - route-bad.md" 1 "route: must be one of execute, plan"
run "61 route: direct-drive (an old value) validates" "$FX/2026-12-05-route-old/plan - route-old.md" 0 "OK:"
run "62 approved_by outside user and lead-grant-<date> is a violation" "$FX/2026-12-05-approved-by-bad/plan - approved-by-bad.md" 1 "approved_by: must be user or lead-grant-<date>"
run "63 a brief with no brief note beside or in a sibling directory is a violation" "$FX/2026-12-05-brief-missing/plan - brief-missing.md" 1 "brief: no 'brief - <v>.md' beside the note or in a sibling directory"
run "64 a brief note in a sibling directory validates" "$FX/2026-12-05-brief-sibling/plan - brief-sibling.md" 0 "OK:"
run "66 route: plan validates" "$FX/2026-12-05-route-plan/plan - route-plan.md" 0 "OK:"
run "67 approved_by: lead-grant-<date> validates" "$FX/2026-12-05-approved-ok/plan - approved-ok.md" 0 "OK:"
run "69 a brief note beside the note validates" "$FX/2026-12-05-brief-beside/plan - brief-beside.md" 0 "OK:"
run "70 a finished summary with an open held finding is a violation" "$FX/2026-12-18-held/plan - held-finished.md" 1 "while 1 held findings are open: src/a.py: Null widget"
run "71 an adjudicating summary with an open held finding validates" "$FX/2026-12-18-held/plan - held-adjudicating.md" 0 "OK:"
run "72 a held finding settled by a later Finding for the PR: line validates" "$FX/2026-12-18-held/plan - held-for-the-pr.md" 0 "OK:"
run "73 a held line after its settle line reopens it under a finished summary" "$FX/2026-12-18-held/plan - held-reopened.md" 1 "while 1 held findings are open: src/a.py: Null widget"
run "74 a held finding settled by a bare Finding did not matter: line validates" "$FX/2026-12-18-held/plan - held-bare-did-not-matter.md" 0 "OK:"
run "75 a held finding settled by Finding intentional: with a reason validates" "$FX/2026-12-18-held/plan - held-intentional.md" 0 "OK:"
run "76 a held title holding a bracket keeps its whole key, so a settle of the shorter title leaves it open" "$FX/2026-12-18-held/plan - held-bracket-title.md" 1 "held findings are open: src/a.py: Widget [x] check"
run "77 a settle line whose reason holds a score bracket still closes its held key" "$FX/2026-12-18-held/plan - held-reason-bracket.md" 0 "OK:"

run "78 an empty Covers line is a violation" "$FX/2026-12-18-covers/plan - covers-empty.md" 1 "Covers line 'Covers:': empty Covers line"
run "79 a Covers line with a duplicate entry is a violation" "$FX/2026-12-18-covers/plan - covers-dup.md" 1 "duplicate entry 'src/'"
run "80 a Covers line with a glob is a violation" "$FX/2026-12-18-covers/plan - covers-glob.md" 1 "glob character in 'src/*.py'"
run "81 a Covers line with an absolute path is a violation" "$FX/2026-12-18-covers/plan - covers-absolute.md" 1 "absolute entry '/src/a.md'"
run "82 a Covers line with a parent segment is a violation" "$FX/2026-12-18-covers/plan - covers-parent.md" 1 "'.' or '..' segment in 'src/../a.md'"
run "83 Covers lines with file and directory entries validate" "$FX/2026-12-18-covers/plan - covers-valid.md" 0 "OK:"
run "84 a Covers line inside a fence is ignored" "$FX/2026-12-18-covers/plan - covers-fenced.md" 0 "OK:"
run "85 two Covers lines in one step are a violation" "$FX/2026-12-18-covers/plan - covers-two.md" 1 "two Covers lines in one step"
run "86 two held lines for one key and one settle line under a finished summary validate" "$FX/2026-12-18-held/plan - held-twice.md" 0 "OK:"
run "87 a finished summary with an unsettled important confirmed finding is a violation" "$FX/2026-12-20-confirmed/plan - confirmed-finished.md" 1 "while 1 confirmed findings are unsettled: src/a.py: Null widget"
run "88 a confirmed finding settled by a later Finding fixed: line validates" "$FX/2026-12-20-confirmed/plan - confirmed-fixed.md" 0 "OK:"
run "89 a confirmed finding settled by a later Finding for the PR: line validates" "$FX/2026-12-20-confirmed/plan - confirmed-for-the-pr.md" 0 "OK:"
run "90 a confirmed finding followed by its held line fails through the held check" "$FX/2026-12-20-confirmed/plan - confirmed-held.md" 1 "while 1 held findings are open: src/a.py: Null widget"
run "91 a nit-tagged confirmed finding under a finished summary validates" "$FX/2026-12-20-confirmed/plan - confirmed-nit.md" 0 "OK:"
run "92 an adjudicating summary with an unsettled confirmed finding validates" "$FX/2026-12-20-confirmed/plan - confirmed-adjudicating.md" 0 "OK:"
run "93 a note with a valid Run status block validates" "$FX/2026-12-20-status-block-valid/plan - status-block-valid.md" 0 "OK:"
absent "94 a valid Run status block prints no FINDING" "$FX/2026-12-20-status-block-valid/plan - status-block-valid.md" 0 "FINDING"
run "95 an edited Run status block prints a FINDING and exits 0" "$FX/2026-12-20-status-block-edited/plan - status-block-edited.md" 0 "FINDING: the Run status block differs from its stored hash"
run "96 a second Run status heading prints the second-heading FINDING and exits 0" "$FX/2026-12-20-status-block-twice/plan - status-block-twice.md" 0 "FINDING: a second ## Run status heading"
run "97 a Run status section with no markers prints the missing-marker FINDING and exits 0" "$FX/2026-12-20-status-block-unmarked/plan - status-block-unmarked.md" 0 "FINDING: the Run status block has no opening or hash marker"
absent "98 a fenced copy of the block hides its heading and markers, so no FINDING prints" "$FX/2026-12-20-status-block-fenced/plan - status-block-fenced.md" 0 "FINDING"
echo
echo "RESULT: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
