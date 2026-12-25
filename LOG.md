# Log

One entry for each PR a session opens, newest at the end.

## 2026-12-25: Project doc templates (#11)

- Done: added doc templates to `templates/`, and this repo's own `CHANGELOG.md`, `TASKS.md`, `LOG.md` and `SECURITY.md`. Earlier PRs in this session: #5-#10.
- Learned: `/code-review` found real problems in most PRs, mostly rules that contradicted other rules or did not cover every case. GitHub detects a license only when LICENSE is the plain template text.
- Failed: `gh pr view` errors on this repo (Projects classic deprecation), so PR bodies are read and edited through `gh api`.

## 2026-12-25: Git, CI and config templates (#12)

- Done: added `.gitmessage`, `.gitignore`, `.gitattributes`, `.env.example`, `dependabot.yml`, and CI and release-please workflows to `templates/`. This repo got its own `dependabot.yml` and `.gitignore`.
- Learned: release-please-action is at v5.0.4, but its README still shows v4. With no inputs, it reads `release-please-config.json` and `.release-please-manifest.json`. A full `cp -Rn templates/.` into a fresh repo tracks all 21 files and ignores `.env` and `HANDOFF.md`. A `.gitignore` inside `templates/` is live for this repo, so it is stored as `gitignore`. Dependabot needs `/templates` listed to update the template workflows.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: More detailed PR and issue templates (#13)

- Done: the PR template now has related issues, type of change, screenshots, breaking changes and a checklist, on top of the four required sections. The issue forms gained pre-submit checks, dropdowns and more fields.
- Learned: issue forms reject duplicate field ids. I checked for them by hand with `ruby -ryaml`; no repo check does it.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: Point CLAUDE.md to templates (#14)

- Done: CLAUDE.md now tells Claude to start new repo files from `templates/`: the local clone found with `realpath ~/.claude/CLAUDE.md` when it holds `templates/AGENTS.md`, otherwise a shallow clone from GitHub.
- Learned: `readlink` with no flags breaks on missing, relative and chained links, and an empty result turns into `./templates`. `realpath` plus a check for `AGENTS.md` handled all five cases tested: no link, a plain file, absolute, relative and chained links. The symlink was not installed when this PR merged. It was installed right after, so Claude now uses the local folder.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: Guard hook and branch protection (#15)

- Done: added `hooks/guard-main.pl`, a PreToolUse hook that blocks `git commit` on main or master and `git push` to them, with 51 tests in CI. Turned on branch protection for `main`: a PR and both `check` jobs are required, admins included, with 0 approvals, linear history, and no force pushes or deletion. Corrected the #14 log entry about the symlink.
- Learned: the first version split the command before parsing quotes, so commit messages with newlines, heredocs or `;` slipped past it; review found this and eight more gaps. The hook now splits only outside quotes, skips heredoc bodies, looks past wrappers such as `(`, `exec` and `env`, and blocks when it cannot tell which repo a commit runs in. Exit code 2 blocks the call and shows stderr to Claude.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: Documentation issue form (#16)

- Done: added `documentation.yml` with pre-submit checks, location, a kind-of-problem dropdown, what is wrong, a suggested fix and context. It uses the `documentation` label, which already exists.
- Learned: nothing new.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: Emoji check hook (#17)

- Done: added `hooks/no-emoji.pl`, which checks commit messages, added lines and `gh pr` or `gh issue` text for emoji, with 39 tests in CI. Moved the command parsing out of `guard-main.pl` into `hooks/lib/BashCommand.pm`, shared by both hooks; the 51 guard tests pass before and after.
- Learned: a hook runs before the command, so in `git add -A && git commit` nothing is staged yet. The hook looks at unstaged and untracked changes too when the same command stages files or the commit uses `-a`.
- Failed: the first version, with 22 tests, was reviewed and had 10 gaps. It checked the whole command, so an `echo` with an emoji blocked a clean commit. Any `git add` made it scan every untracked file. It missed files from a subfolder, `git commit <path>`, `-aF`, `gh pr merge`, `--body-file`, lines starting with `++`, `diff.relative`, unstaged edits before the first commit, and UTF-16 files. Each got a failing test first, then a fix.

## 2026-12-25: Secrets check hook (#18)

- Done: added `hooks/no-secrets.pl`, which blocks files that usually hold secrets and lines that look like keys or tokens, in commits and `gh` text, with 35 tests in CI. Moved the scan of commits and `gh` text out of `no-emoji.pl` into `hooks/lib/ChangeScan.pm`; the 39 emoji tests pass before and after.
- Learned: fake tokens in tests are built at run time, so the test file never holds a whole token for a scanner or GitHub push protection to flag. An empty new file has no `+++` line in a diff, so a file is reported at the end of its diff header.
- Failed: review found six gaps. Paths with non-ASCII folders were quoted in diff headers, so a `.env` there got through; `git add -f -A` ignored the force; names were case-sensitive; `prod.env.local` and `.envrc` were missed; and the block message told Claude to add the allow marker itself. The marker now counts only in test files. Each gap got a failing test first.

## 2026-12-25: Commit message hook (#19)

- Done: added `hooks/commit-message.pl`, which checks the type, subject length and Co-Authored-By trailer of commit messages, and the type and length of PR titles and squash subjects, with 38 tests in CI.
- Learned: run against the last 18 commits on main, it passes 17 and blocks #3, which really has no trailer. Throwaway repos with no remote are skipped, so test setups can still run `git commit -m init`.
- Failed: a first sanity loop piped the hook into `head`, so `$?` was always 0; rerun without the pipe. Review then found five gaps: `-unormal` and `-S<keyid>` were read as `-m` and `-C`, `-F` ignored `git -C`, `--trailer` did not count, `-F` subjects were measured in bytes, and a `$` in single quotes made a message look shell-built. `BashCommand.pm` now records per word whether the shell expands it. Each gap got a failing test first.

## 2026-12-25: Ask-first permission rules (#20)

- Done: added a README section with 50 `permissions.ask` rules for force pushes, repo changes, security settings, releases and publishing, and checked that the JSON parses and matches the table.
- Learned: from the Claude Code permissions docs, a `*` can sit anywhere and matches spaces; ask beats allow; ask rules prompt in every mode, auto and `bypassPermissions` included; each part of a chained command is checked; leading assignments, `timeout` and `nohup` are looked past, but `env` and `git -C` are not.
- Failed: the first set of 33 rules missed gh aliases (`gh repo new`, `gh release new`, `gh secret remove`), a tag pushed by name, `--mirror` and delete pushes, visibility changes through `gh api`, and other spellings of DELETE. Review found them; 17 rules were added.

## 2026-12-25: Subagents

- Done: added 11 subagents in `agents/`, a README section with their roles, shared rules, a workflow diagram and install steps, `hooks/explore-only.pl` so they can start only the Explore agent (15 tests), and a check in `scripts/check.sh` for each agent's frontmatter and hook (11 new tests).
- Learned: from the Claude Code docs, the `skills` field injects each skill's full text at startup, and without it a subagent can still load skills through the Skill tool. The first version preloaded core skills and named the rest. It now names none: skills keep changing, so each agent picks from what its Skill tool lists, using only Anthropic's skills. Subagents can nest up to three levels when given the `Agent` tool. These agents may start only Explore. A list such as `Agent(Explore)` is ignored in a subagent file, so a hook in each agent's frontmatter enforces it.
- Tested: each agent ran once in a fresh headless session on a fixture repo with planted flaws. All 11 kept their file limits. The code reviewer, security engineer and QA engineer each found and proved the planted SQL injection; the backend engineer fixed the off-by-one with a test first; the AI/ML engineer took the current model ID from a skill. 5 of 11 loaded a skill, all Anthropic's. A probe agent showed the hook blocks `general-purpose` and lets `Explore` run. Review then found two gaps: the matcher missed the older `Task` tool name, and a missing hook script let calls through. The matcher is now `Agent|Task`, and the command blocks when the script is missing; the tests run the command from each agent file against a temp home with the agents folder linked and copied.
- Failed: agents and folders added mid-session are not picked up, so all tests ran in new sessions. The first skill rule ("skip a skill whose source you cannot tell") made the frontend engineer load a skill from `~/.claude/skills` but not use its scripts. The code reviewer loaded no review skill and gave no reason.

## 2026-12-25: Delete-push ask rule fix

- Done: changed the ask rule `Bash(git push* :*)` to `Bash(git push* :**)` in the README, and added a check to `scripts/check.sh` that fails on any README rule that mixes `*` with a trailing `:*`, with 4 new tests.
- Learned: Claude Code reads a rule ending in `:*` as the old prefix syntax, so the `*` before it is plain text. In throwaway headless sessions with a local bare remote, `git push origin :feat` ran and deleted the branch under the old rule, and asked under the new one; `git push origin HEAD:feat2` ran under both. The new rule makes Claude Code print a startup note that its `:` is literal, which is the intent. A plain prefix rule such as `Bash(npm run:*)` is still valid, so the check skips it.
- Failed: the first check flagged every rule ending in `:*`, including valid prefix rules; a test for `Bash(npm run:*)` caught it.

## 2026-12-25: CLAUDE.md points to the subagents

- Done: added one line to "Claude Code skills and agents" in `CLAUDE.md` that hands role-specific work to the 11 agents, and keeps git, PRs and questions in the main session. The README table row says so too.
- Learned: the existing line covers only Anthropic's agents and plugins, so sessions had no reason to pick the user's own agents.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: Public repo note

- Done: the README now says this repo is public on purpose, as the exception to the private-remote rule in `CLAUDE.md`.
- Learned: on a free GitHub plan, a private repo loses branch protection and private vulnerability reporting, and macOS CI minutes count about 10 times; this repo uses all three.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: Agent skill rules

- Done: changed the shared skills rules in all 11 agents. They trust the skills bundled with Claude Code, those in `~/.claude/skills` and those from installed plugins, skip the skills a working repo brings in and any skill that names another publisher, follow a loaded skill within their own rules, and say why when they load none.
- Learned: rerun once each on the fixture, the code reviewer now loads `code-review`, and the frontend engineer loads `webapp-testing` and follows it: it installed Playwright, and stopped only at the Chromium download, which needs an approval that a headless run cannot give. After the review fixes, a second run each: the frontend engineer still used `webapp-testing` but asked before installing Playwright, and the code reviewer skipped `code-review` because it starts its own reviewer agents, which the Explore-only rule forbids, and said so; it still found and proved the SQL injection.
- Failed: review found three gaps in the first version. "Follow it fully" let a skill override the agents' own rules and the "Ask me first" list; "installed plugins" included plugins a cloned repo turns on in its own settings; and skills synced from claude.ai were trusted without checking their source. A loaded skill now works within the agent's rules, repo-enabled plugins are skipped, and synced skills count only if their manifest source starts with `anthropic`.

## 2026-12-25: Rules, workflows, hooks, skills and agents; handoff skill (#27)

- Done: added decision 0001, which gives each of the five kinds one job: rules say what must be true, workflows give the order of steps and their owners, hooks and permission rules enforce what a script can check, skills hold the procedures the main session runs, and agents do isolated work. Added `skills/` with the `handoff` skill, `hooks/handoff.pl` as a SessionStart hook (20 tests), a skill folder check in `scripts/check.sh` (11 new tests), owners in each `CLAUDE.md` workflow step, and README sections on the split and on installing skills one link at a time.
- Learned: `~/.claude/skills` is a real folder of links to other installed skills, so it cannot be replaced by one link like `agents/`. Claude Code treats `.git/info/exclude` as a sensitive file: a headless session cannot write it, and an interactive one asks. In fresh headless sessions on a fixture repo, the skill triggered from "I'm out of time, wrap up" without being named and wrote a complete `HANDOFF.md`; a second session with only the hook wired in found the file and followed its Next steps. No control run without the hook.
- Failed: the first skill text told Claude to edit `.git/info/exclude`, which the Edit tool refuses; it now appends with Bash, which asks the user, and stages by name if refused. `/code-review` then found that on macOS a committed `Handoff.md` passed the hook's case-sensitive tracked check, and that the install loop backed up a clashing skill inside `~/.claude/skills`, where it would still load. Both fixed, the first with a failing test first. `/security-review` then found that APFS also folds a Unicode ligature (`HANDO` + U+FB00 + `.md`) to `HANDOFF.md`, which git's icase match does not; the hook now requires a root entry spelled exactly `HANDOFF.md`, with a failing test first.

## 2026-12-25: README inventory (#28)

- Done: added "What's in this repo" near the top of the README. It defines a hook, a skill, an agent and a template, then lists all 6 hooks and the 2 shared modules, the 1 skill and the 6 planned ones, the 11 agents and all 22 template files, and links to each detail section.
- Learned: GitHub gives a repeated heading the anchor `#name-1`, so subsections named "Hooks" or "Templates" would have taken the `#hooks` and `#templates` links from the detail sections. They are named "Hook list" and so on.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: bootstrap skill (#29)

- Done: added `skills/bootstrap`, which copies `templates/` without overwriting, removes what the project does not need, fills in the facts, connects a private HTTPS remote and, after approval, sets squash-only merges, branch auto-delete and branch protection. `CLAUDE.md` now points to it for repo setup and new repo files; the template location and copy steps moved into the skill.
- Learned: `guard-main.pl` blocks a commit on an unborn `main` too, so a new repo cannot start with a local commit on `main`. The skill lets `gh repo create --add-readme` make `main`, then points a `--no-track` branch at `origin/main` with a mixed reset, which keeps every local file; tested against a local bare repo with a user README and `.gitignore`, both kept. `~/.config/gh/hosts.yml` sets `git_protocol: ssh` for github.com, which wins over the global `https`, so the skill sets the HTTPS remote URL itself. On a free plan GitHub refuses branch protection for private repos, and private vulnerability reporting is for public repos only.
- Tested: two fresh headless runs on an empty folder, with an invalid `GH_TOKEN` so nothing could reach GitHub. Both triggered the skill unnamed, filled `AGENTS.md` and CI with real facts, removed the release files, and stopped for approval before `gh repo create`. Not tested: steps 5 and 6 against real GitHub.
- Failed: the first run routed `gh` through `env -u GH_TOKEN` to get past the bad token, and proposed `gh repo create` the same way, which the ask rules do not match; it also wrote 40 lines of app code so CI could pass. The skill now says to run each command plain, to stop when `gh` cannot authenticate, and to write no application code. The second run did all three. `/code-review` then found four gaps: `git config commit.template` ran before `git init`; the removal list could delete a user's own `CHANGELOG.md` or `.env.example` that `cp -n` had skipped; a repo with a remote got a new GitHub repo anyway; and the case of local commits came after the commands that assume none. The skill now lists existing files before copying and removes only what it copied, picks the case (remote, commits, empty) before any command, and sets the commit template after `git init`.

## 2026-12-25: scope skill replaces the product-manager agent (#30)

- Done: added `skills/scope`, which reads the repo, asks the user to choose between readings and to answer only what the files do not, writes the scope (recommendation, problem, in, out, risks, `step -> verify: check` acceptance checks, ranked PR split with owners, open questions), and adds the PRs to `TASKS.md` on the first PR's branch after the user agrees. It also answers "What's next?". Removed `agents/product-manager.md`; `CLAUDE.md`, the README tables, the agent count and the workflow diagram now point to the skill.
- Learned: the agent also wrote status updates and specs for other people; the bundled `doc-coauthoring` and `internal-comms` skills cover that, so `scope` leaves it out.
- Tested: two fresh headless runs on a local clone of this repo. "I want some kind of dashboard for the hooks" got three readings with tradeoffs and a recommendation, and a request to choose before any scope. "What's next?" got four ranked options, unfinished work first, and a request to choose. Neither run changed a file. Not tested: the step that writes `TASKS.md` after agreement, because a headless run cannot answer.
- Failed: `/code-review` found that the skill wrote `TASKS.md` "on the first PR's branch" without creating it, while scoping usually runs on `main`. It now creates that branch first.

## 2026-12-25: pr skill and pr-log hook (#31)

- Done: added `skills/pr`, which checks the branch, runs the full check, predicts the PR number, updates `TASKS.md`, `LOG.md`, `CHANGELOG.md` and the docs, writes the title and body from real results, then pushes, confirms the number and watches CI. Added `hooks/pr-log.pl`, a PreToolUse hook that blocks `gh pr create` when the repo has a `LOG.md` at the PR's head and the branch's commits since its base do not change it, with 31 tests in CI. This PR was opened by following the skill.
- Learned: issues and PRs share one counter, so the newest number from the issues API plus one predicts the PR number before it exists. `git rev-parse --verify` does not take a `^{object}` suffix after a path such as `HEAD:LOG.md`; that made every check return early until a blocking test caught it. A pathspec such as `-- LOG.md` is read relative to the current folder, so the hook now runs git from the repo root.
- Failed: the first hook let every PR through because of the `^{object}` suffix, and missed the root `LOG.md` from a subfolder; both had failing tests first. `/code-review` then found that `-Bx`, `-B=x` and `-Hx`, which gh accepts, were not read, so a stacked PR could be checked against `main`; four tests and the fix followed. A `sed` edit replaced a test line with a stray `X`; the suite still passed because the shell only printed an error, so the line was restored and checked by count.

## 2026-12-25: merge skill (#32)

- Done: added `skills/merge`, which checks the PR, runs `/code-review` and, when the diff needs it, `/security-review`, fixes real findings, waits for green CI on the final commit, retargets stacked child PRs to `main`, squash merges with a subject of 72 characters or fewer, and updates local `main`. `CLAUDE.md` now has one merge rule that points to the skill; the stacked-PR line moved into it. Installed the `pr` skill and added `pr-log.pl` to `~/.claude/settings.json`; a fresh session's `gh pr create` on a branch without a `LOG.md` entry was blocked with the hook's message. Added a `cleanup` agent to `TASKS.md`: the user chose a read-only, repo-wide audit over a format hook or a `/simplify` step.
- Learned: a clone's `origin/HEAD` names the branch that was checked out in the source, so the hook compared against `origin/feat/scope-skill` in that scratch clone, which is the intended behavior.
- Tested: two fresh headless runs. "Merge these two Python dicts" loaded no skill. "Approve and merge PR 31" loaded `merge`, found the PR already merged, and stopped at step 1 with nothing changed. This PR will be merged with the skill when the user says so.
- Failed: `/code-review` on this PR found five gaps in the skill: stacked children always moved to `main` rather than this PR's base; nothing tied the merge to the commit CI passed on; `mergeable: UNKNOWN` right after a push read as not mergeable; no rule for a PR with no checks; and moved children kept the parent's pre-squash commits. The skill now uses `baseRefName`, merges with `--match-head-commit`, waits out `UNKNOWN`, stops on no checks, and offers a `git rebase --onto` for each moved child.

## 2026-12-25: maintenance-engineer agent (#33)

- Done: merged #32 by following the `merge` skill and installed it. Added `agents/maintenance-engineer.md`, a read-only agent that audits a whole repo for dead code, unused dependencies and config, duplication, commented-out code, stale files, TODOs and docs drift, verifies each finding and reports them ranked as small PRs with an owner each. The user picked the name over `cleanup`. Its shared skills and Explore-only sections are copied word for word from `code-reviewer`. `agents/` holds 11 subagents again.
- Tested: one fresh headless run on a scratch repo with planted findings. The agent found all five (an unused function, commented-out code, an unused dependency, a README flag the CLI lacks, an orphaned script), marked the script "likely" and its deletion as needing approval, and did not flag the handlers reached only through `getattr` as dead. It also found an unplanted bug, a raw traceback on an unknown command, and listed it as follow-up, not cleanup. No file changed. The Explore-only hook tests now cover 11 agents.
- Learned: the agent did not load `engineering:tech-debt`, because it could not confirm the plugin's publisher; the README now says it may load it.
- Failed: merging #32 with the new skill, `/code-review` found five gaps in the skill itself, fixed before the merge (see #32). `/code-review` on this PR then found that the agent ran the repo's own check and tools in the working tree, which can write files and runs code from an untrusted clone; it now runs them only for a trusted repo and only in a scratch clone, and otherwise lists them for the main session.

## 2026-12-25: release skill (#34)

- Done: merged #33 by following the `merge` skill; `~/.claude/agents` lists `maintenance-engineer`. Added `skills/release`, which checks the default branch is clean and green, finds the release tool (release-please, a Homebrew tap, npm, or plain tags with a GitHub release), works out the SemVer version from conventional commits, and goes on only after the user approves the version. It then merges the release PR or tags and publishes, installs the published copy in the scratchpad and checks `--version` and one real command. It never moves or reuses a published tag. `CLAUDE.md` now points the release rule to the skill.
- Tested: one fresh headless run on a scratch npm package tagged `v0.2.0` with `feat`, `fix` and `docs` commits since, and a local bare remote. "Let's ship a new version of this package" loaded the skill, proposed 0.3.0 with the `feat` commit as the reason, drafted the notes, added the missing `fix` entry, and stopped for approval. It also noticed that the `bin` file is missing and that npm would publish publicly. No file, tag or commit changed. Not tested: the steps after approval (tag, publish, install), because a headless run cannot answer, and a real release would publish.
- Learned: release-please PRs opened with the default token start no CI, so the skill offers an empty commit on the release branch to start it rather than merging without checks.
- Failed: `/code-review` found eight gaps in the first version of the skill. The CI gate read the newest run of any workflow, not the runs on HEAD. With no tags it proposed 0.1.0 even when the version file said higher. It tagged HEAD after a pull rather than the reviewed merge commit. npm and Homebrew had no version or tag step. Nothing published a release-please npm package. It installed a Python package from PyPI even when the repo never published there, which could run someone else's code. A plain-tag release with no assets had nothing to install. It treated "not found yet" right after release-please's merge as a failed release. The skill now splits making the version and tag from publishing. It gates on HEAD's own runs, bumps from the version file, tags the merge SHA, publishes from a checkout of the tag or waits for CI to publish, installs only from where it published, and waits for the release to exist. A second headless run on the same fixture stopped at the new CI gate and asked for approval, with nothing changed.
- Failed again: a second `/code-review` of the fixed skill found five more gaps. `curl` without `-f` hashed a 404 page into the Homebrew formula. The registry version used in a first release could belong to a stranger's package with the same name. Any `package.json` without `private` counted as an npm target, though many hold only tooling. The fresh tag worktree published without installing or building. And release-please rewrites its branch, which drops the empty CI commit. All five are fixed in the skill.

## 2026-12-25: upgrade skill (#35)

- Done: merged #34 by following the `merge` skill, after two `/code-review` rounds (see #34), and installed it. Added `skills/upgrade`, which picks one dependency, with known vulnerabilities first. It reads every changelog entry between the two versions as untrusted text, and stops before installing a release from a new repository, with new install scripts, or only days old. It pins exact versions for apps, ranges for libraries and commit hashes for GitHub Actions, and keeps the lockfile change to that package. It writes tests for each breaking change it adapts to, compares the full check with a baseline run, and opens the PR with the `pr` skill. `CLAUDE.md` now points the upgrade rule to it.
- Tested: one fresh headless run on a scratch repo with `actions/checkout` pinned to the v4.1.0 commit. "Bump actions/checkout in this repo to the latest release" loaded the skill. It read the v5, v6, v7 and v7.0.1 release notes and found that none of their breaking changes apply. It ran the check before and after, committed `chore(deps): bump actions/checkout from 4.1.0 to 7.0.1` on its own branch, and asked before creating a remote. Its pinned hash matched `gh api repos/actions/checkout/commits/v7.0.1` when I checked separately. Not tested: npm, Python and Cargo upgrades, and a Dependabot PR, which need a registry install or a real bot PR.
- Learned: the commit hook allows a scope, as in `chore(deps):`, but not the `build` type, so the skill uses `chore` and `fix`.
- Failed: `/code-review` found five gaps in the skill. The bot-PR path had no baseline and skipped the lockfile and pin checks, so a grouped Renovate PR or a tag pin could reach merge. The Dependabot alerts query listed fixed and dismissed alerts and only the first page. `npm install` ran new transitive install scripts before the lockfile was read. The same-source check gave a command for npm only. The skill now runs the baseline on a bot PR's base and applies the step 3 checks, offering to split a grouped PR. It queries open alerts with `--paginate`, and updates the npm lockfile with `--package-lock-only --ignore-scripts` first, stopping on a new package with `hasInstallScript`. It also has a source check for PyPI, Cargo and Actions.
- Failed again: a second `/code-review` found six more gaps. Three came from working on a bot's branch: its commits made the lockfile diff empty, the full check installed new scripts unchecked, and bots rewrite or stop managing a branch a person pushes to. The skill now takes only the target from a bot PR and makes its own PR through steps 2 to 5. The other three: only new packages were checked for install scripts, not packages that moved to a version that adds one; the library command kept `--save-exact`; and the source check trusted the repository field the publisher writes. It now flags every added or moved package with `hasInstallScript`, gives the library command in full, and compares the publisher of the old and new versions.

## 2026-12-25: here-strings and shifts are not heredocs (#36)

- Done: a whole-repo review by the `code-reviewer` agent found four issues; this PR fixes the first. `hooks/lib/BashCommand.pm` matched `<<` with its heredoc pattern even in `<<<foo` and `$((1<<2))`, so every line after it, up to a line equal to the "delimiter", was skipped as heredoc text by all five Bash hooks. A `git commit` on `main` on the next line ran. `<<<` is now read as a token, and `<<` inside `(( ))` does not start a heredoc. The other three findings are in `TASKS.md` for the next PRs.
- Tested: 12 new cases in `tests/guard_main_test.sh`. 9 block cases failed before their fix (exit 0, want 2) and pass after. Two guard the design: a heredoc after `$(( ))` is still skipped, and a `git commit` inside `$(( $(...) ))` is still checked. All 8 test files and `scripts/check.sh` pass.
- Learned: reading heredoc text as commands is not the safe way to be wrong. An apostrophe in it opens a quote that hides the rest of the command, and a `cd` in it moves the folder the hooks check. So the arithmetic range must end exactly where Bash ends it.
- Failed: the first `/code-review` run on the whole repo returned nothing at all; the `code-reviewer` agent was run instead. `/code-review` on this PR then found that the first fix counted `((` as arithmetic even for nested subshells like `((true) && true)`, which close with a single `)`. The depth never went back to 0, so later heredoc bodies were read as commands, and a `git commit` on `main` after one ran (exit 0 on this branch, 2 on `main`). `((` now counts as arithmetic only when a balanced `))` closes it, and heredoc detection is off only up to that point. `/security-review` found the same bug and one more trigger: `((` in a `#` comment, which this parser does not skip. A `))` on a later line could still close it across a heredoc body, so the arithmetic range now also ends at a newline. A second `/code-review` found that this broke `\` + newline inside `$(( ))`, which Bash joins into one line; the scan now steps over an escaped character.
