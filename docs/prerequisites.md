# Prerequisites

The toolkit shells out to a few CLIs rather than holding any credentials of its own. Each is a one-time install and auth on your machine; after installing the plugin, `/toolkit:setup` checks every one of these and reports exactly what is missing.

### Claude Code

The `agent-model.sh` hook adds an `effort` field to Agent tool calls. The toolkit is tested on the Claude Code version that `/toolkit:setup` check 8 names, and whether an older Agent tool accepts the field is untested. Check 8 compares `claude --version` against the tested version.

Worker sessions need three things:

- A Claude Code CLI whose `claude --help` lists `--bg`. `/toolkit:setup` check 5 looks for it, and a session without it is not a lead and runs every flow in its own session.
- A repo you have opened in Claude Code once and whose trust prompt you accepted, because `claude --bg` refuses an untrusted repo and trust does not pass down from a parent directory. Crawl checks this with `worker-spawn.sh --check` before it proposes the first worker and, when the repo is not trusted, asks you to open `claude` in that folder once and accept its trust prompt. Only that prompt records trust, and the toolkit never writes Claude Code's settings file.
- On macOS, when the vault sits in a protected folder such as Documents or iCloud Drive, Claude Code's background host granted access to that folder in System Settings, Privacy & Security. The host asks for that access separately from the terminal, so a worker session can fail with `Operation not permitted` on a vault that the lead reads.

### gh (GitHub CLI)

The official GitHub CLI. Sessions use it for read-only PR and CI checks on GitHub-hosted repos. The ship flow uses it to open a PR, watch its checks, reply to and resolve bot review threads, and merge. On a repo whose tracker is `github` (github.com, or a host that `~/.claude/toolkit-trackers.json` maps to `github`), the ticket question's create answer runs `gh issue create` after the user's yes to a draft it showed.

Install:

```sh
brew install gh
```

Authenticate (one-time, interactive):

```sh
gh auth login
```

A GitHub Enterprise host that `~/.claude/toolkit-trackers.json` maps to `github` needs its own login: `gh auth login --hostname <host>`.

### glab (GitLab CLI)

The official GitLab CLI. The gitlab-mr-review skill fetches MR metadata and diffs through it and posts review comments with its token, so review sessions never handle raw GitLab credentials. The ship flow uses it to open an MR, watch its pipeline, reply to and resolve bot review threads, and merge.

Install:

```sh
brew install glab
```

Authenticate (one-time, interactive; stores the token in glab's own config):

```sh
glab auth login
```

### jira (jira-cli)

A community Jira CLI (ankitpokhrel/jira-cli, chosen over Atlassian's official acli — see `docs/decisions/0001` for the trade-offs). The jira skill fetches tickets through it and turns them into verbatim planning briefs, so a pasted ticket URL becomes a plan input with no copy-paste. Unlike gh and glab it has no login flow: it only consumes a pre-provisioned API token from your environment, which is exactly why it was picked — no stored credential, stateless per invocation.

The jira skill also creates a ticket on the user's yes to a draft it showed, when the ticket question's create answer reaches a Jira project (see the ticket question ADR in `docs/decisions/`). The ticket question uses Jira on a repo whose session carries project rules that name ticket key prefixes, with jira-cli configured, and `~/.claude/toolkit-trackers.json` sets the tracker for any other repo, as the `plan-guide` skill's Run options section defines.

Auth is token-first: `jira init` itself makes authenticated API calls, so the token must exist before init runs.

**1. Install:**

```sh
brew install jira-cli
```

**2. Create an API token** in [Atlassian account settings → Security → API tokens](https://id.atlassian.com/manage-profile/security/api-tokens).

**3. Check your shell.** Steps 4 and 5 use `~/.zshrc`, which is correct for zsh, the macOS default. Run this to confirm that's you:

```sh
echo $SHELL
```

If it prints something else, use the same steps with the filename swapped: bash on macOS → `~/.bash_profile` (Terminal starts login shells, which never read `~/.bashrc`), bash on Linux → `~/.bashrc`, fish → `~/.config/fish/config.fish` (and write the export as `set -x JIRA_API_TOKEN "<your token>"`).

**4. Open the file in an editor** — deliberately an editor, never `echo` a token on a command line, it lands in shell history:

```sh
${EDITOR:-nano} ~/.zshrc
```

Add this line, with your token pasted in:

```sh
export JIRA_API_TOKEN="<your token>"
```

**5. Reload the file** so the export is live in this session:

```sh
source ~/.zshrc
```

**6. Run the one-time config** (asks for server URL, login email, default project and board):

```sh
jira init
```

Never commit or print the token; the toolkit references it by name only.

### jq

jq 1.6 or later, the release that added `IN`, is required. `resolve-models.sh` needs it, and every plan, execute, ship, red-team and gitlab-mr-review launch stops with the resolver's error when the resolver cannot run. `watch-mr.sh`, the ship flow's pipeline and review watcher, needs it too. Without jq, `agent-model.sh` adds no model or effort to an Agent-tool spawn and says so in a `systemMessage`.

```sh
brew install jq
```

### python3

Required by the planning workflow's scripts (vault config resolution, the plan validator, and topic recall, which the session-start hook also runs); no third-party packages are needed. macOS ships a python3 with the developer tools; the Homebrew one works too:

```sh
brew install python3
```

The state file needs Python 3.9 or later linked against SQLite 3.35.0 or later. The SQLite floor exists because a layout down step must be able to drop a column, and `ALTER TABLE ... DROP COLUMN` arrived in SQLite 3.35.0. The floor leaves out a Python linked against an SQLite older than March 2021. `/toolkit:setup` check 5 proves both floors with `state.py check-env`. When SQLite is below the floor, install a Python linked against a newer SQLite. The Claude config dir, which holds the state file, must sit on a local disk, because SQLite's WAL mode needs one host and a local disk, so keep it out of a synced or network folder.

