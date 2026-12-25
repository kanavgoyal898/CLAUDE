---
name: retro
description: Run a retrospective on finished work the user's way - gather the evidence (merged PRs and their review findings, hook blocks, CI failures, LOG.md, the user's corrections), have the software-intern agent propose lessons and rule changes with evidence, go through them with the user, then record the accepted lessons in LESSONS.md and make each accepted rule change as its own PR. Use after a milestone, a release, an incident, a long session or a run of PRs, or when the user asks for a retro, lessons learned or "what should we do differently", even if they do not say "retro".
---

# Retro

Learn from what just happened, and change only what the user agrees to change.

Main session only. A subagent that loads this skill stops and reports.

Rules change only with the user's approval. Nothing in this skill edits `CLAUDE.md`, `AGENTS.md`,
a skill, an agent or a hook without it, and each accepted change is its own PR.

## 1. Set the scope

Name the work under review: a milestone, a release, an incident, or the PRs merged between two
dates or tags. Turn a tag into its date with `git log -1 --format=%cs <tag>`. List the PR numbers
with both ends of the range:

```sh
gh pr list --state merged --search "merged:<from>..<to>" --limit 1000 --json number,title,mergedAt
```

Add the incidents and postmortems in that range.

## 2. Gather the evidence

- For each PR: its body, reviews and comments (`gh pr view <n> --json body,reviews,comments`),
  every inline review comment (`gh api --paginate repos/{owner}/{repo}/pulls/<n>/comments`), the
  CI runs that failed before it went green (`gh run list --branch <head> --status failure`), and
  how many review rounds it took.
- Hook blocks and their messages from the session, the `LOG.md` entries for the range with their
  "Failed" lines, the postmortems, and the corrections the user had to make.
- Numbers where they exist: PRs merged, review findings per PR, CI failures, time from open to
  merge.

## 3. Get proposals

Hand the evidence to the `software-intern` agent, with the paths and PR numbers, and ask it for
proposals: each with context, observation, evidence, conclusion, where it applies, a status
(verified, hypothesis or preference), and the exact text of the change. Tell it to finish every
proposal and mark the ones that would loosen a safety rule, a hook or an "Ask me first" item,
rather than stop at the first one, since step 4 asks the user about those apart. For a question about a
hook or a check, also ask `maintenance-engineer` whether the check exists and works.

Check each proposal yourself against the evidence. Drop one whose evidence does not hold up.

## 4. Go through them with the user

Show the user, in this order:

1. **What went well**, to keep doing, with evidence.
2. **What went wrong**, ranked by cost, with evidence.
3. **Proposals**, each with its status, the kind of change (a `LESSONS.md` entry, `CLAUDE.md`, a
   skill, an agent, a hook, a test) and the exact text.

Ask the user to accept, change or turn down each proposal. A proposal that would loosen a safety
rule, a hook or an "Ask me first" item gets its own question, with the risk spelled out.

## 5. Record and change

- Add each accepted lesson to `LESSONS.md` at the repo root, on a feature branch, and open it as
  its own PR with the `pr` skill. Put each entry at the end of its section and keep the file's
  layout. When the repo has no `LESSONS.md`, create it after the user agrees, from the config repo's template, found the
  way the `bootstrap` skill finds it:
  `"$(dirname "$(realpath ~/.claude/CLAUDE.md)")/templates/LESSONS.md"`. If that file is not
  there, use this layout:

  ```markdown
  # Lessons

  ## Lessons
  ## Patterns
  ## Anti-patterns
  ```

  Each entry is a `###` heading with its title and the date, then these lines: Context,
  Observation, Evidence (PR numbers, commits, `file:line`), Conclusion, Applies to, and Status
  (verified, hypothesis or preference).
- Make each accepted change to a rule, skill, agent or hook as its own small PR with the `pr`
  skill, linking the evidence. Never batch rule changes into one PR or slip one into another
  change.
- Turn down proposals stay out of the files. List them in the report, so the same idea is not
  proposed again without new evidence.

## Report

Lead with what changes: the lessons recorded and the PRs opened, with links. Then give the scope,
the numbers, what went well and wrong, the proposals turned down and why, and the hypotheses to
watch in the next retro.
