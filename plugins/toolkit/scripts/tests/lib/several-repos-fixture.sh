# Sourceable builder of a several-repos layout for test suites. Needs git. No network.
# several_repos_fixture <base dir> builds, under the base dir:
#   projects/            the projects root, which is no git checkout
#   projects/<repo>      a main checkout on main with a bare origin at origins/<repo>.git and origin/HEAD set to main,
#                        for SR_REPO1 (shop) and SR_REPO2 (payments)
#   projects/<repo>/.claude/worktrees/<SR_PLAN>   the plan worktree on that repo's plan branch
#   vault/plan - <SR_PLAN>.md   a plan note whose repos: names both repos
# and sets SR_PROJECTS, SR_PLAN, SR_NOTE, SR_REPO1, SR_REPO2, SR_MAIN1, SR_MAIN2, SR_WT1, SR_WT2, SR_BRANCH1, SR_BRANCH2.
# It records no worktree fact. Returns non-zero when a step fails or the projects root sits inside a checkout.

# $1 main checkout, $2 bare origin, $3 plan branch, $4 worktree
_sr_repo() {
  git init -q -b main "$1" && git init -q --bare -b main "$2" || return 1
  git -C "$1" -c commit.gpgsign=false -c user.name=t -c user.email=t@t.invalid commit -q --allow-empty --no-verify -m init \
    && git -C "$1" remote add origin "$2" && git -C "$1" push -q origin main && git -C "$1" remote set-head origin main \
    && git -C "$1" worktree add -q -b "$3" "$4" main
}

several_repos_fixture() {
  local base
  base=$(cd "$1" && pwd -P) || return 1
  SR_PROJECTS="$base/projects" SR_PLAN=example-feature SR_REPO1=shop SR_REPO2=payments
  SR_MAIN1="$SR_PROJECTS/$SR_REPO1" SR_MAIN2="$SR_PROJECTS/$SR_REPO2"
  SR_WT1="$SR_MAIN1/.claude/worktrees/$SR_PLAN" SR_WT2="$SR_MAIN2/.claude/worktrees/$SR_PLAN"
  SR_BRANCH1="feature/$SR_PLAN-$SR_REPO1" SR_BRANCH2="feature/$SR_PLAN-$SR_REPO2"
  SR_NOTE="$base/vault/plan - $SR_PLAN.md"
  mkdir -p "$SR_PROJECTS" "$base/origins" "${SR_NOTE%/*}" || return 1
  ! git -C "$SR_PROJECTS" rev-parse --git-dir >/dev/null 2>&1 || return 1
  {
    _sr_repo "$SR_MAIN1" "$base/origins/$SR_REPO1.git" "$SR_BRANCH1" "$SR_WT1" \
      && _sr_repo "$SR_MAIN2" "$base/origins/$SR_REPO2.git" "$SR_BRANCH2" "$SR_WT2"
  } >/dev/null 2>&1 || return 1
  cat > "$SR_NOTE" <<EOF
---
repo: $SR_REPO1
status: in-progress
ceiling: merge
branch:
repos:
  - repo: $SR_REPO1
    branch: $SR_BRANCH1
    mr:
  - repo: $SR_REPO2
    branch: $SR_BRANCH2
    mr:
---
# Plan: $SR_PLAN

## Plan Changes During Execution
EOF
}

# Optional, after several_repos_fixture: several_repos_facts <session id> <scratchpad> records each repo's worktree fact through
# worktree-fact.py record as that session, under the caller's TOOLKIT_STATE_DIR.
several_repos_facts() {
  local wf out
  wf="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd -P)/worktree-fact.py"
  out="$(CLAUDE_CODE_SESSION_ID="$1" python3 -I "$wf" record --scratchpad "$2" --plan "$SR_PLAN" --path "$SR_WT1" --branch "$SR_BRANCH1")" \
    && [ "${out%% *}" = RECORDED ] \
    && out="$(CLAUDE_CODE_SESSION_ID="$1" python3 -I "$wf" record --scratchpad "$2" --plan "$SR_PLAN" --path "$SR_WT2" --branch "$SR_BRANCH2")" \
    && [ "${out%% *}" = RECORDED ]
}

# Optional, after several_repos_fixture: <name> becomes a repo under the projects root with a plan worktree, no note line, and SR_MOD_MAIN, SR_MOD_WT and SR_MOD_BRANCH set.
several_repos_module() {
  SR_MOD_MAIN="$SR_PROJECTS/$1" SR_MOD_WT="$SR_PROJECTS/$1/.claude/worktrees/$SR_PLAN" SR_MOD_BRANCH="feature/$SR_PLAN-$1"
  _sr_repo "$SR_MOD_MAIN" "${SR_PROJECTS%/*}/origins/$1.git" "$SR_MOD_BRANCH" "$SR_MOD_WT" >/dev/null 2>&1
}
