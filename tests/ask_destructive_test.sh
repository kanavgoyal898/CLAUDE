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
expect ask "rm -rf asks"                         'rm -rf docs'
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

# Prefixes and forms found in review.
expect ask "sudo -u root rm -rf asks"            'sudo -u root rm -rf /x'
expect ask "env -u X rm -rf asks"                'env -u X rm -rf y'
expect ask "nice -n 5 rm -rf asks"               'nice -n 5 rm -rf x'
expect ask "timeout 5 rm -rf asks"               'timeout 5 rm -rf x'
expect ask "find -exec /bin/rm asks"             'find . -exec /bin/rm -rf {} +'
expect ask "xargs -n 1 rm -rf asks"              'find . | xargs -n 1 rm -rf'
expect ask "psql with a heredoc asks"            $'psql <<EOF\nDROP TABLE users;\nEOF'
expect ask "echo piped into psql asks"           'echo "DROP TABLE x" | psql'
expect ask "a here-string into psql asks"        "psql <<< 'drop table x'"
expect ask "bare TRUNCATE asks"                  'psql -c "TRUNCATE users"'
expect ask "git checkout -f asks"                'git checkout -f main'
expect ask "git switch --discard-changes asks"   'git switch --discard-changes main'
expect ask "git branch -df asks"                 'git branch -df feat/x'

# Forms found in the security review.
expect ask "psql inside docker exec asks"        $'docker exec -i db psql -U app <<EOF\nDROP TABLE users;\nEOF'
expect ask "docker compose exec psql -c asks"    'docker compose exec db psql -c "DROP TABLE users"'
expect ask "dropdb asks"                         'dropdb mydb'
expect ask "redis-cli FLUSHALL asks"             'redis-cli FLUSHALL'
expect ask "docker volume rm asks"               'docker volume rm pgdata'
expect ask "docker compose down -v asks"         'docker compose down -v'
expect ask "docker system prune --volumes asks"  'docker system prune -a --volumes -f'
expect ask "prisma migrate reset asks"           'npx prisma migrate reset --force'
expect ask "rails db:drop asks"                  'rails db:drop'
expect ask "manage.py flush asks"                'python manage.py flush --noinput'
expect ask "xargs git branch -D asks"            'git branch --merged | grep -v main | xargs git branch -D'
expect ask "xargs -n1 git branch -D asks"        'xargs -n1 git branch -D'
expect ask "xargs rm without flags asks"         "find . -name '*.tmp' | xargs rm"
expect ask "xargs -0 rm -f asks"                 "find . -print0 | xargs -0 rm -f"
expect ask "rm -rf of a source folder asks"      'rm -rf src node_modules'
expect ask "rm -rf of a parent build asks"       'rm -rf ../build'
expect ask "rm -rf of a variable asks"           'rm -rf "$dir"'
expect ask "rm -rf / asks"                       'rm -rf /'
expect ask "rm -rf of /tmp itself asks"          'rm -rf /tmp'

expect ask "git branch --delete --force asks"     'git branch --delete --force feat/x'
expect ask "git branch -d -f asks"               'git branch -d -f feat/x'
expect ask "git checkout of a path from HEAD asks" 'git checkout HEAD src/app.js'
expect ask "git checkout --ours of a file asks"  'git checkout --ours src/app.js'
expect ask "/bin/echo piped into psql asks"      '/bin/echo "drop table x" | psql'
expect run "git checkout -b from a base runs"    'git checkout -b feat/x origin/main'
expect run "git checkout of a branch runs"       'git checkout main'

# Folders that are rebuilt or temporary do not ask, or the prompts get approved unread.
expect run "rm -rf node_modules runs"            'rm -rf node_modules'
expect run "rm -rf dist build runs"              'rm -rf dist build'
expect run "rm -rf of caches runs"               'rm -rf .pytest_cache __pycache__ ./coverage'
expect run "rm -rf under /tmp runs"              'rm -rf /tmp/x /private/tmp/y'
got=0; out=$(input Bash "rm -rf $HOME/project" "$tmp" | TMPDIR="$HOME/" "$hook") || got=$?
if printf '%s' "$out" | grep -F '"ask"' > /dev/null; then echo "ok   a TMPDIR set to home does not make home safe"
else echo "FAIL a TMPDIR set to home made rm -rf of a home folder run"; failures=$((failures + 1)); fi
expect run "rm -rf under a temp folder runs"     'rm -rf /private/var/folders/ab/cd/T/tmp.123'
expect run "git clean -n runs"                   'git clean -n -fd'
expect run "git clean --dry-run runs"            'git clean --dry-run -fd'
expect run "docker compose down runs"            'docker compose down'
expect run "redis-cli GET runs"                  'redis-cli GET key'

expect ask "xargs git checkout -- asks"           'git diff --name-only | xargs git checkout --'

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
expect run "a heredoc that writes a script runs" $'cat > clean.sh <<EOF\nrm -rf build\nEOF'
expect run "git switch -c runs"                  'git switch -c feat/y'

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

# The reason names the rule, so the user sees why they are asked.
out=$(input Bash 'git reset --hard' "$tmp" | "$hook")
if printf '%s' "$out" | grep -F 'uncommitted' > /dev/null; then echo "ok   the reason says what is lost"
else echo "FAIL the reason lacks the rule's reason: $out"; failures=$((failures + 1)); fi

# The ask is valid UTF-8 JSON when the command has non-ASCII text.
out=$(input Bash 'rm -rf café/src' "$tmp" | "$hook" 2>&1)
if printf '%s' "$out" | perl -MJSON::PP -e 'local $/; my $j = JSON::PP->new->utf8->decode(<STDIN>); exit($j->{hookSpecificOutput}{permissionDecisionReason} =~ /caf\x{e9}/ ? 0 : 1)'; then
  echo "ok   a non-ASCII command gives valid UTF-8 JSON"
else echo "FAIL a non-ASCII command: $out"; failures=$((failures + 1)); fi

# A policy file that cannot be read asks every time, so a typo in the path is seen, not silent.
policy="$tmp/missing"
expect ask "a missing policy file asks"          'ls'
printf '# only comments\n' > "$tmp/empty-policy"; policy="$tmp/empty-policy"
expect ask "a policy with no rules asks"         'ls'
unset policy

# A policy file of the user's own replaces the default one.
policy="$tmp/policy"
printf '# mine\n^make\\s+wipe(?:\\s|$)  # wipes the build cache\n' > "$policy"
expect ask "a custom policy rule asks"           'make wipe'
expect run "a custom policy drops the defaults"  'rm -rf docs'
printf '^rm\\s+(  # broken\n^make wipe  # wipes\n' > "$policy"
expect ask "a bad rule is skipped, the rest work" 'make wipe'
unset policy

# A quote inside "$( )" starts a new quoting context, as in Claude's heredoc commit form.
expect run "a quoted rm inside a heredoc message runs" $'git commit -m "$(cat <<\'EOF\'\nfix: say "hi; rm -rf docs" ok\nEOF\n)"'
expect ask "rm -rf after a heredoc message asks"      $'git commit -m "$(cat <<\'EOF\'\nfix: say "hi" ok\nEOF\n)" && rm -rf docs'

# Review findings on the quoted $( ) scan: text Bash reads differently must not hide a command.
expect ask "rm after \$'it\\'s' in a quoted \$( ) asks"   $'echo "$(printf $\'it\\\\\'s\')" ; rm -rf docs ; echo \'a)"\''
expect ask "rm after a # comment in a quoted \$( ) asks"  $'x="$(\n  # don\'t\n  echo hi\n)"; rm -rf docs; echo \'a)"\''
expect ask "rm after a dashed delimiter asks"             $'git commit -m "$(cat <<\'END-MSG\'\nIt\'s done (now)\nEND-MSG\n)" && rm -rf docs && echo \'ok)"\''
expect ask "rm after << in arithmetic asks"               $'echo "$(echo $((1<<2))\n)"; rm -rf docs; echo "\n2\n)"'
expect ask "rm after EOF-X asks"                          $'echo "$(cat <<EOF-X\nmsg\nEOF-X\n)"; rm -rf docs; echo "\nEOF\n)"'
expect ask "rm after a tab-indented end line asks"        $'echo "$(cat <<EOF\na\n\tEOF\nit\'s\nEOF\n)"; rm -rf docs; echo \')"\''
expect ask "rm after \${x//(/} in a quoted \$( ) asks"    $'echo "$(echo ${x//(/})"; rm -rf docs; echo \')"\''
expect ask "rm after a backtick in a quoted \$( ) asks"   $'echo "$(echo `echo \')`)"; rm -rf docs; echo \'a)"\''
expect ask "rm after << in a bare (( )) asks"             $'echo "$(echo hi; ((x=1<<2))\n)"; rm -rf docs; echo "\n2\n)"'
expect ask "rm after << in \$[ ] arithmetic asks"          $'echo "$(cat <<A\nit\'s\nA\necho $[1<<x ]\n)"; rm -rf docs; echo "\nx\n)"'
# macOS /bin/bash 3.2 closes a quoted $( ) at a ) in a heredoc body, and at a line EOF).
expect ask "rm after a ) in a heredoc body asks"          $'git commit -m "$(cat <<\'EOF\'\nfix: x )"; rm -rf docs; echo "\nEOF\n)"'
expect ask "rm after an EOF) end line asks"               $'git commit -m "$(cat <<\'EOF\'\nx\nEOF)"; rm -rf docs; echo "\nEOF\n)"'
expect run "a body line that starts with EOF) runs"       $'git commit -m "$(cat <<\'EOF\'\nfix: x\n\nEOF) was the marker, see "docs"; rm -rf old\nEOF\n)"'

# The command inside sh -c, eval and a quoted $( ) is checked too.
expect ask "rm inside bash -c asks"                      "bash -c 'rm -rf docs'"
expect ask "rm inside sh -c after cd asks"               'sh -c "cd src && rm -rf docs"'
expect ask "rm after eval asks"                          'eval rm -rf docs'
expect ask "rm inside a quoted \$( ) asks"                'echo "$(rm -rf docs)"'
expect ask "rm inside an assigned \$( ) asks"             'x="$(rm -rf docs)"'
expect run "echo of rm inside bash -c runs"              "bash -c 'echo rm -rf docs'"
expect run "a heredoc message inside \$( ) runs"          $'git commit -m "$(cat <<\'EOF\'\nfix: x\n\nrm -rf docs is gone\nEOF\n)"'

expect ask "rm in a heredoc to bash asks"                $'bash -s <<\'EOF\'\nrm -rf docs\nEOF'
expect ask "rm after /usr/bin/env asks"                  '/usr/bin/env rm -rf docs'
expect run "a heredoc to cat that names rm runs"         $'cat <<\'EOF\'\nrm -rf docs\nEOF'

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
