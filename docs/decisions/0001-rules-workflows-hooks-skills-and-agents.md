# 0001: Split guidance and work between rules, workflows, hooks, skills and agents

- Date: 2026-12-25
- Status: Accepted
- PR: #27

## Context

The repo had `CLAUDE.md`, 11 subagents and 5 hooks, but no skills. Several procedures in `CLAUDE.md` are long, run often and are easy to get partly wrong: new repo setup, the merge flow, PR bookkeeping, releases, dependency upgrades and handoffs. All of that text loads into every session. Adding skills raised the question of which kind owns which piece of guidance or work, so that rules, workflows, hooks, skills and agents do not overlap or repeat each other.

## Options

### 1. Skills only for git and GitHub procedures, no other changes

- For: smallest change.
- Against: leaves `product-manager` as a subagent, though scoping is mostly questions to the user and a subagent cannot ask any. Leaves rules that a script could enforce, such as picking up a handoff, to Claude's memory.

### 2. One rule for each kind, and move work to the kind that fits

- For: every piece of work has one owner. Each move follows from the rule, not from taste.
- Against: more PRs, and one agent is removed.

## Decision

Option 2. The rule:

- Rule: what must be true, one line each, in `CLAUDE.md` or a repo's `AGENTS.md`. It loads into every session, so it says what, not how.
- Workflow: the order of steps for one kind of task, in the Workflows section of `CLAUDE.md`. It names the owner of each step and holds no procedure of its own.
- Hook or permission rule: a rule a script or a command pattern can check from the event alone, with no judgment, that must hold every time.
- Skill: a procedure the main session runs, because it must ask the user, commit, push, open or merge a PR, or tag.
- Agent: isolated work that returns a report, with its own context, judgment and tool limits.

Applying it:

- Rules in `CLAUDE.md` stay one line each. Where a skill holds the steps, the rule points to it.
- Each workflow step in `CLAUDE.md` names its owner. Skills replace those owners as they land, for example `scope` for the first step of a new feature.
- The `permissions.ask` rules in the README stay permission rules: matching the command text is enough, and Claude Code enforces them in every mode.
- The 5 hooks are all mechanical checks and stay hooks. The `handoff` resume step becomes the `handoff.pl` SessionStart hook, because a skill fires only when Claude thinks of it; the `handoff` skill writes the file.
- `product-manager` becomes the `scope` skill, because scoping needs the user's answers.
- `software-architect` stays an agent: `CLAUDE.md` asks for an independent recommender and challenger, which needs separate contexts.
- The other engineering, QA, research and review agents stay agents.
- Planned skills: `bootstrap`, `scope`, `pr`, `merge`, `release`, `upgrade`, `handoff`. The `pr` skill gets a backstop hook that blocks `gh pr create` without a `LOG.md` change. The merge rules get no hook: `bootstrap` turns on squash-only merges and branch auto-delete in the repo settings, which GitHub enforces.

## Consequences

- `CLAUDE.md` gets shorter as each skill lands, and the steps have one copy.
- A session without the skills installed still sees the rules, but not the step lists.
- Skills are the user's own, not Anthropic's, so subagents skip them under their skill rules. That is intended, because the skills run git and `gh` steps that subagents must not take.
- Revisit if Claude Code adds a way for subagents to ask the user, which would weaken the case for `scope` as a skill.
