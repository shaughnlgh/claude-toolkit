---
title: Validation Steps declare what they cover
summary: A Validation Step may name the repo paths it covers on a Covers line, so a middle validation pass reruns only the steps a tree change reaches, the first and last passes stay full, and a paid or slow step marked once runs in one pass only.
type: decision
status: active
owner: Shaughn
last_reviewed: 2026-12-18
---

# 0038. Validation Steps declare what they cover

Date: 2026-12-18

Status: Accepted

## Context

The execute runner ran every Validation Step in each validation pass: the first pass, the pass after the one validation fix, and the final pass after the doc pass. A middle pass re-proved steps that no fix could have touched, and a paid or slow real-use step would run in every pass. A fix after the final pass, in execute-flow section 8 or in the ship run's carried fix, ran no Validation Step at all.

## Decision

- A Validation Step may carry one body line `Covers: <path>, <path>`, with repo-relative files or directories ending in `/`, no globs, and each repo's root prefix on a several-repos note. `validate-plan.py` holds the one parser, which `plan-index.py` loads, and both it and plan-critic refuse an empty line, a duplicate entry, a glob, an absolute path and a `..` segment.
- The first validation pass runs every step. A middle pass reruns a step when it declares nothing usable, did not pass last time, or a path whose content hash changed since its last real result equals or sits under one of its entries, and carries every other step's result forward with the pass it came from. Changed paths come from tree captures with per-path content hashes in `slice-capture.py`, never from a worker's own list.
- The last pass runs every step that has no real result on the final tree. A carried result never counts as a pass of the final tree.
- A step marked `[once]` runs in exactly one pass, its own `verify:once` pass on the final tree. A failed once step is held, and it runs again only after the user's `Once step rerun:` line.
- A section 8 fix reruns only the steps its changed paths reach, and the report names every step it did not rerun.
- The ship run's carried fix gets the same scoped validation at its Record, and the ship opening stops the run at mr with `carried-validation` until that validation passes or the user accepts each failed step.

## Rationale

On a run of the size that motivated this, each middle pass reran about 35 minutes of suites no fix could reach, and a paid step would have run three times. The full first and last passes keep one complete proof of the tree, so a wrong declaration delays a failure to the last pass instead of shipping it.

## Alternatives weighed

- A scoped last pass. It saves more time and gives up the one full proof of the final tree.
- Reuse of recorded passes on a journal resume. It saves a pass on a resume and needs a tree identity rule for each recorded result.
- Globs in Covers lines. They need a matcher in two languages and make a wrong declaration harder to check.

## Consequences

- The match rule exists twice, as `reaches` in `plan-index.py` and in `execute-runner.js`, because workflow scripts share no module, and `verify.sh` pins both names.
- A wrong declaration can let a broken step pass a middle pass or a fix after the last pass. The full last pass, the carried validation cap, the PR review and CI are the remaining catches.
- The carried validation cap holds every repo of a several-repos note at mr while any repo's carried fix waits, and adds one ship ask to a plan with a `Finding for the PR:` line.
- [context-workflow-script-authoring.md](../context/context-workflow-script-authoring.md) holds the runner passes and [context-ship-flow-constraints.md](../context/context-ship-flow-constraints.md) the carried validation cap.
