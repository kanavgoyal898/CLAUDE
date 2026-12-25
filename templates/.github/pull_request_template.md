<!--
Fill in each section, then delete the prompt comments.
Title: use a conventional commit, for example "feat: add --json output" or "fix!: drop the v1 API".
Keep the PR small: one change that can be reviewed on its own.
-->

## Summary

<!-- What this PR changes, in one to three bullets. Lead with the result. -->

-

## Related issues

<!--
"Closes #12" closes the issue when this PR merges. Use "Refs #12" for an issue it relates to but does not close.
Link any decision record in docs/decisions/.
-->

Closes #

## Why

<!-- The problem, user need or request behind this change, and why this approach over the alternatives. -->

## Type of change

- [ ] Bug fix: a non-breaking change that fixes an issue
- [ ] New feature: a non-breaking change that adds functionality
- [ ] Breaking change: existing behavior changes (add `!` to the title and describe the migration below)
- [ ] Refactor: no change in behavior
- [ ] Documentation
- [ ] CI, build or dependencies
- [ ] Chore

## How it was tested

<!--
The commands you ran and what they returned, with real numbers: test counts, timings, before and after.
Say what you checked by hand: the main flow, bad input, edge cases. Name anything untested.
-->

```sh
# command
# result
```

## Screenshots

<!-- For UI changes: before and after, at narrow and wide sizes. Delete this section otherwise. -->

| Before | After |
| --- | --- |
| | |

## Breaking changes and migration

<!-- What breaks, who is affected, and the steps to migrate. Write "None." if nothing breaks. -->

## Known limits

<!-- What this does not do, risks you see, and follow-up work. Write "None." if there is none. -->

## Checklist

- [ ] The title follows conventional commits
- [ ] The change does one thing and touches only what it must
- [ ] New logic and bug fixes have tests, written first; no test was skipped, loosened or deleted
- [ ] The full check passes locally and in CI
- [ ] README, docs and `TASKS.md` are updated where needed, and `CHANGELOG.md` too unless a release tool writes it
- [ ] The diff has no secrets, personal data or emoji
- [ ] Changes to auth, secrets, permissions, input handling, CI or dependencies had a security review
