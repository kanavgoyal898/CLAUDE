#!/usr/bin/env bash
# Tests for scripts/check.sh. Each case builds a throwaway git repo, then checks the exit code
# and, when given, a pattern that the output must contain.
set -uo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/scripts/check.sh"
failures=0

fail() { echo "FAIL $1"; failures=$((failures + 1)); }

# Run check.sh in a fresh repo after a setup function, and compare its exit code and output.
expect() {
  local want=$1 name=$2 setup=$3 pattern=${4:-}
  local dir out got=0 rc setup_out
  # A failed step must stop here: otherwise setup would run in the caller's directory
  # and could overwrite the real CLAUDE.md.
  dir=$(mktemp -d) && [ -d "$dir" ] || { fail "$name: mktemp failed"; return; }
  # set -e is ignored inside an if condition, so read the subshell's status afterwards.
  setup_out=$(
    exec 2>&1
    set -e
    cd "$dir"
    git init -q
    mkdir scripts
    cp "$script" scripts/
    printf 'line\n' > CLAUDE.md
    $setup
    git add -A
  )
  rc=$?
  if [ "$rc" -ne 0 ]; then
    fail "$name: setup failed"; echo "$setup_out" | sed 's/^/  /'; rm -rf "$dir"; return
  fi
  out=$("$dir/scripts/check.sh" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    fail "$name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'
  elif [ -n "$pattern" ] && ! printf '%s\n' "$out" | grep -qF -- "$pattern"; then
    fail "$name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'
  else
    echo "ok   $name"
  fi
  rm -rf "$dir"
}

# yes | head would exit with SIGPIPE, which pipefail turns into a setup failure.
lines()            { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) print "line" }'; }
clean()            { :; }
claude_255()       { lines 255 > CLAUDE.md; }
claude_256()       { lines 256 > CLAUDE.md; }
claude_256_no_nl() { lines 255 > CLAUDE.md; printf 'last' >> CLAUDE.md; }
rocket()           { printf 'go \xf0\x9f\x9a\x80\n' > a.md; }
alarm_clock()      { printf 'wake \xe2\x8f\xb0\n' > a.md; }
heart_selector()   { printf 'love \xe2\x9d\xa4\xef\xb8\x8f\n' > a.md; }
keycap()           { printf 'n 1\xef\xb8\x8f\xe2\x83\xa3\n' > k.md; }
text_symbols()     { printf 'ok \xe2\x9c\x93 \xe2\x98\x85 \xe2\x98\x90 \xe2\x86\x92 \xe2\x97\x8f \xe2\x84\xa2\n' > a.md; }
binary_file()      { printf '\x89PNG\r\n\x1a\n\0\0\xf0\x9f\x9a\x80' > bin.png; }
empty_file()       { : > empty.txt; }
latin1_file()      { printf 'caf\xe9\n' > latin1.txt; }
quote_name()       { printf 'x\n' > 'a"b.txt'; }
dollar_emoji()     { printf '\xf0\x9f\x9a\x80\n' > 'c$d.txt'; }
# templates/LESSONS.md: when templates/ exists, the lessons template is there with its three
# sections in order, and this repo keeps no LESSONS.md of its own.
lessons()          { mkdir -p templates; printf '# Lessons\n\n%s\n' "$@" > templates/LESSONS.md; }
lessons_ok()       { lessons '## Lessons' '## Patterns' '## Anti-patterns'; }
lessons_missing()  { mkdir -p templates; printf 'x\n' > templates/LOG.md; }
lessons_order()    { lessons '## Patterns' '## Lessons' '## Anti-patterns'; }
lessons_no_anti()  { lessons '## Lessons' '## Patterns'; }
lessons_bare()     { mkdir -p templates; printf '# Lessons\n' > templates/LESSONS.md; mkdir hooks; printf 'x\n' > hooks/bad.pl; }
lessons_crlf()     { mkdir -p templates; printf '# Lessons\r\n## Lessons\r\n## Patterns\r\n## Anti-patterns\r\n' > templates/LESSONS.md; }
lessons_at_root()  { lessons_ok; printf '# Lessons\n' > LESSONS.md; }
two_emoji_lines()  { printf 'a\nb\n\xf0\x9f\x9a\x80\n\xe2\x8f\xb0\n' > a.md; }
# "hi " then a rocket (surrogate pair D83D DE80), little-endian with a byte order mark.
utf16_emoji()      { printf '\xff\xfeh\0i\0 \0\x3d\xd8\x80\xde\n\0' > u.txt; }
# The same text in UTF-32 little-endian: its mark FF FE 00 00 begins like UTF-16's.
utf32_emoji()      { printf '\xff\xfe\0\0h\0\0\0\x80\xf6\x01\0\n\0\0\0' > u.txt; }
# Binary data that starts like a UTF-16 mark: U+0001, then bytes that would decode to a rocket.
bom_binary()       { printf '\xff\xfe\x01\0\x3d\xd8\x80\xde' > data.bin; }
symlink_file()     { ln -s CLAUDE.md link.md; }
dangling_symlink() { ln -s nowhere.md dangling.md; }
submodule()        { git init -q sub; git -C sub -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m init; }
# skip-worktree keeps the final git add -A from staging the deletion.
missing_file()     { printf 'x\n' > gone.md; git add gone.md; git update-index --skip-worktree gone.md; rm gone.md; }
# Subagent files: frontmatter between --- lines, a name equal to the file name, a description.
# Every agent wires in hooks/limit-agents.pl, so it can start no agent but Explore.
HOOK_FM='hooks:\n  PreToolUse:\n    - matcher: Agent\n      hooks:\n        - type: command\n          command: "$HOME/.claude/agents/../hooks/limit-agents.pl"\n'
# A body with a purpose paragraph and the six sections every agent needs, in order.
AGENT_BODY="\nYou are the QA engineer.\n\n## Skills and agents\n\nx\n\n## How you work\n\nx\n\n## Works with\n\nx\n\n## Escalate\n\nx\n\n## Report back\n\nx\n\n## Limits\n\nx\n"
agent()            { mkdir -p agents; printf -- "---\nname: $1\ndescription: $2\n$HOOK_FM---$AGENT_BODY" > "agents/$3.md"; }
# Write a valid agent, then change its body with a perl expression.
agent_edit()       { agent qa-engineer "Writes tests." qa-engineer; perl -0pi -e "$1" agents/qa-engineer.md; }
agent_no_escalate() { agent_edit "s/## Escalate\n\nx\n\n//"; }
agent_swapped()    { agent_edit "s/## Works with/## TMP/; s/## Escalate/## Works with/; s/## TMP/## Escalate/"; }
agent_no_purpose() { agent_edit "s/You are the QA engineer.\n\n//"; }
agent_h3_section() { agent_edit "s/## Works with/### Works with/"; }
agent_extra()      { agent_edit "s/## Limits/## Examples\n\nx\n\n## Limits/"; }
agent_trailing()   { agent_edit "s/## Escalate/## Escalate now/"; }
agent_no_hook()    { mkdir -p agents; printf -- '---\nname: qa-engineer\ndescription: x\n---\nBody.\n' > agents/qa-engineer.md; }
# The hook named only in the body, after the closing ---, does not count.
agent_hook_body()  { mkdir -p agents; printf -- '---\nname: qa-engineer\ndescription: x\n---\nhooks/limit-agents.pl\n' > agents/qa-engineer.md; }
agent_ok()         { agent qa-engineer "Writes tests." qa-engineer; }
agent_wrong_name() { agent qa "Writes tests." qa-engineer; }
agent_no_desc()    { mkdir -p agents; printf -- '---\nname: qa-engineer\n---\nBody.\n' > agents/qa-engineer.md; }
agent_empty_desc() { agent qa-engineer "" qa-engineer; }
agent_no_front()   { mkdir -p agents; printf 'name: qa-engineer\ndescription: x\n' > agents/qa-engineer.md; }
agent_unclosed()   { mkdir -p agents; printf -- '---\nname: qa-engineer\ndescription: x\nBody.\n' > agents/qa-engineer.md; }
# Keys in the body, after the closing ---, must not count.
agent_body_keys()  { mkdir -p agents; printf -- '---\ndescription: x\n---\nname: qa-engineer\n' > agents/qa-engineer.md; }
agent_readme()     { mkdir -p agents; printf '# Agents\n' > agents/README.md; }
# A closed frontmatter with none of the keys is reported as missing keys, not missing frontmatter.
agent_other_keys() { mkdir -p agents; printf -- "---\ncolor: red\n---\nBody.\n" > agents/qa-engineer.md; }
# Skill folders: skills/<name>/SKILL.md with frontmatter, a name equal to the folder name and a
# description of at most 1024 characters, the limit Claude Code applies.
skill()            { mkdir -p "skills/$3"; printf -- "---\nname: $1\ndescription: $2\n---\nMain session only. A subagent that loads this skill stops and reports.\n" > "skills/$3/SKILL.md"; }
skill_ok()         { skill handoff "Writes HANDOFF.md." handoff; }
skill_wrong_name() { skill hand "x" handoff; }
skill_no_desc()    { mkdir -p skills/handoff; printf -- "---\nname: handoff\n---\nBody.\n" > skills/handoff/SKILL.md; }
skill_long_desc()  { skill handoff "$(awk "BEGIN { while (n++ < 1025) printf \"x\" }")" handoff; }
skill_max_desc()   { skill handoff "$(awk "BEGIN { while (n++ < 1024) printf \"x\" }")" handoff; }
skill_no_front()   { mkdir -p skills/handoff; printf "name: handoff\ndescription: x\n" > skills/handoff/SKILL.md; }
skill_unclosed()   { mkdir -p skills/handoff; printf -- "---\nname: handoff\ndescription: x\nBody.\n" > skills/handoff/SKILL.md; }
skill_body_keys()  { mkdir -p skills/handoff; printf -- "---\ndescription: x\n---\nname: handoff\n" > skills/handoff/SKILL.md; }
skill_missing()    { mkdir -p skills/handoff; printf "notes\n" > skills/handoff/notes.md; }
skill_readme()     { mkdir -p skills; printf "# Skills\n" > skills/README.md; }
skill_extra_file() { skill_ok; printf "ref\n" > skills/handoff/reference.md; }
# Each skill says who may run it: a procedure skill, main session only, or a method skill,
# which agents may load too and which has no git, gh or ask-the-user step.
method()           { mkdir -p skills/debug; printf -- "---\nname: debug\ndescription: x\n---\nAgents may use this skill.\n\n$1\n" > skills/debug/SKILL.md; }
skill_no_kind()    { mkdir -p skills/handoff; printf -- "---\nname: handoff\ndescription: x\n---\nBody.\n" > skills/handoff/SKILL.md; }
skill_method()     { method "1. Reproduce the bug and write a failing test."; }
skill_method_gh()  { method "5. Open the PR with gh pr create."; }
skill_method_ask() { method "2. Ask the user which option they want."; }
skill_method_reset() { method "3. Run git reset --hard origin/main, then confirm with the user."; }
skill_method_never() { method "Never git push or ask the user; report instead."; }
skill_method_ref()   { skill_method; printf "1. Open the PR with gh pr create.\n" > skills/debug/steps.md; }
skill_both_kinds() { skill_ok; printf "Agents may use this skill.\n" >> skills/handoff/SKILL.md; }
# Names: agents end in a job role, skills are one lowercase word, hooks are a verb and an
# object in kebab case, and each hook has a test file named after it.
agent_bad_role()   { agent qa-helper "Writes tests." qa-helper; }
agent_capital()    { agent QA-engineer "Writes tests." QA-engineer; }
skill_two_words()  { skill hand-off "x" hand-off; }
skill_capital()    { skill Handoff "x" Handoff; }
hook()             { mkdir -p hooks tests; printf '#!/usr/bin/env perl\n' > "hooks/$1.pl"; printf '#!/bin/sh\n' > "tests/$(printf %s "$1" | tr - _)_test.sh"; }
hook_ok()          { hook guard-main; mkdir -p hooks/lib; printf '1;\n' > hooks/lib/Shared.pm; }
hook_one_word()    { hook emoji; }
hook_three_words() { hook ask-before-push; }
hook_capital()     { hook Guard-main; }
hook_no_test()     { hook guard-main; rm tests/guard_main_test.sh; }
policy_ok()        { mkdir -p hooks; printf '# c\n\n^rm\\s  # deletes\n' > hooks/ask-x.policy; }
policy_bad()       { mkdir -p hooks; printf '# c\n^rm\\s+(  # deletes\n' > hooks/ask-x.policy; }
# Claude Code reads a permission rule ending in :* as the old prefix syntax, so its * stops
# being a wildcard. A :* followed by more text is a plain wildcard.
rule_prefix()      { printf '      "Bash(git push*--force*)", "Bash(git push* :*)",\n' > README.md; }
rule_wildcard()    { printf '      "Bash(git push* :**)", "Bash(npm publish*)"\n' > README.md; }
rule_in_table()    { printf '| Push | `git push* :*` |\n' > README.md; }
# A trailing :* with no other * is the old prefix syntax used on purpose, and is valid.
rule_legacy()      { printf '      "Bash(npm run:*)"\n' > README.md; }

expect 0 "clean repo passes"                    clean
expect 0 "255-line CLAUDE.md passes"            claude_255
expect 1 "256-line CLAUDE.md fails"             claude_256       "keep it under 256"
expect 1 "256 lines without final newline fail" claude_256_no_nl "has 256 lines"
expect 1 "rocket emoji fails"                   rocket           "a.md:1: contains an emoji"
expect 1 "alarm clock emoji fails"              alarm_clock
expect 1 "heart with selector fails"            heart_selector
expect 1 "keycap emoji fails"                   keycap           "k.md:1: contains an emoji"
expect 0 "text symbols pass"                    text_symbols
expect 0 "binary file is skipped"               binary_file
expect 0 "empty file passes"                    empty_file
expect 0 "latin-1 file passes"                  latin1_file
expect 0 "file name with quote passes"          quote_name
expect 1 "emoji reports its line number"        two_emoji_lines  "a.md:3: contains an emoji"
expect 1 "every emoji line is reported"         two_emoji_lines  "a.md:4: contains an emoji"
expect 1 "utf-16 file is checked"               utf16_emoji      "u.txt:1: contains an emoji"
expect 0 "symlink passes"                       symlink_file
expect 0 "dangling symlink passes"              dangling_symlink
expect 0 "submodule passes"                     submodule
expect 0 "valid agent file passes"              agent_ok
expect 1 "agent name must match file name"      agent_wrong_name "agents/qa-engineer.md: name 'qa' does not match the file name"
expect 1 "agent without description fails"      agent_no_desc    "agents/qa-engineer.md: missing description"
expect 1 "agent with empty description fails"   agent_empty_desc "agents/qa-engineer.md: missing description"
expect 1 "agent without frontmatter fails"      agent_no_front   "agents/qa-engineer.md: no frontmatter"
expect 1 "agent with unclosed frontmatter fails" agent_unclosed  "agents/qa-engineer.md: no frontmatter"
expect 1 "agent keys in the body do not count"  agent_body_keys  "name '' does not match"
expect 0 "agents/README.md is not an agent"     agent_readme
expect 1 "agent without the Explore hook fails"  agent_no_hook    "agents/qa-engineer.md: no limit-agents.pl hook"
expect 1 "the hook in the body does not count"   agent_hook_body  "agents/qa-engineer.md: no limit-agents.pl hook"
expect 1 "frontmatter with other keys only"     agent_other_keys "agents/qa-engineer.md: missing description"
expect 1 "agent without a required section fails" agent_no_escalate "agents/qa-engineer.md: missing section '## Escalate'"
expect 1 "agent sections out of order fail"     agent_swapped    "agents/qa-engineer.md: section '## Escalate' is out of order"
expect 1 "agent without a purpose line fails"   agent_no_purpose "agents/qa-engineer.md: no purpose paragraph"
expect 1 "a ### heading is not a section"       agent_h3_section "agents/qa-engineer.md: missing section '## Works with'"
expect 1 "a heading must match exactly"         agent_trailing   "agents/qa-engineer.md: missing section '## Escalate'"
expect 0 "extra agent sections are allowed"     agent_extra
expect 0 "valid skill passes"                   skill_ok
expect 1 "skill name must match folder name"    skill_wrong_name "skills/handoff/SKILL.md: name 'hand' does not match the folder name"
expect 1 "skill without description fails"     skill_no_desc    "skills/handoff/SKILL.md: missing description"
expect 1 "skill description over 1024 fails"   skill_long_desc  "skills/handoff/SKILL.md: description has 1025 characters"
expect 0 "skill description of 1024 passes"    skill_max_desc
expect 1 "skill without frontmatter fails"     skill_no_front   "skills/handoff/SKILL.md: no frontmatter"
expect 1 "skill with unclosed frontmatter fails" skill_unclosed "skills/handoff/SKILL.md: no frontmatter"
expect 1 "skill keys in the body do not count" skill_body_keys  "name '' does not match"
expect 1 "skill folder without SKILL.md fails"  skill_missing    "skills/handoff: no SKILL.md"
expect 0 "skills/README.md is not a skill"     skill_readme
expect 0 "other files in a skill folder pass"   skill_extra_file
expect 1 "skill without a kind line fails"     skill_no_kind    "skills/handoff/SKILL.md: say who may run it"
expect 0 "method skill passes"                 skill_method
expect 1 "method skill with a gh step fails"   skill_method_gh  "skills/debug/SKILL.md: a method skill has a git, gh or ask-the-user step"
expect 1 "method skill that asks the user fails" skill_method_ask "skills/debug/SKILL.md: a method skill has a git, gh or ask-the-user step"
expect 1 "method skill that resets fails"     skill_method_reset "skills/debug/SKILL.md: a method skill has a git, gh or ask-the-user step"
expect 0 "a line that forbids a step passes"   skill_method_never
expect 1 "a step in a method skill's other file fails" skill_method_ref "skills/debug/steps.md: a method skill has a git, gh or ask-the-user step"
expect 1 "skill with both kind lines fails"    skill_both_kinds "skills/handoff/SKILL.md: say who may run it"
expect 1 "agent name must end in a job role"    agent_bad_role   "agents/qa-helper.md: name 'qa-helper' must be kebab case and end in a job role"
expect 1 "agent name must be lowercase"         agent_capital    "must be kebab case and end in a job role"
expect 1 "skill name must be one word"          skill_two_words  "skills/hand-off: name must be one lowercase word"
expect 1 "skill name must be lowercase"         skill_capital    "skills/Handoff: name must be one lowercase word"
expect 0 "no templates folder needs no lessons template" clean
expect 0 "a lessons template with its sections passes" lessons_ok
expect 1 "templates without LESSONS.md fail"   lessons_missing  "templates/LESSONS.md: missing"
expect 1 "lessons sections out of order fail"  lessons_order    "templates/LESSONS.md: needs the sections"
expect 1 "a lessons section missing fails"     lessons_no_anti  "templates/LESSONS.md: needs the sections"
expect 1 "a template with no sections still reports" lessons_bare "templates/LESSONS.md: needs the sections"
expect 1 "later checks run after a bare template" lessons_bare  "hooks/bad.pl"
expect 1 "a LESSONS.md at the repo root fails" lessons_at_root  "LESSONS.md: this repo keeps no LESSONS.md"
expect 0 "a verb-object hook with a test passes" hook_ok
expect 1 "a one-word hook name fails"           hook_one_word    "hooks/emoji.pl: name must be a verb and an object"
expect 1 "a three-word hook name fails"         hook_three_words "hooks/ask-before-push.pl: name must be a verb and an object"
expect 1 "a capitalized hook name fails"        hook_capital     "hooks/Guard-main.pl: name must be a verb and an object"
expect 1 "a hook without a test file fails"     hook_no_test     "hooks/guard-main.pl: no test file tests/guard_main_test.sh"
expect 0 "a policy whose rules compile passes"  policy_ok
expect 1 "a policy rule that does not compile fails" policy_bad "hooks/ask-x.policy:2: rule does not compile"
expect 1 "a rule ending in :* fails"            rule_prefix      'README.md:1: permission rule Bash(git push* :*) mixes * with a trailing :*'
expect 0 "a :* inside a rule passes"            rule_wildcard
expect 0 "a :* outside a quoted rule passes"    rule_in_table
expect 0 "a plain prefix rule passes"           rule_legacy

# The harness itself: a failing setup must be reported, and its writes must land in the
# temp repo. A sentinel file, not CLAUDE.md, shows where they went, so a broken guard
# cannot damage the real instructions.
sentinel="$(pwd)/harness_sentinel"
broken_setup() { printf 'x\n' > harness_sentinel; false; }
saved=$failures
expect 0 "harness: (expected to report a setup failure)" broken_setup > /dev/null
if [ "$failures" -eq $((saved + 1)) ] && [ ! -e "$sentinel" ]; then
  failures=$saved; echo "ok   harness reports a failed setup and keeps its writes in the temp repo"
else
  failures=$((saved + 1)); echo "FAIL harness did not report a failed setup, or wrote to $(pwd)"
  rm -f "$sentinel"
fi

# Parser robustness: odd inputs that once fooled the parser, kept as regression cases.
expect 1 "file name with dollar is checked"     dollar_emoji     "c\$d.txt:1: contains an emoji"
expect 1 "utf-32 file is checked"               utf32_emoji      "u.txt:1: contains an emoji"
expect 0 "binary file with a utf-16 mark is skipped" bom_binary
expect 1 "missing tracked file fails"           missing_file     "gone.md: tracked but missing"
expect 0 "a template with CRLF line ends passes" lessons_crlf

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
