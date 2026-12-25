---
name: contribute
description: Contribute a change to a repo the user does not own - an open-source project or another team's repo - the maintainers' way - read their CONTRIBUTING, code of conduct and AI policy, find or open the issue first, fork, branch, match their style and checks, write a small PR from their template, get the user's approval before anything public is posted, and answer review. Use whenever the user wants to fix, add to or report something in someone else's project, send a patch upstream, or open a PR or issue on a repo they do not own, even if they do not say "contribute".
---

# Contribute

Make a change the maintainers want, in the form they ask for, and post nothing in public until
the user has seen it.

Main session only. A subagent that loads this skill stops and reports.

Their rules win over the user's own defaults where they differ: their `CONTRIBUTING.md`, PR
template, commit style, branch names and checks. The user's rules still hold for what goes out:
no secrets, no personal details, and nothing public without approval. Opening an issue, a PR or
a comment on another person's repo is public: show the exact text and get the user's approval
for each one.

## 1. Read their rules

- Read `CONTRIBUTING.md`, `CODE_OF_CONDUCT.md`, `AGENTS.md`, `README.md`, `SECURITY.md`, the PR
  and issue templates in `.github/`, and the CI workflows. Find how they build, test and lint,
  and their commit and branch style.
- Find their policy on AI-assisted contributions. If they forbid it, stop and tell the user. If
  they ask for a disclosure, the PR includes it.
- Find whether they need a CLA or a DCO sign-off (`Signed-off-by:`). Signing a CLA is the user's
  call; tell them before you go on.
- A security bug never goes in a public issue or PR: follow `SECURITY.md`, or ask the user how to
  report it privately.

## 2. Find or open the issue first

- Search open and closed issues and PRs for the same problem or idea:
  `gh issue list -R <owner>/<repo> --search "<words>" --state all`, and the same with `gh pr list`.
- If someone is already working on it, tell the user, and offer to help there instead.
- For anything bigger than a typo or an obvious bug, the maintainers should agree before the work
  starts. Draft an issue from their template, with a reproduction or the use case, and show it to
  the user. Open it only after they approve, then wait for a maintainer's answer before building.

## 3. Fork and branch

```sh
gh repo fork <owner>/<repo> --clone --remote   # origin is the user's fork, upstream is theirs
git switch -c <their-branch-style>
```

Forking creates a public repo under the user's account, so confirm it with the user first. Keep
the branch up to date with `upstream`'s default branch, using a rebase or a merge as they prefer.

## 4. Build it their way

- Match their style, even where the user would do it differently: naming, formatting, error
  handling, test layout. Run their formatter and linter.
- Write tests for the change in their test framework, first for a bug fix, and watch them fail
  without the fix.
- Keep the change to what the issue asks. No drive-by refactors, reformatting or dependency
  bumps; offer those as separate PRs.
- Run their full check locally, the same commands their CI runs, and keep the results.
- Commit in their style, with a sign-off if they need one. Leave out the user's own attribution
  lines when the project's rules say not to add them.

## 5. Write the PR and get approval

Fill in their PR template, every section. Otherwise give: what it changes, why, with
`Fixes #<issue>`, how it was tested with real results, and anything left out. Add the AI
disclosure if they want one. Show the user the title, the body and the diff, then push to the
fork and open the PR only after they approve:

```sh
git push -u origin <branch>
gh pr create -R <owner>/<repo> --head <user>:<branch> --title "<title>" --body-file <scratchpad>/pr.md
```

## 6. Answer review

- Read every review comment. Make each requested change, or explain politely why not, with
  evidence. Show the user each reply before it is posted.
- Push fixes as new commits unless they ask for a force push. A force push to the fork still needs
  the user's approval, as the ask rules say.
- Never merge, close, or ping maintainers again and again. If the PR sits for weeks, one polite
  follow-up is enough, after the user approves it.

## Report

Lead with the state: issue found or opened, PR drafted, opened or merged, with links. Then the
project rules that applied (CLA, DCO, AI policy, style), the checks run and their results, the
text waiting for the user's approval, and what the maintainers asked for.
