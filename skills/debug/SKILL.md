---
name: debug
description: Find and fix the root cause of a bug with evidence - reproduce it, write the failing test, narrow it down by experiment, explain the cause, make the smallest fix, and search for the same mistake elsewhere. Use for any bug report, failing test, crash, wrong output, flaky behavior or "it worked yesterday", even if the user does not say "debug". Not for slowness (performance) or a live outage (incident).
---

# Debug

Fix the cause, not the symptom, and prove both the bug and the fix with a test.

Agents may use this skill. It has no git, `gh` or user step: a subagent reports instead of
committing, and puts questions in its report.

## 1. Reproduce

- Write down what was expected, what happened, and the exact input, command, version and
  environment. Read the error, the stack trace and the logs in full before you guess.
- Make it happen on demand, with the smallest input that still fails. Run it twice: a bug that
  fails only sometimes is flaky, so count how often it fails in 20 runs and note what changes
  between runs (time, order, randomness, network, shared state).
- If you cannot reproduce it, do not guess at a fix. Say what you tried, and add the logging or
  assertion that would explain the next failure.

## 2. Write the failing test

Write the test at the lowest level that shows the bug: unit for logic, integration for a
boundary, system for a whole flow. Use the real input that failed, not a contrived one. Run it
and watch it fail for the reason the bug report gives, not for a typo in the test.

For a flaky bug, the test controls the cause that varies, such as a fake clock, a fixed seed, a
forced order or a fake network, so it fails every time. Tests stay deterministic.

## 3. Narrow it down

Treat each idea as a hypothesis with a check that can prove it wrong.

- Read the code on the failing path, and the tests near it. Write down what each step should
  hold, then print or assert it to find the first step that is wrong.
- Split the search in half each time: half of the input, half of the code path, or half of the
  history. For history, save the reproduction as a script outside the repo, since the new test
  is not in old commits. Make it exit 0 for good, 1 for bad and 125 for a commit that does not
  build. Then run `git bisect run /abs/path/repro.sh` in a scratch clone with its dependencies
  installed, between a good and a bad commit.
- Compare a passing case with the failing one and change one difference at a time.
- Check the boring causes early: a stale build or cache, the wrong version installed, an
  environment variable, a different working folder, a locale or time zone, file permissions.
- If the same idea fails twice, stop and rethink the model of the bug instead of trying a third
  variant.

## 4. Explain the root cause

State the cause in one or two sentences, with the evidence: the line, the value, the commit
that introduced it. If the cause is in code you do not understand, find out what it is for
before you change it. A cause that does not explain every symptom is not the root cause.

## 5. Fix

- Make the smallest change that removes the cause. Do not reformat or refactor nearby code in
  the same change.
- Watch the new test pass, then undo the fix and watch it fail, then restore it.
- Run the full check. Never skip, loosen or delete a failing test to get a green run.

## 6. Search for the same mistake

Search the codebase for the same pattern (`git grep`, the same function, the same misuse of an
API) and list each place with `file:line`. Fix them only if the task asks; otherwise report them.

## Report

Lead with the root cause and the fix. Then give the reproduction, the test that failed before
and passes after, the full check result with counts, the other places with the same mistake, and
what you could not reproduce or test.
