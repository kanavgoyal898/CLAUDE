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
gh run list --branch <default-branch> --limit 1  # CI on the commit being released
```

Find the release tool, in this order: `release-please-config.json` or a release-please workflow;
a Homebrew tap the README or CI names; `package.json` without `"private": true`; otherwise plain
git tags with a GitHub release. Read the version from where the tool keeps it
(`.release-please-manifest.json`, `package.json`, `pyproject.toml`, `Cargo.toml`, the formula).

## 2. Work out the version

List the commits since the last tag: `git log --format='%s%n%b' <last-tag>..HEAD`.

- Any `!` after the type, or a `BREAKING CHANGE:` footer: major. Before 1.0.0, minor instead.
- Otherwise any `feat`: minor.
- Otherwise any `fix`: patch.
- Only `docs`, `chore`, `ci`, `test` or `refactor`: say there is nothing to release, unless the
  user still wants a patch.
- No tag yet: propose `0.1.0`, or `1.0.0` if the user says the API is stable.

Show the user the current version, the proposed one, the reason (the commits that decide it),
and the notes you will publish. Go on only after they approve this version.

## 3. Release with the repo's tool

**release-please.** Its workflow keeps a release PR open (`gh pr list --head
release-please--branches--<default-branch>`). Check its version matches step 2; if not, say
why it differs and let the user decide (a `Release-As: x.y.z` commit footer overrides it).
Release PRs opened with the default token start no CI. If `gh pr checks` reports none, offer to
push an empty commit to the release branch
(`git commit --allow-empty -m "chore: run CI for the release"` on it), which does start CI.
Then merge it with the `merge` skill. release-please creates the tag and the GitHub release.

**Plain tags.** On a branch, update every version file and move the `Unreleased` section of
`CHANGELOG.md` under `## [x.y.z] - YYYY-MM-DD`. Open and merge that PR with the `pr` and `merge`
skills. Then, on the updated default branch:

```sh
git tag -a vX.Y.Z -m "vX.Y.Z"
git push origin vX.Y.Z
gh release create vX.Y.Z --title "vX.Y.Z" --notes-file <scratchpad>/notes.md --verify-tag
```

**npm.** After the version is merged and tagged: `npm publish --dry-run`, show the file list,
then `npm publish`. **Homebrew tap.** Update the formula's `url` and `sha256`
(`shasum -a 256` of the release tarball) and `version` in the tap repo, through a PR there.

## 4. Install the published copy and run it

Install what users get, never the local build, in the scratchpad:

- npm: `npm install --prefix <scratchpad>/rel <name>@X.Y.Z`, then run its binary from
  `<scratchpad>/rel/node_modules/.bin`.
- Python: `python3 -m venv <scratchpad>/rel && <scratchpad>/rel/bin/pip install <name>==X.Y.Z`.
- Homebrew: `brew install <tap>/<name>` changes the user's system; ask first, then
  `brew test <name>`.
- GitHub release only: download its asset with `gh release download vX.Y.Z -D <scratchpad>/rel`.

Run `--version` and one real command. The version printed must be `X.Y.Z`. If anything fails,
tell the user and fix forward with a patch release; do not touch the published version.

## 5. Report

The version and why, the tag and release links, where it was published, the install check and
its output, and anything left, such as a tap PR waiting for review.
