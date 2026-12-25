# 0002: Grow the setup into a supervised engineering environment

- Date: 2026-12-26
- Status: Accepted
- PR: #41

## Context

The user asked to turn this repo into a fuller AI software engineering environment: more role agents, more skills, a learning system, orchestration across agents, more hooks, install scripts, evaluations and observability. An audit of the repo on 2026-12-26 found:

- 11 agents and 7 skills already exist, and their names already follow the rules: role names in kebab case for agents, one lowercase word for skills. Nothing needs a rename.
- 7 hooks and 2 shared modules, with 8 test files and `scripts/check.sh`, all passing.
- `CLAUDE.md` is at 164 of its 200-line limit, so it cannot hold a workflow for every kind of task.
- Knowledge is already kept in `docs/decisions/`, in the "Learned" and "Failed" lines of `LOG.md`, in `TASKS.md` and in a repo's `AGENTS.md`.
- The README says agents skip this repo's skills, but the agent files trust `~/.claude/skills`, where the skills are linked. What stops an agent today is the "Main session only" line in each skill.
- The `engineering` plugin, whose skills overlapped the planned `debug`, `documentation`, `architecture`, `incident` and `deploy` skills, was removed on claude.ai, and its stale local copy was removed too.

Decision 0001 still holds: a rule says what must be true, a workflow orders steps and names owners, a hook checks what a script can check, a skill is a procedure for the main session, and an agent does isolated work and reports.

## Options

### Agents

1. All six new roles as agents, open-source contributor included.
   - For: matches the request as written.
   - Against: the open-source contributor's defining steps are claiming an issue, pushing and opening a PR, each after the user approves. Agents cannot ask the user or push, so under decision 0001 that is a skill.
2. Five new agents, and the open-source contributor as a `contribute` skill.
   - For: each piece lands on the kind that can do it. Reading an unfamiliar repo goes to `research-scientist` or Explore.
   - Against: one role from the request is a skill, not an agent.

### Skills that overlap other skills

1. Thin skills that hold only the user's rules and use the `engineering` plugin for the method.
   - Against: the plugin is gone, so there is nothing to use.
2. Skills that hold their full method.
   - For: no duplicate names to confuse which skill loads. Each skill works on its own.
   - Against: longer skill files.

### Knowledge files

1. `DECISIONS.md`, `LESSONS.md`, `PATTERNS.md`, `ANTI_PATTERNS.md` and `CONTEXT.md`.
   - Against: `DECISIONS.md` repeats `docs/decisions/`, and `CONTEXT.md` repeats `AGENTS.md`. Five files to keep in step.
2. One `LESSONS.md` with Lessons, Patterns and Anti-patterns sections, next to the decision records.
   - For: one place to look, one format to check.
   - Against: one file can grow long; split it only when it does.

### Risky-action hooks

1. Block destructive commands, production operations and edits to protected files.
   - Against: this repo's own work is editing hooks and `CLAUDE.md`, so blocking would stop it, and users would turn the hook off.
2. Ask the user instead, through the hook's ask decision.
   - For: the user stays in control, and the action still runs when they approve.

### Review stops

1. Stop after every PR, as `CLAUDE.md` says.
   - Against: about 30 stops for this plan.
2. Stop once per phase, with stacked PRs.
   - Against: a mistake in an early PR must be fixed in every PR above it.
3. Mixed: stop after every PR that changes behavior, and once per phase for docs-only PRs.
   - For: review time goes where mistakes cost the most.

## Decision

- **Agents:** add `product-designer`, `site-reliability-engineer`, `documentation-engineer`, `software-intern` and `adversarial-security-engineer`. Add `contribute` as a skill. Boundaries:
  - `product-designer` owns UX, interaction design, design specs and accessibility guidance. Requirements and acceptance checks stay with the `scope` skill, which can ask the user.
  - `site-reliability-engineer` takes incidents, observability, capacity and profiling from `infrastructure-engineer`, which keeps CI, containers, infrastructure as code and deploy configuration.
  - `documentation-engineer` writes and checks comments, docstrings, READMEs and guides, during the work as well as after it.
  - `software-intern` proposes lessons for `LESSONS.md` and changes to rules, with evidence. It never writes rules; the main session asks the user first.
  - `adversarial-security-engineer` tests for exploitable weaknesses in local code, in the scratchpad and in fakes only. It never touches outside systems, and it reports, as `security-engineer` does. `security-engineer` keeps defensive review.
- **Skills:** add `debug`, `performance`, `documentation`, `deploy`, `architecture`, `security`, `incident` and `contribute`, each with its full method. Method skills that take no git, `gh` or ask-the-user step may be used by agents; procedure skills keep their "Main session only" line. The README is fixed to say so.
- **Knowledge:** one `LESSONS.md` at the repo root with Lessons, Patterns and Anti-patterns sections. Each entry has context, observation, evidence, conclusion, where it applies, and a status: verified, hypothesis or preference. Decision records stay in `docs/decisions/`. Lessons that would change `CLAUDE.md` become a proposed PR, never a silent edit.
- **Orchestration:** `CLAUDE.md` keeps a short routing table from kind of task to skill and agents. The steps live in the skills.
- **Hooks:** add hooks for destructive commands, production operations, protected files, dependency manifest and lockfile changes, test runs before `gh pr create`, and context after compaction. The first three ask instead of block. A completion check and a quality gate are opt-in and off by default, because they are heuristics or need per-repo setup. Each hook is confirmed against Claude Code's documented events before it is written.
- **Install:** `scripts/install.sh` and `scripts/uninstall.sh`, a dry run by default, with backups, Perl only, tested with `HOME` set to a temp folder.
- **Evaluations:** left out for now, at the user's request. That covers the evaluation framework and the `eval` skill.
- **Review stops:** mixed. Stop after every PR that changes hooks, scripts, install, agents, skills or `CLAUDE.md`; stop once per phase for docs-only PRs. Nothing merges until the user says "merge".

## Consequences

- The agent count goes from 11 to 16 and the skill count from 7 to 15. Each new one needs a responsibility no existing one covers; this record names it.
- `CLAUDE.md` gets shorter as workflow steps move into skills.
- With no evaluations, no claim that an agent or skill got better can be made from numbers yet. PRs report the fixture runs they did, as now.
- Revisit evaluations once the agents and skills are in place. Revisit the ask-not-block choice if a hook asks so often that the user stops reading the prompts.
