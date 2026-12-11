---
title: Plugin packaging
summary: What the installed toolkit plugin contains, why a file inside the plugin must not link to a file at the repo root, how a skill, command, or agent names the plugin root of the copy Claude Code loaded, and the length cap on a skill listing.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-12-11
source_refs:
  - .claude-plugin/marketplace.json
  - plugins/toolkit/
  - plugins/toolkit/commands/report-bug.md
  - plugins/toolkit/hooks/lib/plugin-root-line.sh
  - verify.sh
---
<!-- managed-by: toolkit -->

# Plugin packaging

The marketplace entry in `.claude-plugin/marketplace.json` sets the source of the `toolkit` plugin to `./plugins/toolkit`. Claude Code installs a copy of that directory alone, so no file at the repo root, such as `docs/`, `README.md`, `VERIFY.md`, or `verify.sh`, reaches an install.

## Links from plugin files

- A skill, command, doctrine, rule, or agent file must not link to a repo-root file. The link resolves in the repo and dangles in every install. Name the file in prose as a repo file that the plugin does not ship, as the `crawl` skill does for the brief template, or move the content under `plugins/toolkit/`. A skill or doctrine file never sends its reader to a repo-only doc for a fact the reader needs, because an install user has no such doc. A `verify.sh` check fails when a file under `skills/` or `doctrine/` names `docs/scripts.md`, `ADR 0001`, the repo's `docs/decisions/`, or the plugin registry rationale for a workflow script's name, which [context-workflow-script-authoring.md](context-workflow-script-authoring.md) holds.
- A skill reaches another plugin file through its plugin root, such as `<plugin-root>/skills/plan-guide/SKILL.md` or `<plugin-root>/workflows/<name>.js`, and never by a bare `../..` or `../<name>/` path, because a `/toolkit:override` copy under `~/.claude/skills/<name>/` resolves such a path inside `~/.claude/`. A `verify.sh` check fails when a skill line outside its pointer line carries such a path.
- A command cannot read a repo-root file at run time, because an install holds only `plugins/toolkit/`. That covers `.github/ISSUE_TEMPLATE/` and `SECURITY.md`, and a relative path in a command resolves against the user's own project, not the plugin. `commands/report-bug.md` therefore lists the issue sections inline instead of reading the templates, and a `verify.sh` check compares those lists with the `##` headings of `.github/ISSUE_TEMPLATE/bug_report.md` and `feature_request.md`, apart from the setup output heading.
- Open item: `commands/setup.md` points at `docs/overrides.md`, and `doctrine/orchestration.md` points at `docs/hooks.md` and `docs/prerequisites.md`.

## Plugin root

- A skill that names `<plugin-root>` defines it in one pointer line: `../..` from the skill's base directory, the directory that holds its `SKILL.md`, when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in the session's context, else the installed root, resolved from `~/.claude/plugins/installed_plugins.json` with the `jq` expression of the setup CLAUDE.md blocks.
- The base-directory root comes first because the base directory follows the copy Claude Code loaded, a `claude --plugin-dir` copy included, so each plugin copy resolves its own root however many root lines a session holds. It also wins over a CLAUDE.md line, because the global CLAUDE.md blocks that `/toolkit:setup` writes resolve the installed root for calls outside the toolkit. Every plugin copy, the installed one, a `--plugin-dir` copy and the repo's `plugins/toolkit`, carries the manifest, and a user's `~/.claude/` can hold a `scripts/` directory of its own, so the test names the manifest.
- The injected line comes second. `session-start.sh` and `subagent-rules.sh` print `Toolkit plugin root: <path>` with `CLAUDE_PLUGIN_ROOT` before their rules block, and `hooks/lib/plugin-root-line.sh` is the one definition of the line. It serves a `/toolkit:override` copy under `~/.claude/skills/<name>/`, whose `../..` resolves as `~/.claude` and holds no manifest. The installed root comes last, for an override copy in a session whose context lacks the injected line, as with hooks off.
- `plugin_root_line` in `hooks/lib/plugin-root-line.sh` prints nothing and returns 1 when `CLAUDE_PLUGIN_ROOT` is unset or names no directory. Both hooks add the line before their rules block, so a plugin copy with no `rules/` still gets it, and `subagent-rules.sh` prints nothing at all only when `CLAUDE_PLUGIN_ROOT` is empty. When the lib itself is missing and `CLAUDE_PLUGIN_ROOT` is set, each hook prints a line saying the lib was not found, so no root line was injected and a skill pointer line falls through to the installed root. The lib also holds `PLUGIN_ROOT_POINTER_CLAUSE`, the clause that opens each skill's pointer line. `verify.sh` and `hooks/tests/plugin-root-line-check.sh` read the prefix from `PLUGIN_ROOT_PREFIX` and the clause from `PLUGIN_ROOT_POINTER_CLAUSE` in that lib, and the installed-root `jq` expression from `commands/setup.md`, so neither check hard-codes them.
- A `verify.sh` check fails when a skill that names `<plugin-root>` lacks exactly one pointer line that holds the manifest clause, the injected line's prefix and the installed root's `jq` expression in that order, and when a plugin file carries the retired plugin-root precedence sentence. A hooks suite case holds the skills to the same pointer line.
- A command or an agent names its root as `${CLAUDE_PLUGIN_ROOT}`, because Claude Code substitutes the loaded copy's root in command and agent bodies and gives neither a base directory. A Read of a command file substitutes nothing, so `commands/topic.md`, which skills Read, defines the root for both cases. An agent copy under `~/.claude/agents/` gets no substitution, so an agent that runs a plugin script tests `$PLUGIN_ROOT/.claude-plugin/plugin.json` and falls back to the installed root the same way, as `agents/frontend-designer.md` does, and a `verify.sh` check holds that block to it.
- The CLAUDE.md blocks in `commands/setup.md` keep the `jq` resolution of the installed root and never carry `${CLAUDE_PLUGIN_ROOT}`, because the user's file would pin one version's path. A `verify.sh` check fails when a file under `skills/`, `agents/` or `commands/` other than `commands/setup.md` names `installed_plugins.json`, with two allowances. A skill's or an agent's plugin manifest fallback is the one allowed read of the toolkit root. A line whose only plugin read is `.plugins[][0].installPath` passes, because it lists every plugin's root to find a file in another plugin.

## Skill listing

- Claude Code truncates a skill's `description` plus `when_to_use` at 1,536 characters in the skill listing, so a trigger phrase past that point never reaches the model. A `verify.sh` check counts the two folded frontmatter values of every `skills/*/SKILL.md` and fails when one skill exceeds the cap. A skill that needs more detail moves it into the body.

## Related docs

- [skills.md](../skills.md) for what each skill does.
- [context-workflow-script-authoring.md](context-workflow-script-authoring.md) for the `toolkit:` namespace that skills and workflow scripts share.
