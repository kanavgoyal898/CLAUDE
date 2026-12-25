---
name: deploy
description: Deploy a service the user's way - find how the repo deploys, check that the commit is merged and green, write a plan with the exact commands, the health checks, the rollback step and the signal that triggers it, get the user's approval, then deploy, watch the signals, and roll back when they say so. Use whenever the user asks to deploy, ship to staging or production, roll out, promote a build or roll back, even if they do not say "deploy". Publishing a package or a version is the release skill.
---

# Deploy

Put one known, tested commit into an environment, prove it works there, and keep a way back.

Main session only. A subagent that loads this skill stops and reports.

A deploy changes a shared environment, so nothing in this skill runs against one until the user
approves the plan in step 3. That approval is the gate: no hook or ask rule stops a deploy
command yet. Never deploy a branch other than the default one, a dirty
tree, or a commit whose CI is red or pending. Never put a secret in a command, a log or the plan.

## 1. Find how the repo deploys

Read `AGENTS.md`, `README.md`, the runbooks, `docs/`, the CI and CD workflows in
`.github/workflows/` and the deploy configuration (`Dockerfile`, `fly.toml`, `vercel.json`,
`app.yaml`, Terraform, Helm, Kubernetes manifests, a `Makefile` or `scripts/deploy*`). Find:

- **The deploy tool and its command**, and whether it has a dry run, a diff or a plan mode.
- **The environments**, such as staging and production, and their order.
- **The health signals:** a health endpoint, a smoke test, error rate, latency and logs, and
  where each one is read.
- **The rollback:** the command or the previous version to redeploy, and anything it cannot
  undo, such as a database migration or a sent message.

If the repo does not say how it deploys, stop and ask. Do not guess a deploy command.

If a workflow already deploys on a push to the default branch or on a tag, do not deploy by hand
as well: the plan in step 3 is to merge or tag, then watch that run and its environment (step 4).

## 2. Check the commit

```sh
git switch <default-branch> && git pull --ff-only && git status --porcelain   # must be empty
gh run list --commit "$(git rev-parse HEAD)" --json workflowName,status,conclusion
```

Every workflow run on HEAD, other than the deploy workflow itself, must be `completed` with
`success`, `skipped` or `neutral`. If HEAD has no runs, stop and ask. Note HEAD's full SHA, or the
build artifact made from it: the plan pins it, and every environment gets that same one, even if
the default branch moves.
List the commits since the last deploy, when the tool shows which version runs now, and flag any
migration, config or secret change among them.

## 3. Write the plan and get approval

Show the user, before anything runs:

1. **What:** the pinned commit SHA or artifact and its short subject, the environment, and the commits since the last
   deploy.
2. **Commands:** each one exactly as it will run, in order. Run the dry run, diff or plan first
   when the tool has one, and show its output.
3. **Risks:** migrations, config or secret changes, downtime, and anything a rollback cannot undo.
4. **Checks:** each health signal, where it is read, and the value that means healthy.
5. **Rollback:** the exact command, and the signal that triggers it, such as "error rate over 1%
   for 5 minutes" or "the smoke test fails".

Go on only after the user approves this plan. Deploy to staging first when there is one, and ask
again before production.

## 4. Deploy and watch

- Run the approved commands, one at a time, as shown. Stop at the first error. If an earlier
  command already changed the environment, such as a migration that ran, run the health checks
  and offer the planned rollback at once, with what it can and cannot undo.
- Run each health check, and watch the signals for the time the plan names. Report the values
  against the healthy ones.
- If a rollback signal fires, tell the user the signal and its value, and roll back with the
  planned command at once unless they said to wait. Then check the signals again.

## Roll back on its own

When the user asks to roll back, the target is the version that ran before, not HEAD. Find the
running version and the previous good one from the deploy tool or its history. Show the plan as
in step 3, with the rollback command and anything it cannot undo, such as a migration. Go on
after approval, then run the health checks as in step 4.

## 5. Report

Lead with the result: what runs where now, healthy or rolled back. Then give the commit, the
commands run and their result, each health signal with its value, anything that could not be
checked, and the follow-ups, such as a migration to clean up or a runbook to fix. For an outage
that started with the deploy, hand the diagnosis to `site-reliability-engineer`.
