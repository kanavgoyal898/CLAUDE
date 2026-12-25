---
name: merge
description: Merge a pull request the user's way - /code-review, /security-review when the change needs it, fix real findings, wait for green CI on the final commit, retarget stacked child PRs, then squash merge, delete the branch and update local main. Use when the user says "merge", "approve and merge", "ship it" or "land this" about a PR or the current branch. Not for merging lists, files, dicts or data.
---

# Merge

Land one PR safely. "Merge" or "approve and merge" from the user is the go-ahead for this whole
flow. Without those words, ask before merging.

Main session only. A subagent that loads this skill stops and reports.

Never merge with failing or pending CI, never use `gh pr merge --admin` or any other bypass of
branch protection, and never merge a PR other than the one the user named.

If a workflow deploys on a push to the PR's base branch, the merge is a deploy: get the user's
approval for the `deploy` skill's plan first, then merge here.

## 1. Find the PR

Use the number the user gave, or the current branch's PR (`gh pr view --json number`). Check it:

```sh
gh pr view <n> --json state,isDraft,mergeable,baseRefName,headRefName,headRefOid,title
```

Stop and tell the user if it is closed or a draft. `mergeable` is `UNKNOWN` for a while after a
push, while GitHub computes it: wait a few seconds and ask again, up to about a minute. Stop only
on `CONFLICTING`, and offer to rebase the branch or merge its base into it; do not resolve
conflicts silently. Keep `baseRefName`: it is the base for every step below.

## 2. Review

- Run `/code-review` on the PR, always.
- Also run `/security-review` on the PR's branch when the diff touches auth, secrets,
  permissions, input or output handling, file, network or process access, CI workflows
  (`.github/`), crypto, or dependencies (manifests and lockfiles). Decide from
  `gh pr diff <n> --name-only` and the diff itself. Say which way you decided and why.
- Fix each real finding on the PR's branch, with a failing test first for a bug, then push.
  Skip a finding only with a reason you can show. After large fixes, review the new diff again.
- Note each review's result in the PR body (`gh api -X PATCH repos/{owner}/{repo}/pulls/<n>
  -F body=@<file>` when `gh pr edit` fails).

## 3. Wait for CI on the final commit

```sh
gh pr checks <n> --watch
gh pr view <n> --json headRefOid --jq .headRefOid   # must equal the commit you last pushed
```

Keep that SHA for step 5. If `gh pr checks` says no checks were reported, stop and ask the user:
the repo may have no CI yet, or a filter that skips this change, and merging without checks is
their call.

On a failure, read `gh run view <run> --log-failed`, fix it on the branch, push, and wait again.

## 4. Retarget stacked PRs

A child PR whose base is this PR's branch is closed when that branch is deleted. Before merging,
move each one to this PR's own base (`baseRefName` from step 1), not always `main`:

```sh
gh pr list --base <head-branch> --json number --jq '.[].number'
gh api -X PATCH repos/{owner}/{repo}/pulls/<child> -f base=<baseRefName>
```

`gh pr edit --base` fails for this. A moved child still carries this PR's original commits, which
the squash merge replaces with one new commit, so after the merge it shows them again or
conflicts. Tell the user which PRs moved and offer to rebase each one onto the base:
`git rebase --onto origin/<baseRefName> <this PR's old head SHA> <child-branch>`, then a
force-with-lease push, which the ask rules make the user approve.

## 5. Squash merge

```sh
gh pr merge <n> --squash --delete-branch --match-head-commit <sha> --subject "<PR title> (#<n>)"
```

`--match-head-commit` makes GitHub refuse the merge if anyone pushed after CI passed on `<sha>`;
then go back to step 3. The subject must be a conventional commit of 72 characters or fewer, including ` (#<n>)`; the
`check-commit.pl` hook blocks a longer one. Shorten the title's wording, not its type.

## 6. Clean up and report

```sh
git switch <baseRefName> && git pull --ff-only
git branch -d <head-branch> 2>/dev/null   # gh usually deletes it already
```

Check `gh pr view <n> --json state --jq .state` says `MERGED`. Report the merge commit, the
reviews and their results, the CI result, any retargeted PRs, and anything the merge leaves to
do, such as installing what the repo builds. Then stop for the user; the next PR starts only
when they say so.
