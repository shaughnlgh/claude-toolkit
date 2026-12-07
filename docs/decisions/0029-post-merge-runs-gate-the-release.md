---
title: Post-merge runs gate the release
summary: The ship flow reads every workflow run or pipeline that the push of the merge commit starts before it tags, reruns a failed one once, and holds the tag and the release entry while one stays red, and the closing step makes the same read.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-07
---

# 0029. Post-merge runs gate the release

Date: 2026-12-07

Status: Accepted

Amends [0006](0006-ship-flow-merges-unattended.md): the ship stages after the merge read the post-merge runs before the tag stage.

## Context

The ship flow stopped watching at the merge. A workflow that runs only on a push to the default branch, such as a site deploy, starts after the merge commit exists, so no check can gate the merge on it. Three site deploys failed after their merges, and the flow had no read of them. A tag is pushed once and never moved, so a tag made over a failed run stays.

## Decision

The ship flow reads the runs that the push of the merge commit started on the merge target before it makes the tag. It reruns the failed jobs of a red run once, and it holds the tag and the release entry while a run stays red or pending. The closing step reads the same runs for a merged plan whatever the plan note's ceiling, and each merge commit gets at most one rerun across every ask and the closing step.

- Every run the push started counts, and toolkit code names no workflow.
- A repo with no push-triggered CI configuration on the merge target or in the slice waits for nothing. A repo with one waits up to 2 minutes for a run to appear, and no run after that passes, because a path filter can rightly start none.
- The rerun is the host's failed-jobs rerun of the run, never a fresh dispatch, and `postMergeRerun`, set from the note's `rerun yes` record or an earlier result of the ask, keeps one merge commit to one rerun.
- The rerun runs only while the merge target still points at the merge commit, because a rerun of a superseded commit could deploy over a newer one.
- A red run is a blocked reason by name at the top of the ship report and the closing report, with its workflow name, its conclusion and whether it was rerun.
- The GitHub rerun permission reaches a machine only through the `/toolkit:setup` consent list, and no script writes a settings file. GitLab's pipeline retry gets no allow rule, because a wildcard rule for it would also match other API POST calls. Without the permission, the stage reruns nothing and reports the command as a blocked reason.

## Rationale

A post-merge run cannot gate the merge, so the release is the last point that can still hold. A pushed tag is never moved, which puts the read before the tag. The closing step covers a merge the user made, where no ship run read the runs.

## Alternatives considered

- A live release notes page fetch. It needs a new repo line, a fetch allowlist and a wait on the host's page cache.
- A fresh workflow dispatch in place of a rerun. A dispatch runs the branch head, which a later commit may have moved, not the merge commit.
- A check after the tag. It can only report, because the tag stays.

## Consequences

- A merged run on a repo with push-triggered CI waits in the runner up to about 18 minutes plus the rerun when the first read is red, because the watch and the rewatch after the rerun each have a 9-minute bound. A run still pending at a bound hands the wait to the conductor's background watcher.
- A red post-merge run stops the tag and the release entry but never the cleanup, so a later run starts at the release stage on the same merge commit.
- A failed `pages` deploy is recovered by a rerun of its failed deploy job, which reuses the one built artifact because the workflow builds and deploys in separate jobs and keeps that artifact for 7 days.
