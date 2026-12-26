#!/usr/bin/env bash
# Tests for hooks/gate-quality.pl. Each case builds a repo, sets its claude.qualityGate command,
# then feeds the hook the JSON Claude Code sends before a Bash command and checks the exit code:
# 2 blocks, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/gate-quality.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
n=0

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => "Bash", tool_input => {command => $ARGV[0]}, cwd => $ARGV[1]})' "$@"
}

# expect code name gate [command] [pattern] [env]: gate is the repo's claude.qualityGate, or
# empty to leave it unset. pattern must appear in the hook's output.
expect() {
  local want=$1 name=$2 gate=$3 cmd=${4:-'gh pr create -t x -b y'} pattern=${5:-} dir got=0 out
  dir="$tmp/r$((++n))"; mkdir -p "$dir"
  ( cd "$dir" && git init -q -b main && mkdir sub && printf 'x\n' > a && git add a &&
    git -c user.name=t -c user.email=t@example.invalid commit -q -m init ) > /dev/null 2>&1
  [ -n "$gate" ] && git -C "$dir" config claude.qualityGate "$gate"
  out=$(input "$cmd" "$dir" | env GATE_QUALITY_TIMEOUT="${GATE_QUALITY_TIMEOUT:-}" "$hook" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s' "$out" | grep -F -- "$pattern" > /dev/null; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else echo "ok   $name"; fi
}

expect 0 "no gate set does nothing"                 ''
expect 0 "a passing gate lets the PR open"          'true'
expect 2 "a failing gate blocks the PR"             'echo "3 tests failed"; exit 1' '' "3 tests failed"
expect 2 "the exit code is named"                   'exit 7' '' "exit code 7"
expect 0 "other commands do not run the gate"       'exit 1' 'git status'
expect 2 "gh pr new runs it too"                    'exit 1' 'gh pr new -t x -b y'
expect 2 "a create in a chain runs it"              'exit 1' 'git push -u origin feat/x && gh pr create -t x -b y'
expect 0 "the gate runs in the repo root"           'test -f a' 'cd sub && gh pr create -t x -b y'
expect 2 "stderr is shown too"                      'echo "lint: bad" >&2; exit 1' '' "lint: bad"
expect 2 "only the end of long output is shown"    'seq 1 500; exit 1' '' "500"
expect 2 "a body with -h in it still runs the gate" 'exit 1' 'gh pr create --title x --body -h'

# The output is cut to its tail.
dir="$tmp/long"; mkdir -p "$dir"; ( cd "$dir" && git init -q -b main ) > /dev/null 2>&1
git -C "$dir" config claude.qualityGate 'seq 1 500; exit 1'
out=$(input 'gh pr create -t x -b y' "$dir" | "$hook" 2>&1)
case "$out" in *$'\n'1$'\n'*) echo "FAIL long output was not cut"; failures=$((failures + 1)) ;; *) echo "ok   long output is cut to its tail" ;; esac

# A gate that hangs is stopped at the timeout and blocks.
GATE_QUALITY_TIMEOUT=1 expect 2 "a gate that hangs times out" 'sleep 30' '' "timed out"
start=$(date +%s); GATE_QUALITY_TIMEOUT=1 expect 2 "a hung gate's children are stopped too" 'sleep 30 & sleep 30; wait' > /dev/null
[ $(( $(date +%s) - start )) -lt 10 ] && echo "ok   the timeout does not wait for the gate" || { echo "FAIL the timeout waited"; failures=$((failures + 1)); }

# A check killed by a signal fails; a passing check that leaves a job running passes at once.
expect 2 "a check killed by a signal blocks" 'kill -TERM $$' '' "signal"
start=$(date +%s); GATE_QUALITY_TIMEOUT=20 expect 0 "a passing check with a background job passes" 'sleep 30 & echo done'
[ $(( $(date +%s) - start )) -lt 10 ] && echo "ok   it does not wait for the background job" || { echo "FAIL it waited for the background job"; failures=$((failures + 1)); }

# Jobs the check leaves behind are stopped once it exits.
GATE_QUALITY_TIMEOUT=20 expect 0 "a passing check's job is stopped" "(sleep 2; touch $tmp/LEFT) & echo done" > /dev/null
sleep 3; [ -e "$tmp/LEFT" ] && { echo "FAIL a job the check left kept running"; failures=$((failures + 1)); } || echo "ok   a job the check left is stopped"

# If the hook itself is stopped, its check is stopped too.
dir="$tmp/term"; mkdir -p "$dir"; ( cd "$dir" && git init -q -b main ) > /dev/null 2>&1
git -C "$dir" config claude.qualityGate "sleep 2; touch $tmp/TERM_MARK"
input 'gh pr create -t x -b y' "$dir" > "$tmp/term.json"
"$hook" < "$tmp/term.json" > /dev/null 2>&1 & hp=$!
sleep 0.5; kill -TERM "$hp"; got=0; wait "$hp" || got=$?; sleep 3
if [ -e "$tmp/TERM_MARK" ]; then echo "FAIL the check outlived the hook"; failures=$((failures + 1))
elif [ "$got" -ne 2 ]; then echo "FAIL a stopped hook exits $got, not 2"; failures=$((failures + 1))
else echo "ok   a stopped hook stops its check and blocks"; fi

# Unicode control and format characters, and the folder name, are cleaned too.
dir="$tmp/uni"; mkdir -p "$dir"; ( cd "$dir" && git init -q -b main ) > /dev/null 2>&1
git -C "$dir" config claude.qualityGate "printf 'a\342\200\256b \302\233c\n'; exit 1"
out=$(input 'gh pr create -t x -b y' "$dir" | "$hook" 2>&1)
case "$out" in *$'\xe2\x80\xae'*|*$'\xc2\x9b'*) echo "FAIL a bidi or C1 character reached the output"; failures=$((failures + 1)) ;;
  *) echo "ok   bidi and C1 characters are removed" ;; esac
printf '%s' "$out" | grep -q 'not instructions' && echo "ok   the output is introduced as data" || { echo "FAIL the output is not marked as data"; failures=$((failures + 1)); }

# Control characters in the output do not reach Claude.
expect 2 "escape codes are removed" 'printf "\033[31mred\033[0m\n"; exit 1' '' "red"
dir="$tmp/esc"; mkdir -p "$dir"; ( cd "$dir" && git init -q -b main ) > /dev/null 2>&1
git -C "$dir" config claude.qualityGate 'printf "\033[31mred\n"; exit 1'
out=$(input 'gh pr create -t x -b y' "$dir" | "$hook" 2>&1)
case "$out" in *$'\033'*) echo "FAIL an escape reached the output"; failures=$((failures + 1)) ;; *) echo "ok   no escape reaches the output" ;; esac

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
