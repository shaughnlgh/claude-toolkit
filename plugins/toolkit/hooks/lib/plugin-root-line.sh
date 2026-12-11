# Sourced by session-start.sh and subagent-rules.sh: the one definition of the injected plugin root line that skills point at, and of the clause that opens each skill's pointer line, which verify.sh and the hooks suite read.
PLUGIN_ROOT_PREFIX='Toolkit plugin root:'
PLUGIN_ROOT_POINTER_CLAUSE="\`<plugin-root>\` is \`../..\` from this skill's base directory when \`../../.claude-plugin/plugin.json\` exists there"
plugin_root_line() {
  [ -n "${CLAUDE_PLUGIN_ROOT:-}" ] && [ -d "$CLAUDE_PLUGIN_ROOT" ] || return 1
  printf '%s %s\n' "$PLUGIN_ROOT_PREFIX" "$CLAUDE_PLUGIN_ROOT"
}
