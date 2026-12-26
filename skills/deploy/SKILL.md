---
name: deploy
description: Deploy a service the user's way - find how the repo deploys, check that the commit is merged and green, write a plan with the exact commands, the health checks, the watch time, the rollback step and the signal that triggers it, get the user's approval for each environment, then deploy from the pinned commit, watch the signals, and roll back when they say so. Use whenever the user asks to deploy, ship to staging or production, roll out, promote a build or roll back, and before merging in a repo that deploys on every push, even if they do not say "deploy". Publishing a package or a version is the release skill.
---

# Deploy

Put one known, tested commit into an environment, prove it works there, and keep a way back.

Main session only. A subagent that loads this skill stops and reports.

A deploy changes a shared environment, so nothing in this skill runs against one until the user
approves that environment's plan. That approval is the gate. The `ask-production` hook also asks
before common deploy commands, but it reads only the command text, so it is a backstop, not the
gate. Never deploy a commit that is not on the default branch, or whose checks are not
green. Never put a secret in a command, a log or the plan.

## 1. Find how the repo deploys

Read `AGENTS.md`, `README.md`, the runbooks, `docs/`, the workflows in `.github/workflows/` and
the deploy configuration (`Dockerfile`, `fly.toml`, `vercel.json`, `app.yaml`, Terraform, Helm,
Kubernetes manifests, a `Makefile` or `scripts/deploy*`). Find:

- **The deploy path:** a command run by hand, or a workflow that deploys on a push to the default
  branch, on a tag or on a manual dispatch. Name that workflow and the environments it reaches.
- **The deploy tool**, and whether it has a dry run, a diff or a plan it can save and apply as is.
- **The environments**, such as staging and production, and their order.
- **The running version** in each environment, from the tool or its history.
- **The health signals:** a health endpoint, a smoke test, error rate, latency and logs, where
  each one is read, and the value that means healthy.
- **The rollback:** the command, or the workflow dispatch of an earlier SHA, and anything it
  cannot undo, such as a database migration or a sent message.

If the repo does not say how it deploys, or the running version cannot be found, stop and ask.
Do not guess a deploy command or a rollback target.

## 2. Check the commit

Leave the user's checkout as it is: read the default branch from the remote.

```sh
git fetch origin <default-branch>
sha=$(git rev-parse origin/<default-branch>)
gh run list --commit "$sha" -L 100 --json workflowName,status,conclusion,createdAt
gh api "repos/{owner}/{repo}/commits/$sha/check-runs" --jq '.check_runs[] | [.name, .status, .conclusion] | @tsv'
gh api "repos/{owner}/{repo}/commits/$sha/status" --jq '.state'
```

- Take the latest Actions run of each workflow, and every check run and commit status, which
  cover CI outside Actions. Leave out the deploy workflow from step 1.
- Each one left must be `completed` with `success`. List any `skipped` or `neutral` one in the
  plan by name, as a risk: a test job that did not run is not a pass. If nothing is left once
  the deploy workflow is out, the commit had no CI on the default branch: stop and ask.
- Pin the full SHA, or the build artifact made from it. Every environment gets that same one,
  even if the default branch moves.
- List the commits between the running version and the pinned SHA, and flag each migration,
  config or secret change among them.

## 3. Write the plan and get approval

For a deploy by hand, make a worktree of the pinned SHA, so the user's checkout and its edits
never reach the build: `git worktree add --detach <scratchpad>/deploy "$sha"`. Run every dry
run and deploy command from there, and remove it afterwards with `git worktree remove`.

Run the dry run, diff or plan against the target environment, when the tool has one. Keep
secrets out of the session at the source: use the tool's masking, such as `helm diff
--suppress-secrets`, Terraform `sensitive` values, or a diff that leaves out Secret objects. If
a tool cannot mask them, do not run its diff; say so in the plan. Save the plan when the tool can
(`terraform plan -out=<scratchpad>/tfplan`), so step 4 applies exactly what was approved.

Show the user, before anything runs:

1. **What:** the pinned SHA or artifact and its subject, the environment, the running version,
   and the commits between them.
2. **Commands:** each one exactly as it will run, in order, from the worktree, with the masked
   dry-run output.
3. **Risks:** migrations, config or secret changes, checks that were skipped, downtime, and
   anything a rollback cannot undo.
4. **Checks:** each health signal, where it is read, its healthy value, and how long to watch it,
   such as 15 minutes.
5. **Rollback:** the exact command, its target (the running version), and the signal that
   triggers it, such as "error rate over 1% for 5 minutes". If a migration in this deploy leaves
   a schema the old version cannot run on, the rollback is a fix forward or a wait for the user,
   and the plan says so.

Go on only after the user approves this plan. Deploy to staging first when there is one. Before
production, run the dry run again against production, since its state can differ from staging,
and show production's own commands and output for a second approval.

## 4. Deploy and watch

- Run the approved commands, one at a time, as shown, and apply a saved plan as it was saved.
  Stop at the first error. If an earlier command already changed the environment, such as a
  migration that ran, run the health checks and offer the planned rollback, with what it can and
  cannot undo.
- Run each health check, and watch the signals for the time the plan names. Report the values
  against the healthy ones.
- If a rollback signal fires, tell the user the signal and its value, and run the planned
  rollback at once unless they said to wait or the plan said fix forward. Then watch again.
- If the rollback fails, or the signals stay unhealthy after it, run no more commands that change
  the environment. Report the state to the user and go on with the `incident` skill, where only
  read-only checks run until the user approves a new mitigation.

## When a workflow deploys on push

Here the merge is the deploy. Write the plan of step 3 before the merge, from the PR and the
workflow, and say plainly that one merge deploys every environment the workflow reaches, unless
the workflow has its own environment approvals. After the user approves, land the PR with the
`merge` skill. Then pin the merge commit's SHA, which is what deploys, and watch the deploy run
and the signals as in step 4. The rollback is a workflow dispatch of the earlier SHA when the
workflow has one. Otherwise it is a revert PR through `merge`, which takes as long as CI: put that
time in the plan.

## 5. Roll back on its own

When the user asks to roll back, the target is the version that ran before, not the default
branch. Find the running version and the last good one from the deploy tool or its history, and
check that the target's checks passed. Check every migration since the target: if one cannot be
undone, or the old code cannot run on the new schema, say so and plan a fix forward instead. If
there is no earlier version, say so and stop. Show the plan as in step 3, go on after approval,
then watch the signals as in step 4.

## 6. Report

Lead with the result: what runs where now, healthy or rolled back. Then give the pinned SHA, the
commands run and their result, each health signal with its value over the watch time, the checks
that were skipped, anything that could not be checked, and the follow-ups, such as a migration to
clean up or a runbook to fix.
