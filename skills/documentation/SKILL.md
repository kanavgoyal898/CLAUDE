---
name: documentation
description: Write or fix documentation that matches the code - pick the reader and the kind of doc (tutorial, how-to, reference, explanation, README, comment, docstring), verify every command, flag, default and output against the code before writing it, write it plainly, and check the docs for drift. Use for a new or stale README, guide, API or config reference, architecture doc, docstrings or comments, a docs audit, or when docs and code disagree, even if the user does not say "documentation".
---

# Documentation

Write for one reader, say only what the code really does, and make every step something they can
run and check.

Agents may use this skill. It has no git, `gh` or user step: a subagent reports instead of
committing, and puts questions in its report. An agent whose own limits forbid running the
repo's commands follows those limits: it marks output "not run" and lists the commands.

## 1. Pick the reader and the kind of doc

Name the reader first: a new user, a contributor, an operator, a caller of an API. Then pick the
one kind of doc that fits what they need, and keep kinds apart:

| Kind | The reader wants to | It holds |
| --- | --- | --- |
| Tutorial | learn by doing, once | one path from nothing to a working result |
| How-to guide | get one task done | numbered steps, with what to do when a step fails |
| Reference | look up a fact | every command, flag, key, endpoint or function, with types, defaults and examples |
| Explanation | understand why | the design, its tradeoffs and history; a diagram where it helps |
| README | decide, install and run | what it is, install, a first run with real output, where to go next |
| Comment | understand this code | why: intent, constraints, a workaround and its cause |
| Docstring | call this function | purpose, parameters, return, errors and side effects |

## 2. Read the code first

- Read `AGENTS.md`, the docs that exist and the repo's conventions: docstring style, heading
  layout and where each kind of doc lives. Follow them.
- For each command, flag, config key, endpoint, function or file the doc will name, find it in
  the code and its tests. Check defaults, types and error messages in the code itself.
- Never document a feature, flag, default or error you have not found in the code.

## 3. Verify what you show

- Take each command from the code or its tests. Run it to capture the real output only when it
  is read-only, local and free, such as `--help`, `--version` or a dry run you have read the code
  of, in a scratch folder or a scratch clone. A scratch folder does not stop network calls, a
  deploy, a write to a real database or a change under `$HOME`, and launchers such as `npx` or
  `make` can download or build first. Every other command stays "not run".
- Never invent output. Where you did not run a command, write a placeholder marked "not run"
  and list the command in your report, for the user to approve.
- A configuration reference lists every key with its type, default and an example, and matches
  `.env.example` or the config file.
- Read the target of every link and anchor you add.

## 4. Write plainly

- Lead with the result or the task. Use short sentences, active voice and one term for one
  thing. Define a term the first time it appears.
- Use numbered steps for tasks, tables for reference facts, and Mermaid diagrams for structure
  or flow that is easier to see than to read.
- Comments explain why, never what the code already says. Leave comments and docstrings that
  tools read (lint and type directives, build lines, doctests, CLI help text) alone. When one is
  wrong, report the change it needs, so whoever can run the tests makes it and runs them.
- No emoji. Never put secrets or personal data in examples; use placeholders.

## 5. Check for drift

When auditing, or after a behavior change:

- Map docs to code and code to docs: every name a doc uses still exists, and every public entry
  point has a doc.
- Search the docs for each name the change renamed or removed (`git grep`), and fix every hit
  in the same change.
- List what is wrong, stale, missing or duplicated, with `file:line` for both the doc and the
  code.

## Report

Lead with what the docs now cover, and for whom. Then list the files changed, what was verified
by running and what was checked by reading, each output marked "not run", the links checked,
and the drift found but not fixed.
