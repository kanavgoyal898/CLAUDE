---
name: scope
description: Turn a goal into agreed scope before any plan or code - the problem, who has it, what is in and left out, acceptance checks someone can run, and a ranked split into small PRs with an owner each - by asking the user, then add the items to TASKS.md. Use at the start of every new feature or project, when a request is vague or has more than one reading, and whenever the user asks "What's next?" or what to work on, even if they do not say "scope".
---

# Scope

Make sure the right thing gets built, in the smallest useful slices, and that the user agreed to
it. This replaces the old `product-manager` agent: scoping needs the user's answers, and a
subagent cannot ask any.

Main session only. A subagent that loads this skill stops and puts its questions in its report.

## 1. Read first

Read the request, `README.md`, `AGENTS.md`, `TASKS.md`, the end of `LOG.md`, open issues
(`gh issue list`) and open PRs (`gh pr list`). For a broad search of the code, hand it to the
built-in Explore agent. Find what the user is trying to achieve, not only what they asked for.

## 2. Ask, do not assume

- If the request has more than one reading, list the readings and ask the user to choose. Never
  pick one silently.
- Ask only what the files do not answer: who has the problem, what must work first, what can
  wait, and any limits on time, cost or tools.
- Ask everything in one message, with options where they help, and a recommendation marked as
  one. If a better or simpler approach exists, say so with its tradeoff.

## 3. Write the scope

Show the user, in this order:

1. **Recommendation:** the first PR to build.
2. **Problem:** what is wrong today, and who has it.
3. **In:** each behavior that will be built.
4. **Out:** what is left out and why, so it is not built by accident.
5. **Risks:** what could make this fail or cost more than planned.
6. **Acceptance checks:** one per behavior, including bad input and edge cases, written as
   `1. step -> verify: check` so someone can run or observe each one.
7. **PR split:** small PRs, each useful on its own, ranked by value and risk. Give each one its
   owner: an agent from `~/.claude/agents` (for example `backend-engineer`) or a skill.
8. **Open questions:** only the ones the user must answer.

Keep it short. Leave design to the next step: when the work spans packages or changes an API,
protocol or data model, the next owner is `software-architect`, or plan mode.

## 4. Record it

After the user agrees, create the first PR's feature branch from an up-to-date `main`
(`git switch -c <type>/<short-name>`, named for that PR), unless you are already on it. Then add
one `[ ]` line per PR to the end of `TASKS.md`, in the ranked order, so the backlog change ships
with the work and never sits on `main`. Edit no other file in this step.

## What's next?

When the user asks what to work on:

1. Read the open `[ ]` items in `TASKS.md`, the last entries in `LOG.md`, open PRs and their CI
   state (`gh pr checks`), and open issues.
2. Give two to four concrete options, ranked, each with its value, size and risk in one line.
   Put unfinished work first: a PR waiting on review or a red CI beats a new feature.
3. Recommend one, and ask the user to choose.
