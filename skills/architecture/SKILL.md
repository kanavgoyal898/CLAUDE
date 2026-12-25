---
name: architecture
description: Design a change before code is written - map the components and boundaries it touches, state requirements and assumptions, compare two or three real options on their tradeoffs, recommend the simplest one that works, draw it in Mermaid, split it into small PRs with checks and owners, and record a consequential choice in docs/decisions/. Use for a change that spans more than one package or module, alters a public API, protocol, data model or schema, adds a service or a dependency, or needs a technology choice, even if the user does not say "architecture".
---

# Architecture

Choose the simplest design that meets the requirements, show what it rules out, and leave a plan
that can be built in small, safe steps.

Agents may use this skill. It has no git, `gh` or user step: a subagent reports instead of
committing, and puts questions in its report.

## 1. Map what is there

- Read `AGENTS.md`, `README.md`, the decision records in `docs/decisions/` and the code the
  change touches. Hand a broad search to the built-in Explore agent.
- Draw the parts the change touches and the boundaries between them: processes, packages,
  services, stores, and the calls and data that cross each boundary. Note who owns each part.
- Find the constraints the code already sets: conventions, public APIs that others call, data
  that exists in production, and earlier decisions that still hold.

## 2. State the requirements

- List what the design must do, and the qualities it must have, with numbers where they exist:
  load, latency, data size, availability, cost, security, and who changes this code next.
- List the assumptions. Mark each shaky one as an open question with what depends on it.
- List what is out of scope, so the design does not grow to cover it.

## 3. Compare real options

- Give two or three options that each meet the requirements. One may be "change nothing" or
  "the smallest change that works".
- For each, give its tradeoffs: complexity, risk, cost to change later, migration effort,
  operational load, and what it rules out. Back claims with evidence from the code, a quick
  spike in the scratchpad, or a source.
- Recommend one and say why. Prefer the simplest option that meets the requirements; a more
  general design needs a requirement that calls for it.

## 4. Design the details that are hard to change

- Public interfaces: the API, CLI or protocol shape, error cases, and versioning.
- Data: the schema, its migration from today's data, and how it rolls back.
- Boundaries: which part owns which data and decision, and what crosses each boundary.
- Failure: what happens when each dependency is slow, down or returns bad data.
- Security: run the `security` skill's threat model on any new boundary.

## 5. Draw it

Use Mermaid, which renders on GitHub: an architecture diagram for components and boundaries, a
sequence diagram for calls between parts, an ER diagram for data, and a flowchart for a user
flow with more than three steps. Keep each diagram to what the reader needs for this change.

## 6. Split it into small PRs

Order the PRs so each one is useful and safe on its own, and the risky part comes early. For
each, give the files it touches, the checks that prove it works as `1. step -> verify: check`,
and the role that builds it. Put migrations and interface changes in their own PRs, with the
old and new working side by side when callers cannot change at once.

## 7. Record the decision

When the choice is consequential (hard to undo, or one others will ask about), write
`docs/decisions/NNNN-title.md` from the repo's `0000-template.md`, with the next free number:
context, options, the choice and why, and the consequences. Link it from the plan and the PR.

## Report

Lead with the recommendation in one or two sentences. Then give the requirements and
assumptions, the options with their tradeoffs, the diagrams, the PR split with checks and
owners, the decision record's path, and the open questions for the user.
