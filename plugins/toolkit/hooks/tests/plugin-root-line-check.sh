#!/usr/bin/env bash
# Exercises the injected plugin root line from hooks/lib/plugin-root-line.sh and the skill pointer line that names it.
# These cases need a plugin copy outside the plugin cache, a scratch git repo and a temp HOME, which JSON fixtures cannot express.
# Sourced by run-all.sh, which supplies ROOT and the PASS/FAIL/FAILED_NAMES counters.
# Every run uses an isolated temp HOME. The real ~/.claude is never read or written.

PRL_TOOLKIT="$(cd "$ROOT/.." && pwd)"
PRL_PREFIX="$(sed -nE "s/^PLUGIN_ROOT_PREFIX='([^']+)'$/\1/p" "$ROOT/lib/plugin-root-line.sh")"
PRL_CLAUSE="$(. "$ROOT/lib/plugin-root-line.sh" && printf '%s' "$PLUGIN_ROOT_POINTER_CLAUSE")"
PRL_RULES_LINE='Toolkit write-time rules ('

_prl_pass() {
  printf '  PASS  plugin-root-line :: %s\n' "$1"
  PASS=$((PASS+1))
}

_prl_fail() {
  printf '  FAIL  plugin-root-line :: %s\n' "$1"
  FAIL=$((FAIL+1))
  FAILED_NAMES+=("plugin-root-line::$1")
}

# $1 base dir. Lays out a temp HOME, a projects root holding one git repo, and a plugin copy outside the plugin cache.
_prl_setup() {
  local base="$1"
  mkdir -p "$base/home/.claude" "$base/projects/demo" "$base/copy" || return 1
  cp -R "$PRL_TOOLKIT" "$base/copy/" || return 1
  git -C "$base/projects/demo" init -q || return 1
  printf 'demo\n' > "$base/projects/demo/README.md" || return 1
  git -C "$base/projects/demo" add -A && git -C "$base/projects/demo" -c user.name=fixture -c user.email=fixture@example.invalid commit -qm init
}

# $1 hook path, $2 cwd, $3 base dir, $4 hook input, $5 plugin root or empty to unset it. Sets PRL_OUT and PRL_RC.
_prl_run() {
  local hook="$1" cwd="$2" base="$3" input="$4" root="$5"
  if [[ -n "$root" ]]; then
    PRL_OUT="$(cd "$cwd" && printf '%s' "$input" | env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR \
      GIT_CEILING_DIRECTORIES="$base" HOME="$base/home" CLAUDE_PLUGIN_ROOT="$root" bash "$hook" 2>/dev/null)"
  else
    PRL_OUT="$(cd "$cwd" && printf '%s' "$input" | env -u GIT_DIR -u GIT_WORK_TREE -u GIT_COMMON_DIR -u CLAUDE_PLUGIN_ROOT \
      GIT_CEILING_DIRECTORIES="$base" HOME="$base/home" bash "$hook" 2>/dev/null)"
  fi
  PRL_RC=$?
}

# $1 source, $2 "repo" or "projects root", $3 cwd, $4 base dir, $5 plugin copy.
check_prl_session_start() {
  local label="plugin root line: session-start $1 from a $2 prints the copy's root before the write-time rules line"
  local ctx root_n rules_n
  _prl_run "$5/hooks/session-start.sh" "$3" "$4" "{\"source\":\"$1\"}" "$5"
  if [[ $PRL_RC -ne 0 ]]; then
    _prl_fail "$label :: hook exited $PRL_RC"; return
  fi
  ctx="$(printf '%s' "$PRL_OUT" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
  root_n="$(printf '%s\n' "$ctx" | grep -nxF -- "$PRL_PREFIX $5" | head -1 | cut -d: -f1)"
  rules_n="$(printf '%s\n' "$ctx" | grep -nF -- "$PRL_RULES_LINE" | head -1 | cut -d: -f1)"
  if [[ -z "$root_n" ]]; then
    _prl_fail "$label :: no root line naming $5"; return
  fi
  if [[ -z "$rules_n" ]]; then
    _prl_fail "$label :: no write-time rules line"; return
  fi
  if [[ $root_n -ge $rules_n ]]; then
    _prl_fail "$label :: root line $root_n is not before rules line $rules_n"; return
  fi
  _prl_pass "$label"
}

check_prl_unset() {
  local label="plugin root line: session-start with CLAUDE_PLUGIN_ROOT unset prints no root line"
  _prl_run "$ROOT/session-start.sh" "$1/projects/demo" "$1" '{"source":"startup"}' ""
  if [[ $PRL_RC -ne 0 ]]; then
    _prl_fail "$label :: hook exited $PRL_RC"; return
  fi
  if [[ "$PRL_OUT" == *"$PRL_PREFIX"* ]]; then
    _prl_fail "$label :: a root line printed"; return
  fi
  _prl_pass "$label"
}

# $1 base dir, $2 plugin copy.
check_prl_subagent() {
  local label="plugin root line: subagent-rules prints the same root line"
  local ctx
  _prl_run "$2/hooks/subagent-rules.sh" "$1/projects/demo" "$1" '{}' "$2"
  if [[ $PRL_RC -ne 0 ]]; then
    _prl_fail "$label :: hook exited $PRL_RC"; return
  fi
  ctx="$(printf '%s' "$PRL_OUT" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
  if ! printf '%s\n' "$ctx" | grep -qxF -- "$PRL_PREFIX $2"; then
    _prl_fail "$label :: no root line naming $2"; return
  fi
  _prl_pass "$label"
}

check_prl_pointer() {
  local label="plugin root line: each skill that names <plugin-root> holds one ordered pointer line"
  local clause="$PRL_CLAUSE" ir_jq f n=0 bad="" pl r1 r2
  ir_jq="$(grep -m1 -oE "jq -r '[^']+' ~/.claude/plugins/installed_plugins.json" "$PRL_TOOLKIT/commands/setup.md")"
  if [[ -z "$PRL_PREFIX" || -z "$clause" || -z "$ir_jq" ]]; then
    _prl_fail "$label :: prefix, pointer clause or installed-root expression not found"; return
  fi
  for f in "$PRL_TOOLKIT"/skills/*/SKILL.md; do
    grep -qF '<plugin-root>' "$f" || continue
    n=$((n+1))
    pl="$(grep -F -e "$clause" -e "$PRL_PREFIX" "$f")"
    r1="${pl#*"$clause"}"; r2="${r1#*"$PRL_PREFIX"}"
    if [[ "$(printf '%s\n' "$pl" | grep -c .)" -ne 1 || "$r1" == "$pl" || "$r2" == "$r1" || "$r2" != *"$ir_jq"* ]]; then
      bad="$bad $(basename "$(dirname "$f")")"
    fi
  done
  if [[ $n -eq 0 ]]; then
    _prl_fail "$label :: no skill names <plugin-root>"; return
  fi
  if [[ -n "$bad" ]]; then
    _prl_fail "$label :: skills without one ordered pointer line:$bad"; return
  fi
  _prl_pass "$label ($n skills)"
}

# $1 base dir, $2 plugin copy. Removes the copy's lib, so it runs last.
check_prl_missing_lib() {
  local label="missing lib: session-start and subagent-rules each name hooks/lib/plugin-root-line.sh as not found and print no root line"
  local hook ctx
  rm -f "$2/hooks/lib/plugin-root-line.sh"
  for hook in session-start subagent-rules; do
    _prl_run "$2/hooks/$hook.sh" "$1/projects/demo" "$1" '{"source":"startup"}' "$2"
    if [[ $PRL_RC -ne 0 ]]; then
      _prl_fail "$label :: $hook exited $PRL_RC"; return
    fi
    ctx="$(printf '%s' "$PRL_OUT" | jq -r '.hookSpecificOutput.additionalContext // empty' 2>/dev/null)"
    if ! printf '%s\n' "$ctx" | grep -qF -- "toolkit $hook: hooks/lib/plugin-root-line.sh not found"; then
      _prl_fail "$label :: $hook printed no not-found line"; return
    fi
    if printf '%s\n' "$ctx" | grep -qF -- "$PRL_PREFIX"; then
      _prl_fail "$label :: $hook printed a root line"; return
    fi
  done
  _prl_pass "$label"
}

run_plugin_root_line_checks() {
  local base copy src
  base="$(mktemp -d)" || { _prl_fail "plugin root line: mktemp -d failed"; return; }
  base="$(cd "$base" && pwd -P)"
  copy="$base/copy/toolkit"
  if ! _prl_setup "$base"; then
    _prl_fail "plugin root line: setup failed"; rm -rf "$base"; return
  fi
  for src in startup resume clear compact; do
    check_prl_session_start "$src" "repo" "$base/projects/demo" "$base" "$copy"
    check_prl_session_start "$src" "projects root" "$base/projects" "$base" "$copy"
  done
  check_prl_unset "$base"
  check_prl_subagent "$base" "$copy"
  check_prl_pointer
  check_prl_missing_lib "$base" "$copy"
  rm -rf "$base"
}
