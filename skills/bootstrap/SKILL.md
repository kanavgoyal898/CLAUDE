---
name: bootstrap
description: Set up a new project, or add missing standard files to an existing one, from the user's templates - AGENTS.md, CLAUDE.md, README, TASKS.md, LOG.md, LESSONS.md, CHANGELOG.md, SECURITY.md, .gitignore, .env.example, CI, Dependabot, PR and issue templates - then git, a private GitHub remote over HTTPS, branch protection and squash-only merges. Use whenever the user starts a new repo or project, runs "git init", asks for a GitHub repo, or a repo lacks a README, CI, AGENTS.md or the doc files, even if they do not say "bootstrap" or "template".
---

# Bootstrap

Give a repo the standard files and GitHub setup, without overwriting anything the user wrote.
Write no application code: setup only. If the full check fails because the project is empty, for
example `pytest` exits 5 with no tests, say so and let the user choose what goes in first.

Main session only. A subagent that loads this skill stops and reports.

## 1. Learn the project

Read what is already there first: `ls -A`, `git status`, any README, manifest (`package.json`,
`pyproject.toml`, `Cargo.toml`, `go.mod`) or CI file. Then ask the user, in one message, only
what the folder does not answer:

- The repo name and a one-line purpose.
- Language and package manager, and the commands to install, run, test and run the full check.
- App or published library (apps pin exact versions, libraries keep ranges).
- Whether it will have releases (keeps the release-please files) or not (removes them).
- The config keys the app reads, if any, for `.env.example`.

## 2. Find the templates

```sh
T="$(dirname "$(realpath ~/.claude/CLAUDE.md)")/templates"
test -f "$T/AGENTS.md" || echo "no local templates"
```

If there are no local templates, clone them into the scratchpad:
`git clone --depth 1 https://github.com/kanavgoyal898/CLAUDE.git <scratchpad>/claude-templates`
and use `<scratchpad>/claude-templates/templates`.

## 3. Copy without overwriting

From the repo root, first note which template files the repo already has. Those are the
user's: this skill never deletes, moves or edits them without asking.

```sh
(cd "$T" && find . -type f) | while read -r f; do [ -e "$f" ] && echo "exists: $f"; done
cp -Rn "$T"/. .
[ -e gitignore ] && { [ -e .gitignore ] && echo "merge gitignore into .gitignore, then delete gitignore" || mv -n gitignore .gitignore; }
```

`-n` keeps every file that already exists. Then list what was copied and what was skipped, and
for each skipped file tell the user what the template has that theirs lacks. Never replace their
file; offer a merge instead.

Remove what the project does not need, but only files this run copied, never one on the
"exists" list. Say what you removed:

- No releases: `.github/workflows/release-please.yml`, `release-please-config.json`,
  `.release-please-manifest.json`. With releases: delete `CHANGELOG.md`, which release-please writes.
- No config: `.env.example`.
- No logging: `docs/logging.md`.

## 4. Fill in the facts

Replace every `<placeholder>` and HTML comment prompt with project facts from step 1:

- `AGENTS.md`: purpose, setup, the commands table, layout, conventions.
- `.github/workflows/ci.yml`: a setup step for the language, pinned to a commit hash with the
  version in a comment, and the full check command. Look the hash up with
  `gh api repos/<owner>/<action>/commits/<tag> --jq .sha`; never guess one.
- `.github/dependabot.yml`: uncomment the block for each package manager.
- `SECURITY.md`: the reply time and supported versions.
- `.env.example`: one line per key with a safe placeholder and a comment.
- `README.md`: if there is none, write one a non-expert can follow: what it is, install, run,
  example output.

Keep the format guides in `.gitmessage`, `LOG.md`, `TASKS.md`, `LESSONS.md` and
`docs/decisions/0000-template.md` as they are.

Verify: `grep -rnE '<[a-z][^>]*>|<!--' AGENTS.md SECURITY.md .github/workflows/ci.yml` finds no placeholder or prompt left,
and the full check from `AGENTS.md` runs.

## 5. Git and the remote

Never commit on `main`; the `guard-main.pl` hook blocks it, even before the first commit.

Show the user each command below with the real values, and run it only after they approve. Run
each one exactly as shown, never behind `env`, a variable or another wrapper: the ask rules in
`settings.json` match the command text, and a prefix gets past them. If `gh` fails to
authenticate, stop and tell the user instead of working around it.

Pick the case before running anything:

```sh
git rev-parse --git-dir 2>/dev/null && git remote get-url origin 2>/dev/null; git log -1 --oneline 2>/dev/null
```

- **It has a remote already.** Create nothing. `git switch -c chore/bootstrap` from the current
  branch, then go to "Commit and open the PR". Offer the settings in `gh repo edit` below and
  step 6 only if they are not set.
- **It has commits but no remote.** Stop and ask the user how `main` should be created on
  GitHub, for example by pushing their history to it once. This case has no safe default.
- **It has no commits.** GitHub creates `main`, and the work goes on a branch:

```sh
gh repo create <owner>/<name> --private --add-readme --description "<purpose>"
gh repo edit <owner>/<name> --enable-squash-merge --enable-merge-commit=false \
  --enable-rebase-merge=false --delete-branch-on-merge
```

Then connect the local folder without touching its files:

```sh
[ -d .git ] || git init -q
git remote add origin https://github.com/<owner>/<name>.git   # HTTPS, even if gh prefers SSH
git fetch -q origin
git branch --no-track chore/bootstrap origin/main   # never push back to main
git symbolic-ref HEAD refs/heads/chore/bootstrap
git reset -q          # index to origin/main; the working tree is left as it is
```

Commit and open the PR: run `git config commit.template .gitmessage`, check `git status`, stage
by name or with `git add -A`, commit on `chore/bootstrap`, push with
`git push -u origin chore/bootstrap`, and open the first PR. Add a `TASKS.md` item and a `LOG.md`
entry for it.

## 6. Protect main

After the first CI run, so the check names exist, show and then run:

```sh
gh api -X PUT repos/<owner>/<name>/branches/main/protection --input - <<'EOF'
{"required_status_checks":{"strict":false,"contexts":["check"]},
 "enforce_admins":true,
 "required_pull_request_reviews":{"required_approving_review_count":0},
 "restrictions":null,"required_linear_history":true,
 "allow_force_pushes":false,"allow_deletions":false}
EOF
```

Use the job names CI really reports (`gh pr checks`), one context each.

On a free plan, GitHub refuses branch protection for a private repo (HTTP 403). Do not retry and
do not change visibility; that is the user's decision. Tell them `guard-main.pl` still blocks
commits and pushes to `main` locally, but nothing on GitHub does.

Private vulnerability reporting works on public repos only. For a public repo, turn it on with
`gh api -X PUT repos/<owner>/<name>/private-vulnerability-reporting`. For a private repo, skip it
and say so: `SECURITY.md` then tells collaborators to use the Security tab, which only they see.

## 7. Report

List the files copied, skipped, removed and filled in; the remote URL; the repo settings changed;
what GitHub refused; the PR link; and anything left for the user, such as a README section only
they can write.
