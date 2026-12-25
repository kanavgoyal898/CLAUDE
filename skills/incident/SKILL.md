---
name: incident
description: Handle a live incident - a service that is down, slow or wrong for its users - by confirming the impact, mitigating first, keeping a timeline, finding the root cause from evidence, confirming recovery, and writing a blameless postmortem with follow-up actions. Use for an outage, an error spike, a failing health check, data that looks wrong in production, a page or alert, or "prod is broken", even if the user does not say "incident". A bug with no live impact is the debug skill.
---

# Incident

Stop the harm first, then find out why, then make sure it does not happen again.

Agents may use this skill. It has no git, `gh` or user step. Every step that touches production,
such as a rollback, a restart, a scale change, a config change or a data fix, needs the user's
approval: a subagent puts the exact command in its report, and the main session gets that
approval before it runs.

## 1. Confirm and size it

- Confirm the problem from a signal, not a guess: the health check, error rate, latency, logs,
  or a request you reproduce. Write down when it started, as best the signals show.
- Size the impact: which users, which features, how many requests or how much data, and whether
  data is being lost, corrupted or leaked. A possible leak or breach is told to the user first:
  a subagent puts it at the top of its report, and the main session tells the user and starts
  `security-engineer`.
- Give it a severity: SEV1 for most users down, data loss or a leak; SEV2 for a major feature
  down or degraded for many; SEV3 for a minor or partial impact.

## 2. Keep a timeline

From the first minute, keep a timeline in the scratchpad: each time, what was seen, what was
done, by whom and the result. Use UTC. Record commands exactly, without secrets. The timeline
feeds the status updates and the postmortem.

## 3. Mitigate before you diagnose

- Find the fastest safe step back to a working state, and propose it with its risk:
  - a rollback of the last deploy or config change, when the start time lines up with one, and
    unless that rollback already failed: then fix forward, or use one of the steps below;
  - a feature flag off, or traffic moved away from the bad part;
  - more capacity, for load the service cannot take;
  - a restart, for a stuck process, with the evidence saved first: logs, a heap or thread dump.
    Dumps and logs can hold secrets and personal data: keep them in the scratchpad or a place
    the user approves, never in the repo or the postmortem, and delete them when the
    investigation ends.
- Prefer a step that can be undone. Check what a rollback cannot undo, such as a migration.
- After the approved step runs, watch the signals that showed the problem, and say whether they
  recovered.

## 4. Find the root cause

- Work from evidence, as the `debug` skill does: logs, metrics, traces, the diff of the last
  deploy, config and dependency changes, and the load at the time.
- Line up the start time with what changed just before it. Check the boring causes: an expired
  certificate or token, a full disk, a quota, a dependency that is down, a clock or time zone.
- State the root cause in one or two sentences with the evidence, and the trigger, if different:
  "a retry loop with no backoff (cause) met a slow dependency (trigger)".
- If you cannot find it, say what you ruled out, and add the logging or metric that would show it
  next time.

## 5. Confirm recovery

The incident is over when the signals are back to their healthy values for a watch period, such
as 30 minutes, and the users' main flows work. Note any data that needs a repair, and plan that
repair as its own approved step.

## 6. Communicate

Draft each status update for the people affected or waiting: what is broken, who is affected,
what is being done, and when the next update comes. No guesses about the cause until there is
evidence, and no blame. Sending an update to other people is the user's call.

## 7. Write the postmortem

Blameless: it is about systems and steps, never people. Include:

1. **Summary:** what happened, the impact and how long it lasted, in three sentences.
2. **Timeline:** from the timeline in step 2, in UTC.
3. **Root cause and trigger**, with the evidence.
4. **What went well, and what did not:** detection, mitigation, tools, runbooks and alerts.
5. **Actions:** each one specific, with an owner role and a priority. Include the test that would
   have caught the bug, the alert that would have caught it sooner, and the runbook step that
   was missing.

Save it where the repo keeps postmortems, or in the scratchpad when it has none.

## Report

Lead with the state now: resolved, mitigated or ongoing, with the signals' values. Then give the
severity and impact, the timeline, the mitigation, the root cause with its evidence, the
production commands waiting for approval, the status update drafts, and the postmortem's path.
