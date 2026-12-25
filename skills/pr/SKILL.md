---
name: pr
description: Open a pull request the user's way - check the branch and the full check, update TASKS.md, LOG.md, CHANGELOG.md and the docs in the same PR, write a conventional title and a body with Summary, Why, How it was tested and Known limits from real results, then push, open it, confirm its number and watch CI. Use whenever the work on a branch is ready for review, or the user says open a PR, create a pull request, send it for review or push this up, even if they do not say "pr". For a repo the user does not own, use the contribute skill instead.
---

# PR

Open one small, reviewable PR whose docs and backlog already match the change.

Main session only. A subagent that loads this skill stops and reports.

## 1. Check the branch

- Not on `main` or `master`. If you are, stop: create a feature branch and move the work there.
- `git status` is clean apart from the files this PR changes. Name anything left out.
- The diff does one thing (`git diff --stat <base>...HEAD`). If it does two, say so and offer to
  split it before going on.
- Run the full check from `AGENTS.md` (or the CI workflow) now, in this session, and keep the
  counts and timings. Never report a result you did not see.

## 2. Predict the PR number

Issues and PRs share one counter, so the next number is one past the newest of either:

```sh
gh api 'repos/{owner}/{repo}/issues?state=all&per_page=1' --jq '.[0].number // 0'
```

Use that number plus one in the files below, and check it in step 5.

## 3. Update the docs in the same PR

- `TASKS.md`: mark the item `[x]` with `(#N)`, or add it at the end if the work was not listed.
- `LOG.md`: add at the end, matching the existing entries:
  `## YYYY-MM-DD: <title> (#N)` with `Done`, `Learned` and `Failed` lines. Give real numbers,
  name what was not tested, and write `Failed: nothing.` only if nothing failed. The
  `require-log.pl` hook blocks `gh pr create` when a repo with a `LOG.md` gets no entry.
- `CHANGELOG.md`: if release-please writes it (`release-please-config.json` or a
  release-please workflow exists), leave it alone. Otherwise add a line under `Unreleased`, in
  `Added`, `Changed`, `Fixed` or `Removed`, ending with `(#N)`.
- README, `AGENTS.md` and other docs: update every place the change makes wrong. Search for the
  old names with `git grep` before you decide nothing else changed.

Commit these on the branch with a `docs:` commit, or with the change itself.

## 4. Write the title and body

Title: a conventional commit, `type: summary`, 72 characters or fewer, because the squash merge
uses it as the commit subject.

Body: follow `.github/pull_request_template.md` when the repo has one; fill every section and
delete its prompt comments. Without a template, use these sections:

- **Summary:** one to three bullets, result first.
- **Why:** the need, and why this approach over the alternatives.
- **How it was tested:** the commands from step 1 with their real results, then what was
  checked by hand, then what was not tested.
- **Known limits:** what this does not do, risks, follow-up work. "None." if there is none.

Link related issues and any decision record. Write it to a file in the scratchpad and end it with
the attribution line the session gives, without emoji.

## 5. Push, open, confirm

```sh
git push -u origin <branch>
gh pr create --title "<title>" --body-file <scratchpad>/pr-body.md
```

Check that the number GitHub gave matches step 2. If not, fix `TASKS.md`, `LOG.md` and
`CHANGELOG.md`, commit, push, and update the body. `gh pr edit` can fail on a GitHub Projects
deprecation error; then use `gh api -X PATCH repos/{owner}/{repo}/pulls/<n> -F body=@<file>`.

## 6. Watch CI and report

Wait with `gh pr checks <n> --watch`. On a failure, read `gh run view --log-failed`, fix it on
the branch, and push again. Then report: the PR link, the CI result on the final commit, what was
tested and what was not, and the reviews still due before a merge (`/code-review`, and
`/security-review` when the change touches auth, secrets, permissions, input handling, file,
network or process access, CI, crypto or dependencies). Stop there for the user's review.
