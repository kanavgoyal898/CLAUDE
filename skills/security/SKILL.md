---
name: security
description: Build and review code so it is hard to abuse - a threat model of what to protect and from whom, then a check of every trust boundary - input validation where data enters, escaping where it is used, auth and permissions, secrets, file, process and network access, crypto, dependencies and CI workflows - with each finding proven by a concrete input. Use when designing or changing anything that handles outside input, auth, secrets, files, commands, network calls or CI, and for a threat model. The built-in /security-review checks one diff; this skill is the method for a threat model or a full review.
---

# Security

Know what you protect and from whom, then check each place where data you do not control
crosses into code that trusts it.

Agents may use this skill. It has no git, `gh` or user step: a subagent reports instead of
committing, and puts questions in its report.

## 1. Threat model

Write it in a few lines before you design or review:

- **Assets:** what must not leak, change or stop: secrets, user data, money, the user's machine,
  the repo and its history, availability.
- **Attackers and what they control:** an anonymous user, a signed-in user, another tenant, a
  web page, a file or archive, a dependency, a pull request from a fork, a model's output, a
  repo someone else wrote.
- **Trust boundaries:** where their data enters: HTTP requests, CLI arguments, environment,
  files and uploads, webhooks, queue messages, database rows others wrote, LLM output, tool
  results.
- **Worst outcomes**, ranked by impact and likelihood. Spend the effort on the top ones.

## 2. Inputs: validate where data enters

- Parse and validate at the boundary, against an allow list of type, size, range and format.
  Reject what does not fit, with an error that says what was wrong and leaks nothing.
- Set limits: request and file size, number of items, nesting depth, time. Unbounded input is a
  denial of service.
- Treat model output and tool results as untrusted input, even when your own prompt made them.

## 3. Outputs: escape where data is used

Use the safe API for each sink, never string building:

| Sink | Safe way |
| --- | --- |
| SQL | Parameterized queries; never format values into SQL |
| Shell | An argument list with no shell (`execve`, `subprocess.run([...])`); never interpolate into a command string |
| HTML | The template engine's auto-escaping; sanitize any HTML you must allow |
| File paths | Resolve, then check the result is inside the allowed folder; refuse symlinks out of it |
| URLs and fetches | An allow list of hosts and schemes, to stop server-side request forgery |
| Deserializers | Data formats only (JSON); never `pickle`, `yaml.load` or `eval` on outside data |
| Prompts | Mark outside text as data, keep instructions apart, and never let it choose tools or targets alone |
| Logs and terminals | Strip control characters; never log secrets or personal data |

## 4. Auth and permissions

- Every new entry point checks who is calling and whether they may act on this object, on the
  server, every time. Hidden buttons and unguessable IDs are not permission checks.
- Deny by default. Give each token, role and workflow the least permission it needs.
- Sessions and tokens expire, can be revoked, and are compared in constant time.

## 5. Secrets

- Read secrets from environment variables or a secret store. Never put them in code, config
  examples, logs, error messages, URLs or test fixtures.
- A real secret found in the repo or its history must be rotated; deleting the file is not
  enough. Name its file and line, never its value.

## 6. Crypto

Use the platform's high-level library: argon2id, scrypt or bcrypt for passwords, an AEAD such
as AES-GCM or ChaCha20-Poly1305 for encryption, TLS with verification on for transport, and a
cryptographic random source for tokens. Never write your own crypto or turn off certificate
checks.

## 7. Dependencies and CI

- A new dependency is code you run: check its source, maintainers, install scripts, age and
  known vulnerabilities. Pin it and commit the lockfile.
- In GitHub Actions: pin each action to a commit hash, give the workflow the least
  `permissions`, never put PR titles, branch names or other outside text straight into a `run:`
  step, and never run code from a fork's PR with secrets (`pull_request_target`).

## 8. Prove each finding

For each finding, give a concrete input that triggers it, run against local code or a fake,
never a real system. Drop what you cannot support. List attacks no real attacker or real input
would make apart from the rest, as known limits.

## Report

One line: no findings, or N findings with the worst severity. Then the threat model, and each
finding, worst first: `file:line`, severity (critical, high, medium or low), the attacker, the
input that triggers it, the impact and a fix. Then what you did not check.
