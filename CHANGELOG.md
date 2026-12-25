# Changelog

All notable changes to this project are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/). This repo has no releases, so every change is under Unreleased.

## [Unreleased]

### Added

- Global instructions in `CLAUDE.md`, a README, and a CI check for line count and emoji (#1-#4).
- MIT license (#5).
- Rules for small PRs with a review stop, Mermaid diagrams, `/security-review`, repo files, config examples, dependency pinning and UI checks (#7-#9).
- PR template and issue forms in `templates/` and `.github/` (#10).
- Project doc templates: `AGENTS.md`, `CHANGELOG.md`, `TASKS.md`, `LOG.md`, `SECURITY.md`, decision record and logging guide. This repo's own `CHANGELOG.md`, `TASKS.md`, `LOG.md` and `SECURITY.md`. (#11)
- Git, CI and config templates: `.gitmessage`, `gitignore` (renamed to `.gitignore` on copy), `.gitattributes`, `.env.example`, `dependabot.yml`, CI and release-please workflows. This repo gets its own `dependabot.yml` and `.gitignore` (#12).
- `hooks/guard-main.pl`, a Claude Code hook that blocks commits and pushes to `main` or `master`, with 51 tests run in CI (#15).
- Documentation issue form in `templates/` and `.github/` (#16).
- `hooks/no-emoji.pl`, a Claude Code hook that blocks commits and `gh pr` or `gh issue` text with emoji, with 39 tests run in CI. Both hooks now share `hooks/lib/BashCommand.pm` (#17).
- `hooks/no-secrets.pl`, a Claude Code hook that blocks secret files and token-shaped lines in commits and `gh pr` or `gh issue` text, with 35 tests run in CI. The commit scan moved into `hooks/lib/ChangeScan.pm`, shared with `no-emoji.pl` (#18).
- `hooks/commit-message.pl`, a Claude Code hook that blocks commit messages without a conventional type, with a subject over 72 characters, or without the Co-Authored-By: Claude trailer, and checks PR titles and squash subjects, with 38 tests run in CI (#19).
- README section with 50 `permissions.ask` rules for the "Ask me first" actions: force, mirror and delete pushes, repo changes and visibility, security settings, releases and tags, and publishing (#20).
- `agents/` with 11 Claude Code subagents: product manager, software architect, frontend, backend, database, AI/ML and infrastructure engineers, research scientist, QA engineer, code reviewer and security engineer. Each picks its own skills, from Anthropic's only, and may start only the built-in Explore agent. `hooks/explore-only.pl` enforces that from each agent's frontmatter, and blocks if the hook script is missing, with 70 tests run in CI. `scripts/check.sh` now checks each agent file for frontmatter, a description, a name that matches the file name and the hook, with 11 new tests. (#21)
- `skills/` with the `handoff` skill, and `hooks/handoff.pl`, a SessionStart hook that points a new session to an untracked `HANDOFF.md`, with 20 tests run in CI. `scripts/check.sh` now checks each skill folder for a `SKILL.md` with a matching name and a description of 1 to 1024 characters, with 11 new tests. Decision 0001 splits guidance between rules, workflows, hooks, skills and agents, and each workflow step in `CLAUDE.md` names its owner (#27).
- README section "What's in this repo" that defines hooks, skills, agents and templates and lists each one (#28).
- `bootstrap` skill: sets up a new repo, or adds missing standard files, from `templates/` without overwriting, then a private HTTPS remote, squash-only merges and branch protection after approval. `CLAUDE.md` now points to it for repo setup and templates (#29).
- `scope` skill: turns a goal into agreed scope by asking the user, with runnable acceptance checks and a ranked PR split, and answers "What's next?". It replaces the `product-manager` agent, which is removed, so `agents/` holds 10 subagents (#30).
- `pr` skill: opens a PR with `TASKS.md`, `LOG.md`, `CHANGELOG.md` and docs updated, a conventional title and a body from real results, then confirms the number and watches CI. `hooks/pr-log.pl` blocks `gh pr create` when a repo with a `LOG.md` gets no entry, with 31 tests run in CI (#31).
- `merge` skill: runs the reviews, waits for green CI, retargets stacked PRs, then squash merges and cleans up. `CLAUDE.md` keeps one merge rule that points to it; the stacked-PR steps moved into the skill (#32).
- `maintenance-engineer` agent: a read-only, repo-wide cleanup audit for dead code, unused dependencies and config, duplication, stale files and docs drift. It verifies each finding and reports them ranked as small PRs, so `agents/` holds 11 subagents again (#33).
- `release` skill: works out the SemVer version from conventional commits, asks before any tag, runs the repo's release tool, then installs the published release and checks that it runs. `CLAUDE.md` now points to it (#34).
- `upgrade` skill: upgrades one dependency per PR, reads its changelog, checks the release source, pins it the right way for an app, a library or a GitHub Action, keeps the lockfile change to that package, and compares the full check with a baseline. `CLAUDE.md` now points to it (#35).
- Decision record 0002: the plan to grow this setup into a supervised engineering environment, with five new agents, eight new skills, `LESSONS.md`, new hooks, install scripts and mixed review stops. Evaluations are left out for now. `TASKS.md` lists one item per planned PR. (#41)
- `documentation-engineer` agent: writes and checks comments, docstrings, READMEs, guides and API, config and architecture docs against the code, finds drift, and changes docs only. `maintenance-engineer` names it as the owner of docs drift fixes, and `CLAUDE.md` lists it. (#44)

### Changed

- Every agent in `agents/` has two new sections: Works with, which says what it owns and who it hands work to, and Escalate, which says when it stops and reports. `scripts/check.sh` now fails on an agent without a purpose paragraph or without the six sections in order, with 6 new tests in `tests/check_test.sh`. (#43)
- `CLAUDE.md` lists `test:` among the commit types, matching `hooks/commit-message.pl` and `templates/.gitmessage`. (#39)
- Capabilities rule no longer names example skills and agents (#6).
- PR template and issue forms are more detailed, following common GitHub layouts (#13).
- CLAUDE.md tells Claude to start new repo files from `templates/` (#14).
- CLAUDE.md tells Claude to hand role-specific work to the subagents in `~/.claude/agents`. (#24)

### Fixed

- `LOG.md` held one "Failed:" line from #30 in 9 entries: the #30 commit had replaced the `- Failed: nothing.` line of 8 earlier entries with its own. Those 8 lines are restored. (#40)
- The content hooks checked only `gh pr` and `gh issue` text, so the `merge` skill's fallback, `gh api -X PATCH ... -F body=@file`, and `gh release create --notes` published text with no emoji or secrets check. `no-emoji.pl` and `no-secrets.pl` now check `gh api` fields, `-F key=@file` and `--input` files, and `gh release create` and `edit` notes and `--notes-file`, and an attached `-Ffile` or `-F=file` is read too, with 16 new tests in `tests/no_emoji_test.sh` and `tests/no_secrets_test.sh`. (#38)
- The shared Bash parser kept a `cd` or an assignment made inside `( )` or `$( )` for the commands after it, so `(cd ../other); git commit` on `main` was checked in the wrong folder and the secrets and emoji scans were skipped. It now fails closed: a `)` never moves the folder, and if a subshell changed the folder or a variable, the folder is unknown until a `cd` or `git -C` to an absolute path. `no-emoji.pl`, `no-secrets.pl` and `pr-log.pl` now block a commit, a `gh --body-file` or `-F` file in an unknown folder or built from a variable a subshell made unknown, or a `gh pr create` in an unknown folder, as `guard-main.pl` does, instead of checking only the message or letting it run. Past 64 subshells open at once the folder is unknown. 48 new cases and 2 timing checks across the hook test files; one `pr-log` test from #31, which let an unknown folder through, now expects a block. (#37)
- The shared Bash parser in `hooks/lib/BashCommand.pm` read a here-string (`<<<word`) or an arithmetic shift (`$((1<<2))`, `((x<<2))`) as a heredoc, so every Bash hook skipped the lines after it, such as a `git commit` on `main`. Here-strings and `<<` inside `(( ))` no longer start a heredoc, A `((` counts as arithmetic only when it closes with a balanced `))`, so nested subshells such as `((a) && b)` keep heredoc skipping on, and arithmetic never runs past a newline. A heredoc with no end line is also read as commands, which covers `<<` the parser still misreads. 19 new tests in `tests/guard_main_test.sh`. (#36)
- Agents trusted no skill whose publisher they could not see, so the frontend engineer loaded `webapp-testing` but would not run its scripts. They now trust the installed skills, skip skills a working repo brings in, follow a loaded skill only within their own rules, and say why when they load none. (#25)
- The ask rule for delete pushes (`git push origin :branch`) never matched: it ended in `:*`, which Claude Code reads as its old prefix syntax. It is now `git push* :**`, and `scripts/check.sh` fails on any README rule that mixes `*` with a trailing `:*`. (#22)
