#!/usr/bin/env bash
# Tests for hooks/explore-only.pl. Each case feeds the hook the JSON that Claude Code sends
# before an Agent tool call, then checks the exit code: 2 blocks the call, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/explore-only.pl"
failures=0

# Raw JSON, so the cases can also send missing fields and malformed input.
expect() {
  local want=$1 name=$2 json=$3 pattern=${4:-} got=0 out
  out=$(printf '%s' "$json" | "$hook" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s\n' "$out" | grep -qF -- "$pattern"; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

agent() { printf '{"tool_name":"%s","tool_input":{"subagent_type":"%s","prompt":"find x"}}' "$1" "$2"; }

expect 0 "Explore is allowed"                         "$(agent Agent Explore)"
expect 0 "Explore through the older Task tool name"   "$(agent Task Explore)"
expect 2 "general-purpose is blocked"                 "$(agent Agent general-purpose)" "only the built-in Explore agent"
expect 2 "the blocked type is named"                  "$(agent Agent general-purpose)" "'general-purpose'"
expect 2 "a role agent is blocked"                    "$(agent Agent qa-engineer)"
expect 2 "a fork is blocked"                          "$(agent Agent fork)"
expect 2 "general-purpose through Task is blocked"    "$(agent Task general-purpose)"
expect 2 "a lowercase explore is blocked"             "$(agent Agent explore)"
expect 2 "Explore with spaces is blocked"             "$(agent Agent ' Explore')"
# With no subagent_type, Claude Code starts general-purpose.
expect 2 "a missing subagent_type is blocked"         '{"tool_name":"Agent","tool_input":{"prompt":"x"}}' "no agent type"
expect 2 "a non-string subagent_type is blocked"      '{"tool_name":"Agent","tool_input":{"subagent_type":["Explore"]}}'
expect 2 "a missing tool_input is blocked"            '{"tool_name":"Agent"}'
# The hook guards a narrow call, so input it cannot read blocks rather than lets through.
expect 2 "malformed input is blocked"                 '{"tool_name":'  "could not read"
expect 2 "empty input is blocked"                     ''
expect 0 "other tools are not checked"                '{"tool_name":"Bash","tool_input":{"command":"ls"}}'

# The hook as each agent file wires it in. The matcher must cover both tool names, and the
# command must block when the hook script cannot be found, because Claude Code lets a call
# through when a hook command fails with any exit code but 2.
repo="$(cd "$(dirname "$0")/.." && pwd)"
home=$(mktemp -d)
trap 'rm -rf "$home"' EXIT
mkdir -p "$home/linked/.claude" "$home/copied/.claude/agents"
ln -s "$repo/agents" "$home/linked/.claude/agents"
for file in "$repo"/agents/*.md; do
  name=$(basename "$file" .md)
  # The frontmatter lines after "matcher:" and "command:"; the command is one single-quoted scalar.
  matcher=$(awk 'NR > 1 && $0 == "---" { exit } /^ *- matcher:/ { sub(/^ *- matcher: */, ""); print }' "$file")
  command=$(awk 'NR > 1 && $0 == "---" { exit } /^ *command:/ { sub(/^ *command: */, ""); print }' "$file")
  command=${command#\'}; command=${command%\'}
  if [ "$matcher" = '"Agent|Task"' ]; then echo "ok   $name: matcher covers Agent and Task"
  else echo "FAIL $name: matcher is $matcher, want \"Agent|Task\""; failures=$((failures + 1)); fi
  run() { printf '%s' "$(agent Agent "$2")" | HOME="$home/$1" sh -c "$command" 2>&1; }
  for case in "linked Explore 0" "linked general-purpose 2" "copied Explore 2" "copied general-purpose 2"; do
    set -- $case
    got=0; out=$(run "$1" "$2") || got=$?
    if [ "$got" -eq "$3" ]; then echo "ok   $name: $2 with the agents folder $1 exits $3"
    else echo "FAIL $name: $2 with the agents folder $1: want exit $3, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
  done
done

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
