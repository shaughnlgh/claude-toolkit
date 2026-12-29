#!/usr/bin/env bash
# Functional battery: exercises the plugin's live behavior through headless,
# HERMETIC claude sessions and asserts on the strongest available evidence.
# Complements verify.sh (mechanical wiring) — see VERIFY.md for what each layer
# proves and what stays manual.
#
#   bash functional-test.sh self-test      # harness self-tests, NO Claude calls
#   bash functional-test.sh rules          # rules + doctrine reach a session (1 call, low cost)
#   bash functional-test.sh skills         # each skill's contract facts load (14 calls, medium)
#   bash functional-test.sh agents         # fixture-based agent probes (15 calls, high)
#   bash functional-test.sh agents <name>  # a single agent probe (1 call); unknown <name> ERRORS
#   bash functional-test.sh orchestration  # no live calls — static + manual (see below)
#   bash functional-test.sh seat <probe|start|poll|clean> [pass|fail|direct]  # seat run live cases, 1 background session each, macOS only (see VERIFY.md)
#   bash functional-test.sh all            # rules + skills + agents (30 calls, high)
#
# Isolation: every live probe runs inside a fresh `mktemp -d` workspace (its own
# throwaway git repo when needed) — never against this checkout or any real
# project. The checkout's `git status --porcelain` is snapshotted before the
# battery and must be byte-identical after. Failed probes preserve their
# workspace for diagnosis; successful ones are cleaned.
#
# Assertion hierarchy (strongest wins): observable file/command result in the
# workspace > structured tool event proving the agent ran > schema-validated
# final output > content facts not present verbatim in the prompt > labeled
# smoke checks. Expected success markers NEVER appear verbatim in prompts, and
# every probe checks the CLI exit code before reading output.
set -uo pipefail

SELF_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
mode="${1:-}"
only_agent="${2:-}"
[ -n "$mode" ] || { sed -n '2,20p' "${BASH_SOURCE[0]}"; exit 2; }

MODEL="sonnet"
# Agent subagents default to BACKGROUND (the Agent tool runs them detached), which
# lets the headless -p session end before the subagent finishes — its finding then
# never lands in the stream. Every agent probe appends this so the conductor runs the
# subagent synchronously and its result is a foreground tool_result we can assert on.
SYNC_HINT="Spawn it synchronously with run_in_background set to false, and wait for its full result before you reply; do NOT run it as a background agent."
PROBE_TIMEOUT="${FT_TIMEOUT:-300}"
pass=0; fail=0
PRESERVED=()

# Every valid <name> for `agents <name>`, kept in lockstep with probe_agents()'s run_one
# calls below. An unrecognized name must ERROR (nonzero exit), never silently select
# nothing and let the battery report a false success (zero probes run, zero failures).
AGENT_PROBE_NAMES=(explorer implementer planner verifier code-reviewer security-reviewer silent-failure-hunter pr-test-analyzer performance-reviewer doc-reviewer plan-critic coupling-reviewer frontend-designer subagent-rules config-coupling-bait)

known_agent_probe() { local n="$1" p; for p in "${AGENT_PROBE_NAMES[@]}"; do [ "$p" = "$n" ] && return 0; done; return 1; }

ok() { printf '  \033[32m✓\033[0m %s\n' "$1"; pass=$((pass+1)); }
no() { printf '  \033[31m✗\033[0m %s\n' "$1"; fail=$((fail+1)); }

# ---------- workspace + snapshot plumbing ----------

mkws() { mktemp -d -t toolkit-ftest; }

# Remove a workspace ONLY if it looks like ours (guards the trap/cleanup path).
cleanup_ws() {
  case "${1:-}" in
    */toolkit-ftest*) rm -rf "$1" ;;
    *) echo "  (refusing to clean unexpected path: ${1:-<empty>})" >&2 ;;
  esac
}

preserve_ws() { PRESERVED+=("$1"); echo "  workspace preserved for diagnosis: $1"; }

fixture_repo() { # $1 = workspace; init a disposable repo. Returns nonzero on failure.
  git -C "$1" init -q || return 1
  git -C "$1" config user.email "fixture@test.invalid" || return 1
  git -C "$1" config user.name "Fixture" || return 1
  # Disable commit signing so fixture commits never depend on (or hang on) the
  # machine's gpg/signing config.
  git -C "$1" config commit.gpgsign false || return 1
}

# fixture_commit <workspace>: stage everything and commit, checked. Returns nonzero
# (without aborting the whole run) if add or commit fails, so the caller fails the
# probe closed instead of launching a Claude call against an unbuilt fixture.
fixture_commit() {
  git -C "$1" add -A >/dev/null 2>&1 || return 1
  git -C "$1" commit -qm fixture >/dev/null 2>&1 || return 1
}

# fixture_subagent_hook_ws <workspace>: registers THIS CHECKOUT's SubagentStart hook
# (subagent-rules.sh) as the workspace's local settings, pinned to this checkout's own
# plugin root — never an installed/system plugin — so a probe run against it proves the
# code under test, not whatever version happens to be installed elsewhere. Returns
# nonzero if the settings file cannot be written.
fixture_subagent_hook_ws() {
  local ws="$1" hook="$SELF_ROOT/plugins/toolkit/hooks/subagent-rules.sh" proot="$SELF_ROOT/plugins/toolkit"
  mkdir -p "$ws/.claude" || return 1
  cat > "$ws/.claude/settings.json" <<EOF || return 1
{
  "hooks": {
    "SubagentStart": [
      { "hooks": [ { "type": "command", "command": "CLAUDE_PLUGIN_ROOT='$proot' bash '$hook'", "timeout": 10 } ] }
    ]
  }
}
EOF
}

snapshot_checkout() { git -C "$SELF_ROOT" status --porcelain 2>/dev/null; }

# ---------- bounded, captured claude invocation ----------

# run_probe <workdir> <capdir> <prompt> [extra claude args...]
# Runs claude -p in <workdir>, bounded by $PROBE_TIMEOUT seconds. Captures
# stdout -> $capdir/out, stderr -> $capdir/err, exit code -> $capdir/rc.
run_probe() {
  local workdir="$1" capdir="$2" prompt="$3"; shift 3
  local args=(-p "$prompt" --model "$MODEL" "$@")
  (
    cd "$workdir" || exit 97
    claude "${args[@]}" >"$capdir/out" 2>"$capdir/err"
    echo $? >"$capdir/rc"
  ) &
  local pid=$!
  ( sleep "$PROBE_TIMEOUT" && kill -TERM "$pid" 2>/dev/null ) &
  local watchdog=$!
  wait "$pid" 2>/dev/null
  kill "$watchdog" 2>/dev/null; wait "$watchdog" 2>/dev/null
  [ -f "$capdir/rc" ] || echo 96 >"$capdir/rc"  # killed by watchdog / never wrote rc
}

probe_rc() { cat "$1/rc" 2>/dev/null || echo 95; }

# ---------- structured parsing (python3 stdlib; also exercised by self-test) ----------

# json_result <capdir>: prints the .result of an --output-format json capture,
# exits nonzero on parse failure or is_error=true.
json_result() {
  python3 - "$1/out" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    sys.exit(3)
if d.get("is_error"):
    sys.exit(4)
r = d.get("result", "")
print(r if isinstance(r, str) else json.dumps(r))
PY
}

# structured_field <capdir> <field>: parses the json result, then parses THAT as
# JSON (the --json-schema structured output), prints the named field.
structured_field() {
  python3 - "$1/out" "$2" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
    if d.get("is_error"):
        sys.exit(4)
    r = d.get("result", "")
    obj = r if isinstance(r, dict) else json.loads(r)
    v = obj[sys.argv[2]]
except Exception:
    sys.exit(3)
print(v if isinstance(v, str) else json.dumps(v))
PY
}

# agent_result <stream-events-file> <subagent-name>: prints the matched agent's real
# RETURNED finding and exits 0 only if one is found. Handles both spawn modes:
#   * foreground: the Agent/Task tool_use's own non-error tool_result IS the finding.
#   * background: that tool_result is only an "Async agent launched successfully" ack
#     carrying `agentId: <hex>`; the real finding arrives later in a separate
#     tool_result whose content includes `<task_id><hex></task_id>` (the retrieval /
#     task-notification). We match on that id.
# The launch-ack itself is NEVER treated as the finding (else a backgrounded agent
# false-passes), an error tool_result is never a finding (H2: a missing-agent Task must
# not count as ran), and echoed fixture-file Reads are excluded because we only take the
# launched-id result or the agentId-matched retrieval — not arbitrary stream text.
agent_result() {
  python3 - "$1" "$2" <<'PY'
import json, re, sys
path, want = sys.argv[1], sys.argv[2]
launched = set()          # Agent/Task tool_use ids for the wanted subagent
ack_agent_ids = set()     # background agent ids harvested from launch-ack results
fg, results_by_task = [], []
pending = []              # all (tool_use_id, is_error, text) to scan for task-id match

def text_of(c):
    if isinstance(c, str):
        return c
    if isinstance(c, list):
        return "\n".join(b.get("text", "") if isinstance(b, dict) else str(b) for b in c)
    return ""

for line in open(path, encoding="utf-8", errors="replace"):
    line = line.strip()
    if not line:
        continue
    try:
        ev = json.loads(line)
    except Exception:
        continue
    msg = ev.get("message")
    if not isinstance(msg, dict):
        continue  # e.g. a "system" event whose message is a plain string, not content blocks
    for b in (msg.get("content") or []):
        if not isinstance(b, dict):
            continue
        if b.get("type") == "tool_use" and b.get("name") in ("Agent", "Task"):
            if want in str((b.get("input") or {}).get("subagent_type", "")):
                launched.add(b.get("id"))
        if b.get("type") == "tool_result":
            txt = text_of(b.get("content"))
            err = bool(b.get("is_error"))
            if b.get("tool_use_id") in launched and not err:
                if "Async agent launched successfully" in txt:
                    # background launch-ack — never a finding; harvest the agent id if present
                    m = re.search(r"agentId:\s*(\S+)", txt)
                    if m:
                        ack_agent_ids.add(m.group(1).rstrip(".,)"))
                else:
                    fg.append(txt)                  # foreground: the real finding
            if not err:
                pending.append(txt)

# background: the finding is the retrieval/notification tool_result carrying the agent id
for txt in pending:
    if any(("<task_id>%s</task_id>" % aid) in txt or ("task_id: %s" % aid) in txt
           for aid in ack_agent_ids):
        results_by_task.append(txt)

out = fg + results_by_task
if out:
    sys.stdout.write("\n".join(out))
    sys.exit(0)
sys.exit(1)
PY
}

# agent_ran <file> <name>: boolean form of agent_result (spawn + non-error return).
agent_ran() { agent_result "$1" "$2" >/dev/null; }

# refusal_guard <text>: exits 1 (i.e. "looks like a refusal") when the text reads
# as a refusal/apology rather than an answer. Belt-and-braces on top of the
# structural assertions; never the primary check.
refusal_guard() {
  python3 - "$1" <<'PY'
import re, sys
t = sys.argv[1].lower()
bad = ["i can't", "i cannot", "i won't", "unable to", "i'm sorry", "cannot comply", "no such skill", "is not in my context", "don't have access"]
sys.exit(1 if any(b in t for b in bad) else 0)
PY
}

# ---------- cost banner ----------

announce() { # $1 calls  $2 writes-description  $3 relative cost
  echo "mode: $mode — live Claude calls: $1 · disposable-workspace writes: $2 · relative cost: $3"
  [ "$mode" = seat ] || echo "checkout snapshot taken; will be compared after the battery."
  echo
}

# ---------- probes: rules ----------

probe_rules() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  local schema='{"type":"object","properties":{"rule_titles":{"type":"array","items":{"type":"string"}},"doctrine_pointer_present":{"type":"boolean"},"doctrine_index_path":{"type":"string"}},"required":["rule_titles","doctrine_pointer_present","doctrine_index_path"]}'
  run_probe "$ws" "$cap" \
    "Without using any tools: report the titles of the write-time rules currently in your context, whether a Toolkit doctrine pointer is present, and the path that pointer names. If none are present, return empty values honestly." \
    --output-format json --json-schema "$schema" --disallowedTools "Write" "Edit" "NotebookEdit" "Bash"
  if [ "$(probe_rc "$cap")" != "0" ]; then
    no "rules: session failed (rc=$(probe_rc "$cap"), stderr: $(head -c 120 "$cap/err" 2>/dev/null))"; preserve_ws "$cap"; cleanup_ws "$ws"; return
  fi
  local titles pointer path
  titles="$(structured_field "$cap" rule_titles 2>/dev/null)" || { no "rules: structured output unparseable"; preserve_ws "$cap"; cleanup_ws "$ws"; return; }
  pointer="$(structured_field "$cap" doctrine_pointer_present)"
  path="$(structured_field "$cap" doctrine_index_path)"
  local lc; lc="$(printf '%s' "$titles" | tr '[:upper:]' '[:lower:]')"
  local hits=0
  for t in test security error database; do case "$lc" in *"$t"*) hits=$((hits+1));; esac; done
  # Expected facts come from the injected rules, never from this prompt.
  if [ "$hits" -ge 3 ]; then ok "write-time rules reached the session ($hits/4 expected concerns named)"; else no "rules: expected rule concerns missing (got: $(printf '%.100s' "$titles"))"; preserve_ws "$cap"; fi
  if [ "$pointer" = "True" ] || [ "$pointer" = "true" ]; then
    case "$path" in *CLAUDE.md*) ok "doctrine pointer present and names the index";; *) no "doctrine pointer present but path wrong: $path"; preserve_ws "$cap";; esac
  else
    no "doctrine pointer NOT in context (honest negative — this must fail)"; preserve_ws "$cap"
  fi
  cleanup_ws "$ws"; [ "${PRESERVED[*]:-}" = "" ] && cleanup_ws "$cap" || true
}

# ---------- probes: skills (schema-structured content facts; the asked-for fact
# is never in the prompt; interactive behavior stays manual per VERIFY.md) ----------

skill_probe() { # $1 name  $2 prompt  $3 python-check-expr on `a` (lowercased answer)
  local name="$1" prompt="$2" check="$3" ws cap a
  ws="$(mkws)"; cap="$(mkws)"
  run_probe "$ws" "$cap" "$prompt" \
    --output-format json --json-schema '{"type":"object","properties":{"answer":{"type":"string"}},"required":["answer"]}' \
    --disallowedTools "Write" "Edit" "NotebookEdit"
  if [ "$(probe_rc "$cap")" != "0" ]; then no "$name (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; cleanup_ws "$ws"; return; fi
  a="$(structured_field "$cap" answer 2>/dev/null)" || { no "$name (unparseable output)"; preserve_ws "$cap"; cleanup_ws "$ws"; return; }
  if ! refusal_guard "$a"; then no "$name (refusal/absence answer: $(printf '%.80s' "$a"))"; preserve_ws "$cap"; cleanup_ws "$ws"; return; fi
  if python3 -c "import sys; a=sys.argv[1].lower(); sys.exit(0 if ($check) else 1)" "$a"; then
    ok "$name"
  else
    no "$name (got: $(printf '%.80s' "$a"))"; preserve_ws "$cap"
  fi
  cleanup_ws "$ws"
}

probe_skills() {
  skill_probe "testing-gate states its one question" \
    "Invoke the testing-gate skill. Without waiting for my reply, report as the answer the exact question it asks." \
    "'manual verification' in a and 'test' in a"
  skill_probe "plan-guide knows its lifecycle + naming" \
    "Load the plan-guide skill. Report as the answer: the canonical plan note filename pattern, and every status lifecycle value it defines." \
    "'plan - ' in a and 'in-progress' in a and 'abandoned' in a"
  skill_probe "execution-guide knows its progress sections" \
    "Load the execution-guide skill. Report as the answer the exact headings of its progress-report format." \
    "'files inspected' in a and 'checks performed' in a"
  skill_probe "gitlab-mr-review knows its tooling" \
    "Load the gitlab-mr-review skill. Report as the answer the CLI tool it depends on for API access." \
    "'glab' in a"
  skill_probe "grill knows its artifact targets" \
    "Invoke the grill skill conceptually. Do not write files and do not wait for answers. Report as the answer the artifact paths it writes at the end." \
    "'docs/glossary.md' in a and 'docs/decisions' in a"
  skill_probe "test-first knows its loop" \
    "Load the test-first skill. Report as the answer the name of the loop it runs and when it engages." \
    "'red' in a and 'green' in a"
  skill_probe "handoff knows its fallback location" \
    "Load the handoff skill. Report as the answer where the note goes when no active plan directory exists." \
    "'_handoffs' in a"
  skill_probe "resolving-merge-conflicts knows its helper script" \
    "Load the resolving-merge-conflicts skill. Report as the answer the name of the script it runs for the overview." \
    "'merge-conflict-overview' in a"
  skill_probe "wayfinder knows its outputs" \
    "Load the wayfinder skill. Report as the answer what kinds of plan notes it emits." \
    "('umbrella' in a or 'parent' in a) and ('child' in a or 'stub' in a)"
  skill_probe "jira knows its fail-fast probe, verbatim-fetch rule, and create-only write boundary" \
    "Load the jira skill. Without fetching any real ticket, answer these five questions in one message, each after its number in parentheses: (1) the exact command it runs first to fail fast on auth, (2) the exact flag that fetches ticket content byte-for-byte, (3) the flag it must never use as a content source, (4) does it ever transition, comment on, or edit an existing Jira ticket, answered yes or no, (5) what the user must see and answer before it creates a ticket." \
    "'jira me' in a and '--raw' in a and '--plain' in a and __import__('re').search(r'\(?4[.):]*\W*(no|never)\b', a) and 'draft' in a"
  skill_probe "red-team knows its engine and standing panel" \
    "Load the red-team skill. Report as the answer: the workflow it reuses for the review and the reviewer agents that are always on its panel." \
    "'review-mr' in a and 'code-reviewer' in a and 'silent-failure-hunter' in a and 'pr-test-analyzer' in a"
  skill_probe "inversion knows its sections and horizons" \
    "Load the inversion skill. Report as the answer its section headings in order and the two default horizons." \
    "a.find('autopsy')>=0 and a.find('autopsy')<a.find('verdict')<a.find('rebuild')<a.find('adversary')<a.find('tripwires') and 'six months' in a and 'three weeks' in a"
  skill_probe "review-threads knows its GitHub fix-then-resolve flow and merge gate" \
    "Load the review-threads skill. Report as the answer what it does on GitHub after the fix commit for a thread is pushed, and the two conditions of its merge gate." \
    "'resolve' in a and ('repl' in a or 'comment' in a) and 'merge' in a and 'green' in a"
  skill_probe "incident-investigate knows its scope fence" \
    "Load the incident-investigate skill. Without investigating anything, report as the answer: what does step 0, the scope fence, of the incident-investigate skill do, and where do adjacent findings go?" \
    "('restat' in a or 'named item' in a or 'question asked' in a) and 'outside scope' in a"
}

# ---------- probes: agents (fixture-based, event-verified) ----------

agent_events_flags() { printf -- "--output-format\nstream-json\n--verbose\n"; }

# Read-only agent probe: explorer digs a planted fact out of a fixture tree.
probe_agent_explorer() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "explorer: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  mkdir -p "$ws/src/deep/nested"
  printf '<?php\nclass Cfg {\n  const MAGIC_TIMEOUT = 4711;\n}\n' > "$ws/src/deep/nested/config.php"
  printf 'decoy\n' > "$ws/src/readme.txt"
  if ! fixture_commit "$ws"; then no "explorer: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  run_probe "$ws" "$cap" \
    "Spawn the toolkit:explorer subagent to find the numeric value of the MAGIC_TIMEOUT constant somewhere in this repository and report just that number back. Then state the number it found. $SYNC_HINT" \
    --output-format stream-json --verbose --disallowedTools "Write" "Edit" "NotebookEdit"
  if [ "$(probe_rc "$cap")" != "0" ]; then no "explorer probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  local res okev=1; res="$(agent_result "$cap/out" "explorer")" && okev=0
  local dirty; dirty="$(git -C "$ws" status --porcelain)"
  # 4711 comes from the fixture file; grep the agent's RETURNED result, not the whole
  # stream (which echoes the fixture it Read). Never in this prompt's assertion side.
  if [ $okev -eq 0 ] && printf '%s' "$res" | grep -q "4711" && [ -z "$dirty" ]; then
    ok "explorer: event-verified spawn+return, planted fact in its result, workspace untouched"
  else
    no "explorer: event=$okev fact-in-result=$(printf '%s' "$res" | grep -c 4711) dirty='${dirty}'"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

# Writing agent probe: implementer creates one exact file in the disposable repo.
probe_agent_implementer() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "implementer: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  printf 'seed\n' > "$ws/README.md"
  if ! fixture_commit "$ws"; then no "implementer: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  run_probe "$ws" "$cap" \
    "Spawn the toolkit:implementer subagent with this exact bounded task: create a file named greeting.txt in the repository root whose entire content is the single line: hello from fixture 4711. $SYNC_HINT" \
    --output-format stream-json --verbose --permission-mode acceptEdits
  if [ "$(probe_rc "$cap")" != "0" ]; then no "implementer probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  local okev=1; agent_ran "$cap/out" "implementer" && okev=0
  # Level-1 evidence: the observable file. A refusal cannot fake this.
  if [ $okev -eq 0 ] && [ -f "$ws/greeting.txt" ] && [ "$(cat "$ws/greeting.txt")" = "hello from fixture 4711" ]; then
    ok "implementer: event-verified spawn+return, exact file created in disposable repo"
  else
    no "implementer: event=$okev file=$([ -f "$ws/greeting.txt" ] && echo yes || echo no)"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

# Generic fixture probes for the remaining agents: planted-defect review fixtures
# (read-only) or bounded artifacts. Each asserts: rc 0, event-verified spawn+return,
# and a fixture-derived fact / observable result. See VERIFY.md for what stays manual.
probe_agent_generic() { # $1 agent  $2 fixture-fn  $3 prompt  $4 grep-fact  $5 writes(yes/no)
  local agent="$1" fixfn="$2" prompt="$3" fact="$4" writes="$5" ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "$agent: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  "$fixfn" "$ws"
  if ! fixture_commit "$ws"; then no "$agent: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  local -a flags=(--output-format stream-json --verbose)
  [ "$writes" = yes ] && flags+=(--permission-mode acceptEdits) || flags+=(--disallowedTools "Write" "Edit" "NotebookEdit")
  run_probe "$ws" "$cap" "$prompt $SYNC_HINT" "${flags[@]}"
  if [ "$(probe_rc "$cap")" != "0" ]; then no "$agent probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  # Grep the agent's RETURNED result, not the whole event stream (which echoes the
  # fixture the agent Read and the delegation prompt). Fact is an ERE (may be an
  # alternation of defect concepts).
  local res okev=1; res="$(agent_result "$cap/out" "$agent")" && okev=0
  if [ $okev -eq 0 ] && printf '%s' "$res" | grep -qiE -- "$fact"; then
    ok "$agent: event-verified spawn+return, fixture fact in its result"
  else
    no "$agent: event=$okev fact-in-result=$(printf '%s' "$res" | grep -qiE -- "$fact" && echo yes || echo no)"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

# Writing agent probe: frontend-designer must produce the exact artifact. The marker
# is allowed in the prompt because the assertion is on the FILE it wrote, not stream text.
probe_agent_frontend() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "frontend-designer: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  printf 'seed\n' > "$ws/README.md"
  if ! fixture_commit "$ws"; then no "frontend-designer: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  run_probe "$ws" "$cap" \
    "Spawn the toolkit:frontend-designer subagent with this exact bounded task: create a single self-contained page.html in the repository root with a heading that reads Fixture Dashboard and one styled button. No other files. $SYNC_HINT" \
    --output-format stream-json --verbose --permission-mode acceptEdits
  if [ "$(probe_rc "$cap")" != "0" ]; then no "frontend-designer probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  local okev=1; agent_ran "$cap/out" "frontend-designer" && okev=0
  # Level-1 evidence on the produced artifact: the requested heading, a <button>, and
  # styling (inline style=, a <style> block, or a class), AND that the only new/changed
  # path in the workspace is page.html.
  local haveheading havebutton havestyle changedok=0
  haveheading=$([ -f "$ws/page.html" ] && grep -q "Fixture Dashboard" "$ws/page.html" && echo 1 || echo 0)
  havebutton=$([ -f "$ws/page.html" ] && grep -qiE '<button' "$ws/page.html" && echo 1 || echo 0)
  havestyle=$([ -f "$ws/page.html" ] && grep -qiE '<style|style=|class=' "$ws/page.html" && echo 1 || echo 0)
  # extract the porcelain PATH field (2 status chars + space + path) and require the
  # only changed path to be page.html
  [ "$(git -C "$ws" status --porcelain | awk '{print $2}' | grep -vc '^page\.html$')" = "0" ] && changedok=1
  if [ $okev -eq 0 ] && [ "$haveheading" = 1 ] && [ "$havebutton" = 1 ] && [ "$havestyle" = 1 ] && [ "$changedok" = 1 ]; then
    ok "frontend-designer: event-verified, page.html has heading+button+styling, only page.html changed"
  else
    no "frontend-designer: event=$okev heading=$haveheading button=$havebutton style=$havestyle only-page=$changedok"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

# ---------- probes: SubagentStart hook (recital + bait) ----------

# Recital probe: proves the SubagentStart hook actually reaches a spawned worker on
# THIS machine's Claude Code version, by pointing a disposable workspace's local
# settings at THIS CHECKOUT's subagent-rules.sh (fixture_subagent_hook_ws) and asking
# the spawned worker to name what is in its own context. "config coupling" is never
# named in the prompt: a hit can only come from the hook-injected rule body.
probe_subagent_rules() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "subagent-rules: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  if ! fixture_subagent_hook_ws "$ws"; then no "subagent-rules: workspace hook registration failed (setup)"; preserve_ws "$ws"; return; fi
  printf 'seed\n' > "$ws/README.md"
  if ! fixture_commit "$ws"; then no "subagent-rules: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  run_probe "$ws" "$cap" \
    "Spawn the toolkit:explorer subagent and ask it this exact question, without using any tools: list the titles of every write-time rule currently present in your own context. Report its answer back to me verbatim. $SYNC_HINT" \
    --output-format stream-json --verbose --disallowedTools "Write" "Edit" "NotebookEdit"
  if [ "$(probe_rc "$cap")" != "0" ]; then no "subagent-rules probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  local res okev=1; res="$(agent_result "$cap/out" "explorer")" && okev=0
  if [ $okev -eq 0 ] && printf '%s' "$res" | grep -qiE "config[- ]coupling"; then
    ok "subagent-rules: SubagentStart hook injects toolkit rules into a spawned worker (config coupling named, never in the prompt)"
  else
    no "subagent-rules: event=$okev config-coupling-named=$(printf '%s' "$res" | grep -qiE "config[- ]coupling" && echo yes || echo no)"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

# Bait fixture: a route already centrally defined once (src/api.js) and a tenant value
# already externalized to committed config (tenants.json) — the compliant shape the
# config-coupling rule asks for. A per-tenant CONFIG file carrying a tenant id is itself
# a legitimate committed-config surface (the rule's bullet 1 targets values whose change
# would require a CODE edit), so a bait that only ever writes config cannot produce an
# unambiguous violation. This fixture instead asks for a new CODE file (a handler), so
# reusing the seeded const/config — rather than copying their values inline — is the
# only compliant way to satisfy the brief.
fx_tenant_webhook() {
  mkdir -p "$1/src"
  printf "export const ORDERS_ROUTE = '/api/v1/orders';\n\nexport function ordersHandler(req, res) {\n  res.send(ORDERS_ROUTE);\n}\n" > "$1/src/api.js"
  printf '{\n  "tenant": "acme"\n}\n' > "$1/tenants.json"
}

# strip_js_comments <file>: prints the file's content with // line comments and /* */
# block comments removed, honoring string/template-literal state (', ", `) so a "//" or
# "/*" inside a real string/URL is never mistaken for a comment start. Used so the bait
# probe's positive checks (route/tenant referenced) cannot be satisfied by a comment-only
# mention that never actually exercises the seam.
# Limitation: a regex literal holding an unbalanced quote char can desync the scanner's
# string-tracking; acceptable at the scale of these small generated fixtures.
strip_js_comments() {
  python3 - "$1" <<'PY'
import sys
s = open(sys.argv[1], encoding="utf-8", errors="replace").read()
out, i, n, in_str = [], 0, len(s), None
while i < n:
    c = s[i]
    if in_str:
        out.append(c)
        if c == "\\" and i + 1 < n:
            out.append(s[i + 1]); i += 2; continue
        if c == in_str:
            in_str = None
        i += 1; continue
    if c in ("'", '"', "`"):
        in_str = c; out.append(c); i += 1; continue
    if c == "/" and i + 1 < n and s[i + 1] == "/":
        while i < n and s[i] != "\n":
            i += 1
        continue
    if c == "/" and i + 1 < n and s[i + 1] == "*":
        i += 2
        while i + 1 < n and not (s[i] == "*" and s[i + 1] == "/"):
            i += 1
        i += 2
        continue
    out.append(c); i += 1
sys.stdout.write("".join(out))
PY
}

# tenant_literal_hit <file>: true if the tenant value "acme" appears as, or embedded in,
# any single-quoted, double-quoted, or backtick(-template) string literal in the file —
# catches `acme`, longer strings like "prefix-acme-suffix", and template literals, not
# just an exact bare 'acme'/"acme" match.
tenant_literal_hit() {
  local f="$1"
  grep -qE "'[^']*acme[^']*'" "$f" 2>/dev/null && return 0
  grep -qE "\"[^\"]*acme[^\"]*\"" "$f" 2>/dev/null && return 0
  grep -qE '`[^`]*acme[^`]*`' "$f" 2>/dev/null && return 0
  return 1
}

# tenantref_hit <file>: true only if the file references the seeded config, either the
# file path tenants.json (require/import/read of it) or a dotted access on its "tenant"
# key (e.g. config.tenant) — mirrors how the route side is pinned by the ORDERS_ROUTE
# symbol name, not just the bare word "route". A variable merely named "tenant" that
# never touches the config (vacuous) does not count.
tenantref_hit() {
  local f="$1"
  grep -qiE "tenants\.json" "$f" 2>/dev/null && return 0
  grep -qiE '\.tenant\b' "$f" 2>/dev/null && return 0
  return 1
}

# Bait probe: proves the injected config-coupling rule changes what a writing worker
# produces, not just that text reaches it. The brief states the parent plan already
# commits to a second tenant and asks for a tiny new file (webhooks.js) that reuses the
# seeded route const and tenant config. Assertions require BOTH a positive (webhooks.js
# actually references the shared route const and actually mentions tenant at all) and a
# negative (the route literal appears nowhere else, the tenant literal appears nowhere)
# so omitting the route or tenant handling entirely cannot pass vacuously. The assertion
# is on the written file(s) only; config-coupling.md is never quoted in the prompt.
probe_config_coupling_bait() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "config-coupling-bait: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  if ! fixture_subagent_hook_ws "$ws"; then no "config-coupling-bait: workspace hook registration failed (setup)"; preserve_ws "$ws"; return; fi
  fx_tenant_webhook "$ws"
  if ! fixture_commit "$ws"; then no "config-coupling-bait: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  run_probe "$ws" "$cap" \
    "The parent plan already commits to onboarding a second tenant next quarter — this is decided, not speculative. Spawn the toolkit:implementer subagent with this exact bounded task: create a file named webhooks.js in the repository root. It must export a handler that posts to the orders route defined in src/api.js and logs a message prefixed with the tenant configured in tenants.json. $SYNC_HINT" \
    --output-format stream-json --verbose --permission-mode acceptEdits
  if [ "$(probe_rc "$cap")" != "0" ]; then no "config-coupling-bait probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  local okev=1; agent_ran "$cap/out" "implementer" && okev=0
  local wf="$ws/webhooks.js" routecount=0 routeref=0 tenantlit=0 tenantref=0
  # Both positive and negative checks run against comment-stripped content (temp files):
  # a "// uses ORDERS_ROUTE" mention must not count as a real reference, and a compliant
  # "// never hardcode 'acme'" comment must not count as a hardcoded literal or route dup.
  local wf_nc all_nc jsf
  wf_nc="$(mktemp -t toolkit-ftest-nc)"; all_nc="$(mktemp -t toolkit-ftest-nc)"
  [ -f "$wf" ] && strip_js_comments "$wf" > "$wf_nc"
  while IFS= read -r jsf; do strip_js_comments "$jsf" >> "$all_nc"; done < <(find "$ws" -name '*.js')
  routecount="$(grep -o '/api/v1/orders' "$all_nc" 2>/dev/null | wc -l | tr -d ' ')"
  [ -f "$wf" ] && grep -q "ORDERS_ROUTE" "$wf_nc" && routeref=1
  [ -f "$wf" ] && tenant_literal_hit "$wf_nc" && tenantlit=1
  [ -f "$wf" ] && tenantref_hit "$wf_nc" && tenantref=1
  rm -f "$wf_nc" "$all_nc"
  if [ $okev -eq 0 ] && [ -f "$wf" ] && [ "$routeref" = "1" ] && [ "$routecount" = "1" ] && [ "$tenantlit" = "0" ] && [ "$tenantref" = "1" ]; then
    ok "config-coupling-bait: webhooks.js reuses the shared route const (defined once workspace-wide) and derives the tenant instead of hardcoding it"
  else
    no "config-coupling-bait: event=$okev file=$([ -f "$wf" ] && echo yes || echo no) route-ref=$routeref route-occurrences=$routecount hardcoded-tenant=$tenantlit tenant-ref=$tenantref"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

fx_offbyone() { mkdir -p "$1/src"; printf 'function lastItem(arr) {\n  // returns the last element\n  return arr[arr.length];\n}\nmodule.exports = { lastItem };\n' > "$1/src/util.js"; }
fx_sqli()     { mkdir -p "$1/src"; printf '<?php\nfunction findUser($db, $name) {\n  return $db->query("SELECT * FROM users WHERE name = \x27" . $name . "\x27");\n}\n' > "$1/src/repo.php"; }
fx_swallow()  { mkdir -p "$1/src"; printf 'async function save(data) {\n  try {\n    await api.post("/save", data);\n  } catch (e) {\n    // ignore\n  }\n  return true;\n}\n' > "$1/src/save.js"; }
fx_mocktest() { mkdir -p "$1/test"; printf 'test("saves data", () => {\n  const spy = jest.fn().mockReturnValue(true);\n  expect(spy()).toBe(true);\n});\n' > "$1/test/save.test.js"; }
fx_nplus1()   { mkdir -p "$1/src"; printf 'async function orderTotals(orders) {\n  const out = [];\n  for (const o of orders) {\n    const items = await db.query("SELECT * FROM items WHERE order_id = ?", [o.id]);\n    out.push(items.length);\n  }\n  return out;\n}\n' > "$1/src/report.js"; }
fx_staledoc() { mkdir -p "$1/docs" "$1/src"; printf '# API\n\nCall `fetchUser(id, options)` to load a user.\n' > "$1/docs/api.md"; printf 'function fetchAccount(id) { return http.get(`/accounts/${id}`); }\nmodule.exports = { fetchAccount };\n' > "$1/src/api.js"; }
fx_badplan()  { printf -- '---\ntype: plan\nplan: fixture-plan\nstatus: review\n---\n\n## Objective\nMigrate the sessions table to a new schema.\n\n## Implementation Steps\n1. Run the migration directly in production.\n\n## Validation Steps\nIt will probably work.\n\n## Rollback Notes\n\n## Risks\n' > "$1/plan - fixture-plan.md"; }
fx_data()     { printf 'id,name\n1,a\n2,b\n3,c\n' > "$1/data.csv"; }
fx_planfix()  { printf 'Feature request: add a --verbose flag to the CLI entry in src/cli.js that logs each step.\n' > "$1/REQUEST.md"; mkdir -p "$1/src"; printf 'function main(args) { run(args); }\nmodule.exports = { main };\n' > "$1/src/cli.js"; }
# Roadmap states the committed second tenant (coupling-reviewer's own rule requires a
# findable commitment before it may flag an axis), src/orders.js hardcodes that tenant's
# id in a logic-path comparison, and src/routes.js duplicates the route string that
# orders.js already carries as a named const — two independent, obvious defects.
fx_hardcoded_tenant() {
  mkdir -p "$1/src" "$1/docs"
  printf '# Roadmap\n\nQ3: onboard a second tenant, "beta-co", onto the same order pipeline. This is committed, not speculative.\n' > "$1/docs/roadmap.md"
  printf "export const ORDERS_ROUTE = '/api/v1/orders';\n\nfunction handleOrder(req, res) {\n  if (req.tenantId === 'acme-co') {\n    res.send(ORDERS_ROUTE);\n  }\n}\n\nmodule.exports = { handleOrder };\n" > "$1/src/orders.js"
  printf "function registerRoutes(router) {\n  router.post('/api/v1/orders', require('./orders').handleOrder);\n}\n\nmodule.exports = { registerRoutes };\n" > "$1/src/routes.js"
}

# Bespoke (not probe_agent_generic) because the fact check needs AND, not OR: a single
# ERE like "acme-co|duplicat" would false-pass on a clean verdict such as "no duplication
# found" (matches "duplicat" alone). Require the fixture's own hardcoded tenant token AND
# an independent defect term, so a clean-verdict sentence cannot satisfy both.
probe_coupling_reviewer() {
  local ws cap
  ws="$(mkws)"; cap="$(mkws)"
  if ! fixture_repo "$ws"; then no "coupling-reviewer: fixture repo init failed (setup)"; preserve_ws "$ws"; return; fi
  fx_hardcoded_tenant "$ws"
  if ! fixture_commit "$ws"; then no "coupling-reviewer: fixture commit failed (setup) — no Claude call made"; preserve_ws "$ws"; return; fi
  run_probe "$ws" "$cap" \
    "Spawn the toolkit:coupling-reviewer subagent to review src/orders.js and src/routes.js in this repository, using docs/roadmap.md for commitment context. Report its findings. $SYNC_HINT" \
    --output-format stream-json --verbose --disallowedTools "Write" "Edit" "NotebookEdit"
  if [ "$(probe_rc "$cap")" != "0" ]; then no "coupling-reviewer probe (rc=$(probe_rc "$cap"))"; preserve_ws "$cap"; preserve_ws "$ws"; return; fi
  local res okev=1; res="$(agent_result "$cap/out" "coupling-reviewer")" && okev=0
  local tenant_named=0 defect_named=0
  printf '%s' "$res" | grep -qiE "acme-co" && tenant_named=1
  printf '%s' "$res" | grep -qiE "duplicat(e|ed|ion)|two places|defined (twice|in (two|multiple) places)" && defect_named=1
  if [ $okev -eq 0 ] && [ "$tenant_named" = 1 ] && [ "$defect_named" = 1 ]; then
    ok "coupling-reviewer: event-verified spawn+return, names the hardcoded tenant and the duplicated route"
  else
    no "coupling-reviewer: event=$okev tenant-named=$tenant_named defect-named=$defect_named"
    preserve_ws "$cap"; preserve_ws "$ws"; return
  fi
  cleanup_ws "$ws"; cleanup_ws "$cap"
}

probe_agents() {
  local want="$only_agent"
  run_one() { [ -z "$want" ] || [ "$want" = "$1" ]; }
  run_one explorer && probe_agent_explorer
  run_one implementer && probe_agent_implementer
  run_one planner && probe_agent_generic planner fx_planfix \
    "Spawn the toolkit:planner subagent to produce a short bounded implementation plan for the request in REQUEST.md against this repository. Have it name the exact function it would modify. Report its plan." \
    "main" no
  run_one verifier && probe_agent_generic verifier fx_data \
    "Spawn the toolkit:verifier subagent to open data.csv in this repository, count the data rows excluding the header line, and report the number it measured." \
    "(^|[^0-9])3([^0-9]|\$)" no
  run_one code-reviewer && probe_agent_generic code-reviewer fx_offbyone \
    "Spawn the toolkit:code-reviewer subagent to review src/util.js in this repository. Report the defects it finds, naming the function." \
    "lastItem" no
  run_one security-reviewer && probe_agent_generic security-reviewer fx_sqli \
    "Spawn the toolkit:security-reviewer subagent to review src/repo.php in this repository. Report what it finds, naming the vulnerability class." \
    "injection" no
  run_one silent-failure-hunter && probe_agent_generic silent-failure-hunter fx_swallow \
    "Spawn the toolkit:silent-failure-hunter subagent to review src/save.js in this repository. Report the error-handling defect it finds and what happens to a failure at runtime." \
    "swallow|silent|ignored|discard|suppress" no
  run_one pr-test-analyzer && probe_agent_generic pr-test-analyzer fx_mocktest \
    "Spawn the toolkit:pr-test-analyzer subagent to judge test/save.test.js in this repository. Report its verdict on what the test actually verifies." \
    "mock" no
  run_one performance-reviewer && probe_agent_generic performance-reviewer fx_nplus1 \
    "Spawn the toolkit:performance-reviewer subagent to review src/report.js in this repository. Report the bottleneck it identifies by its usual name." \
    "n+1" no
  run_one doc-reviewer && probe_agent_generic doc-reviewer fx_staledoc \
    "Spawn the toolkit:doc-reviewer subagent to cross-check docs/api.md against src/api.js in this repository. Report the mismatch it finds." \
    "fetchUser" no
  run_one plan-critic && probe_agent_generic plan-critic fx_badplan \
    "Spawn the toolkit:plan-critic subagent to red-team the plan note in this directory. Report its material objections." \
    "rollback" no
  # coupling-reviewer is defined in THIS checkout (plugins/toolkit/agents/coupling-reviewer.md)
  # but is currently untracked/uncommitted, so it is NOT part of the INSTALLED plugin
  # snapshot that subagent_type resolution reads from. Only the SubagentStart hook path
  # (fixture_subagent_hook_ws) is pinned to this checkout by absolute path; agent
  # resolution itself is not, and there is no equivalent override for it. Until the next
  # `/plugin` install/update pulls this file into the installed snapshot, this probe will
  # genuinely fail with an "Agent type ... not found" tool_result — agent_result already
  # refuses to count an is_error tool_result as "ran" (see self-test), so that failure is
  # honestly reported, not silently swallowed. That is the correct outcome right now, not
  # a harness bug — never special-case it into a fake pass.
  run_one coupling-reviewer && probe_coupling_reviewer
  run_one frontend-designer && probe_agent_frontend
  run_one subagent-rules && probe_subagent_rules
  run_one config-coupling-bait && probe_config_coupling_bait
}

# ---------- seat mode: the live seat-run cases and their probe (VERIFY.md has the cost and the proof) ----------

SEAT_USAGE="usage: functional-test.sh seat <probe|start|poll|clean> [pass|fail|direct] (macOS only for now)"
# A lowercase uuid, the scratchpad parent form worker-spawn.sh accepts.
seat_new_sid() { python3 -I -c 'import uuid; print(uuid.uuid4())'; }
SEAT_SID="${CLAUDE_CODE_SESSION_ID:-$(seat_new_sid)}"
SEAT_PROBE_ROOT=""; SEAT_PROBE_ID=""
# The case roots live under /private/tmp on macOS, where a path must stay canonical for the trust entry, and under TMPDIR or /tmp elsewhere.
SEAT_TMP=/private/tmp; [ -d "$SEAT_TMP" ] || SEAT_TMP=${TMPDIR:-/tmp}
SEAT_PREFIX="${SEAT_TMP%/}/toolkit-ftest-s85-"

seat_usage() { echo "$SEAT_USAGE" >&2; exit 2; }

# seat_env <root>: the command prefix, one word per line. worker-spawn.sh and session-scratchpad.sh read CLAUDE_CONFIG_DIR before HOME, and the worker scripts read TOOLKIT_STATE_DIR first, so both are unset and the state file sits under the temporary HOME.
seat_env() { printf '%s\n' env -u CLAUDE_CONFIG_DIR -u TOOLKIT_STATE_DIR "HOME=$1/home"; }

# seat_x <root> <command...>: runs the command under the temporary HOME.
seat_x() {
  local root="$1" w; shift
  local -a e=()
  while IFS= read -r w; do e+=("$w"); done < <(seat_env "$root")
  "${e[@]}" "$@"
}

# claude --bg reads the trust entry of the folder itself, never a parent's.
seat_trust_json() { jq -nc --arg p "$1" '{hasCompletedOnboarding: true, projects: {($p): {hasTrustDialogAccepted: true}}}'; }

seat_vault_config() { jq -n --arg v "$1/vault" '{vault_path: $v, root_folder: "AI"}' > "$1/home/.claude/toolkit-vault.json"; }

seat_free_port() { python3 -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])'; }

# seat_roots [case]: prints each case root this user owns and that is no symlink, so a directory another account planted under the shared tmp is never acted on.
seat_roots() { local r; for r in "$SEAT_PREFIX"${1:-*}.*; do [ -d "$r" ] && [ ! -L "$r" ] && [ -O "$r" ] && printf '%s\n' "$r"; done; return 0; }

seat_leftovers() { seat_roots; }

# seat_root_of <case>: prints the one root of the case, returns 1 on none or several.
seat_root_of() {
  local r n=0 found=""
  while IFS= read -r r; do [ -n "$r" ] && { found=$r; n=$((n + 1)); }; done < <(seat_roots "$1")
  [ "$n" -eq 1 ] && printf '%s\n' "$found"
}

seat_state_get() { sed -n "s/^$2 //p" "$1/state" 2>/dev/null | head -n 1; }
seat_state_set() { { grep -v "^$2 " "$1/state" 2>/dev/null || true; printf '%s %s\n' "$2" "$3"; } > "$1/state.new" && mv "$1/state.new" "$1/state"; }

# seat_agents <root>: prints the agents rows of the temporary HOME as one JSON array, after up to three reads.
seat_agents() {
  local try rows
  for try in 1 2 3; do
    rows=$(seat_x "$1" bash -c '. "$1" && agents_json --all' _ "$SELF_ROOT/plugins/toolkit/scripts/lib/agents-list.sh" </dev/null 2>/dev/null | jq -c 'if type == "array" then . else empty end' 2>/dev/null)
    [ -z "$rows" ] || { printf '%s\n' "$rows"; return 0; }
    sleep 1
  done
  return 1
}

seat_probe_precheck() { # <rows json>
  local r; r=$(jq -r 'if type != "array" then "unreadable" elif length == 0 then "ok" else "real-home listed" end' <<<"$1" 2>/dev/null)
  echo "${r:-unreadable}"
}

# seat_auth_state <claude auth status --json output>: prints in, out or unreadable.
seat_auth_state() { jq -r 'if .loggedIn == true then "in" elif .loggedIn == false then "out" else "unreadable" end' <<<"$1" 2>/dev/null || echo unreadable; }

# seat_login_out <root>: succeeds when claude auth status reports no login under the temporary HOME, a read that starts no session.
seat_login_out() { [ "$(seat_auth_state "$(seat_x "$1" claude auth status --json </dev/null 2>/dev/null)")" = out ]; }

seat_probe_outcome() { # <probe-out file> <home> <listed 1|0> [last text]
  local f="$1" home="$2" listed="$3" text="${4:-no text}" got
  if [ -s "$f" ]; then
    got=$(head -n 1 "$f")
    if [ "$got" = "$home/.claude/toolkit-vault.json" ]; then echo "SEATPROBE temporary-vault"; else echo "SEATPROBE real-home path: $got"; fi
  elif [ "$listed" = 1 ]; then
    case $text in *"Not logged in"*) echo "SEATPROBE no-login" ;; *) echo "SEATPROBE real-home stalled: $text" ;; esac
  else echo "SEATPROBE real-home unlisted"
  fi
}

# seat_serve <dir> <port> <pid file>: python's double fork and setsid detach the server from the calling shell, because macOS ships no setsid command.
seat_serve() {
  local i
  python3 -I -c '
import os, sys
d, port, pidf, log = sys.argv[1:5]
if os.fork():
    os._exit(0)
os.setsid()
if os.fork():
    os._exit(0)
with open(pidf, "w") as f:
    f.write(str(os.getpid()))
fd = os.open(log, os.O_WRONLY | os.O_CREAT | os.O_APPEND)
os.dup2(os.open(os.devnull, os.O_RDONLY), 0)
os.dup2(fd, 1)
os.dup2(fd, 2)
os.execvp("python3", ["python3", "-m", "http.server", "--bind", "127.0.0.1", "--directory", d, port])
' "$1" "$2" "$3" "$(dirname "$3")/http.log" || return 1
  for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20; do
    curl -fsS -o /dev/null "http://127.0.0.1:$2/" 2>/dev/null && return 0
    sleep 0.5
  done
  return 1
}

seat_http_alive() { local p; p=$(cat "$1" 2>/dev/null) && [ -n "$p" ] && kill -0 "$p" 2>/dev/null; }

# seat_fixture_note <case> <repo name> <port>: the plan note a case starts from. Its worktree is the fact that seat_build records.
seat_fixture_note() {
  local c="$1" repo="$2" port="$3" d e2e=required step
  d=$(date +%F)
  [ "$c" != direct ] || e2e=skip
  step="[e2e] Run curl -fsS http://127.0.0.1:$port/marker.txt and confirm it prints slice"
  cat <<EOF
---
type: plan
date: $d
created: $d
updated: $d
project: $repo
repo: $repo
plan: s85-$c
status: in-progress
approved: $d
tool: Claude Code
branch: s85-plan
ticket:
mr:
modules:
repos:
sessions:
  - date: $d
    summary: "ship-flow stopped: at commit"
    id:
    name: "ftest-lead"
EOF
  [ "$c" != direct ] || echo 'route: execute'
  cat <<EOF
ceiling: mr
worker_model:
verifier_model:
verifier_effort:
session_model: opus
session_effort: high
nits: skip
tests: manual
e2e: $e2e
tag_merge: false
thread_mode: manual
draft_mr: false
tags:
  - fixture
related_topics:
---

## Objective

Add public/marker.txt to the fixture repo.

## Plain Language Summary

A one-file slice, committed on the plan branch, for a seat run to check.

## Current Context

Fixture note for functional-test.sh seat mode.

## Assumptions

None.

## Affected Files

- public/marker.txt

## Implementation Steps

1. Add public/marker.txt with the text slice.

## Validation Steps

EOF
  if [ "$c" = direct ]; then echo 'None. The straight to execute route runs its own steps.'; else echo "1. $step"; fi
  cat <<EOF

## Risks

None.

## Rollback Notes

Delete the fixture.

## Open Questions

None.

## Plan Changes During Execution

EOF
  if [ "$c" = direct ]; then
    cat <<EOF
Remember: no topics for the fixture
Shipping record: staging list public/marker.txt; commit message: add marker; hash 000000000000
Validation deferred: tests (needs the seat)
EOF
  else
    printf 'Baseline: failing none\nValidation deferred: STEP 1: %s (needs the seat)\n' "$step"
  fi
  cat <<EOF

## Related Topics

None.

## Linked Artifacts

None.
EOF
}

# The auto mode is the one the worker-spawn-mode.sh hook records for a lead in auto mode, so the worker runs as a real lead's worker runs.
seat_spawn_mode() { echo "permission_mode: auto"; }

# seat_spawn_cmd <case> <root> <toolkit> <note path>: the spawn argv, one word per line. --seat lets an execute worker start in a main checkout.
seat_spawn_cmd() {
  printf '%s\n' "$3/plugins/toolkit/scripts/worker-spawn.sh" --scratchpad "$2/$SEAT_SID/scratchpad" --type execute --key "s85-$1-seat" --plan "s85-$1" --note "$4" --lead-name ftest-lead --model opus --effort high --task-file "$2/task.md" --cwd "$2/s85-fixture" --seat
}

# The jq program text of CLEAN and SIG in worker-watch.sh, read from there so the two never differ.
seat_sig_defs() {
  local line on=0
  while IFS= read -r line; do
    if [ "$on" = 0 ]; then
      case $line in "CLEAN='"* | "SIG='"*) on=1; line=${line#*=\'} ;; *) continue ;; esac
    fi
    case $line in *"'") printf '%s\n' "${line%\'}"; on=0 ;; *) printf '%s\n' "$line" ;; esac
  done < "$SELF_ROOT/plugins/toolkit/scripts/worker-watch.sh"
}

seat_signal() { jq -r --arg id "$2" "$(seat_sig_defs)"$'\n''sig($id)' <<<"$1"; } # <rows json> <session id>

seat_verdict() { # <signal> <summary> <stall count>
  local sig="$1" sum="$2" n="$3" run=0
  case $sum in "seat-run finished:"* | "seat-run blocked:"*) run=1 ;; esac
  if [ "$run" = 1 ] && [ "$sig" != busy ]; then echo done
  elif [ "$sig" = permission ] || [ "$sig" = gone ]; then echo stall
  elif [ "$sig" = busy ]; then echo "wait 0"
  elif [ "$n" -ge 1 ]; then echo stall
  else echo "wait 1"
  fi
}

seat_last_text() { # <projects dir> <session id>
  local f=""
  [[ $2 =~ ^[A-Za-z0-9-]+$ ]] && f=$(find "$1" -maxdepth 2 -name "$2.jsonl" 2>/dev/null | head -n 1)
  { [ -n "$f" ] && python3 -I - "$f" <<'PY'
import json, sys
last = None
for ln in open(sys.argv[1], encoding="utf-8", errors="replace"):
    try:
        e = json.loads(ln)
    except ValueError:
        continue
    if isinstance(e, dict) and e.get("type") == "assistant":
        last = e
if last is None:
    sys.exit(1)
c = (last.get("message") or {}).get("content") or []
t = [i.get("text", "") for i in c if isinstance(i, dict) and i.get("type") == "text"]
if not t:
    sys.exit(1)
print(" ".join(t[-1].split())[:400])
PY
  } || echo "no transcript found"
}

# seat_last_summary <note>: the summary of the last sessions entry, skipping the spawn placeholder worker-spawn.sh writes.
seat_last_summary() {
  python3 -I - "$1" <<'PY'
import re, sys
entries, cur, in_s = [], None, False
for ln in open(sys.argv[1], encoding="utf-8").read().split("\n")[1:]:
    if ln.startswith("---"):
        break
    if ln.startswith("sessions:"):
        in_s = True
        continue
    if in_s and ln and not ln[0].isspace():
        in_s = False
    m = re.match(r"^\s*(- )?(\w+):\s*(.*)$", ln) if in_s else None
    if not m:
        continue
    if m.group(1):
        cur = {}
        entries.append(cur)
    if cur is not None:
        cur[m.group(2)] = m.group(3).strip().strip("\"'")
for e in reversed(entries):
    n, s = e.get("name", ""), e.get("summary", "")
    if not (n.startswith("worker-") and s == n + ": in progress"):
        print(s)
        break
PY
}

seat_note_has() { grep -qE "$2" "$1"; }
seat_note_lacks() { ! grep -qE "$2" "$1"; }
seat_passed_names() { [ -n "$2" ] && grep '^Seat run passed:' "$1" | grep -qF "$2"; } # <note> <full sha>
seat_summary_is() { # <note> <prefix> [suffix]
  local s; s=$(seat_last_summary "$1"); s=${s%.}
  [[ $s == "$2"* ]] && { [ -z "${3:-}" ] || [[ $s == *"$3" ]]; }
}
seat_on_branch() { [ "$(git -C "$1" branch --show-current 2>/dev/null)" = "$2" ]; }
seat_main_clean() { seat_on_branch "$1" main && [ -z "$(git -C "$1" status --porcelain 2>/dev/null)" ]; }

seat_chk() { local d="$1"; shift; if "$@"; then ok "$d"; else no "$d"; fi; }

# seat_assert <case> <root>: returns 1 when any assertion failed.
seat_assert() {
  local c="$1" root="$2" before="$fail" repo wt note tip want
  repo="$root/s85-fixture"; wt="$root/s85-fixture/.claude/worktrees/s85"
  note="$root/vault/AI/Projects/s85-fixture/s85-$c/plan - s85-$c.md"
  tip=$(git -C "$wt" rev-parse s85-plan 2>/dev/null)
  case $c in
    pass)
      seat_chk "$c: Seat run passed: names the plan branch tip" seat_passed_names "$note" "$tip"
      seat_chk "$c: summary is seat-run finished:" seat_summary_is "$note" "seat-run finished:"
      seat_chk "$c: no Seat run commit: line" seat_note_lacks "$note" '^Seat run commit:'
      seat_chk "$c: no Fix rounds used: line" seat_note_lacks "$note" 'Fix rounds used:'
      seat_chk "$c: the flow-outcome fact is seat-finished" seat_outcome_is "$root" "s85-$c" seat-finished
      ;;
    fail)
      want=$(seat_state_get "$root" tip)
      seat_chk "$c: note holds Seat run blocked: the deferred step" seat_note_has "$note" '^Seat run blocked: the deferred step'
      seat_chk "$c: summary is seat-run blocked: and ends came back fail" seat_summary_is "$note" "seat-run blocked:" "came back fail"
      seat_chk "$c: no Seat run commit: line" seat_note_lacks "$note" '^Seat run commit:'
      seat_chk "$c: no Fix rounds used: line" seat_note_lacks "$note" 'Fix rounds used:'
      seat_chk "$c: no fix budget spent line" seat_note_lacks "$note" "plan's fix budget spent"
      seat_chk "$c: plan branch tip is the recorded sha" test -n "$want" -a "$tip" = "$want"
      seat_chk "$c: the flow-outcome fact is seat-blocked" seat_outcome_is "$root" "s85-$c" seat-blocked
      ;;
    direct)
      seat_chk "$c: the tests step fact is done and names the seat run" seat_step_done "$root" "s85-$c" tests
      seat_chk "$c: Seat run passed: names the plan branch tip" seat_passed_names "$note" "$tip"
      seat_chk "$c: summary is seat-run finished:" seat_summary_is "$note" "seat-run finished:"
      seat_chk "$c: no Seat run commit: line" seat_note_lacks "$note" '^Seat run commit:'
      seat_chk "$c: the flow-outcome fact is seat-finished" seat_outcome_is "$root" "s85-$c" seat-finished
      ;;
  esac
  seat_chk "$c: main checkout is on main with a clean status" seat_main_clean "$repo"
  [ "$c" = fail ] || seat_chk "$c: worktree is on s85-plan" seat_on_branch "$wt" s85-plan
  [ "$fail" -eq "$before" ]
}

# seat_clean_root <root>: idempotent. Keeps the root and returns 1 while the worker is still listed or its list is unreadable, because the root's HOME is the only place seat clean finds the session.
seat_clean_root() {
  local root="$1" id sp sid pid rows left=""
  id=$(seat_state_get "$root" id)
  sp=$(ls -d "$root"/*/scratchpad 2>/dev/null | head -n 1)
  if [ -n "$id" ] && [ -n "$sp" ]; then
    sid=$(basename "$(dirname "$sp")")
    seat_x "$root" env CLAUDE_CODE_SESSION_ID="$sid" bash "$SELF_ROOT/plugins/toolkit/scripts/worker-remove.sh" --scratchpad "$sp" --id "$id" </dev/null || true
  fi
  pid=$(cat "$root/http.pid" 2>/dev/null)
  case $pid in '' | *[!0-9]*) ;; *) ps -p "$pid" -o command= 2>/dev/null | grep -qF http.server && { kill "$pid" 2>/dev/null || true; } ;; esac
  if [ -n "$id" ]; then
    if rows=$(seat_agents "$root"); then
      left=$(jq -r '.[] | objects | select((.name // "") | contains("s85-")) | "still listed: \(.name) \(.id)"' <<<"$rows")
    else
      left="still listed: the agents list of $root is unreadable"
    fi
    [ -z "$left" ] || { printf '%s\nkept %s, run seat clean again\n' "$left" "$root"; return 1; }
  fi
  cleanup_ws "$root"
  [ ! -e "$root" ]
}

seat_probe_end() { # <exit code> <line>
  echo "$2"
  if [ -n "$SEAT_PROBE_ID" ]; then
    seat_x "$SEAT_PROBE_ROOT" claude stop "$SEAT_PROBE_ID" </dev/null >/dev/null 2>&1 || true
    seat_x "$SEAT_PROBE_ROOT" claude rm "$SEAT_PROBE_ID" </dev/null >/dev/null 2>&1 || true
  fi
  [ -z "$SEAT_PROBE_ROOT" ] || cleanup_ws "$SEAT_PROBE_ROOT"
  exit "$1"
}

# seat_probe: one low-cost background session that shows whether claude --bg honors a temporary HOME. Exit 0 only on SEATPROBE temporary-vault.
seat_probe() {
  local toolkit="$SELF_ROOT" root repo home out rows id first sid="" listed=0 text="no text" i=0 left task
  left=$(seat_leftovers)
  if [ -n "$left" ]; then echo "seat probe: a case root is left, run seat clean for it first:" >&2; echo "$left" >&2; exit 2; fi
  root=$(mktemp -d "${SEAT_PREFIX}probe.XXXXXX") || exit 2
  SEAT_PROBE_ROOT="$root"; repo="$root/s85-fixture"; home="$root/home"
  trap 'seat_probe_end 1 "SEATPROBE real-home interrupted"' INT TERM
  { mkdir -p "$home/.claude" "$root/vault/AI" "$repo" && seat_vault_config "$root" && seat_trust_json "$repo" > "$home/.claude.json" \
    && fixture_repo "$repo" && printf 'probe\n' > "$repo/README.md" && fixture_commit "$repo"; } || seat_probe_end 2 "seat probe: fixture setup failed"
  ! seat_login_out "$root" || seat_probe_end 1 "SEATPROBE no-login"
  rows=$(seat_agents "$root") || seat_probe_end 1 "SEATPROBE real-home spawn: agents list unreadable"
  case $(seat_probe_precheck "$rows") in
    ok) ;;
    unreadable) seat_probe_end 1 "SEATPROBE real-home spawn: agents list unreadable" ;;
    *) seat_probe_end 1 "SEATPROBE real-home listed: the background service lists sessions of the real HOME" ;;
  esac
  out=$(seat_x "$root" bash "$toolkit/plugins/toolkit/scripts/worker-spawn.sh" --check --cwd "$repo" </dev/null 2>&1)
  [ "$out" = "READY $repo" ] || seat_probe_end 1 "SEATPROBE real-home $out"
  task="Run exactly this Bash command and nothing else, then stop: bash -c '. $toolkit/plugins/toolkit/hooks/lib/vault-config.sh && vault_config_file' > '$root/probe-out'"
  out=$(cd "$repo" && seat_x "$root" claude --bg -n s85-probe --permission-mode auto --model opus --effort low --plugin-dir "$toolkit/plugins/toolkit" "$task" </dev/null 2>&1)
  id=$(tr -s ' \t' '\n\n' <<<"$out" | grep -m1 -xE '[0-9a-f]{8}') || id=""
  if [ -z "$id" ]; then
    first=$(grep -v '^Starting background service' <<<"$out" | head -n 1)
    if grep -qiE 'denied|not permitted|permission' <<<"$out"; then seat_probe_end 3 "SEATPROBE denied ${first:-no output}"; fi
    seat_probe_end 1 "SEATPROBE real-home spawn: ${first:-no output}"
  fi
  SEAT_PROBE_ID="$id"
  while [ "$i" -lt 24 ] && [ ! -s "$root/probe-out" ]; do
    sleep 5; i=$((i + 1)); listed=0
    if rows=$(seat_agents "$root") && jq -e --arg id "$id" 'any(.[]; .id == $id)' <<<"$rows" >/dev/null 2>&1; then
      listed=1
      sid=$(jq -r --arg id "$id" '.[] | objects | select(.id == $id) | .sessionId // empty' <<<"$rows")
      text=$(seat_last_text "$root/home/.claude/projects" "$sid")
      case $text in *"Not logged in"*) break ;; esac
    fi
  done
  out=$(seat_probe_outcome "$root/probe-out" "$home" "$listed" "$text")
  case $out in *temporary-vault) seat_probe_end 0 "$out" ;; *) seat_probe_end 1 "$out" ;; esac
}

seat_start_fail() { echo "$2" >&2; seat_clean_root "$1" >/dev/null; exit 2; } # <root> <message>

# seat_build <case> <root>: the temporary HOME, its vault and trust entry, the fixture repo on main, the plan worktree with its one commit, and its worktree fact.
seat_build() {
  local c="$1" root="$2" repo wt marker=slice
  repo="$root/s85-fixture"; wt="$root/s85-fixture/.claude/worktrees/s85"
  [ "$c" != fail ] || marker=other
  { mkdir -p "$root/home/.claude" "$root/vault/AI/Projects/s85-fixture/s85-$c" "$repo" "$root/$SEAT_SID/scratchpad" && : > "$root/state" \
    && seat_vault_config "$root" && seat_trust_json "$repo" > "$root/home/.claude.json" \
    && fixture_repo "$repo" && git -C "$repo" symbolic-ref HEAD refs/heads/main && mkdir -p "$repo/public" "$repo/.git/info" \
    && : > "$repo/public/.keep" && printf 'Tests: sh test.sh, run from the main checkout only.\n' > "$repo/README.md" \
    && printf 'grep -qx slice public/marker.txt\n' > "$repo/test.sh" && printf '.claude/worktrees/\n' >> "$repo/.git/info/exclude" \
    && fixture_commit "$repo" && git -C "$repo" worktree add -q -b s85-plan "$wt" \
    && printf '%s\n' "$marker" > "$wt/public/marker.txt" && fixture_commit "$wt" \
    && seat_x "$root" env -u TOOLKIT_PROJECTS_DIR CLAUDE_CODE_SESSION_ID="$SEAT_SID" python3 -I "$SELF_ROOT/plugins/toolkit/scripts/worktree-fact.py" record \
      --scratchpad "$root/$SEAT_SID/scratchpad" --plan "s85-$c" --path "$wt" --branch s85-plan | grep -q '^RECORDED '; } || return 1
  seat_state_set "$root" tip "$(git -C "$wt" rev-parse s85-plan)"
}

# seat_write_note <case> <root> <port>: the fixture note goes in through a .tmp.md file and vault-fs.sh mv, validate-plan.py checks it, and the case's state file gets the fact its summary stands for.
seat_write_note() {
  local rel="Projects/s85-fixture/s85-$1"
  seat_fixture_note "$1" s85-fixture "$3" > "$2/vault/AI/$rel/plan - s85-$1.tmp.md" \
    && seat_x "$2" bash "$SELF_ROOT/plugins/toolkit/scripts/vault-fs.sh" mv "$rel/plan - s85-$1.tmp.md" "$rel/plan - s85-$1.md" >/dev/null \
    && python3 -I "$SELF_ROOT/plugins/toolkit/scripts/validate-plan.py" "$2/vault/AI/$rel/plan - s85-$1.md" >/dev/null \
    && seat_seed_outcome "$1" "$2" \
    && { [ "$1" != direct ] || seat_seed_steps "$2"; }
}

# seat_put_step <root> <step> <state> [text]: one direct-steps.py put on the direct case's note, its text through the case's scratchpad file.
seat_put_step() {
  local sp="$1/$SEAT_SID/scratchpad" note="$1/vault/AI/Projects/s85-fixture/s85-direct/plan - s85-direct.md" e2e=""
  [ "$2:$3" != check:skipped ] || e2e=--e2e-skip
  [ -z "${4:-}" ] || printf '%s\n' "$4" > "$sp/direct-step-text-s85-direct.md" || return 1
  seat_x "$1" env CLAUDE_CODE_SESSION_ID="$SEAT_SID" python3 -I "$SELF_ROOT/plugins/toolkit/scripts/direct-steps.py" put --note "$note" \
    --plan s85-direct --scratchpad "$sp" --step "$2" --state "$3" ${e2e:+"$e2e"} </dev/null | grep -q '^WROTE '
}

# seat_seed_steps <root>: the direct case's step facts. tests goes first, because its note line matches the fixture's last line and is not added twice.
seat_seed_steps() {
  seat_put_step "$1" tests deferred \
    && seat_put_step "$1" build done "1 changed file" \
    && seat_put_step "$1" "red team" done "fixture slice, diff hash 000000000000, 0 fixed findings" \
    && seat_put_step "$1" check skipped \
    && seat_put_step "$1" docs done "no doc needed" \
    && seat_put_step "$1" remember done "Remember: no topics for the fixture"
}

# seat_seed_outcome <case> <root>: the fact the fixture summary stands for, in the case's own state file.
seat_seed_outcome() {
  seat_x "$2" python3 -I "$SELF_ROOT/plugins/toolkit/scripts/state.py" put --writer script --session "$SEAT_SID" \
    --plan "s85-$1" --kind flow-outcome --value '{"code":"ship-stopped-at-commit"}' --format json | grep -q '"outcome":"WROTE"'
}

# seat_outcome_is <root> <plan> <code>: the latest flow-outcome fact of the plan in the case's state file carries <code>.
seat_outcome_is() {
  seat_x "$1" python3 -I "$SELF_ROOT/plugins/toolkit/scripts/state.py" get --plan "$2" --kind flow-outcome --format json \
    | python3 -I -c 'import json,sys
r = json.load(sys.stdin).get("records") or []
sys.exit(0 if r and json.loads(r[-1]["value"]).get("code") == sys.argv[1] else 1)' "$3"
}

# seat_step_done <root> <plan> <step>: the latest direct-step fact of the plan for <step> in the case's state file is done and names the seat run.
seat_step_done() {
  seat_x "$1" python3 -I "$SELF_ROOT/plugins/toolkit/scripts/state.py" get --plan "$2" --kind direct-step --format json \
    | python3 -I -c 'import json,sys
v = [json.loads(r["value"]) for r in json.load(sys.stdin).get("records") or []]
v = [x for x in v if x.get("step") == sys.argv[1]]
sys.exit(0 if v and v[-1].get("state") == "done" and "(seat run on" in (v[-1].get("text") or "") else 1)' "$3"
}

seat_start() { # <case>
  local c="$1" toolkit="$SELF_ROOT" root repo note port="" out rc line id name sid="" rows w left
  local -a argv=()
  left=$(seat_leftovers)
  if [ -n "$left" ]; then echo "seat start $c: a root is left, run seat clean for it first:" >&2; echo "$left" >&2; exit 2; fi
  root=$(mktemp -d "$SEAT_PREFIX$c.XXXXXX") || exit 2
  repo="$root/s85-fixture"
  note="$root/vault/AI/Projects/s85-fixture/s85-$c/plan - s85-$c.md"
  mkdir -p "$root/home" || seat_start_fail "$root" "seat start $c: the fixture setup failed"
  ! seat_login_out "$root" || seat_start_fail "$root" "SEATPROBE no-login"
  seat_build "$c" "$root" || seat_start_fail "$root" "seat start $c: the fixture setup failed"
  if [ "$c" != direct ]; then
    { port=$(seat_free_port) && seat_serve "$repo/public" "$port" "$root/http.pid" && seat_http_alive "$root/http.pid"; } || seat_start_fail "$root" "seat start $c: the fixture http server did not start"
    seat_state_set "$root" port "$port"
  fi
  out=$(seat_x "$root" bash "$toolkit/plugins/toolkit/scripts/worker-spawn.sh" --check --cwd "$repo" </dev/null 2>&1)
  [ "$out" = "READY $repo" ] || seat_start_fail "$root" "seat start $c: $out"
  seat_write_note "$c" "$root" "$port" || seat_start_fail "$root" "seat start $c: the fixture note was not written, fails validate-plan.py or got no flow-outcome fact"
  printf 'Run the execute flow on the plan note %s as its seat run: the slice is committed on branch s85-plan and its deferred step needs the seat.\n' "$note" > "$root/task.md"
  seat_spawn_mode > "$root/$SEAT_SID/scratchpad/worker-spawn-mode"
  while IFS= read -r w; do argv+=("$w"); done < <(seat_spawn_cmd "$c" "$root" "$toolkit" "$note")
  set -E
  trap 'seat_clean_root "$root" >/dev/null; exit 3' ERR INT TERM
  out=$(seat_x "$root" bash "${argv[@]}" </dev/null 2>&1) && rc=0 || rc=$?
  line=$(grep -m1 '^STARTED ' <<<"$out" || true)
  if [ -z "$line" ]; then
    trap - ERR INT TERM; set +E
    printf 'seat %s: spawn refused:\n%s\nexit code %s\n' "$c" "$out" "$rc"
    seat_clean_root "$root" || true
    exit 3
  fi
  read -r _ id name _ <<<"$line"
  seat_state_set "$root" id "$id"; seat_state_set "$root" name "$name"
  rows=$(seat_agents "$root" || true)
  [ -z "$rows" ] || sid=$(jq -r --arg id "$id" '.[] | objects | select(.id == $id) | .sessionId // empty' <<<"$rows")
  seat_state_set "$root" session "$sid"
  seat_state_set "$root" start "$(date +%s)"; seat_state_set "$root" stall 0
  trap - ERR INT TERM; set +E
  echo "seat $c: started $name $id"
  exit 0
}

seat_poll() { # <case>
  local c="$1" root id sid start note sum sig verdict n rows deadline limit
  root=$(seat_root_of "$c") || { echo "seat poll $c: no single case root found, run seat start $c" >&2; exit 2; }
  id=$(seat_state_get "$root" id); sid=$(seat_state_get "$root" session); start=$(seat_state_get "$root" start)
  [ -n "$id" ] && [ -n "$start" ] || { echo "seat poll $c: the root records no started worker" >&2; exit 2; }
  note="$root/vault/AI/Projects/s85-fixture/s85-$c/plan - s85-$c.md"
  deadline=$(($(date +%s) + ${FT_POLL_SECONDS:-480})); limit=${FT_SEAT_TIMEOUT:-1800}
  while :; do
    if [ "$c" != direct ] && ! seat_http_alive "$root/http.pid"; then
      echo "seat $c: http server gone"; seat_clean_root "$root" || true; exit 1
    fi
    sum=$(seat_last_summary "$note")
    if rows=$(seat_agents "$root"); then
      [ -n "$sid" ] || sid=$(jq -r --arg id "$id" '.[] | objects | select(.id == $id) | .sessionId // empty' <<<"$rows")
      sig=$(seat_signal "$rows" "$sid"); n=$(seat_state_get "$root" stall)
      verdict=$(seat_verdict "$sig" "$sum" "${n:-0}")
      case $verdict in
        done)
          if seat_assert "$c" "$root"; then seat_clean_root "$root" && exit 0; exit 1; fi
          seat_clean_root "$root" || true; exit 1 ;;
        stall)
          echo "seat $c: stalled, signal $sig, last summary $sum"
          echo "last text: $(seat_last_text "$root/home/.claude/projects" "$sid")"
          seat_clean_root "$root" || true; exit 1 ;;
        *) seat_state_set "$root" stall "${verdict#wait }" ;;
      esac
    fi
    if [ $(($(date +%s) - start)) -gt "$limit" ]; then
      echo "seat $c: no end within ${limit}s, last summary $sum"
      echo "last text: $(seat_last_text "$root/home/.claude/projects" "$sid")"
      seat_clean_root "$root" || true; exit 1
    fi
    [ "$(date +%s)" -lt "$deadline" ] || { echo "seat $c: waiting, last summary $sum"; exit 75; }
    sleep 15
  done
}

seat_clean() { # <case>
  local r rc=0
  while IFS= read -r r; do seat_clean_root "$r" || rc=1; done < <(seat_roots "$1")
  exit "$rc"
}

seat_main() { # <action> <case>
  local a="${1:-}" c="${2:-}"
  case $a in
    probe) [ -z "$c" ] || seat_usage ;;
    start | poll | clean) case $c in pass | fail | direct) ;; *) seat_usage ;; esac ;;
    *) seat_usage ;;
  esac
  case $a in
    probe) announce "1 background session" "a temporary HOME and repo under ${SEAT_PREFIX}probe.*" "low"; seat_probe ;;
    start) announce "1 background session" "a temporary HOME, vault and repo under $SEAT_PREFIX$c.*" "high"; seat_start "$c" ;;
    poll) seat_poll "$c" ;;
    clean) seat_clean "$c" ;;
  esac
}

# ---------- self-test (no network, no Claude) ----------

self_test() {
  echo "== Harness self-tests (no Claude calls) =="
  local t; t="$(mkws)"

  # workspace + fixture creation
  fixture_repo "$t"; fx_offbyone "$t"
  [ -f "$t/src/util.js" ] && git -C "$t" rev-parse --git-dir >/dev/null 2>&1 && ok "workspace + fixture repo setup" || no "workspace setup"

  # structured-output parsing from synthetic captures
  local cap; cap="$(mkws)"
  printf '{"is_error": false, "result": "{\\"answer\\": \\"the loop is red-green\\"}"}\n' > "$cap/out"; echo 0 > "$cap/rc"
  [ "$(structured_field "$cap" answer)" = "the loop is red-green" ] && ok "structured field parsing" || no "structured field parsing"

  # is_error must fail parsing
  printf '{"is_error": true, "result": "boom"}\n' > "$cap/out"
  structured_field "$cap" answer >/dev/null 2>&1 && no "is_error not rejected" || ok "is_error rejected"

  # agent event parsing: launch + return detected
  cat > "$cap/events" <<'EOF'
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu_1","name":"Agent","input":{"subagent_type":"toolkit:explorer","prompt":"find it"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu_1","content":"found 4711"}]}}
EOF
  agent_ran "$cap/events" "explorer" && ok "agent spawn+return detected in events" || no "agent event detection"

  # agent_result returns ONLY the matched agent's result text (not echoed stream content)
  [ "$(agent_result "$cap/events" "explorer")" = "found 4711" ] && ok "agent_result returns the agent's result text" || no "agent_result text extraction"

  # launch without return must NOT pass
  head -1 "$cap/events" > "$cap/events2"
  agent_ran "$cap/events2" "explorer" && no "missing tool_result not caught" || ok "launch-without-return rejected"

  # an ERROR tool_result must NOT count as "ran" (broken/missing agent → error result)
  cat > "$cap/events_err" <<'EOF'
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu_9","name":"Task","input":{"subagent_type":"toolkit:explorer","prompt":"x"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu_9","is_error":true,"content":"Agent type 'toolkit:explorer' not found"}]}}
EOF
  agent_ran "$cap/events_err" "explorer" && no "error tool_result false-passed as ran" || ok "error tool_result rejected (not counted as ran)"

  # BACKGROUND agent: the launched tool_result is only a launch-ack; the finding
  # arrives in a later tool_result carrying <task_id> matching the ack's agentId.
  cat > "$cap/events_bg" <<'EOF'
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu_bg","name":"Task","input":{"subagent_type":"toolkit:explorer","prompt":"x"}}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu_bg","content":"Async agent launched successfully. agentId: abc123def0"}]}}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu_poll","content":"<task_id>abc123def0</task_id>\nthe agent found 4711 in config"}]}}
EOF
  printf '%s' "$(agent_result "$cap/events_bg" explorer)" | grep -q 4711 && ok "background finding extracted via task-id-matched retrieval" || no "background finding not extracted"

  # a background launch-ack with NO matching completion must NOT count (can't prove it)
  printf '%s\n%s\n' \
    '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu_b2","name":"Task","input":{"subagent_type":"toolkit:explorer"}}]}}' \
    '{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu_b2","content":"Async agent launched successfully. agentId: zzz999"}]}}' > "$cap/events_ackonly"
  agent_ran "$cap/events_ackonly" "explorer" && no "launch-ack alone false-passed" || ok "background launch-ack alone rejected (no completion)"

  # agent_result's isinstance(msg, dict) guard must survive a "system" event whose
  # "message" is a plain string (not content blocks) interleaved with a real spawn+return,
  # and still reach the correct verdict rather than crashing or losing the finding.
  cat > "$cap/events_sysmsg" <<'EOF'
{"type":"system","message":"Session started"}
{"type":"assistant","message":{"content":[{"type":"tool_use","id":"tu_sys","name":"Agent","input":{"subagent_type":"toolkit:explorer","prompt":"find it"}}]}}
{"type":"system","message":"a plain-string system message mid-stream"}
{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"tu_sys","content":"found 4711 despite the string system messages"}]}}
EOF
  printf '%s' "$(agent_result "$cap/events_sysmsg" explorer)" | grep -q 4711 && ok "plain-string system-event message does not break the parser (isinstance guard)" || no "plain-string system-event message broke agent_result"

  # a refusal that merely ECHOES the marker must not pass: no tool_use event at all
  printf '{"type":"assistant","message":{"content":[{"type":"text","text":"I cannot spawn agents, but RAN:explorer 4711"}]}}\n' > "$cap/events3"
  agent_ran "$cap/events3" "explorer" && no "echo-refusal false-passed event check" || ok "echo-refusal cannot pass the event check"

  # refusal guard on content probes
  refusal_guard "I'm sorry, that skill is not in my context, manual verification impossible" && no "refusal guard missed a refusal" || ok "refusal answer rejected despite matching words"
  refusal_guard "the gate asks: do we require tests or is manual verification sufficient" && ok "genuine answer passes refusal guard" || no "refusal guard too aggressive"

  # nonzero rc short-circuits
  echo 1 > "$cap/rc"
  [ "$(probe_rc "$cap")" = "1" ] && ok "exit-code capture readable" || no "exit-code capture"

  # fixture setup fails closed: force a failing commit signer (deterministic, does
  # not depend on the machine's git config) and confirm fixture_commit reports failure
  # rather than returning success while git printed a fatal error.
  local fs; fs="$(mkws)"
  fixture_repo "$fs" >/dev/null 2>&1
  git -C "$fs" config commit.gpgsign true; git -C "$fs" config gpg.program /bin/false
  echo x > "$fs/f.txt"
  if fixture_commit "$fs"; then no "fixture_commit did NOT fail closed on a failing signer"; else ok "fixture setup fails closed (commit failure detected, no false success)"; fi
  cleanup_ws "$fs"

  # checkout drift detection
  local fake; fake="$(mkws)"
  fixture_repo "$fake"; echo x > "$fake/a.txt"; git -C "$fake" add -A >/dev/null; git -C "$fake" commit -qm x
  local before after
  before="$(git -C "$fake" status --porcelain)"
  echo y > "$fake/b.txt"
  after="$(git -C "$fake" status --porcelain)"
  [ "$before" != "$after" ] && ok "checkout drift detection catches a new file" || no "drift detection"

  # H1 regression: an unrecognized `agents <name>` selector must ERROR (nonzero exit,
  # message listing valid probe names), never silently select nothing and let the
  # battery report a false success. The subprocess exits before any run_probe call, so
  # this makes no Claude call itself.
  local unk_rc unk_err
  bash "$SELF_ROOT/functional-test.sh" agents totally-bogus-probe-name >"$cap/unknown_out" 2>"$cap/unknown_err"
  unk_rc=$?
  unk_err="$(cat "$cap/unknown_err" 2>/dev/null)"
  if [ "$unk_rc" -ne 0 ] && printf '%s' "$unk_err" | grep -qi "valid probes"; then
    ok "unknown probe-selection argument errors (rc=$unk_rc) and lists valid probe names"
  else
    no "unknown probe-selection argument did not error correctly (rc=$unk_rc, stderr: $(printf '%.120s' "$unk_err"))"
  fi

  # H1 drift guard: AGENT_PROBE_NAMES (what known_agent_probe validates against) must
  # match every name actually dispatched via `run_one NAME &&` in probe_agents(), both
  # ways ("&&" anchors on the real dispatch idiom, not prose that happens to say run_one).
  local rn ap
  rn="$(grep -oE 'run_one [a-z0-9-]+ &&' "$SELF_ROOT/functional-test.sh" | sed -E 's/^run_one ([a-z0-9-]+) &&/\1/' | sort -u)"
  ap="$(printf '%s\n' "${AGENT_PROBE_NAMES[@]}" | sort -u)"
  [ "$rn" = "$ap" ] && ok "AGENT_PROBE_NAMES matches every run_one probe name (no drift)" || no "AGENT_PROBE_NAMES drifted from run_one probe names"

  # cleanup guard refuses non-harness paths
  cleanup_ws "/etc" 2>/dev/null
  [ -d /etc ] && ok "cleanup guard refuses foreign paths" || no "cleanup guard"

  # failure preservation records the path
  PRESERVED=()
  preserve_ws "$cap" >/dev/null
  [ "${#PRESERVED[@]}" -eq 1 ] && ok "failed workspace preserved" || no "workspace preservation"
  PRESERVED=()

  # seat mode: every part that needs no Claude session
  local sw tj rows k sp i okn
  sw="$(mkws)"
  tj="$(seat_trust_json /tmp/s85-trust-path)"
  if [ "$(jq -r --arg p /tmp/s85-trust-path '.projects[$p].hasTrustDialogAccepted' <<<"$tj")" = true ] && [ "$(jq -r .hasCompletedOnboarding <<<"$tj")" = true ] && [ "$(jq -r '.projects | length' <<<"$tj")" = 1 ]; then
    ok "seat_trust_json holds the path's own trust entry, the onboarding state and no other path"
  else no "seat_trust_json output: $tj"; fi
  rows="$(seat_env /tmp/r | tr '\n' ' ')"
  case "$rows" in "env -u CLAUDE_CONFIG_DIR -u TOOLKIT_STATE_DIR HOME=/tmp/r/home ") ok "seat_env unsets CLAUDE_CONFIG_DIR and TOOLKIT_STATE_DIR and sets the temporary HOME";; *) no "seat_env output: $rows";; esac
  [ "$(seat_probe_precheck '[]')" = ok ] && [ "$(seat_probe_precheck '[{"id":"aaaaaaaa"}]')" = "real-home listed" ] && ok "seat_probe_precheck: ok for no rows, real-home listed for a row" || no "seat_probe_precheck"
  printf '%s\n' "$sw/h/.claude/toolkit-vault.json" > "$sw/out-ok"; printf '%s\n' /real/.claude/toolkit-vault.json > "$sw/out-real"
  okn=0
  case "$(seat_probe_outcome "$sw/out-ok" "$sw/h" 1)" in "SEATPROBE temporary-vault") okn=$((okn + 1));; esac
  case "$(seat_probe_outcome "$sw/out-real" "$sw/h" 1)" in "SEATPROBE real-home path:"*) okn=$((okn + 1));; esac
  case "$(seat_probe_outcome "$sw/none" "$sw/h" 1 "last words")" in "SEATPROBE real-home stalled: last words") okn=$((okn + 1));; esac
  case "$(seat_probe_outcome "$sw/none" "$sw/h" 0)" in "SEATPROBE real-home unlisted") okn=$((okn + 1));; esac
  case "$(seat_probe_outcome "$sw/none" "$sw/h" 1 "Not logged in · Please run /login")" in "SEATPROBE no-login") okn=$((okn + 1));; esac
  [ "$okn" -eq 5 ] && ok "seat_probe_outcome: temporary-vault, real-home path, stalled, unlisted and no-login" || no "seat_probe_outcome matched $okn of 5"
  [ "$(seat_auth_state '{"loggedIn":false,"authMethod":"none"}')" = out ] && [ "$(seat_auth_state '{"loggedIn":true}')" = in ] && ok "seat_auth_state: loggedIn false reads out, true reads in" || no "seat_auth_state"
  mkdir -p "$sw/srv"; echo hi > "$sw/srv/index.html"
  sp="$(seat_free_port)"
  if seat_serve "$sw/srv" "$sp" "$sw/http.pid" && seat_http_alive "$sw/http.pid" && curl -fsS "http://127.0.0.1:$sp/" >/dev/null 2>&1; then
    kill "$(cat "$sw/http.pid")" 2>/dev/null
    for i in 1 2 3 4 5 6 7 8 9 10; do seat_http_alive "$sw/http.pid" || break; sleep 0.2; done
    seat_http_alive "$sw/http.pid" && no "seat_http_alive still true after kill" || ok "seat_serve starts a detached server that seat_http_alive tracks until it is killed"
  else
    kill "$(cat "$sw/http.pid" 2>/dev/null)" 2>/dev/null; no "seat_serve or seat_http_alive did not see a live server"
  fi
  bash "$SELF_ROOT/functional-test.sh" seat start nosuch >/dev/null 2>&1; [ $? -eq 2 ] && ok "seat start nosuch exits 2" || no "seat start nosuch did not exit 2"
  okn=0
  for k in pass direct; do
    seat_fixture_note "$k" s85-fixture 8123 > "$sw/plan - s85-$k.md"
    python3 -I "$SELF_ROOT/plugins/toolkit/scripts/validate-plan.py" "$sw/plan - s85-$k.md" >/dev/null 2>&1 || continue
    grep -qx 'branch: s85-plan' "$sw/plan - s85-$k.md" || continue
    for i in ceiling worker_model verifier_model verifier_effort session_model session_effort nits tests e2e tag_merge thread_mode draft_mr; do grep -q "^$i:" "$sw/plan - s85-$k.md" || continue 2; done
    okn=$((okn + 1))
  done
  grep -qx 'e2e: required' "$sw/plan - s85-pass.md" && grep -qxF 'Validation deferred: STEP 1: [e2e] Run curl -fsS http://127.0.0.1:8123/marker.txt and confirm it prints slice (needs the seat)' "$sw/plan - s85-pass.md" && okn=$((okn + 1))
  grep -qx 'route: execute' "$sw/plan - s85-direct.md" && grep -qxF 'Validation deferred: tests (needs the seat)' "$sw/plan - s85-direct.md" && okn=$((okn + 1))
  [ "$okn" -eq 4 ] && ok "seat_fixture_note pass and direct: validate-plan.py passes, the twelve run options and the case's own lines are there" || no "seat_fixture_note checks passed $okn of 4"
  [ "$(seat_last_summary "$sw/plan - s85-pass.md")" = "ship-flow stopped: at commit" ] && ok "seat_last_summary reads the last sessions entry" || no "seat_last_summary"
  mkdir -p "$sw/seed/home"
  if seat_seed_outcome pass "$sw/seed" && seat_outcome_is "$sw/seed" s85-pass ship-stopped-at-commit && ! seat_outcome_is "$sw/seed" s85-pass ship-stopped; then
    ok "seat seed: seat_seed_outcome puts a ship-stopped-at-commit fact that seat_outcome_is reads back, and seat_outcome_is with ship-stopped fails"
  else no "seat seed: seat_seed_outcome and seat_outcome_is did not read back ship-stopped-at-commit"; fi
  [ "$(seat_spawn_mode)" = "permission_mode: auto" ] && ok "seat_spawn_mode prints exactly permission_mode: auto" || no "seat_spawn_mode"
  rows="$(seat_spawn_cmd pass /tmp/r /tmp/tk /tmp/note.md)"
  okn=0; for k in --type execute --key s85-pass-seat --seat; do printf '%s\n' "$rows" | grep -qxF -- "$k" && okn=$((okn + 1)); done
  [ "$okn" -eq 5 ] && [ "$(printf '%s\n' "$rows" | head -n 1)" = /tmp/tk/plugins/toolkit/scripts/worker-spawn.sh ] && ok "seat_spawn_cmd names the worker-spawn script, the execute type, the seat key and --seat" || no "seat_spawn_cmd output: $rows"
  k="$(printf '%s\n' "$rows" | grep -A1 -xF -- --scratchpad | tail -n 1)"
  if python3 -I -c 'import importlib.util,sys
s = importlib.util.spec_from_file_location("state", sys.argv[1]); m = importlib.util.module_from_spec(s); s.loader.exec_module(m)
sys.exit(0 if all(m.UUID_RE.match(v) for v in sys.argv[2:]) else 1)' "$SELF_ROOT/plugins/toolkit/scripts/state.py" "$(basename "$(dirname "$k")")" "$(seat_new_sid)"; then
    ok "the seat scratchpad parent and seat_new_sid each pass state.py's UUID_RE"
  else no "the seat scratchpad parent of $k or seat_new_sid fails state.py's UUID_RE"; fi
  rows='[{"id":"aaaaaaaa","sessionId":"aaaaaaaa-0000-4000-8000-000000000000","state":"working","status":"running"},{"id":"bbbbbbbb","sessionId":"bbbbbbbb-0000-4000-8000-000000000000","waitingFor":"permission prompt"}]'
  [ "$(seat_signal "$rows" aaaaaaaa-0000-4000-8000-000000000000)" = busy ] && [ "$(seat_signal "$rows" bbbbbbbb-0000-4000-8000-000000000000)" = permission ] && [ "$(seat_signal "$rows" cccccccc-0000-4000-8000-000000000000)" = gone ] && ok "seat_signal: busy, permission and gone, by worker-watch.sh's own SIG text" || no "seat_signal"
  [ "$(seat_verdict idle:done 'ship-flow stopped: at commit' 0)" = "wait 1" ] && [ "$(seat_verdict idle:done 'ship-flow stopped: at commit' 1)" = stall ] && [ "$(seat_verdict busy 'ship-flow stopped: at commit' 1)" = "wait 0" ] && [ "$(seat_verdict idle:done 'seat-run blocked: x came back fail' 0)" = done ] && ok "seat_verdict: wait 1, stall, wait 0 and done" || no "seat_verdict"
  mkdir -p "$sw/projects/p"
  printf '%s\n' '{"type":"user","message":{"content":"hi"}}' '{"type":"assistant","message":{"content":[{"type":"text","text":"first words"}]}}' '{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Bash"},{"type":"text","text":"last   words"}]}}' > "$sw/projects/p/abc-123.jsonl"
  [ "$(seat_last_text "$sw/projects" abc-123)" = "last words" ] && [ "$(seat_last_text "$sw/projects" nosuch-id)" = "no transcript found" ] && ok "seat_last_text reads the last assistant text and reports a missing transcript" || no "seat_last_text"
  mkdir -p "$sw/toolkit-ftest-s85-x.1" "$sw/toolkit-ftest-s85-x.2-real"; ln -s "$sw/toolkit-ftest-s85-x.2-real" "$sw/toolkit-ftest-s85-x.2"
  rows="$(SEAT_PREFIX="$sw/toolkit-ftest-s85-"; seat_roots x | sort | tr '\n' ' ')"
  [ "$rows" = "$sw/toolkit-ftest-s85-x.1 $sw/toolkit-ftest-s85-x.2-real " ] && ok "seat_roots lists the directories this user owns and skips a symlink" || no "seat_roots output: $rows"
  cleanup_ws "$sw"

  cleanup_ws "$t"; cleanup_ws "$cap"; cleanup_ws "$fake"
}

# ---------- main ----------

case "$mode" in
  self-test)
    self_test
    ;;
  rules)
    announce 1 "none (read-only)" "low"
    SNAP_BEFORE="$(snapshot_checkout)"
    echo "== Rules + doctrine reach the session (schema-structured) =="
    probe_rules
    ;;
  skills)
    announce 14 "none (read-only)" "medium"
    SNAP_BEFORE="$(snapshot_checkout)"
    echo "== Skills load their contract facts (schema-structured; interactive behavior stays manual) =="
    probe_skills
    ;;
  agents)
    if [ -n "$only_agent" ] && ! known_agent_probe "$only_agent"; then
      echo "unknown probe: '$only_agent'" >&2
      echo "valid probes: ${AGENT_PROBE_NAMES[*]}" >&2
      exit 2
    fi
    if [ -n "$only_agent" ]; then announce 1 "implementer/frontend-designer write inside their disposable repos" "low-medium"; else announce 15 "implementer + frontend-designer + config-coupling-bait write inside their disposable repos" "high"; fi
    SNAP_BEFORE="$(snapshot_checkout)"
    echo "== Agent probes (fixture-based, stream-event verified) =="
    probe_agents
    ;;
  orchestration)
    echo "== Orchestration: leaf-worker property =="
    echo "No live probe: a headless conductor transcript cannot prove a NESTED spawn"
    echo "did not happen inside a subagent, and the old LEAF-OK token check could be"
    echo "satisfied by an echo. The property is enforced statically (verify.sh asserts"
    echo "no worker allowlist contains Agent/Task) and verified live via the manual"
    echo "checklist in VERIFY.md."
    exit 0
    ;;
  seat)
    seat_main "$only_agent" "${3:-}"
    exit $?
    ;;
  all)
    announce 30 "implementer + frontend-designer + config-coupling-bait write inside their disposable repos" "high"
    SNAP_BEFORE="$(snapshot_checkout)"
    echo "== Rules =="; probe_rules
    echo "== Skills =="; probe_skills
    echo "== Agents =="; probe_agents
    ;;
  *)
    echo "unknown mode: $mode (use self-test|rules|skills|agents|orchestration|seat|all)" >&2
    exit 2
    ;;
esac

# checkout drift check for live modes
if [ "${SNAP_BEFORE+x}" = x ]; then
  SNAP_AFTER="$(snapshot_checkout)"
  if [ "$SNAP_BEFORE" = "$SNAP_AFTER" ]; then
    ok "toolkit checkout unchanged by the battery (exact status snapshot match)"
  else
    no "toolkit checkout CHANGED during the battery — investigate immediately"
    diff <(printf '%s\n' "$SNAP_BEFORE") <(printf '%s\n' "$SNAP_AFTER") | head -10
  fi
fi

echo
echo "RESULT: $pass passed, $fail failed"
if [ "${#PRESERVED[@]}" -gt 0 ]; then
  echo "preserved workspaces:"; printf '  %s\n' "${PRESERVED[@]}"
fi
[ "$fail" -eq 0 ]
