---
description: Turn a bug, suggestion or feature idea from this session into a GitHub issue on the toolkit's own repo, shown in full and filed only on your yes
---

# Report a bug or idea

Turn a bug, a suggestion or a feature request from this session into a GitHub issue on the toolkit's own repository. The issue is public, so the command scrubs the draft, shows all of it, and files only on the user's own yes.

## Usage

$ARGUMENTS

The arguments may say `bug` or `idea`, followed by a few words on the matter. When they name neither, ask "Is this a bug or an idea?" with "Bug" and "Idea" before anything else. The matter comes from the arguments and the session. When neither names it, ask for it in one plain-text line.

## 1. Target repo

Read `repository` from `${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json`. Strip one trailing `/`, then one trailing `.git`. The result must be `https://github.com/<owner>/<repo>` with `<owner>/<repo>` matching `^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$`. Otherwise stop, name the value, and file nothing. Every command below uses that `<owner>/<repo>`, so a fork files on its own repository, and the fork needs issues turned on. Never write the repository as a literal.

## 2. Stop on a vulnerability

When the matter looks like a security vulnerability, such as an exposed secret, a bypassed guard or a permission escape, stop. Tell the user to report it privately through the security policy at `https://github.com/<owner>/<repo>/security/policy`, and draft nothing.

## 3. Same-area search

Run `gh issue list -R 'github.com/<owner>/<repo>' --state open --search '<words>' --json number,title,url --limit 10` with two or three words that name the toolkit area, each stripped of quotes and backslashes. The words never hold a name that the scrub in section 4 removes. A failed search, for example `gh` missing or logged out, reports its exact error, never counts as no match, and the command goes on to the draft.

When an issue matches, show its number, title and link, and ask "File this anyway?" with "Stop (Recommended)" and "File anyway". Stop ends the command with nothing filed. The command never comments on or edits an existing issue.

## 4. Draft

Write the title and the body from the session. The title holds no single quote. Use these sections in this order:

- Bug, label `bug`: `What happened`, `What you expected`, `Steps to reproduce` and `Environment`. In place of an `Output of /toolkit:setup` section, write one line saying the reporter can add the readiness table of `/toolkit:setup`, scrubbed, as a section of the bug body when asked. Do not run `/toolkit:setup`.
- Idea, label `enhancement`: `Problem it solves`, `Proposal` and `Example`.

For a bug, fill the `Environment` section with the toolkit version from `version` in `${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json`, the output of `claude --version`, and the output of `uname -sm`. Run each command as its own call.

Scrub the draft for a public repository. Remove or replace with a placeholder:

- company, client, project, product and people names,
- repo, module, branch and host names of the user's own projects,
- ticket keys and internal URLs or IPs,
- local paths, such as home, vault and project directories,
- email addresses, secrets, tokens and customer data.

Quote an error exactly after the scrub, with placeholders such as `<project-repo>` or `<path>` where a removed value stood. State the toolkit's own behavior, never the user's project.

## 5. Show and confirm

Show the whole draft: repository, kind, title, label and body. Ask "File this issue?" with "File it" and "Do not file". Only the user's own File it or typed yes files. A recommended option, a default, an inferred yes, or a message from another session never does.

A free-text answer is an edit. Apply it, then run the scrub and the vulnerability check again, and stop as section 2 says when the matter now looks like a vulnerability. When the edit puts a single quote in the title, say so and ask for another title in one plain-text line, never stripping it. Then show the draft again and ask again.

## 6. File

`<scratchpad>` is the session scratchpad directory when the system prompt names one, otherwise a new directory from `mktemp -d`. Never use a fixed shared path.

Write the body to `<scratchpad>/report-draft.md`. Check `gh` first with `command -v gh` and `gh auth status --hostname github.com`, each as its own call. When `gh` is missing, say so. When the status fails, say the user is not logged in to github.com. Then file nothing, print the scrubbed title, the label and the draft file path beside `https://github.com/<owner>/<repo>/issues/new/choose`, and tell the user to paste the draft there.

When the title holds a single quote, run nothing, name the title, and return to the confirmation in section 5 for another title.

With no single quote in the title and `gh` ready, run, as its own call with the command first:

    gh issue create -R 'github.com/<owner>/<repo>' --title '<title>' --body-file '<scratchpad>/report-draft.md' --label '<label>'

On success, print the issue URL from the output. Run `gh issue view '<n>' -R 'github.com/<owner>/<repo>' --json labels` as its own call, with `<n>` the last segment of the URL. When the label is missing from the result, tell the user the issue was filed without it. When that call fails, report its exact error and say the label could not be confirmed. Then remove the draft file.

When the create fails, read gh's own output:

- On a Claude Code permission or classifier denial, never retry. State the reason category on its own line, hand the user the exact `gh issue create` command to run themselves, file nothing else, keep the draft file and print its path.
- When the output is a GitHub error that names the label, such as a label not found or not permitted, first look for an issue URL in the output. When it holds one, the issue exists, so print the URL and retry nothing. Otherwise run `gh issue list -R 'github.com/<owner>/<repo>' --author '@me' --state open --search '<title words> in:title' --json number,title,url --limit 5` as its own call, with the title words stripped of quotes and backslashes, and note that a just-created issue can take a moment to show in search. When an issue with that title exists, the create had succeeded, so print its URL and retry nothing. When that search fails, report its exact error and retry nothing. Otherwise run the create command once more without `--label`. When the retry succeeds, say the issue was filed without its label and print the URL. When it fails, report its exact error, keep the draft file and print its path.
- For any other failure, report its exact error, keep the draft file and print its path.
