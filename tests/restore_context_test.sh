#!/usr/bin/env bash
# Tests for hooks/restore-context.pl. Each case builds a throwaway repo, feeds the hook the JSON
# that Claude Code sends at session start, and checks the exit code and the context it prints.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/restore-context.pl"
failures=0
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

# want: "context" (the output must contain the pattern), "lacks" (it must not), or "silent".
expect() {
  local want=$1 name=$2 json=$3 pattern=${4:-} env=${5:-} got=0 out
  out=$(printf '%s' "$json" | env ${env:+"$env"} "$hook" 2>&1) || got=$?
  if [ "$got" -ne 0 ]; then
    echo "FAIL $name: want exit 0, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ "$want" = silent ] && [ -n "$out" ]; then
    echo "FAIL $name: want no output"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ "$want" = context ] && ! printf '%s\n' "$out" | grep -qF -- "$pattern"; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ "$want" = lacks ] && printf '%s\n' "$out" | grep -qF -- "$pattern"; then
    echo "FAIL $name: output has '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

start() { printf '{"hook_event_name":"SessionStart","source":"%s","cwd":"%s"}' "$1" "$2"; }
git_q() { git -c user.name=test -c user.email=test@example.invalid "$@"; }
repo() {
  local d="$root/$1"; mkdir -p "$d"; git -C "$d" init -q -b main
  printf 'base\n' > "$d/base.txt"; git_q -C "$d" add base.txt; git_q -C "$d" commit -q -m "feat: first commit"
  printf '%s' "$d"
}

work=$(repo work); git -C "$work" switch -q -c feat/thing; printf 'changed\n' >> "$work/base.txt"; printf 'new\n' > "$work/new.txt"
printf '# Handoff\n' > "$work/HANDOFF.md"; mkdir -p "$work/src"
clean=$(repo clean)
tracked=$(repo tracked); printf '# Handoff\n' > "$tracked/HANDOFF.md"; git -C "$tracked" add HANDOFF.md
many=$(repo many); for i in $(seq 1 30); do printf 'x\n' > "$many/f$i.txt"; done
plain="$root/plain"; mkdir -p "$plain"

expect context "after compaction it names the branch"       "$(start compact "$work")" "feat/thing"
expect context "it names the last commit"                   "$(start compact "$work")" "feat: first commit"
expect context "it lists uncommitted files"                 "$(start compact "$work")" "new.txt"
expect context "it points to the handoff"                   "$(start compact "$work")" "$work/HANDOFF.md"
expect context "it is valid SessionStart JSON"              "$(start compact "$work")" '"hookEventName":"SessionStart"'
expect context "a subfolder finds the repo root"            "$(start compact "$work/src")" "feat/thing"
expect context "a clean tree says so"                       "$(start compact "$clean")" "no uncommitted changes"
expect lacks   "no handoff, no handoff line"                "$(start compact "$clean")" "HANDOFF.md"
# A committed HANDOFF.md came with the repo, not from a session, so its text is not trusted.
expect lacks   "a tracked HANDOFF.md is not offered"        "$(start compact "$tracked")" "$tracked/HANDOFF.md"
expect context "a long file list is cut"                    "$(start compact "$many")" "and 10 more"
expect lacks   "outside autopilot it does not end the session" "$(start compact "$work")" "end this session"
expect context "under autopilot it says to end the session" "$(start compact "$work")" "end this session" "CLAUDE_AUTOPILOT=1"
# The other sources start fresh or resume a whole conversation; offer-handoff covers them.
expect silent  "a new session gets nothing"                 "$(start startup "$work")"
expect silent  "a resumed session gets nothing"             "$(start resume "$work")"
expect silent  "outside a git repo, no output"              "$(start compact "$plain")"
expect silent  "a missing folder, no output"                "$(start compact "$root/gone")"
expect silent  "malformed input, no output"                 '{"cwd":'
expect silent  "empty input, no output"                     ''

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
