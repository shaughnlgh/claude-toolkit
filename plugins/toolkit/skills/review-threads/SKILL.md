---
name: review-threads
description: >-
  Review follow-up loop after a commit is pushed and a merge or pull request has review
  threads. Use when the user asks to go through, work through, address, or answer the
  review comments, threads, or bot findings (CodeRabbit, Copilot, human reviewers) on
  an MR or PR. Host-agnostic: glab for GitLab, gh for GitHub. Lists open threads and,
  for each, either pushes back by replying in that thread with reasoning or delegates a
  fix, never both. Once a fix commit is pushed, verify the fix, reply on the thread, and
  resolve it, on both hosts: via GraphQL on GitHub, because Copilot never resolves a
  thread itself, and via the discussions API on GitLab, because CodeRabbit resolves a
  thread only when it withdraws its own finding after a push-back reply, never after a
  plain fix push. Reports thread state after and states the merge gate: no merge
  recommendation unless all threads are resolved and the pipeline is green or, in a
  repo with no CI configuration, the host shows no check for the head. Never posts without
  the user's request in this session. The ship flow works bot threads itself through the
  ship-runner script. This skill still never mutates git. Do not fire for reviewing an MR from scratch (gitlab-mr-review) or for
  an uncommitted local diff (red-team).
---

# Review threads

Work the reviewer threads on a pushed branch's MR or PR: list them, decide fix or push back per thread, report the state, and state the merge gate. The main chat is the conductor. Fixes go to `implementer`. The human commits and pushes. Replies post only on the user's request in this session.

## 1. Locate the MR or PR

Derive the host from `git remote get-url origin`. On GitLab, fail fast with `glab api user >/dev/null`, then `glab mr view -R "<project-path>"` from the current branch, or the IID the user gives. Fetch threads with `glab api --paginate "projects/<url-encoded-path>/merge_requests/<iid>/discussions"`. On GitHub, fail fast with `gh auth status`, then `gh pr view --json number,url,headRefName,reviewDecision`. Fetch threads with `gh api graphql` over `pullRequest.reviewThreads` (fields `id`, `isResolved`, `path`, `line`, `comments(first:50){nodes{databaseId,body,author{login}}}`, plus `pageInfo { hasNextPage endCursor }`). Repeat the query with `after: <endCursor>` until `hasNextPage` is false. Never print a token.

## 2. List open threads

Present a table: thread id, author (bot name or human), `file:line`, one-line summary, state. Skip resolved threads and system notes.

## 3. Triage each thread

For each open thread decide one of two outcomes and say which.

Fix: before delegating, confirm the local checkout is on the PR or MR head branch: `git rev-parse --abbrev-ref HEAD` must equal the head ref resolved in step 1. If it does not match, stop and tell the user which branch to check out. Otherwise delegate to `implementer` per the orchestration doctrine. The human commits and pushes per git-safety.

`<plugin-root>` is `../..` from this skill's base directory when `../../.claude-plugin/plugin.json` exists there, else the path on the `Toolkit plugin root:` line in this session's context, else the installed root that `jq -r '.plugins["toolkit@shaughn-toolkit"][0].installPath' ~/.claude/plugins/installed_plugins.json` prints.

When the thread is right and is not a nit, state the class of mistake in one sentence from your own read of the code, never from the bot's text. Tell the implementer that its scope is delegated: the cited fix plus every instance of that class in lines this branch added or changed. Before delegating, ask the user to run `git fetch origin <base>`, where `<base>` is the PR or MR target branch, so the comparison base is current, because this skill never runs `git fetch` itself. The implementer takes the files from `git -c core.quotePath=false diff --name-only origin/<base>...HEAD`, reads each file's changes with `git diff origin/<base>...HEAD -- <path>`, and leaves an instance in unchanged code alone. It skips deleted files and the hands-off paths, which are the CI configuration paths `.github/`, `.gitlab-ci.yml`, `.gitlab/`, `.circleci/` and `Jenkinsfile`, every `ciScripts` path, which is each script file that a CI configuration step runs, such as `verify.sh` from `run: bash ./verify.sh`, and each path on the plan note's `Protected paths:` line under Affected Files when the change has a plan note. This is the list the ship flow builds as `protectedPaths` and names at `<plugin-root>/skills/ship-flow/SKILL.md` sections 3 and 7. Fix a nit at its cited line only.

Once the fix commit is pushed, verify the fix on disk, reply `Fixed in <short sha>: <what changed>` on the thread, and resolve it. The on-disk check covers each swept instance as well as the cited fix: read each instance the implementer reports and confirm the change is in place at that file and line. The reply also names each other instance fixed as `Same class also fixed at <file>:<line>`, and names only an instance the on-disk check found fixed. Leave an instance the check did not find fixed out of the reply and report it to the developer instead. This rule holds on both hosts: neither bot resolves a thread from a fix push alone. Copilot never resolves a thread itself. CodeRabbit resolves a thread only when it withdraws its own finding after a push-back reply, not after a plain fix push.

GitHub:

`gh api graphql -f query='mutation($id:ID!,$body:String!){addPullRequestReviewThreadReply(input:{pullRequestReviewThreadId:$id,body:$body}){comment{id}}}' -f id=<thread-node-id> -f body='Fixed in <short-sha>: <what-changed>'`

`gh api graphql -f query='mutation($id:ID!){resolveReviewThread(input:{threadId:$id}){thread{isResolved}}}' -f id=<thread-node-id>`

GitLab:

`glab api --method POST "projects/<path>/merge_requests/<iid>/discussions/<id>/notes" --field body=@<file>`

`glab api --method PUT "projects/<path>/merge_requests/<iid>/discussions/<id>" --field resolved=true`

A human reviewer's threads resolve on their own confirmation, never on the skill's behalf.

Push back: reply in that thread with the reasoning and the evidence (`file:line`, a test, a doc). Post only after the user asks to post in this session, on both hosts. GitLab: `glab api --method POST "projects/<path>/merge_requests/<iid>/discussions/<id>/notes" --field body=@<file>`. GitHub: `gh api --method POST "repos/<owner>/<repo>/pulls/<n>/comments/<comment-id>/replies" -F body=@<file>`, where `<comment-id>` is the comment's `databaseId` from the thread fetch, not the GraphQL node id. Show the reply text before posting. Never resolve a pushed-back thread on the reviewer's behalf: a bot that agrees with the push back withdraws its own finding and resolves the thread itself, and a bot that disagrees replies, and that reply gets triaged like a new thread.

## 4. Report thread state

After the round, re-fetch and report three lists: fixed (awaiting re-review), pushed back (awaiting the reviewer), open (not addressed, with the reason). Report the pipeline state: GitLab `glab ci status --branch <source branch of the MR>`, GitHub `gh pr checks <number>`, using the MR's source branch or the PR number resolved in step 1, never the current-branch default.

## 5. Merge gate

Recommend a merge when every thread is resolved and the pipeline is green, or when every thread is resolved, the repo carries no CI configuration by the `ship-flow` skill's section 3 `noCiConfig` read, and the host shows no check for the head. Otherwise name the failing condition and stop. Never run a merge.

## Boundary

`gitlab-mr-review` reviews an MR from scratch. `red-team` reviews the local uncommitted slice. This skill runs after push and works the reviewer's threads. It never stages, commits, pushes, or merges. The ship flow works bot threads itself through the ship-runner script. Its automatic thread mode posts and resolves pushbacks as the user's advance choice through the `thread_mode` run option, and this skill's own push-back rules above stay as written. This skill still never mutates git. Posting a reply is an external side effect and follows the execution guardrails: preview, then post only on the user's request.
