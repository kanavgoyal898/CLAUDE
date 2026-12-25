---
name: release
description: Cut a release the user's way - work out the SemVer version from the conventional commits since the last tag, get the user's approval before any tag, then run the repo's release tool (release-please, a Homebrew tap, npm or plain git tags with a GitHub release), and finally install the published release and check that it runs. Use whenever the user asks to release, cut or tag a version, publish a package, bump the version or ship a new version, even if they do not say "release".
---

# Release

Publish one version that matches its commits, and prove the published copy works.

Main session only. A subagent that loads this skill stops and reports.

Never move, delete or reuse a published tag or version: fix forward with a new patch version.
Never release from a branch other than the default one, from a dirty tree, or while CI on it is
red. Tags, GitHub releases and package publishing are on the "Ask me first" list, and the ask
rules in `settings.json` stop at each one: run each command plainly, never behind `env` or a
wrapper.

## 1. Find the state

```sh
git switch <default-branch> && git pull --ff-only && git status --porcelain   # must be empty
git describe --tags --abbrev=0 2>/dev/null       # last tag, or none
gh run list --commit "$(git rev-parse HEAD)" --json workflowName,status,conclusion
```

Every workflow run on HEAD itself must be `completed` with `success`. A newer run of another
workflow, or a run on an older commit, says nothing about HEAD. If HEAD has no runs, stop and ask.

Find two things. **How versions are made:** release-please when `release-please-config.json` or
a release-please workflow exists, otherwise plain git tags with a GitHub release. **Where it is
published**, any of: npm or PyPI when the README, CI, `publishConfig` or `pyproject.toml` says so,
not just because a `package.json` exists (many hold only tooling); a Homebrew tap the README or CI names; otherwise only the GitHub
release. Check whether a CI workflow already publishes on a tag or release
(`grep -l 'npm publish\|twine\|pypa/gh-action-pypi-publish\|uv publish' .github/workflows/*`):
then CI publishes and you only wait for it. Read the current version from the version file
(`.release-please-manifest.json`, `package.json`, `pyproject.toml`, `Cargo.toml`, the formula).

## 2. Work out the version

List the commits since the last tag: `git log --format='%s%n%b' <last-tag>..HEAD`.

- Any `!` after the type, or a `BREAKING CHANGE:` footer: major. Before 1.0.0, minor instead.
- Otherwise any `feat`: minor.
- Otherwise any `fix`: patch.
- Only `docs`, `chore`, `ci`, `test` or `refactor`: say there is nothing to release, unless the
  user still wants a patch.
- No tag yet: bump from the version file. If step 1 found a registry, also check the newest version
  there (`npm view <name> version repository.url`, `pip index versions <name>`) and use it if it
  is higher, but only when that package's repository is this repo: the name may be someone else's. Propose `0.1.0` only when nothing was
  ever published, or `1.0.0` if the user says the API is stable.

Show the user the current version, the proposed one, the reason (the commits that decide it),
where it will be published, and the notes. Go on only after they approve this version.

## 3. Make the version and the tag

**release-please.** Its workflow keeps a release PR open (`gh pr list --head
release-please--branches--<default-branch>`). Check its version matches step 2; if not, say
why it differs and let the user decide (a `Release-As: x.y.z` commit footer overrides it).
Release PRs opened with the default token start no CI. If `gh pr checks` reports none, offer to
push an empty commit to the release branch
(`git commit --allow-empty -m "chore: run CI for the release"` on it), which does start CI.
release-please rewrites that branch on each run, so a merge to the default branch meanwhile drops
the commit: check `gh pr checks` again right before merging. A PAT or GitHub App token for
release-please avoids this; suggest it to the user.
Merge it with the `merge` skill. The release-please run on the merge commit then creates the tag
and the GitHub release: wait for it (`gh run list --commit <merge-sha>`, then
`gh release view vX.Y.Z`).

**Plain tags.** On a branch, update every version file and move the `Unreleased` section of
`CHANGELOG.md` under `## [x.y.z] - YYYY-MM-DD`. Open and merge that PR with the `pr` and `merge`
skills, and keep its merge commit's SHA (`gh pr view <n> --json mergeCommit --jq .mergeCommit.oid`).
Wait for CI on that SHA to pass as in step 1, then tag that commit, not whatever HEAD is now:

```sh
git fetch origin && git tag -a vX.Y.Z <merge-sha> -m "vX.Y.Z"
git push origin vX.Y.Z
gh release create vX.Y.Z --title "vX.Y.Z" --notes-file <scratchpad>/notes.md --verify-tag
```

## 4. Publish

Only after the tag exists. If a CI workflow publishes on the tag or release, wait for its run to
finish and read its result; do not publish by hand as well. Otherwise publish from a clean
checkout of the tag (`git worktree add --detach <scratchpad>/rel-src vX.Y.Z`). Install its
dependencies and run its build there first (`npm ci` and the build script the README or
`package.json` names), because a fresh checkout has neither:

- npm: `npm publish --dry-run`, show the file list and check it holds the entry points (`main`,
  `bin`, `exports`), then `npm publish`.
- PyPI: `python3 -m build`, show the files in `dist/`, then `twine upload dist/*`.
- Homebrew tap: in the tap repo, set the formula's `url` to the tag's tarball, its `sha256`
  (`curl -fsSL <url> -o <scratchpad>/src.tar.gz && shasum -a 256 <scratchpad>/src.tar.gz`;
  `-f` makes a 404 fail instead of hashing an error page) and `version`, through a PR there.

## 5. Install the published copy and run it

Install what users get, never the local build, in the scratchpad. First wait until it exists:
`gh release view vX.Y.Z`, `npm view <name>@X.Y.Z version`, the PyPI page, or the merged tap PR.
Registries can take a few minutes. "Not found" before then means wait, not a failed release.

- npm: `npm install --prefix <scratchpad>/rel <name>@X.Y.Z`, then run its binary from
  `<scratchpad>/rel/node_modules/.bin`.
- PyPI, only if step 4 published there:
  `python3 -m venv <scratchpad>/rel && <scratchpad>/rel/bin/pip install <name>==X.Y.Z`. Never
  install a name from a public index this repo does not publish to: someone else may own it.
- Homebrew: `brew install <tap>/<name>` changes the user's system; ask first, then
  `brew test <name>`.
- GitHub release only: download its assets with `gh release download vX.Y.Z -D <scratchpad>/rel`.
  With no assets, use the tag's source
  (`gh release download vX.Y.Z --archive=tar.gz -D <scratchpad>/rel`) and follow the README's
  install steps there.

Run `--version`, or whatever the README gives, and one real command. The version printed must
be `X.Y.Z`. If anything fails, tell the user and fix forward with a patch release; do not touch
the published version.

## 6. Report

The version and why, the tag and release links, where it was published, the install check and
its output, and anything left, such as a tap PR waiting for review.
