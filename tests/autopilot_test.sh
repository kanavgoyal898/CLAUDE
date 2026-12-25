#!/usr/bin/env bash
# Tests for scripts/autopilot.sh. A fake claude on PATH stands in for Claude Code: it records its
# arguments and does what FAKE_MODE says to the throwaway repo, so no real session or API call runs.
set -uo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/scripts/autopilot.sh"
failures=0
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

mkdir -p "$root/bin"
cat > "$root/bin/claude" <<'FAKE'
#!/usr/bin/env bash
printf '%s|%s|%s\n' "$*" "${CLAUDE_AUTOPILOT:-}" "$(pwd)" >> "$FAKE_CALLS"
n=$(wc -l < "$FAKE_CALLS" | tr -d ' ')
case "$FAKE_MODE" in
  finish) rm -f HANDOFF.md ;;
  commit) printf '%s\n' "$n" >> work.txt; git add work.txt; git -c user.name=t -c user.email=t@example.invalid commit -q -m "feat: step $n" ;;
  idle)   : ;;
  fail)   exit 3 ;;
  stop)   printf '%s\n' "$n" >> work.txt; git add work.txt; git -c user.name=t -c user.email=t@example.invalid commit -q -m "feat: step $n"
          touch "$(git rev-parse --absolute-git-dir)/autopilot-stop" ;;
esac
FAKE
chmod +x "$root/bin/claude"

# Run the script in a fresh repo with a HANDOFF.md unless told otherwise, and check the exit code,
# the number of fake sessions and, when given, a pattern in the output.
expect() {
  local want=$1 runs=$2 name=$3 mode=$4 pattern=${5:-} setup=${6:-} dir got=0 out calls
  dir="$root/r$((++n))"; mkdir -p "$dir"; git -C "$dir" init -q -b main
  git -C "$dir" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
  [ "$setup" = no-handoff ] || printf '# Handoff\n' > "$dir/HANDOFF.md"
  [ "$setup" = stop-file ] && touch "$dir/.git/autopilot-stop"
  : > "$root/calls$n"
  out=$(PATH="$root/bin:$PATH" FAKE_MODE=$mode FAKE_CALLS="$root/calls$n" AUTOPILOT_MAX_RUNS=3 "$script" "$dir" 2>&1) || got=$?
  calls=$(wc -l < "$root/calls$n" | tr -d ' ')
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ "$calls" -ne "$runs" ]; then
    echo "FAIL $name: want $runs sessions, got $calls"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s\n%s\n' "$out" "$(cat "$root/calls$n")" | grep -F -- "$pattern" > /dev/null; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}
n=0

expect 0 1 "it stops when the handoff is gone"            finish "backlog done"
expect 0 1 "it runs claude headless with the prompt"      finish "-p Run the autopilot skill"
expect 0 1 "it uses the auto permission mode"             finish "--permission-mode auto"
expect 0 1 "it marks the session as autopilot"            finish "|1|"
expect 0 0 "no handoff means nothing to do"               finish "nothing to do" no-handoff
expect 2 3 "it stops at the run limit"                    commit "3 runs"
expect 2 2 "it stops after two runs with no progress"     idle   "no progress"
expect 2 2 "failed sessions count as no progress"         fail   "exited with 3"
expect 2 0 "a stop file stops it before a run"            commit "stop file" stop-file
expect 2 1 "a stop file made during a run stops the next" stop   "stop file"

got=0; out=$("$script" "$root/not-a-repo" 2>&1) || got=$?
if [ "$got" -eq 1 ] && printf '%s' "$out" | grep -qF "not a git repo"; then echo "ok   a folder that is not a repo fails"
else echo "FAIL a folder that is not a repo: want exit 1, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
