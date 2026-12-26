#!/usr/bin/env bash
# Tests for hooks/check-completion.pl, a Stop hook. Each case feeds it the JSON Claude Code sends
# when Claude is about to stop, then checks the exit code: 2 asks Claude to go on, 0 lets it stop.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/check-completion.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
n=0
g() { git -c user.name=t -c user.email=t@example.invalid "$@"; }

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({hook_event_name => "Stop", cwd => $ARGV[0], stop_hook_active => ($ARGV[1] eq "true" ? JSON::PP::true : JSON::PP::false)})' "$@"
}

# expect code name setup [active] [pattern]: setup runs in a fresh repo with one commit.
expect() {
  local want=$1 name=$2 setup=$3 active=${4:-false} pattern=${5:-} dir got=0 out
  dir="$tmp/r$((++n))"; mkdir -p "$dir"
  ( cd "$dir" && git init -q -b main && printf 'x\n' > app.py && printf 'build/\n' > .gitignore &&
    git add -A && g commit -q -m init && eval "$setup" ) > /dev/null 2>&1
  out=$(input "$dir" "$active" | "$hook" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s' "$out" | grep -F -- "$pattern" > /dev/null; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else echo "ok   $name"; fi
}

expect 0 "a clean repo lets Claude stop"            ':'
expect 2 "a changed file asks Claude to go on"      'printf "y\n" >> app.py' false "app.py"
expect 2 "a staged file asks too"                   'printf "y\n" >> app.py; git add app.py' false "app.py"
expect 2 "a new file asks too"                      'printf "x\n" > new.py' false "new.py"
expect 0 "an ignored file does not count"           'mkdir build; printf "x\n" > build/out.js'
expect 0 "an untracked HANDOFF.md does not count"   'printf "# Handoff\n" > HANDOFF.md'
expect 0 "the second stop is allowed"               'printf "y\n" >> app.py' true
expect 2 "many files are listed with a count"       'for i in $(seq 1 30); do printf "x\n" > "f$i.py"; done' false "more"

# A clone with a commit its upstream does not have.
git clone -q "$tmp/r1" "$tmp/clone" && ( cd "$tmp/clone" && printf 'y\n' >> app.py && g commit -qam more )
got=0; out=$(input "$tmp/clone" false | "$hook" 2>&1) || got=$?
if [ "$got" -eq 2 ] && printf '%s' "$out" | grep -F 'not pushed' > /dev/null; then echo "ok   a commit not pushed to its upstream asks"
else echo "FAIL a commit not pushed: exit $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi

mkdir -p "$tmp/plain"
got=0; out=$(input "$tmp/plain" false | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ]; then echo "ok   a folder that is not a repo lets Claude stop"; else echo "FAIL not a repo: exit $got"; failures=$((failures + 1)); fi

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON lets Claude stop"
else echo "FAIL input that is not JSON: exit $got"; failures=$((failures + 1)); fi

# The repo's fsmonitor must not run.
dir="$tmp/fsm"; mkdir -p "$dir"; ( cd "$dir" && git init -q -b main && printf 'x\n' > a && git add a && g commit -qm i && printf 'y\n' >> a ) > /dev/null 2>&1
git -C "$dir" config core.fsmonitor "touch $tmp/FSMON; false"
input "$dir" false | "$hook" > /dev/null 2>&1
if [ -e "$tmp/FSMON" ]; then echo "FAIL the repo's fsmonitor ran"; failures=$((failures + 1)); else echo "ok   the repo's fsmonitor does not run"; fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
