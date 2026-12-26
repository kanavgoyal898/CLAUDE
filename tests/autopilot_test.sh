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
  rewrite) printf 'State: still blocked, run %s\n' "$n" >> HANDOFF.md ;;
  wait)   printf 'release v1 needs the user\n' > "$(git rev-parse --absolute-git-dir)/autopilot-waiting" ;;
  fail)   exit 3 ;;
  hang)   sleep 300 & printf '%s\n' "$!" > "$FAKE_CHILD"; wait ;;
  lock)   touch "$(git rev-parse --absolute-git-dir)/index.lock" ;;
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
  case "$setup" in
    no-handoff) : ;;
    lowercase)  printf '# Handoff\n' > "$dir/handoff.md" ;;
    symlink)    printf '# Handoff\n' > "$dir/notes.md"; ln -s notes.md "$dir/HANDOFF.md" ;;
    *)          printf '# Handoff\n' > "$dir/HANDOFF.md" ;;
  esac
  [ "$setup" = tracked ] && git -C "$dir" add HANDOFF.md && git -C "$dir" -c user.name=t -c user.email=t@example.invalid commit -q -m handoff
  [ "$setup" = stop-file ] && touch "$dir/.git/autopilot-stop"
  [ "$setup" = waiting ] && printf 'pick a name\n' > "$dir/.git/autopilot-waiting"
  [ "$setup" = merging ] && git -C "$dir" rev-parse HEAD > "$dir/.git/MERGE_HEAD"
  local mode_env=() runs_env=AUTOPILOT_MAX_RUNS=3 limit_env=AUTOPILOT_SESSION_SECONDS=60
  [ "$setup" = bypass ] && mode_env=(AUTOPILOT_PERMISSION_MODE=bypassPermissions)
  [ "$setup" = bad-runs ] && runs_env=AUTOPILOT_MAX_RUNS=abc
  [ "$setup" = short-limit ] && limit_env=AUTOPILOT_SESSION_SECONDS=1
  [ "$setup" = bad-limit ] && limit_env=AUTOPILOT_SESSION_SECONDS=0
  [ "$setup" = huge-limit ] && limit_env=AUTOPILOT_SESSION_SECONDS=4294967296
  [ "$setup" = limits ] && mode_env=(AUTOPILOT_MAX_TURNS=40 AUTOPILOT_MAX_BUDGET_USD=2.50)
  [ "$setup" = bad-budget ] && mode_env=(AUTOPILOT_MAX_BUDGET_USD='5;rm')
  [ "$setup" = zero-budget ] && mode_env=(AUTOPILOT_MAX_BUDGET_USD=0.00)
  : > "$root/calls$n"
  # The caller's own autopilot settings must not leak in, or a real claude could start.
  out=$(env -u AUTOPILOT_PERMISSION_MODE -u AUTOPILOT_MAX_TURNS -u AUTOPILOT_MAX_BUDGET_USD CLAUDE_BIN="$root/bin/claude" PATH="$root/bin:$PATH" FAKE_MODE=$mode \
        FAKE_CALLS="$root/calls$n" FAKE_CHILD="$root/child$n" "$runs_env" "$limit_env" ${mode_env[@]+"${mode_env[@]}"} "$script" "$dir" 2>&1) || got=$?
  last_dir=$dir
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
expect 2 2 "rewriting only the handoff is no progress"    rewrite "no progress"
expect 2 1 "a waiting marker stops it at once"            wait   "waiting for the user: release v1 needs the user"
expect 2 0 "a waiting marker left from before stops it"   commit "waiting for the user: pick a name" waiting
expect 1 0 "it refuses the bypassPermissions mode"        commit "bypassPermissions" bypass
expect 1 0 "it refuses a run limit that is not a number"  commit "AUTOPILOT_MAX_RUNS" bad-runs
expect 1 0 "it refuses a committed HANDOFF.md"            commit "committed" tracked
expect 1 0 "it refuses a HANDOFF.md that is a symlink"    commit "symlink" symlink
expect 0 0 "a lowercase handoff.md is not a handoff"      commit "nothing to do" lowercase
expect 0 1 "logs are private to the user"                 finish "backlog done"
perm=$(find "$last_dir/.git/autopilot" -name 'run-1.log' -perm 600 | wc -l | tr -d ' ')
if [ "$perm" -eq 1 ]; then echo "ok   the log file is mode 600"
else echo "FAIL the log file is not mode 600"; ls -lR "$last_dir/.git/autopilot" | sed 's/^/  /'; failures=$((failures + 1)); fi
expect 2 2 "a session past its time limit is stopped"      hang   "session 1 ran past 1 seconds" short-limit
child=$(cat "$root/child$n" 2>/dev/null)
if [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null; then echo "ok   the stopped session's child process is gone"
else echo "FAIL the stopped session's child process $child is still running"; kill "$child" 2>/dev/null; failures=$((failures + 1)); fi
expect 1 0 "it refuses a time limit that is not a number"  commit "AUTOPILOT_SESSION_SECONDS" bad-limit
expect 1 0 "it refuses a time limit over 7 days"           commit "at most 604800" huge-limit
expect 2 1 "a git lock left behind stops it"              lock   "index.lock"
expect 2 0 "a half-done merge from before stops it first"  commit "MERGE_HEAD is present" merging
expect 0 1 "it passes no turn or spend limit by default"   finish "-p Run the autopilot skill: continue the work in HANDOFF.md. --permission-mode auto|"
expect 0 1 "it passes the turn and spend limits when set"  finish "--max-turns 40 --max-budget-usd 2.50" limits
expect 1 0 "it refuses a spend limit that is not an amount" commit "AUTOPILOT_MAX_BUDGET_USD" bad-budget
expect 1 0 "it refuses a spend limit of zero"             commit "AUTOPILOT_MAX_BUDGET_USD" zero-budget
expect 2 0 "a stop file stops it before a run"            commit "stop file" stop-file
expect 2 1 "a stop file made during a run stops the next" stop   "stop file"

# A signal to the script stops the running session and the loop. INT is reset to its default
# first, because a background job starts with INT ignored and bash cannot trap that.
for sig in TERM INT; do
  dir="$root/sig-$sig"; mkdir -p "$dir"; git -C "$dir" init -q -b main
  git -C "$dir" -c user.name=t -c user.email=t@example.invalid commit -q --allow-empty -m init
  printf '# Handoff\n' > "$dir/HANDOFF.md"; : > "$root/calls-$sig"; rm -f "$root/child-$sig"
  env -u AUTOPILOT_MAX_TURNS -u AUTOPILOT_MAX_BUDGET_USD CLAUDE_BIN="$root/bin/claude" FAKE_MODE=hang \
    FAKE_CALLS="$root/calls-$sig" FAKE_CHILD="$root/child-$sig" AUTOPILOT_SESSION_SECONDS=120 \
    perl -e '$SIG{INT} = "DEFAULT"; exec @ARGV' "$script" "$dir" > "$root/out-$sig" 2>&1 &
  pid=$!
  for _ in $(seq 100); do [ -s "$root/child-$sig" ] && break; sleep 0.1; done
  kill -"$sig" "$pid"; got=0; wait "$pid" || got=$?
  child=$(cat "$root/child-$sig" 2>/dev/null)
  calls=$(wc -l < "$root/calls-$sig" | tr -d ' ')
  if [ "$got" -eq 2 ] && [ "$calls" -eq 1 ] && [ -n "$child" ] && ! kill -0 "$child" 2>/dev/null; then
    echo "ok   $sig to the script stops the session and the loop"
  else
    echo "FAIL $sig to the script: exit $got, $calls sessions, child ${child:-none}"; sed 's/^/  /' "$root/out-$sig"
    [ -n "$child" ] && kill "$child" 2>/dev/null; failures=$((failures + 1))
  fi
done

got=0; out=$("$script" "$root/not-a-repo" 2>&1) || got=$?
if [ "$got" -eq 1 ] && printf '%s' "$out" | grep -qF "not a git repo"; then echo "ok   a folder that is not a repo fails"
else echo "FAIL a folder that is not a repo: want exit 1, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
