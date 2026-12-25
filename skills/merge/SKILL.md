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

## 1. Find the PR

Use the number the user gave, or the current branch's PR (`gh pr view --json number`). Check it:

```sh
gh pr view <n> --json state,isDraft,mergeable,baseRefName,headRefName,headRefOid,title
```

Stop and tell the user if it is closed, a draft, or not mergeable (conflicts). For conflicts,
offer to rebase or merge `main` into the branch; do not resolve them silently.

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

On a failure, read `gh run view <run> --log-failed`, fix it on the branch, push, and wait again.

## 4. Retarget stacked PRs

A child PR whose base is this PR's branch is closed when that branch is deleted. Before merging,
move each one to `main`:

```sh
gh pr list --base <head-branch> --json number --jq '.[].number'
gh api -X PATCH repos/{owner}/{repo}/pulls/<child> -f base=main
```

`gh pr edit --base` fails for this. Tell the user which PRs moved; each now needs its own merge.

## 5. Squash merge

```sh
gh pr merge <n> --squash --delete-branch --subject "<PR title> (#<n>)"
```

The subject must be a conventional commit of 72 characters or fewer, including ` (#<n>)`; the
`commit-message.pl` hook blocks a longer one. Shorten the title's wording, not its type.

## 6. Clean up and report

```sh
git switch main && git pull --ff-only
git branch -d <head-branch> 2>/dev/null   # gh usually deletes it already
```

Check `gh pr view <n> --json state --jq .state` says `MERGED`. Report the merge commit, the
reviews and their results, the CI result, any retargeted PRs, and anything the merge leaves to
do, such as installing what the repo builds. Then stop for the user; the next PR starts only
when they say so.
