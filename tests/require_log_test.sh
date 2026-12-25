#!/usr/bin/env bash
# Tests for hooks/require-log.pl. Each case feeds the hook the JSON that Claude Code sends before a
# Bash tool call, then checks the exit code: 2 blocks the command, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/require-log.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

g() { git -C "$tmp/$1" -c user.name=test -c user.email=test@example.invalid "${@:2}"; }
commit_file() { printf '%s\n' "$3" >> "$tmp/$1/$2"; g "$1" add "$2"; g "$1" commit -q -m "chore: $2"; }

# A repo whose main has a LOG.md, with branches that do and do not add an entry.
git init -q -b main "$tmp/repo"
commit_file repo LOG.md '# Log'
commit_file repo README.md '# Repo'
g repo switch -q -c feat/logged;   commit_file repo app.txt 'a'; commit_file repo LOG.md '## entry'
g repo switch -q -c feat/stacked;  commit_file repo more.txt 'b'
g repo switch -q main
g repo switch -q -c feat/unlogged; commit_file repo app.txt 'c'
g repo switch -q main
g repo switch -q -c feat/dirty;    commit_file repo app.txt 'd'
g repo switch -q main

# Worktrees put each branch in its own folder, so a case picks its branch by folder.
for b in logged stacked unlogged dirty; do g repo worktree add -q "$tmp/wt-$b" "feat/$b"; done
printf '## not committed\n' >> "$tmp/wt-dirty/LOG.md"
mkdir -p "$tmp/wt-unlogged/src" "$tmp/wt-logged/src"

# A clone, so the base comes from origin/HEAD, with a branch that skips the log.
git clone -q "$tmp/repo" "$tmp/clone"
g clone switch -q -c feat/clone-unlogged; commit_file clone app.txt 'e'
git clone -q "$tmp/repo" "$tmp/clone2"
g clone2 switch -q -c feat/clone-logged; commit_file clone2 LOG.md '## clone entry'

# A repo with no LOG.md, and a branch of it that adds the first one.
git init -q -b main "$tmp/nolog"; commit_file nolog README.md '# No log'
g nolog switch -q -c feat/x; commit_file nolog app.txt 'f'
git init -q -b main "$tmp/firstlog"; commit_file firstlog README.md '# First'
g firstlog switch -q -c feat/log; commit_file firstlog LOG.md '# Log'
mkdir "$tmp/not-a-repo"

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

expect() {
  local want=$1 name=$2 cwd=$3 cmd=$4 pattern=${5:-} got=0 out
  out=$(input Bash "$cmd" "$tmp/$cwd" | "$hook" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s\n' "$out" | grep -qF -- "$pattern"; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

expect 0 "a branch with a LOG.md entry passes"         wt-logged    'gh pr create --title "feat: x" --body y'
expect 2 "a branch without one is blocked"             wt-unlogged  'gh pr create --title "feat: x" --body y' "does not change LOG.md"
expect 2 "the block says what to do"                   wt-unlogged  'gh pr create -t x -b y' "add a dated entry at the end of LOG.md"
expect 2 "an uncommitted entry does not count"         wt-dirty     'gh pr create -t x -b y' "not committed yet"
expect 2 "the block names the steps to fix it"     wt-unlogged 'gh pr create -t x -b y' "push, then run gh pr create again"
expect 0 "a stacked branch passes against main"        wt-stacked   'gh pr create -t x -b y'
expect 2 "an unknown folder blocks, as the other hooks do" wt-logged '(cd .. && ls) && gh pr create -t x -b y' "cannot tell which repo"
expect 2 "a stacked branch is blocked on its own base" wt-stacked   'gh pr create --base feat/logged -t x -b y'
expect 2 "-B gives the base too"                       wt-stacked   'gh pr create -B feat/logged -t x -b y'
expect 2 "--base= gives the base too"                  wt-stacked   'gh pr create --base=feat/logged -t x -b y'
expect 2 "-B attached gives the base too"             wt-stacked   'gh pr create -Bfeat/logged -t x -b y'
expect 2 "-B= gives the base too"                      wt-stacked   'gh pr create -B=feat/logged -t x -b y'
expect 0 "--head picks the branch to check"            wt-unlogged  'gh pr create --head feat/logged -t x -b y'
expect 0 "-H with an owner prefix"                     wt-unlogged  'gh pr create -H someone:feat/logged -t x -b y'
expect 0 "-H attached picks the branch"              wt-unlogged  'gh pr create -Hfeat/logged -t x -b y'
expect 0 "--head= picks the branch"                   wt-unlogged  'gh pr create --head=feat/logged -t x -b y'
expect 2 "the base comes from origin/HEAD in a clone"  clone        'gh pr create -t x -b y'
expect 0 "a logged branch in a clone passes"           clone2       'gh pr create -t x -b y'
expect 2 "cd into the repo is followed"                not-a-repo   "cd $tmp/wt-unlogged && gh pr create -t x -b y"
expect 2 "a subfolder still checks the root LOG.md"   wt-unlogged/src 'gh pr create -t x -b y'
expect 0 "a logged branch passes from a subfolder"    wt-logged/src   'gh pr create -t x -b y'
expect 2 "a draft PR is checked too"                   wt-unlogged  'gh pr create --draft --fill'
expect 0 "a repo without LOG.md is skipped"            nolog        'gh pr create -t x -b y'
expect 0 "a PR that adds the first LOG.md passes"      firstlog     'gh pr create -t x -b y'
expect 0 "outside a repo, git and gh fail on their own" not-a-repo  'gh pr create -t x -b y'
expect 2 "an unknown folder is blocked"                wt-unlogged  'cd "$(mktemp -d)" && gh pr create -t x -b y' "cannot tell which repo"
expect 2 "a top-level case makes the folder unknown" wt-logged    'case a in a) :;; esac; gh pr create -t x -b y' "cannot tell which repo"
expect 0 "gh pr list is not checked"                   wt-unlogged  'gh pr list'
expect 0 "gh pr view is not checked"                   wt-unlogged  'gh pr view 3'
expect 0 "gh issue create is not checked"              wt-unlogged  'gh issue create -t x -b y'
expect 0 "other commands are not checked"              wt-unlogged  'git status'
expect 0 "a gh pr create in a string is not run"       wt-unlogged  'echo "gh pr create"'

# Input the hook cannot read must not block every command.
got=0; printf '{"tool_name":' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   malformed input is let through"
else echo "FAIL malformed input: want exit 0, got $got"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
