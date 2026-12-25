---
name: refactor
description: Change the structure of code without changing what it does - name the goal, pin the current behavior with tests first, then move in small steps that each keep the full check green, using the editor's safe moves (rename, extract, inline, move), and prove the same tests pass before and after. Use for "clean up", "restructure", "split this file", "remove duplication", "untangle", "make this testable", or before a feature that the current shape makes hard, even if the user does not say "refactor". Behavior changes are a separate change.
---

# Refactor

Make the code easier to change while it keeps doing exactly what it did, and prove it.

Agents may use this skill. It has no git, `gh` or user step: a subagent reports instead of
committing, and puts questions in its report.

## 1. Name the goal

Say what will be easier after the refactor, in one sentence: "adding a payment provider touches
one file instead of five", "the parser can be tested without a network". A refactor with no goal
that a reader can check is churn. If the goal needs a design across packages or a public
interface change, plan it with the `architecture` skill first.

## 2. Pin the behavior first

- Run the full check and record the result: test counts, and any failures that were there
  before. A refactor starts from green, or from a known, listed set of failures.
- Find the tests that cover the code you will move. Where coverage is thin, add tests that pin
  today's behavior, odd cases included, before the first change. A characterization test
  records what the code does, not what it should do: a bug found here is reported, not fixed in
  the same change.
- Note the public surface: exported names, CLI flags, config keys, file formats, log lines and
  error messages others may read. These stay the same unless the goal says otherwise.

## 3. Move in small steps

- Use one safe move at a time: rename, extract a function, inline, move a file, introduce a
  parameter, replace a condition with a lookup, split a module. Prefer the editor's or the
  language server's refactoring, which updates every caller, to edits by hand.
- Before each step, copy the files it will touch into a folder in the scratchpad. After the step,
  run the tests that cover it, and the full check every few steps. A step that turns a test red
  is undone by copying those files back, not patched forward. Never undo with git, which would
  also throw away the user's own uncommitted edits.
- Change structure only. No new features, no bug fixes, no reformatting of untouched code, no
  dependency upgrades in the same change. Note each one you see for a later change.
- Search for every use of a name you change, including strings, reflection, config and docs
  (`git grep`, the language server's references). Rename a public name only when the goal says
  so, and then keep the old name as an alias or a deprecation shim, so other repos that import
  it keep working; a bigger interface change goes to the `architecture` skill.

## 4. Prove nothing changed

- Run the full check: the same tests pass as before, with the same counts, plus the new
  characterization tests. Never skip, loosen or delete a test to get there.
- Compare the public surface from step 2: names, flags, outputs and errors are the same.
- Check the goal from step 1: show the change that is now easier, such as the one file a new
  provider touches.

## 5. Keep it reviewable

Split a large refactor into a series of small changes that each pass the check on their own:
first the new tests, then each move. A pure move (a file renamed or relocated) goes on its own,
apart from edits, so the diff stays readable.

## Report

Lead with the goal and whether it was reached. Then give the full check before and after with
counts, the tests added to pin behavior, each move made, the public surface checked, the bugs and
cleanups found but left for later, and how the work splits into reviewable changes.
