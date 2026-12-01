---
title: Watch MR script
summary: The host API behavior `watch-mr.sh` works around and the head, pipeline, and suite rules a change to the script must keep.
type: context
status: active
owner: Shaughn
last_reviewed: 2026-11-10
source_refs:
  - plugins/toolkit/scripts/watch-mr.sh
  - plugins/toolkit/scripts/tests/watch-mr/
---
<!-- managed-by: toolkit -->

# Watch MR script

`scripts/watch-mr.sh` waits on one GitLab MR or GitHub PR until its pipeline settles, a bot review lands, or a bot review in progress ends. Its arguments, status lines, and exit codes are in [scripts.md](../scripts.md). This page lists the host behavior the script works around and the rules a change to the script or its suite must keep.

## Host API behavior

- `gh pr checks --json` prints JSON and exits 0 whatever state the checks are in. Exit code 8 for pending checks applies only without `--json`, so the script reads the `bucket` field of each check, never the exit code.
- With no checks at all, `gh pr checks` exits 1 and prints `no checks reported on the '<branch>' branch`. The script treats that message as an empty check list and any other failure as a failed round.
- GitLab timestamps carry a UTC offset, such as `+02:00` on `committed_date`, so the script orders them by a parsed epoch, never by a string compare. jq's `fromdateiso8601` accepts neither fractional seconds nor an offset, so the `ts` helper in the script's jq prelude parses both itself.
- The GitHub REST reviews endpoint returns a bot login with a `[bot]` suffix, such as `coderabbitai[bot]`, and GraphQL returns the bare login. The `isbot` helper strips a trailing `[bot]` from both the author login and each `--bot` value before it compares them.
- With `--bot` logins given, they are an allowlist on either host and the host's own bot flag is ignored. The GitLab notes API's basic user object carries no `bot` field, so GitLab threads mode requires `--bot`.
- CodeRabbit edits one summary issue comment in place. That comment carries `<!-- This is an auto-generated comment: review in progress by coderabbit.ai -->` only while a review runs, and other markers, such as `summarize`, at other times, so review mode reads the marker text, never the comment's presence.
- A finished CodeRabbit review on GitHub is a PR review whose `commit_id` is the head commit, so review mode lands it the way threads mode does.
- Copilot posts a `COMMENTED` review on the head commit whose body says it did not review, such as `Copilot was unable to review this pull request because the user who requested the review has insufficient remaining quota.`, `Copilot encountered an error and was unable to review this pull request.`, or `Copilot wasn't able to review any files in this pull request.` The `refusal` helper in the jq prelude reads the first 1000 characters of the body and returns its opening sentence when that sentence starts `Copilot ` and reaches the refusal phrase within 40 more characters, with whitespace joined to single spaces and cut at the first period after `this pull request`, and `refused` tests for it. The start anchor keeps a real review that quotes the phrase later in its body a review, and the 1000-character cut keeps the regex cheap on a long body.
- A rate-limited CodeRabbit posts a note that carries the marker `rate limited by coderabbit.ai` and a sentence such as `<user> has exceeded the limit for the number of commits or files that can be reviewed per hour.` The `refusal` helper's second branch matches a body that holds that marker and returns that sentence, read anywhere in the body because the marker sits in an HTML comment before it. The wording comes from a CodeRabbit note on a GitHub PR, so a GitLab note in other words still lands as a review.
- GitLab threads mode never lands a note that carries the in-progress marker, because the first bot note after the anchor can be the in-progress note.
- CodeRabbit posts on GitLab as the user that owns its token, a service account the installer names or a group access token bot with a generated username, and the note's author object says neither. GitLab review mode without `--bot` therefore counts the marker from any author, and a plain note that quotes the marker holds every wait busy until the bound. A GitLab ship run that uses CodeRabbit names its login through the ask's `botAuthors` or through the host's entry in `~/.claude/toolkit-review-bots.json`, which the ship flow passes as `botLogins`.
- `glab` resolves the GitLab host from the git remote of the working directory, else from its default host, so a caller runs the script from the repo.

## Head matching

- `same_head` matches the head by prefix on the first round, then stores the full head and matches it exactly on every later round. A short `--sha` therefore works, and a second commit that shares the prefix mid-wait reads `MOVED`.
- A head that does not match `^[0-9a-f]{40,64}$` counts as a failed round, the same as a failed `gh` or `glab` call, never as a match.

## Pipeline states

- On GitLab, pipeline status `success` reads `GREEN` at once, `skipped` reads `NONE`, and `failed` or `canceled` reads `RED` naming the failed own jobs and bridges. When none of them failed, the watch reads the external statuses too: a pipeline that failed only through a status named with `--review-status` reads `GREEN`, and any other cause reads `RED` with the names of the failed unlisted statuses, if any. On any other status the watch reads the own set, the jobs and bridges outside the `external` stage, and the external statuses.
- The external statuses come from the commit statuses API, `repository/commits/:sha/statuses?pipeline_id=<pid>&all=true`, with no `ref`. The watch keeps the entries whose name matches no own job or bridge and reduces them to the latest entry per name, because `all=true` also returns earlier attempts. A retried own job's earlier entry matches an own name and never counts as external.
- A finished blocking failure among the own set reads `RED` once every own job has finished, whatever an external status shows, and a finished failed external status reads `RED` beside it. `GREEN` needs every own job and bridge finished green and every external status finished, except the names given with `--review-status`, which the repo lists on a `Review statuses:` line in its `CLAUDE.md`. An unlisted external status that still runs holds the watch, so it ends `STUCK` and never `GREEN`.
- With `--pipeline <id>` on GitLab, the watch reads that pipeline in place of the MR's head pipeline, so a branch pipeline that GitLab still lists as the head pipeline never answers for it. The MR read still runs first, so a moved head ends the watch `MOVED`. A pipeline whose `sha` is not `--sha` reads as no pipeline.
- A statuses reply that lacks the name of any own job or bridge is a failed round, because the reply may also miss external statuses. Five such rounds in a row exit 3 with that line on stderr. A GitLab older than 17.9 ignores `pipeline_id`, which this check does not catch.
- The stuck check counts a job whose status is `manual` as settled, so a pipeline that waits only on a blocking manual job reads `STUCK` once the stuck window passes.
- `STUCK` needs a non-empty list in which every entry is settled: on GitHub the Actions runs for the commit, read with `gh run list --commit <sha> --limit 100`, and on GitLab the own jobs and bridges, with every external status settled too. An empty list never reads as stuck, and a running bridge reads as still open.
- `--none` reads `at_bound`, which each pipeline round sets from its own read, so the early `NONE` fires only while the last read showed no check or pipeline for the sha, and a check seen inside the window runs on to `--bound`. The suite's case whose checks appear after the window and its case whose pending check shows before it guard both sides.

## Refusal reviews

- A refusal can sit on the head before another listed bot posts its review, so a refusal never ends a wait on sight. Both modes on both hosts land the first bot review or listed-bot note on the head that is not a refusal. Threads mode reads `UNREVIEWED` at once only when every `--bot` login refused, review mode only when its settle window ends, and both at the bound. On GitLab, `gl_landed` keeps the listed-bot notes from the anchor on in `gl_notes`, lands the first that is not a refusal, and keeps the first refusal in `unrev`. GitLab review mode reads notes only with `--bot` given, so the refusal code never runs until a review bot login is listed for the host. The suite's later-round cases guard that hold.

## Testing the script

- `tests/watch-mr/run-tests.sh` cleans its temp directory with a `trap 'rm -rf "$W"' EXIT` line. The toolkit's `block-dangerous-commands.sh` hook refuses any Bash command whose text holds a recursive force `rm` aimed at a `$VAR` expansion, heredoc bodies included. An agent must therefore write or edit a suite file that holds that line with the Write or Edit tool, never through a Bash heredoc.

## Related docs

- [scripts.md](../scripts.md) for the arguments, status lines, exit codes, landing rules, and the test command.
- [context-ship-flow-constraints.md](context-ship-flow-constraints.md) for how the ship runner and the ship-flow conductor call the script.
- [hooks.md](../hooks.md) for what `block-dangerous-commands.sh` refuses.
