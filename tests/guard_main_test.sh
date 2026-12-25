#!/usr/bin/env bash
# Tests for hooks/guard-main.pl. Each case feeds the hook the JSON that Claude Code sends
# before a Bash tool call, then checks the exit code: 2 blocks the command, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/guard-main.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Repos on main, on master, on a feature branch, and with a detached HEAD.
make_repo() {
  git init -q -b "$2" "$tmp/$1"
  git -C "$tmp/$1" -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m init
}
make_repo on-main main
make_repo on-master master
make_repo on-feature main && git -C "$tmp/on-feature" switch -q -c feat/x
make_repo detached main && git -C "$tmp/detached" switch -q --detach
mkdir "$tmp/not-a-repo"

# Encode the hook input with Perl, so quotes and newlines in commands stay valid JSON.
input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

expect() {
  local want=$1 name=$2 cwd=$3 cmd=$4 tool=${5:-Bash} got=0 out
  out=$(input "$tool" "$cmd" "$tmp/$cwd" | "$hook" 2>&1) || got=$?
  if [ "$got" -eq "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

expect 2 "commit on main is blocked"                 on-main    'git commit -m x'
expect 2 "amend on main is blocked"                  on-main    'git commit --amend --no-edit'
expect 2 "commit on master is blocked"               on-master  'git commit -m x'
expect 2 "commit with a global -c option is blocked" on-main    'git -c user.name=x commit -m x'
expect 2 "bare push on main is blocked"              on-main    'git push'
expect 2 "push to the remote on main is blocked"     on-main    'git push origin'
expect 2 "push HEAD on main is blocked"              on-main    'git push origin HEAD'
expect 2 "push main from a branch is blocked"        on-feature 'git push origin main'
expect 2 "push HEAD:main is blocked"                 on-feature 'git push origin HEAD:main'
expect 2 "push to refs/heads/main is blocked"        on-feature 'git push origin feat/x:refs/heads/main'
expect 2 "force push to +main is blocked"            on-feature 'git push origin +feat/x:main'
expect 2 "push --mirror is blocked"                  on-feature 'git push --mirror origin'
expect 2 "git -C into a repo on main is blocked"     not-a-repo "git -C $tmp/on-main commit -m x"
expect 2 "cd into a repo on main is blocked"         not-a-repo "cd $tmp/on-main && git commit -m x"
expect 2 "a later part of a chain is checked"        on-main    'git add -A && git commit -m x'
expect 2 "an env prefix does not hide git"           on-main    'GIT_EDITOR=true git commit'
expect 0 "commit on a feature branch runs"           on-feature 'git commit -m x'
expect 0 "push a feature branch runs"                on-feature 'git push -u origin feat/x'
expect 0 "push a branch named like main runs"        on-feature 'git push origin main-docs'
expect 0 "status on main runs"                       on-main    'git status'
expect 0 "a commit grep on main runs"                on-main    'git log --grep commit'
expect 0 "echoing git commit on main runs"           on-main    'echo "git commit"'
expect 0 "gh pr merge on main runs"                  on-main    'gh pr merge 5 --squash'
expect 0 "cd into a feature repo runs"               on-main    "cd $tmp/on-feature && git commit -m x"
expect 0 "commit on a detached HEAD runs"            detached   'git commit -m x'
expect 0 "commit outside a repo runs"                not-a-repo 'git commit -m x'
expect 0 "other tools are ignored"                   on-main    'git commit -m x' Write

# Input that is not JSON must not block every command.
got=0; printf 'not json' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   invalid input runs"; else echo "FAIL invalid input: want exit 0, got $got"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
