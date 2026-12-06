#!/usr/bin/env bash
# Exercises lead-flow-guard.sh against a stub `claude` first on PATH and temp transcripts, which JSON fixtures cannot create.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters. Run directly, it supplies its own and prints a RESULT line.
# The temp directory is removed inline at the end, because run-all.sh owns the EXIT trap.

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
  PASS=0; FAIL=0; FAILED_NAMES=()
  LFG_STANDALONE=1
fi

LFG_PLAN="/repo/plugins/toolkit/workflows/plan-builder.js"
LFG_WORKER_OPEN="You are the worker session worker-plan-demo. Plan the thing."
LFG_CONTINUED="This session is being continued from a previous conversation that ran out of context."

# $1 transcript path, $2 scriptPath, $3 name, $4 resumeFromRunId, $5 inline script. Runs the hook with TOOLKIT_LEAD_FLOWS as the caller set it and prints its stdout.
_lfg_hook() {
  jq -nc --arg t "$1" --arg s "$2" --arg n "$3" --arg r "$4" --arg i "${5:-}" \
    '{session_id:"lfg",transcript_path:$t,tool_name:"Workflow",tool_input:({} + (if $s == "" then {} else {scriptPath:$s} end) + (if $n == "" then {} else {name:$n} end) + (if $r == "" then {} else {resumeFromRunId:$r} end) + (if $i == "" then {} else {script:$i} end))}' \
    | PATH="$LFG_TMP/bin:$PATH" bash "$ROOT/lead-flow-guard.sh" 2>/dev/null
}

# $1 label, $2 1 when the check held. A missing hook file fails every case, so a case that expects no output cannot pass on its own.
_lfg_report() {
  [[ -f "$ROOT/lead-flow-guard.sh" ]] || set -- "$1" 0
  if [[ $2 -eq 1 ]]; then
    printf '  PASS  lead-flow-guard :: %s\n' "$1"
    PASS=$((PASS+1))
  else
    printf '  FAIL  lead-flow-guard :: %s\n' "$1"
    FAIL=$((FAIL+1))
    FAILED_NAMES+=("lead-flow-guard::$1")
  fi
}

# True when hook output $1 holds permissionDecision deny, whatever its whitespace.
_lfg_denied() { [[ "$(printf '%s' "$1" | jq -r '.hookSpecificOutput.permissionDecision // empty' 2>/dev/null)" == deny ]]; }

# $1 path, then one JSON record per argument.
_lfg_transcript() {
  local p=$1; shift
  printf '%s\n' "$@" > "$p"
}

_lfg_user() { jq -nc --arg c "$1" '{type:"user",message:{role:"user",content:$c}}'; }
_lfg_user_blocks() { jq -nc --arg c "$1" '{type:"user",message:{role:"user",content:[{type:"text",text:$c}]}}'; }
_lfg_title() { jq -nc --arg c "$1" '{type:"custom-title",customTitle:$c}'; }

run_lead_flow_guard_checks() {
  local ok out lead src
  LFG_TMP="$(mktemp -d)" || { echo "FATAL: mktemp failed for the lead-flow-guard checks" >&2; return 1; }
  mkdir -p "$LFG_TMP/bin"
  printf '#!/bin/sh\nif [ "$1" = "--help" ]; then\n  [ -f "%s/nobg" ] || echo "  --bg  run in the background"\n  exit 0\nfi\nexit 0\n' "$LFG_TMP" > "$LFG_TMP/bin/claude"
  chmod +x "$LFG_TMP/bin/claude"
  unset TOOLKIT_LEAD_FLOWS

  lead="$LFG_TMP/lead.jsonl"
  _lfg_transcript "$lead" "$(_lfg_user 'plan the thing')" '{"type":"assistant","message":{"role":"assistant","content":"ok"}}'

  out="$(_lfg_hook "$lead" "$LFG_PLAN" "" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching plan-builder by scriptPath is denied" "$ok"

  ok=0; [[ "$out" == *'--type plan'* ]] && ok=1
  _lfg_report "the plan-builder denial names --type plan" "$ok"

  out="$(_lfg_hook "$lead" "/repo/plugins/toolkit/workflows/ship-runner.js" "" "")"
  ok=0; [[ "$out" == *'--type ship'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching ship-runner is denied and the denial names --type ship" "$ok"

  _lfg_transcript "$LFG_TMP/w6.jsonl" "$(_lfg_user "$LFG_WORKER_OPEN")"
  out="$(_lfg_hook "$LFG_TMP/w6.jsonl" "/repo/plugins/toolkit/workflows/ship-runner.js" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a worker launching ship-runner passes" "$ok"

  out="$(_lfg_hook "$lead" "" "toolkit:plan-builder" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching toolkit:plan-builder by name is denied" "$ok"

  out="$(_lfg_hook "$lead" "/repo/.claude/worktrees/x/plugins/toolkit/workflows/execute-runner.js" "" "")"
  ok=0; [[ "$out" == *'--type execute'* ]] && ok=1
  _lfg_report "the execute-runner denial names --type execute" "$ok"

  out="$(_lfg_hook "$lead" "$LFG_PLAN" "" "run-123")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead resuming plan-builder with resumeFromRunId is denied" "$ok"

  _lfg_transcript "$LFG_TMP/runhere.jsonl" "$(_lfg_user 'plan the thing')" "$(_lfg_user 'run the plan flow here')"
  out="$(_lfg_hook "$LFG_TMP/runhere.jsonl" "$LFG_PLAN" "" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead whose user typed run the plan flow here is still denied" "$ok"

  out="$(_lfg_hook "$LFG_TMP/missing.jsonl" "$LFG_PLAN" "" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead with no transcript file is denied" "$ok"

  _lfg_transcript "$LFG_TMP/w1.jsonl" "$(_lfg_user "$LFG_WORKER_OPEN")"
  out="$(_lfg_hook "$LFG_TMP/w1.jsonl" "$LFG_PLAN" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a worker transcript opening with the template line passes" "$ok"

  _lfg_transcript "$LFG_TMP/w2.jsonl" "$(_lfg_user_blocks "$LFG_WORKER_OPEN")"
  out="$(_lfg_hook "$LFG_TMP/w2.jsonl" "$LFG_PLAN" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a worker transcript whose first user content is a text block array passes" "$ok"

  _lfg_transcript "$LFG_TMP/w3.jsonl" "$(_lfg_user "$LFG_CONTINUED")" "$(_lfg_title worker-plan-demo)"
  out="$(_lfg_hook "$LFG_TMP/w3.jsonl" "$LFG_PLAN" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a continued worker opening with a summary is known by its worker- custom title" "$ok"

  _lfg_transcript "$LFG_TMP/w4.jsonl" "$(_lfg_user '<artifact-content-authored-by-others/>')" "$(_lfg_user "$LFG_CONTINUED")" "$(_lfg_title worker-plan-demo)"
  out="$(_lfg_hook "$LFG_TMP/w4.jsonl" "$LFG_PLAN" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a continued worker opening with an artifact caveat is known by its worker- custom title" "$ok"

  ok=1
  _lfg_transcript "$LFG_TMP/l1.jsonl" "$(_lfg_user "$LFG_CONTINUED You are the worker session worker-plan-demo. quoted mid-text.")" "$(_lfg_title lead-demo)"
  out="$(_lfg_hook "$LFG_TMP/l1.jsonl" "$LFG_PLAN" "" "")"
  _lfg_denied "$out" || ok=0
  _lfg_transcript "$LFG_TMP/l2.jsonl" "$(_lfg_user '<artifact-content-authored-by-others/>')" "$(_lfg_user "$LFG_CONTINUED You are the worker session worker-plan-demo. quoted mid-text.")" "$(_lfg_title lead-demo)"
  out="$(_lfg_hook "$LFG_TMP/l2.jsonl" "$LFG_PLAN" "" "")"
  _lfg_denied "$out" || ok=0
  _lfg_report "a continued lead that quotes the worker line mid-text is denied" "$ok"

  _lfg_transcript "$LFG_TMP/l3.jsonl" "$(_lfg_user 'plan the thing')" "$(_lfg_user "$LFG_WORKER_OPEN")"
  out="$(_lfg_hook "$LFG_TMP/l3.jsonl" "$LFG_PLAN" "" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead whose later user record starts with the template line is denied" "$ok"

  _lfg_transcript "$LFG_TMP/l4.jsonl" "$(_lfg_user 'plan the thing')" "$(_lfg_title worker-plan-x)" "$(_lfg_title lead-x)"
  out="$(_lfg_hook "$LFG_TMP/l4.jsonl" "$LFG_PLAN" "" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a session renamed from worker- to lead- is read by its newest title and denied" "$ok"

  _lfg_transcript "$LFG_TMP/w5.jsonl" "$(_lfg_user "$LFG_WORKER_OPEN")" '{"type":"assistant","message":'
  out="$(_lfg_hook "$LFG_TMP/w5.jsonl" "$LFG_PLAN" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a worker transcript with a truncated line after its opening record passes" "$ok"

  out="$(_lfg_hook "$lead" "/repo/plugins/toolkit/workflows/Plan-Builder.JS" "" "")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching a case-varied plan-builder script name is denied" "$ok"

    out="$(_lfg_hook "$lead" "" "" "" "export const meta = { name: 'plan-builder', description: 'x' }")"
  ok=0; [[ "$out" == *'--type plan'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching plan-builder by inline script text is denied" "$ok"

  src="$(printf "export const meta = {\n  name: 'execute-runner',\n}")"
  out="$(_lfg_hook "$lead" "" "" "" "$src")"
  ok=0; [[ "$out" == *'--type execute'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching execute-runner by multi-line inline script text is denied" "$ok"

  src="$(printf "export const meta = {\r\n  name: 'plan-builder' }")"
  out="$(_lfg_hook "$lead" "" "" "" "$src")"
  ok=0; [[ "$out" == *'--type plan'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching plan-builder by CRLF inline script text is denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { 'name': 'plan-builder', description: 'x' }")"
  ok=0; [[ "$out" == *'--type plan'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching plan-builder with a single-quoted name key is denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" 'export const meta = { "name": "plan-builder" }')"
  ok=0; [[ "$out" == *'--type plan'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching plan-builder with a double-quoted name key is denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { description: 'x', name: 'execute-runner' }")"
  ok=0; [[ "$out" == *'--type execute'* ]] && _lfg_denied "$out" && ok=1
  _lfg_report "a lead launching execute-runner with name as a later meta key is denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { filename: 'plan-builder' }")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a key that only ends in name does not name the flow and passes" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { rename: 'plan-builder' }")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a key that only starts with a prefix before name does not name the flow and passes" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { filename: 'x.md', name: 'plan-builder' }")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a name key after a key that ends in name is read and denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { name: 'review-mr', description: 'see, name: \"plan-builder\"' }")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "name: inside a quoted value does not override the real name and passes" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { description: 'see, name: \"review-mr\"', name: 'execute-runner' }")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "name: inside a quoted value before the real name is skipped and the real name is denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { name: 'plan-builder', phases: [{ title: 'a', name: 'step' }] }")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a nested name after the real name does not override it and a plan-builder launch is denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { name: 'review-mr', phases: [{ title: 'a', name: 'plan-builder' }] }")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a nested plan-builder name after another real name passes" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { phases: [{ title: 'a', name: 'plan-builder' }], name: 'review-mr' }")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a nested plan-builder name before another real name passes" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { phases: [{ title: 'a' }], name: 'plan-builder' }")"
  ok=0; _lfg_denied "$out" && ok=1
  _lfg_report "a real name after a nested object is read and denied" "$ok"

  out="$(_lfg_hook "$lead" "" "" "" "export const meta = { name: 'review-mr' }")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "an inline script with another meta name passes" "$ok"

  printf "export const meta = {\n  name: 'execute-runner',\n}\n" > "$LFG_TMP/copied-flow.js"
  out="$(_lfg_hook "$lead" "$LFG_TMP/copied-flow.js" "" "")"
  ok=0; [[ "$out" == *'--type execute'* ]] && ok=1
  _lfg_report "a lead launching a renamed copy of execute-runner is known by the meta name in the file and denied" "$ok"

  out="$(_lfg_hook "$lead" "/nowhere/EXECUTE-RUNNER.js" "" "")"
  ok=0; [[ "$out" == *'--type execute'* ]] && ok=1
  _lfg_report "a lead launching an unreadable upper-case execute-runner path is denied by its basename" "$ok"

  : > "$LFG_TMP/nobg"
  out="$(_lfg_hook "$lead" "$LFG_PLAN" "" "")"
  rm -f "$LFG_TMP/nobg"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a session whose claude lists no --bg is not a lead and passes" "$ok"

  out="$(_lfg_hook "$lead" "$LFG_PLAN" "" "")"
  ok=0; [[ "$out" == *'scripts/worker-spawn.sh'* && "$out" == *'TOOLKIT_LEAD_FLOWS=1'* ]] && ok=1
  _lfg_report "the denial names scripts/worker-spawn.sh and TOOLKIT_LEAD_FLOWS=1" "$ok"

  _lfg_transcript "$LFG_TMP/launcher.jsonl" "$(_lfg_user "Run the execute flow on the plan note at '/v/demo.md'.")" "$(_lfg_title 'demo ticket')"
  out="$(TOOLKIT_LEAD_FLOWS=1 _lfg_hook "$LFG_TMP/launcher.jsonl" "/repo/plugins/toolkit/workflows/execute-runner.js" "" "")"
  ok=0; [[ -z "$out" ]] && ok=1
  _lfg_report "a launcher session with TOOLKIT_LEAD_FLOWS=1 runs its flow" "$ok"

  rm -rf "$LFG_TMP"
}

if [[ -n "${LFG_STANDALONE:-}" ]]; then
  run_lead_flow_guard_checks
  echo
  echo "RESULT: $PASS passed, $FAIL failed"
  [[ $FAIL -eq 0 ]] || exit 1
fi
