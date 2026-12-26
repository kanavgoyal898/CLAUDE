# CLAUDE

![Claude](image.png)

My global instructions for [Claude Code](https://claude.com/claude-code). It follows these defaults in every repository, unless that repo's own `AGENTS.md`, `CLAUDE.md` or `CONTRIBUTING.md` says otherwise.

This repo is public on purpose, so others can read and copy the setup under the MIT license. It is a set of configuration files, not an application, so it keeps no `TASKS.md`, `LOG.md`, `CHANGELOG.md`, `LESSONS.md` or decision records of its own; `templates/` still has them for your projects, and the `require-log.pl` hook skips a repo without a `LOG.md`. It is the one exception to the rule in `CLAUDE.md` that every project gets a private remote. Public visibility also keeps branch protection, private vulnerability reporting and free CI minutes for the macOS job, which a private repo on a free plan would lose or limit.

## What's in this repo

Everything here is custom-made for this setup. Each kind has one job; [Rules, workflows, hooks, skills and agents](#rules-workflows-hooks-skills-and-agents) explains how they split the work.

- **Hook:** a script that Claude Code runs on a tool or session event. It checks a rule mechanically, every time, and can block the action or add context. Hooks live in `hooks/` and are turned on in `~/.claude/settings.json`, or in an agent's frontmatter. Details: [Hooks](#hooks).
- **Skill:** a step-by-step procedure or method that is loaded when a task matches its description. A procedure skill runs in the main session only; a method skill may be loaded by agents too. Each skill is a folder in `skills/` with a `SKILL.md`, linked into `~/.claude/skills`. Details: [Rules, workflows, hooks, skills and agents](#rules-workflows-hooks-skills-and-agents).
- **Agent:** a subagent with its own context, instructions and tool limits. The main session hands it a role-specific task, and it returns a report. Agents live in `agents/`, linked as `~/.claude/agents`. Details: [Subagents](#subagents).
- **Template:** a starter file for a new repo. It is copied with `cp -n`, so it never overwrites a file, and then filled in. Templates live in `templates/`, laid out like a repo root. Details: [Templates](#templates).

### Names

Each kind has a naming rule, and `scripts/check.sh` fails on a name that breaks it:

- **Agent:** a job role in kebab case that ends in `engineer`, `scientist`, `architect`, `reviewer`, `designer` or `intern`, such as `qa-engineer`.
- **Skill:** one lowercase word, such as `merge`.
- **Hook:** a verb and an object in kebab case, such as `guard-main.pl`, with a test file named after it, such as `tests/guard_main_test.sh`.

### Hook list

| Hook | Event | What it does |
| --- | --- | --- |
| `guard-main.pl` | Before each Bash command | Blocks `git commit` on `main` or `master`, and pushes that would update them |
| `ask-destructive.pl` | Before each Bash command | Asks you before a command that destroys work git cannot bring back, such as `rm -rf`, `git reset --hard` or `git clean -f`. The rules are in `ask-destructive.policy` |
| `ask-production.pl` | Before each Bash command | Asks you before a command that changes a live system: a deploy, or a change to a cluster or to infrastructure, such as `kubectl apply`, `terraform apply` or `vercel --prod`. The rules are in `ask-production.policy` |
| `ask-protected.pl` | Before each Edit, Write, MultiEdit or NotebookEdit | Asks you before an edit of a file that can leak a secret or change the guardrails: `.env` files, private keys, token files, Claude Code's `settings.json`, git's config and hooks, CI workflows. The rules are in `ask-protected.policy` |
| `block-emoji.pl` | Before each Bash command | Blocks commits and `gh` text (pr, issue, release, gist and api) that contain emoji |
| `block-secrets.pl` | Before each Bash command | Blocks secret files and token-shaped lines in commits and `gh` text |
| `check-commit.pl` | Before each Bash command | Blocks commit messages without a conventional type, with a subject over 72 characters or without the Co-Authored-By trailer. Also checks PR titles and squash subjects |
| `limit-agents.pl` | Before each Agent call, from the subagents only | Lets a subagent start only the built-in Explore agent |
| `offer-handoff.pl` | Session start | Points a new session to an untracked `HANDOFF.md` at the repo root |
| `restore-context.pl` | Session start after a compaction | Puts the branch, last commit, uncommitted files and handoff back in context; in an autopilot run, says to hand off and end the session |
| `require-log.pl` | Before each Bash command | Blocks `gh pr create` when the repo has a `LOG.md` and the branch does not change it |
| `require-lockfile.pl` | Before each Bash command | Blocks `gh pr create` when the branch changes a manifest's dependencies but not the lockfile the repo commits for it |
| `require-tests.pl` | Before each Bash command | Blocks `gh pr create` for a `feat` or `fix` PR that changes code but no test file |
| `check-completion.pl` | When Claude is about to stop (opt-in) | Asks Claude once to commit, push or explain work that is not saved before it ends the turn |
| `gate-quality.pl` | Before `gh pr create` (opt-in) | Runs the repo's own check command, set with `git config claude.qualityGate`, and blocks the PR if it fails |
| `lib/BashCommand.pm`, `lib/ChangeScan.pm`, `lib/AskPolicy.pm`, `lib/PrRange.pm` | None (shared code) | Command parsing for the Bash hooks, the scan of commits and `gh` text for the content hooks, the policy reading and ask decision for the three ask hooks, and the base and branch of a PR for the require hooks |

### Skill list

| Skill | What it does |
| --- | --- |
| `architecture` | Designs a change before code: map, requirements, two or three options with tradeoffs, Mermaid diagrams, a small-PR split with checks, and a decision record. Agents may use it |
| `autopilot` | Works through an agreed backlog unattended: one PR per item through pr and merge, releases the backlog names, and a handoff to a fresh session before the context runs low. scripts/autopilot.sh relaunches it |
| `bootstrap` | Sets up a new repo, or adds missing standard files to an existing one, from `templates/`: copies without overwriting, fills in the facts, then a private HTTPS remote, squash-only merges and branch protection, each after you approve |
| `contribute` | Contributes to a repo you do not own the maintainers' way: their rules and AI policy, the issue first, a fork, their style and checks, their PR template, and nothing public until you approve |
| `debug` | Finds and fixes a bug's root cause: reproduce, failing test, narrow down by experiment, smallest fix, then search for the same mistake. Agents may use it |
| `deploy` | Deploys one green commit after you approve a plan with the exact commands, health checks, rollback step and its trigger, then watches the signals and rolls back on them |
| `documentation` | Writes or fixes docs that match the code: one reader, the right kind of doc, every command and default verified against the code, plain words, and a drift check. Agents may use it |
| `handoff` | Writes `HANDOFF.md` when you stop or context runs low, and keeps it out of git. `offer-handoff.pl` makes the next session pick it up |
| `incident` | Handles a live incident: confirm and size it, keep a timeline, mitigate first with approval for production steps, find the root cause, confirm recovery and write a blameless postmortem. Agents may use it |
| `merge` | Merges a PR when you say "merge": `/code-review`, `/security-review` when needed, green CI on the final commit, stacked PRs retargeted, then a squash merge and branch cleanup |
| `onboard` | Learns a codebase and leaves a map: what it does, how to build, test and run it, its structure and data flow, conventions, traps, and where common changes go. Agents may use it |
| `performance` | Makes code faster or lighter with numbers that beat the noise: agreed metric, repeatable benchmark, profile, one change at a time, alternating A/B runs. Agents may use it |
| `pr` | Opens a PR your way: checks the branch and the full check, updates `TASKS.md`, `LOG.md`, `CHANGELOG.md` and the docs, writes the title and body from real results, then pushes, confirms the PR number and watches CI. `require-log.pl` backs it up |
| `refactor` | Changes structure without changing behavior: a checkable goal, tests that pin today's behavior, small safe moves that each stay green, and the same tests passing before and after. Agents may use it |
| `release` | Cuts a release when you ask: works out the SemVer version from the commits since the last tag, waits for your approval, runs the repo's release tool, then installs the published release and checks that it runs |
| `retro` | Runs a retrospective: gathers PRs, review findings, hook blocks and corrections, gets proposals from software-intern, goes through them with you, and records only what you accept |
| `scope` | Turns a goal into agreed scope by asking you: problem, in and out, runnable acceptance checks, and a ranked PR split with an owner each, added to `TASKS.md`. Answers "What's next?". Replaced the `product-manager` agent |
| `security` | Threat model, then a check of every trust boundary: input, output escaping, auth, secrets, crypto, dependencies and CI, each finding proven by an input. Agents may use it |
| `triage` | Sorts issues, bug reports, alerts and others' PRs into a ranked queue: duplicates, reproduction, severity and labels, reply drafts, and nothing posted until you approve |
| `upgrade` | Upgrades one dependency per PR: picks it with security fixes first, reads its changelog, checks the new release comes from the same source, changes the pin and the lockfile only for it, adapts code with tests, and compares the full check with a baseline |

### Agent list

| Agent | What it does |
| --- | --- |
| `software-architect` | Designs changes that span packages or alter an API, protocol or data model; writes decision records |
| `product-designer` | Designs user flows, screens, states, wording and accessibility, and writes specs to build from |
| `frontend-engineer` | Builds and fixes UI, with accessibility and real-browser checks |
| `backend-engineer` | Builds and fixes APIs, business logic, jobs, integrations, CLIs and MCP servers |
| `database-engineer` | Designs schemas, migrations, indexes and queries |
| `ai-ml-engineer` | Builds features on language models and ML, and proves them with evals |
| `infrastructure-engineer` | Builds and fixes CI, GitHub Actions, containers, infrastructure as code and deploys |
| `site-reliability-engineer` | Handles incidents, observability, service levels, capacity and profiling of running services |
| `research-scientist` | Answers open questions with sources and measured experiments |
| `qa-engineer` | Writes failing tests for bugs, plans tests, and checks features end to end |
| `code-reviewer` | Reviews a diff or PR and reports verified findings, worst first. Cannot edit |
| `security-engineer` | Finds security flaws in a change or design. Cannot edit |
| `adversarial-security-engineer` | Proves which weaknesses can be exploited, with working proofs of concept against local code and fakes only. Reports, does not fix |
| `maintenance-engineer` | Audits a whole repo for dead code, unused dependencies, duplication, stale files and docs drift, and reports a ranked cleanup plan. Cannot edit |
| `documentation-engineer` | Writes and checks comments, docstrings, READMEs, guides and API, config and architecture docs against the code, and finds drift. Changes docs only, never code behavior |
| `software-intern` | Proposes lessons and rule changes from finished work, each with evidence. Never writes rules. Cannot edit |

### Template list

| Template | What it is for |
| --- | --- |
| `AGENTS.md`, `CLAUDE.md` | Project instructions for agents, and the one-line `@AGENTS.md` import for Claude Code |
| `CHANGELOG.md`, `TASKS.md`, `LOG.md` | Changelog, backlog and per-PR session log |
| `LESSONS.md` | Lessons, patterns and anti-patterns the `retro` skill records, each with evidence and a status |
| `SECURITY.md` | How to report a vulnerability privately |
| `docs/decisions/0000-template.md`, `docs/logging.md` | Decision record and logging guide |
| `.github/pull_request_template.md`, `.github/ISSUE_TEMPLATE/*.yml` | PR body, bug, feature and documentation issue forms, and `config.yml`, which turns off blank issues |
| `.github/workflows/ci.yml`, `.github/dependabot.yml` | CI that runs the full check, and weekly dependency update PRs |
| `.github/workflows/release-please.yml`, `release-please-config.json`, `.release-please-manifest.json` | Release PRs and `CHANGELOG.md` from conventional commits |
| `.gitmessage`, `gitignore`, `.gitattributes`, `.env.example` | Commit template, ignore list (renamed to `.gitignore` on copy), line endings, and config keys with placeholders |

## What's in CLAUDE.md

| Section | What it covers |
| --- | --- |
| 1-4. Principles | Think before coding, simplicity first, surgical changes, goal-driven execution |
| Claude Code skills and agents | Use relevant Anthropic capabilities that are available in the session, the split between hooks, skills and agents, the skills in `skills/`, and hand role-specific work to the subagents in `agents/`. How to brief agents, a rule that the main session picks the model and effort for each spawn (frontmatter leaves them unset), and a routing table from task to skill and agents |
| Workflows | New feature, bug fix, performance, code review, questions and explanations, diagrams, each step with its owner |
| Git and GitHub | Repo setup, branches, conventional commits, PR format, review-then-squash-merge, releases |
| Ask me first | Actions that need explicit approval |
| Testing | Test-first, unit / integration / system scope, deterministic tests |
| Code design | Pure core, thin edges, untrusted input, atomic writes, readable CLI output, config examples, pinned dependencies |
| Documentation | README and CI in every repo, `AGENTS.md` as the source of project instructions, `CHANGELOG.md`, `TASKS.md`, `LOG.md`, decision records, logging guide, starting files from `templates/` |
| Writing style | No emoji, results first, real numbers, no unverified claims |
| Long sessions | Task lists, subagents, `HANDOFF.md` between sessions |
| Environment | macOS and zsh gotchas, `gh` setup |

## Install

You need Claude Code, git and Perl. macOS and Linux include Perl. The `gh` CLI is needed only for the skills that work with GitHub, such as `pr` and `merge`; the hooks read `gh` commands as text and never run `gh`.

1. Clone the repo anywhere outside `~/.claude`, for example to `~/code/CLAUDE`:

   ```sh
   git clone https://github.com/kanavgoyal898/CLAUDE.git ~/code/CLAUDE
   cd ~/code/CLAUDE
   ```

2. See what the install would change. This is a dry run and changes nothing:

   ```sh
   scripts/install.sh
   ```

   Each line is one change: `link` for a new link, `backup` for something moved out of the way first, `remove` for a link to a skill this clone no longer has, `settings` for a hook or ask rules added to or removed from `~/.claude/settings.json`, and `write` for a file written. When nothing needs to change, it prints `Nothing to do: this clone is already installed.`

3. Make the changes, then start a new Claude Code session:

   ```sh
   scripts/install.sh --apply
   ```

4. Check it in the new session: `/hooks` lists the hooks and `/agents` the agents, and typing `/` shows the skills, such as `/merge`.

The install links `~/.claude/CLAUDE.md`, `~/.claude/agents` and each skill in `~/.claude/skills` to the clone, so a `git pull` updates them. It merges the hooks and ask rules from `scripts/install-settings.json` into `~/.claude/settings.json` and keeps your other settings. Anything in the way, a file, a folder or a link of your own, is moved to a backup first, and `settings.json` is copied to a backup readable only by you. A second run changes nothing, so run it again after a pull that adds a skill or a hook. It also removes a hook whose script is gone: one in this clone's `hooks/`, such as a hook under an old name, or one at the same place in a clone you moved. It removes a link in `~/.claude/skills` to a skill this clone no longer has. It refuses a clone that is inside `~/.claude` or holds it, a clone whose path has a character other than letters, digits and `. _ / @ + -`, and a `~/.claude/skills` that is a link to skills of your own. It checks that `settings.json` can be written back before it changes anything, and writes it with its keys sorted. The opt-in hooks stay off; see [Opt-in hooks](#opt-in-hooks).

If you move or delete the clone, the links break without warning and sessions run without these instructions. Run the install again from the new place.

To uninstall, run `scripts/uninstall.sh` to see the changes, then `scripts/uninstall.sh --apply`. It removes the links into this clone, the hooks that run from it and the ask rules install added, which it listed in `~/.claude/claude-config-install.json`, so a rule you had before stays. It leaves the backups.

### Install with Claude Code

Paste this into a Claude Code session to have Claude do the steps above and show you each change before it makes it:

```text
Install the Claude Code setup from https://github.com/kanavgoyal898/CLAUDE on this machine.
1. Ask me where to clone it. Suggest ~/code/CLAUDE. It must not be inside ~/.claude.
2. Clone it there with git over HTTPS. If the folder exists, stop and ask me.
3. Check that git and perl are installed. If one is missing, stop and tell me how to install it.
4. Run scripts/install.sh from the clone. It is a dry run. Show me its full output and explain
   each line in one sentence. Point out each "backup" line: it moves something of mine.
5. Wait for me to say yes. Then run scripts/install.sh --apply and show me its output.
6. Tell me to start a new session and run /hooks and /agents to check it.
Do not edit ~/.claude/settings.json or anything else in ~/.claude yourself; only the script
changes them. If a step fails, stop and show me the error.
```

## Subagents

`agents/` holds 16 Claude Code subagents, one file each. The main session hands them work. Each one runs in its own context and returns a report. They follow `CLAUDE.md` like the main session does.

| Agent | Use it for |
| --- | --- |
| `software-architect` | Designs that span packages or change an API, protocol or data model; decision records |
| `product-designer` | UX, interaction design, design specs, accessibility guidance. Requirements stay in `scope` |
| `frontend-engineer` | UI, accessibility, browser checks |
| `backend-engineer` | APIs, business logic, jobs, integrations, CLIs, MCP servers |
| `database-engineer` | Schemas, migrations, indexes, queries |
| `ai-ml-engineer` | LLM and model features, prompts, agents, evals |
| `infrastructure-engineer` | CI, GitHub Actions, containers, infrastructure as code, deploys |
| `site-reliability-engineer` | Incidents, logs, metrics, traces and alerts, service levels, capacity, profiling |
| `research-scientist` | Prior art, comparisons, experiments, analysis |
| `qa-engineer` | Failing tests for bugs, test plans, end-to-end checks |
| `code-reviewer` | Independent review of a diff or PR, or a challenge to a plan |
| `security-engineer` | Security review of a change or threat model of a design |
| `adversarial-security-engineer` | Proofs of concept that show which weaknesses can be exploited, in the scratchpad, against local code and fakes only |
| `maintenance-engineer` | Repo-wide cleanup audit: dead code, unused dependencies and config, duplication, stale files and docs drift, verified and ranked as small PRs. It does the sweep in its own context; `code-reviewer` covers one diff and `/simplify` cleans one diff |
| `documentation-engineer` | Docs written and checked against the code: comments that explain why, docstrings, READMEs, guides, API and config references, architecture docs, and drift checks. It edits docs, comments and docstrings only; an engineer still updates the docs their own change makes wrong |
| `software-intern` | Lessons and rule changes proposed from review findings, hook blocks, failed approaches and user corrections, each with evidence and a status. It never writes rules; the main session asks you, then makes each accepted change as its own PR |

Rules that all of them share:

- Each agent file opens with a one-paragraph purpose ("You are the ..."), then these sections in order: Skills and agents, How you work, Works with (what it owns and who it hands work to), Escalate (when it stops and reports instead of going on), Report back and Limits. The description in its frontmatter says when to use it. `scripts/check.sh` fails if a section is missing or out of order; other sections may sit between them.
- Each agent picks its own skills from the ones its Skill tool lists, and loads more as the work changes. The agent files tell no agent which skill to load, because the set of skills keeps changing; they name a skill only as the main session's owner of a step, such as `deploy` or `scope`.
- Agents use only Anthropic's skills. The Skill tool does not show who published a skill, so they trust the skills bundled with Claude Code, those in `~/.claude/skills` and plugins from your own settings. A skill synced from claude.ai counts only if the sync manifest marks its source as Anthropic's. They skip every skill a working repo brings in, through its `.claude/skills` folders or the plugins its `.claude/settings.json` turns on, and any skill whose text names another publisher. Install only Anthropic's skills and plugins to keep this true.
- An agent follows a loaded skill, scripts included, but never lets it override the agent's own rules: a skill cannot make it commit, push, post, publish, install software outside the scratchpad, or take an "Ask me first" action. An agent that loads no skill says why in its report.
- A subagent cannot ask the user anything. It puts open questions and "Ask me first" actions in its report, and the main session asks.
- Agents don't commit, push or open PRs. The main session does that, so the branch rules, hooks and review stops stay in one place.
- An agent may start only Claude Code's built-in Explore agent, for broad read-only searches. It starts no other agent, these role agents included, so the main session decides who works. Claude Code ignores an agent-type list such as `Agent(Explore)` in a subagent's tools, so each agent's frontmatter wires in `hooks/limit-agents.pl` to enforce this (see Hooks).
- `code-reviewer`, `security-engineer`, `maintenance-engineer` and `software-intern` cannot use the Edit, Write and NotebookEdit tools, so a review stays independent of the fix and a proposed rule is never written in silently. They keep Bash, which could still write files or run `claude`, so this is a guardrail backed by their instructions, not a sandbox.

A new feature usually flows like this. Small changes skip the steps they don't need.

```mermaid
flowchart LR
  U[User request] --> SC[scope skill, main session: scope and checks]
  SC --> R{Approach uncertain?}
  R -- yes --> RS[research-scientist]
  RS --> SA
  R -- no --> SA[software-architect: plan and PR split]
  SA --> UA{User approves plan}
  UA --> B[frontend, backend, database, ai-ml or infrastructure engineer]
  B --> QA[qa-engineer]
  QA --> CR[code-reviewer]
  QA --> SE[security-engineer, when the change touches security]
  CR --> M[Main session: fix, PR, CI, user review]
  SE --> M
```

For a consequential decision, `CLAUDE.md` asks for opposing analyses: `software-architect` recommends, and `code-reviewer` challenges the plan.

`scripts/install.sh` links the folder as `~/.claude/agents`; see [Install](#install). Then start a new session and run `/agents` to see them.

To use one directly, name it: "use the qa-engineer agent to reproduce this bug". Claude also delegates on its own when a task matches an agent's description.

## Rules, workflows, hooks, skills and agents

This repo shapes Claude Code in five ways. Each piece of guidance or work goes to exactly one of them:

| Kind | Use it for | Why this kind |
| --- | --- | --- |
| Rule, in `CLAUDE.md` (and a repo's `AGENTS.md`) | What must be true, one line each: principles, limits, formats, what to ask first | Loads into every session, so it stays short. It says what, not how |
| Workflow, in the Workflows section of `CLAUDE.md` | The order of steps for one kind of task, such as a new feature, a bug fix or a review | Names the owner of each step, so each step has one owner and one copy |
| Hook, in `hooks/`, or permission rule, in `settings.json` | A rule a script or a command pattern can check from the event alone: the command text, the files, the repo state. No judgment, and it must hold every time | It runs on every matching event, whether or not Claude remembers the rule. It can block a tool call or add context |
| Skill, in `skills/` | A procedure the main session runs, because it must ask the user, commit, push, open or merge a PR, or tag; or a method, such as how to debug, that agents may load too | Subagents cannot ask the user and never commit or push, so procedure skills are main session only. A skill's full text loads only when it is used |
| Agent, in `agents/` | Work done in isolation that returns a report: building, testing, reviewing, researching | Its own context, independent judgment and tool limits, such as reviewers that cannot edit |

If it must always be true, it is a rule; if it is an order of steps across owners, it is a workflow. If a script can check it, it is a hook, or a permission rule when matching the command text is enough. If it needs the user or a sequence of git and `gh` steps, it is a skill. If it needs its own context or an independent view, it is an agent. A hook backs up a rule that a skill or `CLAUDE.md` states; it never replaces the procedure. A skill may hand work to an agent. Each skill says in one line who may run it. A procedure skill, with a git, `gh` or ask-the-user step, says "Main session only." and tells a subagent that loads it to stop and report. A method skill, with none of those steps, says "Agents may use this skill.", and agents load it like any skill in `~/.claude/skills`. `scripts/check.sh` fails if a skill has no such line, or has both, or if any file in a method skill's folder has a step that only the main session takes: a `git` command that changes history, branches or a remote (`commit`, `push`, `tag`, `merge`, `rebase`, `reset`, `checkout`, `switch`, `branch`, `cherry-pick`, `revert`, `stash`), a `gh` command, or asking the user. A line that forbids the step, such as "Never git push", does not count.

| Skill | Does |
| --- | --- |
| `architecture` | Designs a change that spans packages or alters an API, protocol, data model or dependency, and agents may use it. It maps the components and boundaries the change touches, states requirements with numbers, assumptions and what is out of scope, and compares two or three real options on complexity, risk, cost to change later and what each rules out. It recommends the simplest one that works, and designs the parts that are hard to change: interfaces, data and migrations, boundaries, failure and security. It draws them in Mermaid, splits the work into small PRs with checks and owners, and writes a decision record for a consequential choice. `software-architect` may load it |
| `autopilot` | Finishes an agreed backlog without you at the keyboard, main session only. It loads `HANDOFF.md`, finishes half-done work first, then builds each agreed item as one PR: the repo's workflow with tests first, `pr`, then `merge` with its reviews and green CI. Starting autopilot is the go-ahead for those merges and for the releases the backlog names, nothing else: not for PRs it did not open, merges that deploy, or new items, which it adds to Open decisions instead of Next. The ask rules still stop force pushes, releases and settings changes, and in a headless session that means they are refused; autopilot cannot turn them off and records them instead. Decisions that are yours go under Open decisions in `HANDOFF.md`. It hands off to a fresh session every two or three PRs, or after a compaction. `scripts/autopilot.sh` starts each session, and a stop file, a waiting file or two sessions with no new commit end the loop |
| `bootstrap` | Sets up a new repo, or adds missing standard files to an existing one. It copies `templates/` without overwriting, removes what the project does not need, fills in the facts, and connects a private HTTPS remote. GitHub creates `main`, so no commit lands on it. After you approve, it turns on squash-only merges, branch auto-delete and branch protection, and says what a free plan refuses |
| `contribute` | Sends a change to someone else's repo, main session only. Their `CONTRIBUTING.md`, templates, style and checks win over your defaults, but nothing public goes out without your approval: each issue, PR, comment and fork is shown first. It reads their AI policy and stops if they forbid AI help, and says when a CLA or DCO sign-off is needed. It sends security bugs through `SECURITY.md`, never a public issue. It searches for the same issue or PR, opens an issue first for anything bigger than a small fix, builds with tests in their framework, and runs their full check. Then it fills in their PR template and answers review, with each reply shown to you first |
| `debug` | Fixes a bug from its root cause, and agents may use it. It reproduces the bug with the smallest failing input (counting failures over 20 runs when it is flaky), writes the failing test with the real input, and narrows the cause by testable hypotheses: halving the input, the path or the history with `git bisect run` in a scratch clone. It states the cause with evidence, makes the smallest fix, checks that the test fails without it, runs the full check, and lists the same mistake elsewhere. If it cannot reproduce the bug, it adds the logging that would explain the next failure instead of guessing |
| `deploy` | Deploys a service, main session only. It finds how the repo deploys (by hand or by a workflow, the environments, the running version, health signals and rollback), and stops and asks when the repo does not say. It reads the default branch from the remote without touching your checkout. It requires every Actions run, check run and commit status on that commit to pass, and lists skipped ones as risks. Then it pins the SHA and deploys from a worktree of it. It shows you a plan per environment: each command, the dry-run output masked at the source, risks, the health checks with their healthy values and watch time, and the rollback with its trigger. It goes on only after you approve, staging before production with a fresh production dry run, and applies saved plans as approved. It rolls back when a signal fires, or fixes forward when a migration rules a rollback out. A failed rollback stops it and goes to `site-reliability-engineer`. In a repo that deploys on push, the plan comes before the merge, and `merge` asks for it |
| `documentation` | Writes or fixes docs that match the code, and agents may use it. It names the reader and picks one kind of doc: tutorial, how-to, reference, explanation, README, comment or docstring. It finds each command, flag, key and default in the code before writing about it, and runs each command in a scratch folder for its real output, or marks it "not run". It writes plainly, with steps, tables and Mermaid diagrams, keeps comments to why, and checks for drift both ways between docs and code. `documentation-engineer` may load it |
| `handoff` | Writes `HANDOFF.md` at the repo root when you stop or context runs low, and keeps it out of git. The `offer-handoff.pl` hook makes the next session pick it up |
| `incident` | Handles a service that is down, slow or wrong for its users, and agents may use it. It confirms the problem from a signal, sizes the impact and gives a severity, and keeps a UTC timeline from the first minute. It proposes the fastest safe mitigation, such as a rollback, a flag, capacity or a restart with evidence saved, and each production step waits for your approval. It finds the root cause and the trigger from evidence, confirms recovery over a watch period, drafts status updates without sending them, and writes a blameless postmortem with actions that each have an owner. `site-reliability-engineer` may load it |
| `merge` | Lands one PR when you say "merge" or "approve and merge". It checks the PR is open, ready and mergeable, runs `/code-review`, and runs `/security-review` when the diff touches security-relevant areas, saying which way it decided. It fixes real findings with tests first, waits for green CI on the final commit, and moves stacked child PRs to `main` with `gh api` before deleting the branch. Then it squash merges with a subject of 72 characters or fewer, updates local `main` and reports. It never merges on red or pending CI and never bypasses branch protection |
| `onboard` | Builds a correct model of a repo that is new to you or the user, and agents may use it. It reads what the repo says about itself, finds the build, test and run commands (CI first, since it runs), and runs only safe ones in a trusted repo, listing the rest as "not run". It maps the folders and entry points, follows one real request from entry to output, and draws the components and data flow in Mermaid. It finds the conventions with an example file each and the traps, with `file:line` for every claim, and says where the most common changes go |
| `performance` | Improves speed, memory or throughput only with measurements, and agents may use it. It agrees on one metric, a target and the metrics that must not get worse, builds a scripted benchmark on a real workload, and runs the baseline at least 5 times for a median and a noise floor. It profiles to find the hot spot with numbers, changes one thing at a time with the full check passing, and A/B tests old against new in alternating runs. A change stays only if its gain beats the noise, and changes that did not help are reported too |
| `pr` | Opens one small PR whose docs already match the change. It checks the branch, runs the full check in the session, predicts the PR number, then updates `TASKS.md`, `LOG.md`, `CHANGELOG.md` (unless release-please writes it) and any doc the change makes wrong. It writes a conventional title and a body from the repo's PR template, or Summary, Why, How it was tested and Known limits, with real results. Then it pushes, opens the PR, checks the number, watches CI and stops for your review. The `require-log.pl` hook blocks a PR that skipped the `LOG.md` entry |
| `refactor` | Restructures code without changing what it does, and agents may use it. It names a goal a reader can check, records the full check, and adds characterization tests where coverage is thin. Bugs found there are reported, not fixed in the same change. It moves in small safe steps (rename, extract, inline, move), runs the tests after each one and undoes any step that turns them red. It keeps the public surface the same, and proves the same tests pass with the same counts. A large refactor is split into small changes, with pure moves apart from edits. `/simplify` cleans one diff; this is for a planned restructure |
| `release` | Cuts one release, main session only. It checks the default branch is clean and green, finds the release tool (release-please, a Homebrew tap, npm, or plain tags with a GitHub release), and works out the version from conventional commits: breaking is major (minor before 1.0), `feat` minor, `fix` patch. It shows you the version, the deciding commits and the notes, and goes on only after you approve. Then it merges the release PR or tags and publishes, installs the published copy in the scratchpad, and checks `--version` and one real command. It never moves or reuses a published tag; a bad release is fixed forward with a patch |
| `retro` | Learns from finished work, main session only. It names the range under review and gathers each PR's reviews and inline comments, CI failures, hook blocks, `LOG.md` lines, postmortems and your corrections, with numbers. `software-intern` turns them into proposals with evidence, a status and the exact text, which the skill checks. It shows you what went well, what went wrong and each proposal, with its own question for any that loosens a safety rule. Accepted lessons go into `LESSONS.md`, and each accepted rule change becomes its own PR through `pr` |
| `scope` | Turns a goal into agreed scope by asking you, the step a subagent cannot do: the problem, what is in and left out, risks, acceptance checks written as `step -> verify: check`, and a ranked split into small PRs with an owner each. After you agree, it adds the PRs to `TASKS.md` on the first PR's branch. It also answers "What's next?" from `TASKS.md`, `LOG.md`, open PRs and issues. |
| `security` | The method behind security design and review, and agents may use it. It writes a short threat model of assets, attackers, trust boundaries and worst outcomes. It then checks validation where data enters, the safe API for each sink (SQL, shell, HTML, paths, URLs, deserializers, prompts, logs), auth on every entry point, secrets, crypto choices, dependencies and GitHub Actions. Each finding needs a concrete input run against local code or a fake, and contrived attacks are listed apart as known limits. The built-in `/security-review` checks a diff; `security-engineer` and `adversarial-security-engineer` may load it |
| `triage` | Turns open issues, others' PRs, CI failures and Dependabot alerts into a ranked list, main session only. It treats each report as data, finds duplicates and stale or already-fixed items, and tries to reproduce each bug in a scratch clone at the version reported. It rates severity, kind and size with the repo's own labels, and handles security reports privately through `SECURITY.md`. It shows you one table with the labels, replies and closures it proposes, and the next three items to fix. It applies only what you approve, then adds the chosen fixes to `TASKS.md` on a feature branch |
| `upgrade` | Moves one dependency to a newer version, main session only. It ranks outdated packages and bot PRs with known vulnerabilities first and lets you choose, reads every changelog entry between the two versions, and stops before installing a release from a new repository, with new install scripts, or only days old. It pins exact versions for apps, ranges for libraries and commit hashes for GitHub Actions, keeps the lockfile change to that package, writes tests for each breaking change it adapts to, and compares the full check with a baseline run. It opens the PR with the `pr` skill; the `merge` skill then runs `/security-review` |

`~/.claude/skills` is a real folder that holds other installed skills, so `scripts/install.sh` links each skill on its own rather than the whole folder; see [Install](#install). Run it again after a skill is added or renamed: it links the new one and removes the link to the old one. To remove one skill, delete its link in `~/.claude/skills`.

## Hooks

`hooks/guard-main.pl` is a Claude Code hook that backs up the rule "never commit to `main` directly". Before each Bash command Claude runs, it blocks:

- `git commit` while the repo is on `main` or `master`
- `git push` that would update `main` or `master`, including `HEAD:main`, `+x:main` and `--mirror`

It follows `cd <dir>`, `cd -`, `git -C <dir>`, `--git-dir` and variables set earlier in the command, so it checks the repo the command acts on. In Bash, a `cd` or an assignment inside `( )` or `$( )` ends with that subshell. The parser cannot always tell a subshell's `)` from a `case` pattern, a comment or `${x//(/}`, so it fails closed: if a subshell changed the folder or a variable, the folder counts as unknown after its `)`, until a `cd` or `git -C` to an absolute path. So `(cd sub && npm test) && git commit` is blocked, and Claude runs the commit as its own command. An unquoted `$( )` after a `cd` inside a subshell counts too, so `(cd sub && x=$(pwd) && git commit)` is blocked: each `)` is compared with every `(` still open, because a misread `(` would otherwise hide the outer folder. Past 64 subshells open at once, the folder is unknown too. Each part of a pipeline (`|`, `|&`) and each list that ends in `&` also runs in a subshell, so a `cd` or an assignment there makes the folder or the variable unknown after it, just as after `)`: `cd repo | true; git commit` is blocked. A `{ }` group, `if`, `while`, `until`, `for` or `case` that is piped or sent to the background counts as one part, and a line that ends in `|`, `&&` or `||` goes on to the next. `>&2`, `2>&1`, `&>` and `>|` are redirects, not separators, but only when the `>` or `<` is unquoted: in `echo '>'& git commit` the `&` still starts a new command. It reads quotes and heredocs, and tells them apart from here-strings (`<<<`) and `<<` shifts in `(( ))`, so multi-line commit messages are checked, and it looks past `(`, `exec`, `command` and `env`. A heredoc whose end line never comes is read as commands too, because that `<<` is more likely a shift the parser misread. It still reads Bash only as text: a command built to fool it, such as a fake heredoc whose end word does appear later, can get past it, so branch protection stays the real guard. When a path depends on something only the shell knows, such as `$(mktemp -d)`, it blocks the commit and asks for an absolute path. When it blocks, Claude sees why and is told to create a feature branch.

`hooks/block-emoji.pl` backs up the rule "no emoji anywhere". It uses the same emoji test as `scripts/check.sh`, so text symbols such as check marks and arrows pass. It blocks:

- `git commit` when the message has an emoji: `-m`, a heredoc, or a `-F` file. Only the commit command and its heredoc are checked, so an emoji in another part of the same command, such as an `echo`, does not block it.
- `git commit` when a line it adds has an emoji. Lines already in the repo don't count. When the same command runs `git add`, it also checks the unstaged and untracked changes that add will stage: the named paths, or the whole repo for `git add -A`. With `-a` or a pathspec, the commit itself checks unstaged changes. UTF-16 and UTF-32 files with a byte order mark are checked too.
- `gh pr` and `gh issue` create, edit, comment, review and merge when their text or `--body-file` has an emoji
- `gh release create`, `edit` and `upload` when their text, `--notes-file` or a text asset has an emoji, `gh gist create` and `edit` when a file they share has one, and `gh api` when its fields, a `-F key=@file` or its `--input` file has one, since the `merge` skill edits a PR body with `gh api`

When it blocks, it names the file, the line and the code point.

`hooks/block-secrets.pl` backs up the rules "never commit secrets" and "never embed API keys". It checks the same commit messages, added lines and `gh` text as `block-emoji.pl`, and blocks:

- files that usually hold secrets, in any letter case: `.env`, `*.env`, `.env.*` and `*.env.*`, `.envrc`, `id_rsa` and other SSH private keys, `*.pem`, `*.key`, `*.p12`, `*.pfx`, `*.ppk`, `*.jks`, `*.keystore`, `.netrc`, `.pgpass`, `.pypirc` and `credentials.json`. Public keys (`.pub`) and copies ending in `.example`, `.sample`, `.template` or `.dist` are allowed, and so is deleting a file. A file named in `git add -f` is checked even when it is git-ignored. The same file-name check covers the assets `gh release create` and `gh release upload` attach, including a `#label` suffix, a glob such as `dist/*` and a list such as `{a,b}`, even when the command creates the file first. A text asset's contents are checked for tokens and emoji too. It also covers the files `gh gist create`, `gh gist edit <id> <file>` and `gh gist edit --add` share. Their text is checked as published text, so the test-file allow marker does not count. Paths through variables such as `$F` are expanded first. A gist from stdin follows the stdin rule below, and a gist file that does not exist yet follows the body-file rule. A `**` glob is blocked, because zsh and Perl expand it differently.
- lines that look like a private key block or a token with a known prefix: AWS, GitHub, Anthropic, OpenAI, Slack, Google, Stripe live and npm, and an AWS secret access key right after its name (`aws_secret_access_key = ...`, `AWS_SECRET_ACCESS_KEY=...`, `"SecretAccessKey": "..."`, `aws-secret-access-key: ...`, `aws configure set aws_secret_access_key ...`, `aws_secret_key: ...`, `:secret_access_key => ...`), since the key itself has no prefix. A plain `secret_key`, as Terraform names it, is not checked, because the name is too common

When the hooks cannot tell which repo a commit runs in, for the reasons `guard-main.pl` gives above, `block-emoji.pl` and `block-secrets.pl` block it too, because they cannot read its changes, and so does a relative `--body-file` in a `gh` command. A `--body-file`, `-F` or `--input` path that only the shell knows, such as `F=$(mktemp)`, is blocked too, with a message to use a literal path. When the command also has a heredoc, which may write that file, as in `cat > /tmp/body.md <<'EOF' ... EOF` then `gh pr create --body-file /tmp/body.md`, the whole command text is checked as well as any old copy of the file. A file that does not exist yet and that no heredoc writes, such as one from `cp` or `curl`, is blocked: write it in an earlier command, so the hook can read it. Text read from stdin, through `-` or `/dev/stdin` as a `--body-file`, `--input` or `git commit -F` value, or a gist from stdin, is checked where it comes from: the file a `<` redirect names, the files a `cat` before a `|` reads, or the command itself for a heredoc, a here-string, or `echo` or `printf` before a `|`. Text any other command pipes in, such as `./make-body.sh | gh pr create --body-file -`, is blocked, because the hook cannot read it. So is a here-string, `echo` or `printf` that expands `$( )` or a variable, and any stdin reader inside a `( )` that a `|` feeds. It names the file, the line and the kind of secret, but never prints the secret. For a fake key in a test file, add the comment `block-secrets: allow` on that line. The marker counts only in test folders and test files, never in commit messages, `gh` text or other files, so Claude cannot use it to wave a real key through.

`hooks/check-commit.pl` backs up the rule "conventional commits". It blocks `git commit` when the message:

- does not start with a type from `templates/.gitmessage` (`feat`, `fix`, `docs`, `refactor`, `test`, `ci`, `chore`), with an optional scope and `!`, then `: ` and a summary
- has a subject over 72 characters
- has no `Co-Authored-By: Claude ... <noreply@anthropic.com>` trailer

It reads the message from `-m`, `-F <file>`, `-F -` with a heredoc, and `$(cat <<'EOF' ... EOF)`. A trailer added with `--trailer` counts. It also checks the type and length of a `gh pr create` or `gh pr edit` title and a `gh pr merge` subject, because they become the squash commit's subject. It skips commits with no message (`--amend --no-edit`), `--fixup` and `--squash` commits, messages the shell builds such as `$(cat msg.txt)` or `"$VAR"` (a `$` in single quotes is plain text and is checked), and repos with no remote, so throwaway test repos can commit freely. If you turn off Claude Code's commit attribution, drop the trailer check.

`hooks/limit-agents.pl` backs up the subagent rule "start only the Explore agent". It is not in `settings.json`: each file in `agents/` names it in a `hooks` block in its frontmatter, so it checks only the Agent calls those subagents make, and the main session can still start any agent. It blocks every agent type except the built-in `Explore`, a call with no type (that starts `general-purpose`), and input it cannot read. The frontmatter finds it at `$HOME/.claude/agents/../hooks/limit-agents.pl`, which works when `~/.claude/agents` is the link that `scripts/install.sh` makes. Its matcher, `Agent|Task`, covers the older name of the tool too. Claude Code lets a call run when a hook command fails with any exit code but 2, so the command checks that the script exists first. If it is missing, for example because the agents were copied rather than linked, every agent call is blocked with a message that says to restore the symlink. `scripts/check.sh` fails if an agent file does not wire it in.

`hooks/offer-handoff.pl` backs up the rule "the next session reads `HANDOFF.md`, finishes the work, then deletes it". It is a SessionStart hook: when a session starts, resumes or is cleared in a git repo whose root holds `HANDOFF.md`, it adds context that names the file and says to read it, finish the work and delete it. The `handoff` skill writes the file. The hook skips compaction, because that session goes on and may be the one that wrote the file. It also skips a `HANDOFF.md` that git tracks, in any letter case, a root entry not spelled exactly `HANDOFF.md` (macOS file systems fold case, so a committed `Handoff.md` or a Unicode look-alike would otherwise pass), a folder and a symlink: a committed handoff came with the repo, not from a session, so a cloned repo cannot use it to give Claude instructions. It never blocks a session; on bad input it prints nothing.

`hooks/restore-context.pl` backs up the rule "commit at each passing step, so work can resume from git". You prefer a fresh session to a compacted one. When a compaction happens anyway, the summary can drop where the work stands, so this SessionStart hook runs only for the `compact` source and adds context from git. It names the branch and the last commit, and lists the uncommitted files, up to 20 by name. That text comes from the repo, so each value is quoted, with control characters made spaces and cut to 100 characters, and the context says it is data, not instructions. `git status` runs with `core.fsmonitor` off and no optional locks, so the repo's config cannot run a command through it. When `CLAUDE_AUTOPILOT=1` is set, as `scripts/autopilot.sh` does, it also says to commit what passes, update `HANDOFF.md` and end the session, so the loop starts a fresh one. It points to an untracked `HANDOFF.md`, with the same checks as `offer-handoff.pl`. Then it says to read the task list and the files being changed again before editing. Git already holds the saved state, so there is no separate save hook. It never blocks a session; on bad input or outside a repo it prints nothing.

`hooks/ask-destructive.pl` backs up the rule "ask me first before deleting files or data you didn't create". It asks instead of blocking: it returns the hook `ask` decision, so Claude Code shows a permission prompt with the reason, and the command runs once you approve. Asking keeps the hook usable in repos whose own work is deleting things. Each rule in `hooks/ask-destructive.policy` is a Perl regex and a reason, matched against each simple command with the program's folder, assignments, wrappers (`sudo`, `doas`, `env`, `nice`, `timeout`, with their options) and git's global options removed, so `git -C dir reset --hard`, `sudo -u root rm -rf x` and `/bin/rm -fr x` still match. Under `xargs`, the command it runs is checked as well, so `... | xargs git branch -D` asks. SQL that a database shell reads from a heredoc, a here-string or a piped `echo`, `printf` or `cat` is checked too, also inside `docker exec`; SQL in a file passed with `-f`, and `DELETE FROM` with no `WHERE`, are not. A space inside one quoted word does not count as a space, so a commit message or a `grep` pattern that mentions `rm -rf` does not ask. The shipped rules cover recursive `rm`, `find -delete` and `-exec rm`, `shred`, `dd of=`, disk erasing, `git reset --hard`, `git clean -f`, `git checkout` of paths (`--`, `.`, `HEAD file`, `--ours`), `git checkout -f` and `git switch --discard-changes`, `git restore` of the work tree, `git branch -D`, `git stash drop` and `clear`, `git worktree remove --force`, history rewrites, `git reflog expire`, `DROP` or `TRUNCATE` in a database shell, `dropdb`, `redis-cli FLUSHALL`, Docker volume deletion, and the Prisma, Rails and Django commands that reset a database. Force pushes and repo deletion are left to the [ask-first permission rules](#ask-first-permission-rules). Some commands do not ask, or the prompts would come so often they get approved unread: a plain `rm file`, a `git clean` dry run, and a recursive `rm` whose every target is a folder a build makes again, named directly (`node_modules`, `dist`, `build`, `target`, `.venv`, `__pycache__` and other caches), or a path below `/tmp` or another temporary folder. A target with `..` or one the shell expands, such as `"$dir"`, still asks. Edit the policy to change them, or set `ASK_DESTRUCTIVE_POLICY` to a file of your own, which replaces it. If the policy file cannot be read or has no rules, it asks before every command and says why, so a wrong path is seen at once. A rule that does not compile is skipped, so a typo cannot stop every command, and `scripts/check.sh` fails on one in the shipped file. In a headless `claude -p` session nobody can answer, so Claude Code refuses the command, which is what autopilot needs. Whether a hook `ask` still prompts in `bypassPermissions` mode is not documented. A script or an alias gets past it.

`hooks/ask-production.pl` backs up the `deploy` skill and the `merge` skill's rule that you approve a deploy plan first. It works like `ask-destructive.pl`, with its rules in `hooks/ask-production.policy`, and `ASK_PRODUCTION_POLICY` replaces them. It asks before a change to a Kubernetes cluster or what runs in it (`kubectl apply`, `delete`, `scale`, `exec`, `cp`, `rollout restart` and others, `helm` and `helmfile` installs, upgrades and syncs, `argocd app sync`), Docker Swarm stack and service changes, and `terraform`, `tofu` or `terragrunt` `apply`, `destroy`, `import`, `refresh` or a state change. It also asks before `pulumi up` or `destroy`, `cdk deploy`, `serverless deploy` and a production deploy on Vercel, Netlify, Fly, Cloudflare (`wrangler` workers and Pages), Firebase, Google Cloud, Azure (`az ... deploy`, `delete`, `create` and similar), AWS SAM, Heroku (any `heroku*` remote) and Elastic Beanstalk. On AWS it asks before an upload to an `s3://` bucket, an `s3 rm`, and any `create-`, `delete-`, `update-`, `put-`, `terminate-`, `stop-` or similar call. `ansible-playbook`, a deploy script run directly (`./deploy.sh`, `bash scripts/deploy.sh`), a project's `deploy` script (also with `--filter`, `--prefix`, `workspace` or `turbo`) or `make deploy` target, and `gh workflow run` of a deploy, release or prod workflow, or one given a production input, ask as well. The verb must be the first word after the program's options, so `kubectl -n prod apply` asks and `kubectl logs web -c create` does not. Under a runner that loads credentials or a tool (`aws-vault exec`, `op run`, `doppler run`, `infisical run`, `dotenv`, `direnv exec`, `uv`, `poetry` or `pipenv run`, `npx`, `bunx`), the command it runs is checked too, and `wrangler@latest` reads as `wrangler`; `ask-destructive.pl` gets the same through `AskPolicy.pm`. Reads, plans, diffs and dry runs do not ask: `kubectl get`, `diff` and `rollout status`, `--dry-run` (but not `--dry-run=none`), `terraform plan`, `helmfile diff`, a download from S3, `kubectl cp` out of a pod, `gcloud components update`, `gcloud ... list` and `describe`, `vercel build`, `make -n`, `wrangler --dry-run`, `ansible-playbook --syntax-check` and `--list-hosts`, and any command with `--help` or `-help`, `pulumi preview`, `cdk diff`, a Vercel or Netlify preview deploy, `ansible-playbook --check`. It cannot tell production from staging, so it asks for both. `kubectl exec` asks even for a read, because a command inside a live pod is what this hook is for. Tools it does not know yet include Kamal, Capistrano, Railway, Supabase, `gsutil`, `doctl`, OpenShift's `oc` and `git push dokku`; add rules for the ones you use. `hooks/lib/AskPolicy.pm` holds the code the three ask hooks share: reading the policy and printing the decision, and for the two Bash hooks, reading each command.

`hooks/ask-protected.pl` backs up the "Ask me first" items about secrets, security settings and your real config. It asks before Claude edits a file through the Edit, Write, MultiEdit or NotebookEdit tool when the file's absolute path matches a rule in `hooks/ask-protected.policy`. It checks the path with `//` and `..` removed, and also where it really goes: it follows each link one part at a time, as the system does, so a `..` after a linked folder, a new file under a linked folder and a dangling link are all checked where they land. Case is ignored, because macOS file systems fold it. A rule that starts with `~/` matches below your home folder (the account's home folder if `HOME` is unset), and one that starts with `@HOOKS@/` matches below the folder the hooks are in. A path given as `~/...` is read as your home folder. The shipped rules cover `.env` and `.env.*` (not `.env.example`, `.sample`, `.template` or `.dist`), `.envrc`, `.pem`, `.key`, `.p12`, `.pfx` and Java key stores, private SSH keys and everything in `~/.ssh`, `.npmrc`, `.pypirc`, `.netrc`, `.pgpass`, `.vault-token` and `.git-credentials`, the GitHub CLI token in `gh/hosts.yml`, `~/.docker/config.json`, Terraform variable and state files, `~/.aws` credentials and config, `~/.kube/config`, `~/.config/gcloud`, `credentials*.json`, `secret*.json` and `service-account*.json`, `.claude/settings.json` and `settings.local.json` in any folder, the hook scripts, policies and shared code themselves and anything in `~/.claude/hooks`, so Claude cannot edit a guardrail away without asking, `~/.claude.json` and `.mcp.json`, which start MCP server commands, `~/.gitconfig` and `git/config` (both also below `XDG_CONFIG_HOME`), `.git/config`, worktree configs and the hooks in `.git/hooks`, submodules, `.husky` and `.pre-commit-config.yaml`, and `.github/workflows` and `.github/actions`. Some files that hold no secret ask too, such as `.env.test`, a Keynote `.key` file or a test certificate; approve those. `ASK_PROTECTED_POLICY` replaces the rules. A Bash command that writes one of these files, such as `echo x > .env`, gets past it; `block-secrets.pl` still checks what gets committed.

`hooks/require-log.pl` backs up the rule "a dated `LOG.md` entry in each PR a session opens". It blocks `gh pr create` in a repo that has a `LOG.md` at the PR's head when the branch's commits since its base do not change it. The base is `--base` or `-B` when given, otherwise the default branch that `origin/HEAD` names, then `main` or `master`; it compares against the remote copy when there is one. `--head` or `-H` picks the branch, with an `owner:` prefix allowed. Both flags work as a separate word, after `=`, or attached, as in `-Bmain`. An entry that is not committed does not count, and the message says so. It runs git from the repo root, so a subfolder works. When it cannot tell which repo the command runs in, it blocks, as the other hooks do. It is a backstop otherwise: when it cannot tell the base or the branch, it lets the command run. The `pr` skill writes the entry.

`hooks/require-lockfile.pl` backs up the rule "both commit the lockfile". Before `gh pr create`, it compares the branch with its base, found the same way as for `require-log.pl`. It blocks when a manifest's dependencies change but the lockfile the repo already commits for it does not, and names the command that updates it. The manifests are `package.json` (with `package-lock.json`, `npm-shrinkwrap.json`, `pnpm-lock.yaml`, `yarn.lock` or `bun.lock`), `composer.json`, `pyproject.toml` (with `uv.lock`, `poetry.lock` or `pdm.lock`), `Cargo.toml`, `Pipfile`, `Gemfile` and `go.mod` (with `go.sum`). The lockfile may sit in the manifest's folder, or in a folder above it when the manifest is a member of that folder's workspace (`workspaces` in `package.json`, `pnpm-workspace.yaml`, `[workspace] members` in `Cargo.toml`, `[tool.uv.workspace] members`), so an example or a fixture outside the workspace runs. When two lockfiles are committed, a change to either one counts, and a branch that deletes the committed lockfile is blocked. Only what the lockfile depends on counts: the dependency keys of a JSON manifest (also `workspaces`, `pnpm.overrides`, and Composer's `repositories`, stability and platform), the dependency tables of a TOML one with their subtables, `[project]` dependencies, `[tool.uv]` sources and dev dependencies, a Pipfile's `[source]` and `[requires]`, Cargo's `[package]` name and version (and `[project]`'s for `uv.lock`), any line of a `Gemfile`, and the require and replace lines of `go.mod`. So a new script in `package.json` or a ruff setting in `pyproject.toml` runs. A repo that commits no lockfile has nothing to back up, and runs.

`hooks/require-tests.pl` backs up the rule "new logic and bug fixes ship with tests written first". Before `gh pr create` (or `gh pr new`), it reads the PR's type from `--title` or `-t` when the command gives one, otherwise from the branch's commit subjects; a title the shell builds, such as `$(git log -1 --format=%s)`, counts as not given. For a `feat` or `fix` PR in any letter case (with a scope or `!` too), it blocks when the branch changes code files but no test file. Code files are those with a programming language's extension, such as `.py`, `.ts`, `.go`, `.rs`, `.pl` or `.sh`. A test file is a code file in a `test`, `tests`, `t`, `__tests__`, `spec`, `testing` or `e2e` folder, or one named like `test_x.py`, `x_test.go`, `x.test.ts`, `x_spec.rb`, `x.cy.ts`, `x_unittest.cc` or `FooTest.java`; a fixture or a doc in a test folder does not count. Docs-only and config-only PRs change no code, so they run. So do other types, such as `refactor`, whose rule is that the same tests pass. When no test can cover a change, a commit with the git trailer `No-Tests: <reason>` lets the PR through, where the review can see it; a line in a commit body that only starts with `No-Tests:` does not count. Rust tests inline in `src/` with `#[cfg(test)]` are not seen, so a Rust fix needs the trailer or a file in `tests/`. It cannot tell whether the tests ran; CI runs them on the PR.

`hooks/lib/PrRange.pm` holds what `require-log.pl`, `require-lockfile.pl`, `require-tests.pl` and `gate-quality.pl` share. It reads `gh pr create`, its alias `gh pr new` and `gh -R repo pr create`, skipping the value of every option that takes one, so a `--body` that starts with `-t` is not read as the title. It finds the repo, the PR's branch, the base it merges into and the commit where the branch left it.

### Opt-in hooks

These hooks are heuristics or need setup in each repo, so they are off until you add them to `settings.json`. `scripts/install.sh` and the settings example below leave them out.

`hooks/check-completion.pl` backs up the rule "keep a task list and commit at each passing step". It is a Stop hook: when Claude is about to end its turn in a git repo, it lists the work that is not saved, which is changed, staged or new files that git does not ignore, and commits the upstream does not have. It then asks Claude once to commit and push, or to say in its reply why the work stays as it is. An untracked `HANDOFF.md` does not count. It asks only once per stop, because Claude Code sets `stop_hook_active` when Claude goes on because of a stop hook, and the hook then lets it stop. A turn that only answers a question can end with uncommitted work on purpose, which is why it is opt-in. To turn it on, add to `~/.claude/settings.json`:

```json
{
  "hooks": {
    "Stop": [
      { "hooks": [ { "type": "command", "command": "/path/to/CLAUDE/hooks/check-completion.pl" } ] }
    ]
  }
}
```

`hooks/gate-quality.pl` backs up the rule "run the full check" before a PR opens. Before `gh pr create` runs, it runs the repo's own check command and blocks the PR when the check fails or runs past 540 seconds, which is under Claude Code's 600-second hook limit. It shows Claude the last 40 lines of the output, with escape codes removed. The command comes from each repo's git config, so a repo without one is not affected:

```sh
git config claude.qualityGate 'scripts/check.sh'
```

The command runs with `sh -c` in the repo root, with no input, on the files as they are on disk, which can differ from the branch the PR comes from. It is a command the repo's config chooses, like a git hook, so set it only in repos you trust. To turn the hook on, add it to the Bash `PreToolUse` hooks in `~/.claude/settings.json`, with a `timeout` above 540:

```json
{ "type": "command", "command": "/path/to/CLAUDE/hooks/gate-quality.pl", "timeout": 600 }
```

### Turn on the hooks by hand

The hooks were renamed to the verb-object rule in [Names](#names). If your `settings.json` still names an old file, that hook is off without a warning, because Claude Code blocks only on exit code 2 and a missing file exits 127. Run `scripts/install.sh --apply` again: it removes each hook whose script in this clone's `hooks/` is gone, and adds the new names. The old and new names:

| Old name | New name |
| --- | --- |
| `no-emoji.pl` | `block-emoji.pl` |
| `no-secrets.pl` | `block-secrets.pl` |
| `commit-message.pl` | `check-commit.pl` |
| `explore-only.pl` | `limit-agents.pl` |
| `handoff.pl` | `offer-handoff.pl` |
| `pr-log.pl` | `require-log.pl` |

The old `no-secrets: allow` marker still works in test files.

The ten Bash hooks, the nine above and `gate-quality.pl`, share their command parsing in `hooks/lib/BashCommand.pm`. The two content hooks share the scan of commits and `gh` text in `hooks/lib/ChangeScan.pm`. They need only Perl, which macOS and Linux include.

`scripts/install.sh` turns them on; see [Install](#install). To do it by hand, add this to `~/.claude/settings.json`, using the absolute path of your clone, then run `/hooks` once or start a new session:

```json
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Bash",
        "hooks": [
          { "type": "command", "command": "/path/to/CLAUDE/hooks/guard-main.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/ask-destructive.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/ask-production.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/block-emoji.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/block-secrets.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/check-commit.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/require-log.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/require-lockfile.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/require-tests.pl" }
        ]
      },
      {
        "matcher": "Edit|Write|MultiEdit|NotebookEdit",
        "hooks": [
          { "type": "command", "command": "/path/to/CLAUDE/hooks/ask-protected.pl" }
        ]
      }
    ],
    "SessionStart": [
      {
        "hooks": [
          { "type": "command", "command": "/path/to/CLAUDE/hooks/offer-handoff.pl" },
          { "type": "command", "command": "/path/to/CLAUDE/hooks/restore-context.pl" }
        ]
      }
    ]
  }
}
```

The hooks read the command as text. They also read the commands a shell runs from text: the string after `sh -c` (and `bash`, `zsh`, `dash`, `ksh`), what a shell with no script reads from a heredoc, a here-string or a piped `echo`, `printf` or `cat`, the words of `eval`, whose `cd` and variables carry on, and the inside of a quoted `"$( )"`. `command`, `/usr/bin/env` and the other wrappers are unwrapped by name, and the command a runner runs, such as `xargs`, `aws-vault exec`, `op run`, `doppler run`, `uv run` or `npx`, is read as a command of its own by every hook, with its wrappers removed, the stdin it gets (except under `xargs`, which reads it), and the folder `uv run --directory` names. The string of `npx -c` and `doppler` or `infisical run --command` is read as `sh -c` text. `guard-main.pl` blocks a `git push` under `xargs`, which adds arguments the hook cannot see; an `xargs -I` placeholder counts as a value only the shell knows. When such a command's program comes from a value only the shell knows, as in `eval "$GIT commit"`, `guard-main.pl` blocks it if it names `commit` or `push`, and `check-commit.pl` if it names `commit` or `pr create`, `edit` or `merge`. Past 256 such texts in one command or 64 levels deep, a text is not read, and the same rule applies to it. An alias, a script, backticks, `eval "$C"` with the command in a variable and `sh -c '"$@"' sh git commit` still get past them. For `main`, branch protection on GitHub is the backstop: it requires a PR and passing checks. For emoji, `scripts/check.sh` runs in CI on every PR. For secrets, GitHub secret scanning is the backstop. The hook only knows the token formats listed above, so a password or a key without a known prefix gets through. `.npmrc` is not on the file list, because it is often committed without a token; an npm token inside it is still found.

## Ask-first permission rules

The "Ask me first" section of `CLAUDE.md` lists actions that are hard to undo. These `permissions.ask` rules make Claude Code stop and ask before them, in every permission mode, auto mode and `bypassPermissions` included. An ask rule wins over any allow rule. Claude Code checks each part of a chained command (`&&`, `;`, `|`) and looks past leading `VAR=1` assignments and wrappers such as `timeout` and `nohup`.

| Action | Rules |
| --- | --- |
| Force push, mirror or delete published branches and tags | `git push*--force*` (also `--force-with-lease`), `git push* -f*`, `git push* +*`, `git push*--mirror*`, `git push*--delete*`, `git push* -d*`, `git push* :**` |
| Create, delete, rename, archive a repo or change its settings and visibility | `gh repo create*`, `gh repo new*`, `gh repo delete*`, `gh repo edit*`, `gh repo rename*`, `gh repo archive*`, `gh api*visibility*`, `gh api*private=*`, `gh api*user/repos*`, `gh api*orgs/*/repos*` |
| Change security settings and secrets | `gh api*protection*`, `gh api*vulnerab*`, `gh api*security*`, `gh api*-X DELETE*`, `gh api*-XDELETE*`, `gh api*--method DELETE*`, `gh api*--method=DELETE*`, `gh api*-X delete*`, `gh api*--method delete*`, `gh api*--method=delete*`, `gh secret set*`, `gh secret delete*`, `gh secret remove*` |
| Cut or change a release, push tags | `gh release create*`, `gh release new*`, `gh release edit*`, `gh release delete*`, `git push*--tags*`, `git push*--follow-tags*`, `git push*refs/tags/*`, `git push* v*` |
| Publish a package or image | `npm publish*`, `npm unpublish*`, `pnpm publish*`, `yarn publish*`, `yarn npm publish*`, `bun publish*`, `cargo publish*`, `twine upload*`, `uv publish*`, `poetry publish*`, `gem push*`, `docker push*` |

`scripts/install.sh` adds them. To do it by hand, merge them into `~/.claude/settings.json`, next to any rules you already have:

```json
{
  "permissions": {
    "ask": [
      "Bash(git push*--force*)", "Bash(git push* -f*)", "Bash(git push* +*)",
      "Bash(git push*--mirror*)", "Bash(git push*--delete*)", "Bash(git push* -d*)", "Bash(git push* :**)",
      "Bash(gh repo create*)", "Bash(gh repo new*)", "Bash(gh repo delete*)", "Bash(gh repo edit*)",
      "Bash(gh repo rename*)", "Bash(gh repo archive*)",
      "Bash(gh api*visibility*)", "Bash(gh api*private=*)", "Bash(gh api*user/repos*)", "Bash(gh api*orgs/*/repos*)",
      "Bash(gh api*protection*)", "Bash(gh api*vulnerab*)", "Bash(gh api*security*)",
      "Bash(gh api*-X DELETE*)", "Bash(gh api*-XDELETE*)", "Bash(gh api*--method DELETE*)", "Bash(gh api*--method=DELETE*)",
      "Bash(gh api*-X delete*)", "Bash(gh api*--method delete*)", "Bash(gh api*--method=delete*)",
      "Bash(gh secret set*)", "Bash(gh secret delete*)", "Bash(gh secret remove*)",
      "Bash(gh release create*)", "Bash(gh release new*)", "Bash(gh release edit*)", "Bash(gh release delete*)",
      "Bash(git push*--tags*)", "Bash(git push*--follow-tags*)", "Bash(git push*refs/tags/*)", "Bash(git push* v*)",
      "Bash(npm publish*)", "Bash(npm unpublish*)", "Bash(pnpm publish*)", "Bash(yarn publish*)",
      "Bash(yarn npm publish*)", "Bash(bun publish*)", "Bash(cargo publish*)", "Bash(twine upload*)",
      "Bash(uv publish*)", "Bash(poetry publish*)", "Bash(gem push*)", "Bash(docker push*)"
    ]
  }
}
```

The rules match the command as text, and the text must start with the words before the first `*`. So `git -C dir push --force`, `env X=1 git push --force`, an alias or a script gets past them, and so does a combined flag such as `-uf` or a quoted delete refspec such as `git push origin ':branch'`. Branch protection still refuses force pushes to `main`. The match is case-sensitive, so `-X Delete` gets past the DELETE rules. The delete-push rule ends in `:**`, not `:*`: Claude Code reads a rule ending in `:*` as its old prefix syntax, which turns the earlier `*` into plain text, so `git push* :*` never matched `git push origin :branch`. With `:**`, Claude Code prints a note at startup that the `:` is literal and the `*` is a wildcard, which is what this rule wants. Some rules ask more often than needed: `gh api*security*` and `gh api*orgs/*/repos*` also match reads, `git push* -f*` and `git push* -d*` match any later word that starts with `-f` or `-d`, and `git push* v*` matches a branch whose name starts with `v`. `git push*--delete*` also asks when Claude deletes its own feature branch after a merge; turning on "Automatically delete head branches" in the repo settings avoids that. The other "Ask me first" items, deleting files and spending money, have no command shape to match, so they stay with the rules in `CLAUDE.md`.

## Templates

`templates/` holds starter files for new repos. Its layout mirrors a repo root. The `bootstrap` skill copies and fills them in for you. By hand, copy it with `cp -Rn templates/. /path/to/repo`: `-n` keeps any file the repo already has. Then run `mv -n /path/to/repo/gitignore /path/to/repo/.gitignore`. The file is stored as `gitignore`, because a `.gitignore` inside `templates/` would hide template files from git in this repo. Then fill in the placeholders. This repo uses copies of the GitHub templates in its own `.github/`; update both when you change one.

| File | Purpose |
| --- | --- |
| `.github/pull_request_template.md` | PR body: Summary, Related issues, Why, Type of change, How it was tested, Screenshots, Breaking changes, Known limits, and a checklist |
| `.github/ISSUE_TEMPLATE/bug_report.yml` | Bug form: pre-submit checks, summary, steps, expected and actual behavior, impact, frequency, version, OS, environment, logs, screenshots |
| `.github/ISSUE_TEMPLATE/feature_request.yml` | Feature form: pre-submit checks, problem, proposal, alternatives, acceptance criteria, importance, out of scope |
| `.github/ISSUE_TEMPLATE/documentation.yml` | Docs form: pre-submit checks, where, kind of problem, what is wrong, suggested fix |
| `.github/ISSUE_TEMPLATE/config.yml` | Turns off blank issues, so every issue starts from a form |
| `AGENTS.md` | Project instructions for agents: setup, commands, layout, conventions, gotchas |
| `CLAUDE.md` | One line, `@AGENTS.md`, so Claude Code reads `AGENTS.md` |
| `CHANGELOG.md` | Keep a Changelog layout with an Unreleased section. Delete it if release-please writes the changelog |
| `TASKS.md` | Committed backlog of `[ ]` and `[x]` items |
| `LOG.md` | One dated entry per PR: done, learned, failed |
| `LESSONS.md` | Lessons, Patterns and Anti-patterns sections; each entry has context, observation, evidence, conclusion, where it applies, and a status: verified, hypothesis or preference. The `retro` skill adds entries the user accepts |
| `SECURITY.md` | How to report a vulnerability privately. Needs private vulnerability reporting turned on in the repo's settings |
| `docs/decisions/0000-template.md` | Decision record: context, options, decision, consequences |
| `docs/logging.md` | Logging guide: format, levels, where logs go, what never to log |
| `.gitmessage` | Conventional commit template. Turn it on with `git config commit.template .gitmessage` |
| `gitignore` | Rename to `.gitignore`. Ignores secrets, `HANDOFF.md`, OS files, logs and common build output |
| `.gitattributes` | LF line endings for text, binary handling for images and archives |
| `.env.example` | Every config key with a placeholder and a comment. Copy it to `.env` |
| `.github/dependabot.yml` | Weekly update PRs for GitHub Actions, with commented blocks for npm and pip |
| `.github/workflows/ci.yml` | CI that runs the full check on each PR and push to `main`, with pinned actions |
| `.github/workflows/release-please.yml`, `release-please-config.json`, `.release-please-manifest.json` | Release PRs and `CHANGELOG.md` from conventional commits. Delete all three if the repo has no releases |

## Editing

- Keep `CLAUDE.md` under 300 lines, because the whole file loads into every session.
- Update an existing line before adding a new one.
- Put rules that apply to only one project in that repo's `AGENTS.md`, not here.

## Credits

The four principles are adapted from [andrej-karpathy-skills](https://github.com/multica-ai/andrej-karpathy-skills) (licensed MIT per its README), which draws on Andrej Karpathy's observations about common LLM coding mistakes.

## License

MIT. See [LICENSE](LICENSE). The adapted principles remain under their upstream MIT terms, and their authors keep the copyright in them; see Credits.

## Autopilot

`scripts/autopilot.sh` runs the `autopilot` skill across sessions. Each session is a fresh `claude -p` with `--permission-mode auto` and `CLAUDE_AUTOPILOT=1`. It takes the next items from `HANDOFF.md`, merges its own PRs through the `merge` skill, hands off, and ends; then the loop starts the next one. A new session replaces auto-compaction: the skill hands off every two or three PRs, and `restore-context.pl` tells a compacted autopilot session to hand off and end.

```sh
scripts/autopilot.sh /path/to/repo
touch "$(git -C /path/to/repo rev-parse --absolute-git-dir)/autopilot-stop"   # stop after the current session
```

It stops when `HANDOFF.md` is gone (exit 0), when the stop file appears, when a session writes `.git/autopilot-waiting` because only your decisions are left (the script prints its first line), after two sessions in a row with no new commit, or after `AUTOPILOT_MAX_RUNS` sessions, 20 by default (exit 2). It refuses a `HANDOFF.md` that is committed or a symlink, as `offer-handoff.pl` does (exit 1). Logs go to `.git/autopilot/<time>/run-N.log`, one folder per start, readable only by you; they hold each session's final output, which can include anything it printed. `AUTOPILOT_PERMISSION_MODE` may be `auto`, `default` or `acceptEdits`; bypass modes are refused. `CLAUDE_BIN` changes the command. Each session runs in its own process group and is stopped after `AUTOPILOT_SESSION_SECONDS`, 7200 (two hours) by default and at most 604800 (seven days): TERM, then KILL 10 seconds later, with any jobs it left running. A child that starts its own session with `setsid` escapes that kill. A stopped session counts as one with no progress if it made no commit. Ctrl-C or a TERM to the script stops the running session and the loop (exit 2). If `.git` holds `index.lock` or a half-done merge, rebase, cherry-pick or revert, before or after a session, the loop stops and names it rather than start a session that would fail on it. `AUTOPILOT_MAX_BUDGET_USD` must be above 0. `AUTOPILOT_MAX_TURNS` and `AUTOPILOT_MAX_BUDGET_USD` are passed to `claude -p` as [`--max-turns` and `--max-budget-usd`](https://code.claude.com/docs/en/cli-reference) when set; neither is set by default. The spend cap uses Claude Code's own estimate and can be passed by one response. The stop file acts between sessions.

Autopilot cannot turn off the ask rules in [Ask-first permission rules](#ask-first-permission-rules). A force push, a release, a tag or a settings change still stops for approval, and in a headless session nobody can give it, so the command is refused. The skill records it under Open decisions and goes on. The hooks still run too. `tests/autopilot_test.sh` checks the loop with a fake `claude`, so no real session or API call runs.

## Checks

The hook tests use commands Claude Code actually runs, such as chained `cd` and `git commit`, heredoc messages and `gh` bodies, plus each real bypass a review found. They do not try to cover every Bash construct: the hooks read Bash as text, so a command built to fool them can get past, and branch protection, CI and secret scanning stay the backstops.

CI runs `scripts/check.sh` and every `tests/*_test.sh` file on every pull request and push to `main`. It fails if `CLAUDE.md` reaches 300 lines, any tracked text file contains an emoji, a permission rule in this README mixes `*` with a trailing `:*`, a name breaks the rules in [Names](#names), a hook has no test file, or a file in `agents/` lacks frontmatter with a description, a name that matches the file name, the `limit-agents.pl` hook, a purpose paragraph and the six required sections in order, or a folder in `skills/` lacks a `SKILL.md` whose frontmatter has a name that matches the folder and a description of 1 to 1024 characters, and whose body says in one line who may run it. It also fails if `templates/LESSONS.md` is missing or lacks the Lessons, Patterns and Anti-patterns sections in that order, or if this repo has a `LESSONS.md` of its own. Text symbols such as check marks, arrows and bullets are allowed. Run the tests and the check locally before pushing:

```sh
for t in tests/*_test.sh; do "$t" || break; done
scripts/check.sh
```
