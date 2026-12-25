#!/usr/bin/env bash
# Tests for hooks/ask-destructive.pl. Each case feeds the hook the JSON that Claude Code sends
# before a Bash tool call, then checks whether it asks: an "ask" decision on stdout and exit 0.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/ask-destructive.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

# expect ask|run name command [tool]: ask wants an ask decision, run wants no output.
expect() {
  local want=$1 name=$2 cmd=$3 tool=${4:-Bash} got=0 out
  out=$(input "$tool" "$cmd" "$tmp" | ASK_DESTRUCTIVE_POLICY=${policy:-} "$hook" 2>&1) || got=$?
  local saw=run
  printf '%s' "$out" | grep -F '"permissionDecision":"ask"' > /dev/null && saw=ask
  if [ "$got" -eq 0 ] && [ "$saw" = "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want $want, got $saw (exit $got)"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

# Commands that destroy work which git or the trash cannot bring back.
expect ask "rm -rf asks"                         'rm -rf build'
expect ask "rm -r asks"                          'rm -r old'
expect ask "rm with --recursive asks"            'rm --recursive old'
expect ask "rm -fr with a full path asks"        '/bin/rm -fr old'
expect ask "rm after cd and && asks"             'cd /tmp && rm -rf x'
expect ask "sudo rm -rf asks"                    'sudo rm -rf /opt/x'
expect ask "xargs rm -rf asks"                   'find . -name x | xargs rm -rf'
expect ask "find -delete asks"                   'find . -name "*.log" -delete'
expect ask "find -exec rm asks"                  'find . -name x -exec rm {} +'
expect ask "git reset --hard asks"               'git reset --hard HEAD~1'
expect ask "git -C dir reset --hard asks"        'git -C /tmp/r reset --hard'
expect ask "git clean -fd asks"                  'git clean -fd'
expect ask "git clean --force asks"              'git clean --force'
expect ask "git checkout -- file asks"           'git checkout -- src/app.js'
expect ask "git checkout . asks"                 'git checkout .'
expect ask "git restore file asks"               'git restore src/app.js'
expect ask "git restore --worktree asks"         'git restore --staged --worktree x'
expect ask "git branch -D asks"                  'git branch -D feat/x'
expect ask "git stash drop asks"                 'git stash drop'
expect ask "git stash clear asks"                'git stash clear'
expect ask "git worktree remove --force asks"    'git worktree remove --force ../wt'
expect ask "git filter-repo asks"                'git filter-repo --path secret.txt --invert-paths'
expect ask "git reflog expire asks"              'git reflog expire --expire=now --all'
expect ask "dd onto a disk asks"                 'dd if=/dev/zero of=/dev/disk4 bs=1m'
expect ask "diskutil eraseDisk asks"             'diskutil eraseDisk APFS X disk4'
expect ask "shred asks"                          'shred -u notes.txt'
expect ask "psql DROP TABLE asks"                'psql -c "DROP TABLE users"'
expect ask "sqlite3 truncate asks"               'sqlite3 app.db "delete from users; TRUNCATE TABLE x"'

# Everyday commands that must not ask, or the prompts stop being read.
expect run "rm of one file runs"                 'rm notes.txt'
expect run "rm -f of one file runs"              'rm -f notes.txt'
expect run "git status runs"                     'git status'
expect run "git checkout -b runs"                'git checkout -b feat/x'
expect run "git switch runs"                     'git switch main'
expect run "git restore --staged runs"           'git restore --staged x'
expect run "git branch -d runs"                  'git branch -d feat/x'
expect run "git stash runs"                      'git stash'
expect run "git reset --soft runs"               'git reset --soft HEAD~1'
expect run "a commit message about reset runs"   'git commit -m "reset --hard was wrong"'
expect run "grep for rm -rf runs"                "grep -rn 'rm -rf' scripts"
expect run "echo of a find -delete runs"         'echo "use find -delete"'
expect run "find without -delete runs"           'find . -name "*.log"'
expect run "psql select runs"                    'psql -c "select 1"'
expect run "another tool is ignored"             'rm -rf x' Write
expect run "bad JSON is ignored"                 ''

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

# The reason names the rule, so the user sees why they are asked.
out=$(input Bash 'git reset --hard' "$tmp" | "$hook")
if printf '%s' "$out" | grep -F 'uncommitted' > /dev/null; then echo "ok   the reason says what is lost"
else echo "FAIL the reason lacks the rule's reason: $out"; failures=$((failures + 1)); fi

# A policy file of the user's own replaces the default one.
policy="$tmp/policy"
printf '# mine\n^make\\s+wipe(?:\\s|$)  # wipes the build cache\n' > "$policy"
expect ask "a custom policy rule asks"           'make wipe'
expect run "a custom policy drops the defaults"  'rm -rf build'
printf '^rm\\s+(  # broken\n^make wipe  # wipes\n' > "$policy"
expect ask "a bad rule is skipped, the rest work" 'make wipe'
unset policy

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
