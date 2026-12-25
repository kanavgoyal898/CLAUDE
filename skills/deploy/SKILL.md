---
name: deploy
description: Deploy a service the user's way - find how the repo deploys, check that the commit is merged and green, write a plan with the exact commands, the health checks, the watch time, the rollback step and the signal that triggers it, get the user's approval for each environment, then deploy, watch the signals, and roll back when they say so. Use whenever the user asks to deploy, ship to staging or production, roll out, promote a build or roll back, even if they do not say "deploy". Publishing a package or a version is the release skill.
---

# Deploy

Put one known, tested commit into an environment, prove it works there, and keep a way back.

Main session only. A subagent that loads this skill stops and reports.

A deploy changes a shared environment, so nothing in this skill runs against one until the user
approves that environment's plan. That approval is the gate: no hook or ask rule stops a deploy
command yet. Never deploy a commit that is not on the default branch, or whose CI is red or
pending. Never put a secret in a command, a log or the plan.

## 1. Find how the repo deploys

Read `AGENTS.md`, `README.md`, the runbooks, `docs/`, the workflows in `.github/workflows/` and
the deploy configuration (`Dockerfile`, `fly.toml`, `vercel.json`, `app.yaml`, Terraform, Helm,
Kubernetes manifests, a `Makefile` or `scripts/deploy*`). Find:

- **The deploy path:** a command run by hand, or a workflow that deploys on a push to the default
  branch, on a tag or on a manual dispatch. Name that workflow.
- **The deploy tool**, and whether it has a dry run, a diff or a plan mode.
- **The environments**, such as staging and production, and their order.
- **The health signals:** a health endpoint, a smoke test, error rate, latency and logs, where
  each one is read, and the value that means healthy.
- **The rollback:** the command or the previous version to redeploy, and anything it cannot
  undo, such as a database migration or a sent message.

If the repo does not say how it deploys, stop and ask. Do not guess a deploy command.

## 2. Check the commit

Leave the user's checkout as it is: read the default branch from the remote.

```sh
git fetch origin <default-branch>
sha=$(git rev-parse origin/<default-branch>)
gh run list --commit "$sha" -L 100 --json workflowName,status,conclusion,createdAt
```

Take the latest run of each workflow. Each one, other than the deploy workflow from step 1, must
be `completed` with `success`, `skipped` or `neutral`. If the commit has no runs, stop and ask.
Pin the full SHA, or the build artifact made from it: every environment gets that same one, even
if the default branch moves. List the commits since the last deploy, when the tool shows which
version runs now, and flag each migration, config or secret change among them.

When a workflow deploys on a push to the default branch, the change is not merged yet: land it
with the `merge` skill, which waits for green CI on the PR's final commit. Its merge is the deploy,
so get the plan approved (step 3) before you merge. A deploy on a tag goes through the `release`
skill.

## 3. Write the plan and get approval

Run the dry run, diff or plan against the target environment first, when the tool has one. Its
output often holds secret values, such as rendered Secret manifests or env diffs: replace each one
with `<redacted>` before you show it, and never paste a raw Secret or env diff.

Show the user, before anything runs:

1. **What:** the pinned SHA or artifact and its subject, the environment, and the commits since the
   last deploy.
2. **Commands:** each one exactly as it will run, in order, and the redacted dry-run output.
3. **Risks:** migrations, config or secret changes, downtime, and anything a rollback cannot undo.
4. **Checks:** each health signal, where it is read, its healthy value, and how long to watch it,
   such as 15 minutes.
5. **Rollback:** the exact command, its target version, and the signal that triggers it, such as
   "error rate over 1% for 5 minutes" or "the smoke test fails".

Go on only after the user approves this plan. Deploy to staging first when there is one. Before
production, run the dry run again against production, since its state can differ from staging,
and show production's own commands and output for a second approval.

## 4. Deploy and watch

- Run the approved commands, one at a time, as shown. Stop at the first error. If an earlier
  command already changed the environment, such as a migration that ran, run the health checks
  and offer the planned rollback at once, with what it can and cannot undo.
- Run each health check, and watch the signals for the time the plan names. Report the values
  against the healthy ones.
- If a rollback signal fires, tell the user the signal and its value, and run the planned
  rollback at once unless they said to wait. Then watch the signals again.
- If the rollback fails, or the signals stay unhealthy after it, run no more commands. Report the
  state to the user and hand the diagnosis to `site-reliability-engineer`.

## 5. Roll back on its own

When the user asks to roll back, the target is the version that ran before, not the default
branch. Find the running version and the last good one from the deploy tool or its history, and
check that the target's CI passed. Check every migration since the target: if one cannot be
undone, or the old code cannot run on the new schema, say so, and plan a fix forward instead. If
there is no earlier version, say so and stop. Show the plan as in step 3, and go on after
approval. Then watch the signals as in step 4.

## 6. Report

Lead with the result: what runs where now, healthy or rolled back. Then give the pinned SHA, the
commands run and their result, each health signal with its value over the watch time, anything
that could not be checked, and the follow-ups, such as a migration to clean up or a runbook to
fix.
