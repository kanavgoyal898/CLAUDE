#!/usr/bin/env bash
# autopilot.sh [repo]: work through a backlog unattended, one fresh Claude Code session at a time.
# Each session runs the autopilot skill from HANDOFF.md, hands off before its context runs low,
# and ends; then this loop starts the next one. It stops when HANDOFF.md is gone (the backlog is
# done), when the stop file appears, when a session leaves the waiting file (only the user's
# decisions are left), after two runs in a row with no new commit, or at the run limit.
#
# Exit codes: 0 done or nothing to do, 1 bad usage or an untrusted HANDOFF.md, 2 stopped before
# the backlog was done.
#
# Settings, from the environment:
#   AUTOPILOT_MAX_RUNS          sessions to start at most (default 20)
#   AUTOPILOT_SESSION_SECONDS   seconds one session may run before it is stopped (default 7200,
#                               at most 604800, seven days)
#   AUTOPILOT_MAX_TURNS         passed to claude as --max-turns when set
#   AUTOPILOT_MAX_BUDGET_USD    passed to claude as --max-budget-usd when set: a spend cap per
#                               session, from Claude Code's own estimate
#   AUTOPILOT_PERMISSION_MODE   the --permission-mode for each session: auto (default), default
#                               or acceptEdits. Bypass modes are refused.
#   CLAUDE_BIN                  the claude command (default claude)
set -euo pipefail

MAX_RUNS=${AUTOPILOT_MAX_RUNS:-20}
SESSION_SECONDS=${AUTOPILOT_SESSION_SECONDS:-7200}
MAX_TURNS=${AUTOPILOT_MAX_TURNS:-}
MAX_BUDGET=${AUTOPILOT_MAX_BUDGET_USD:-}
MAX_SESSION_SECONDS=604800                              # 7 days; Perl's alarm wraps at 2^32
GRACE_SECONDS=10                                        # after TERM, before KILL
MAX_IDLE_RUNS=2
MODE=${AUTOPILOT_PERMISSION_MODE:-auto}
CLAUDE_BIN=${CLAUDE_BIN:-claude}
PROMPT='Run the autopilot skill: continue the work in HANDOFF.md.'
MAX_REASON=200                                          # characters of the waiting reason shown

case $MODE in
  auto | default | acceptEdits) ;;
  *) echo "autopilot: AUTOPILOT_PERMISSION_MODE=$MODE is not allowed; use auto, default or acceptEdits." >&2; exit 1 ;;
esac
if ! [[ $MAX_RUNS =~ ^[1-9][0-9]*$ ]]; then
  echo "autopilot: AUTOPILOT_MAX_RUNS must be a whole number of sessions, not '$MAX_RUNS'." >&2
  exit 1
fi

if ! [[ $SESSION_SECONDS =~ ^[1-9][0-9]{0,5}$ ]] || [ "$SESSION_SECONDS" -gt "$MAX_SESSION_SECONDS" ]; then
  echo "autopilot: AUTOPILOT_SESSION_SECONDS must be a whole number of seconds, at most $MAX_SESSION_SECONDS, not '$SESSION_SECONDS'." >&2
  exit 1
fi
if [ -n "$MAX_TURNS" ] && ! [[ $MAX_TURNS =~ ^[1-9][0-9]*$ ]]; then
  echo "autopilot: AUTOPILOT_MAX_TURNS must be a whole number of turns, not '$MAX_TURNS'." >&2
  exit 1
fi
if [ -n "$MAX_BUDGET" ] && { ! [[ $MAX_BUDGET =~ ^[0-9]+(\.[0-9]+)?$ ]] || [[ $MAX_BUDGET =~ ^[0.]+$ ]]; }; then
  echo "autopilot: AUTOPILOT_MAX_BUDGET_USD must be an amount in dollars above 0, such as 5 or 2.50, not '$MAX_BUDGET'." >&2
  exit 1
fi
limits=()
[ -n "$MAX_TURNS" ] && limits+=(--max-turns "$MAX_TURNS")
[ -n "$MAX_BUDGET" ] && limits+=(--max-budget-usd "$MAX_BUDGET")

repo=${1:-.}
if ! root=$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null); then
  echo "autopilot: $repo is not a git repo. Run it from the repo, or pass the repo's path." >&2
  exit 1
fi
gitdir=$(git -C "$root" rev-parse --absolute-git-dir)
stop="$gitdir/autopilot-stop"                           # inside .git, so it is never committed
waiting="$gitdir/autopilot-waiting"                     # the skill writes why it waits for the user
umask 077                                               # logs can hold what a session printed
logs="$gitdir/autopilot/$(date -u +%Y%m%dT%H%M%SZ)"
mkdir -p "$logs"

# Progress is a new commit. A session that only rewrites HANDOFF.md made none.
state() { git -C "$root" rev-parse HEAD 2>/dev/null || echo none; }

# Is there a handoff to follow? The same trust checks as offer-handoff.pl: spelled exactly
# HANDOFF.md (macOS matches names without case), a plain file, and never committed, since a
# committed one came with the repo, not from a session. An untrusted one ends the loop.
has_handoff() {
  ls -A "$root" | grep -qx 'HANDOFF.md' || return 1
  if [ -L "$root/HANDOFF.md" ] || [ ! -f "$root/HANDOFF.md" ]; then
    echo "autopilot: $root/HANDOFF.md is a symlink or not a plain file; refusing to follow it." >&2
    exit 1
  fi
  if [ -n "$(git -C "$root" ls-files -- ':(icase,top)HANDOFF.md')" ]; then
    echo "autopilot: HANDOFF.md is committed in $root, so it came with the repo; refusing to follow it." >&2
    exit 1
  fi
}

# Run a command in its own process group, and stop the whole group after SESSION_SECONDS: TERM,
# then KILL after GRACE_SECONDS. The same pattern as gate-quality.pl's run, not timeout(1), which
# macOS lacks. Jobs the session left behind are stopped too. Exit 124 means the limit was hit.
# It execs, so call it in a subshell: then a TERM to that pid reaches the wrapper.
run_limited() {
  exec perl -MPOSIX=setsid,:sys_wait_h -e '
    my ($limit, $grace) = splice @ARGV, 0, 2;
    my $pid = fork;
    die "autopilot: cannot start the session: $!\n" unless defined $pid;
    if (!$pid) { setsid(); exec @ARGV or exit 127 }
    my $stop = sub {
        kill "TERM", -$pid;
        for (1 .. 10 * $grace) { last if waitpid($pid, WNOHANG) == $pid; select(undef, undef, undef, 0.1) }
        kill "KILL", -$pid;
        waitpid($pid, 0);
    };
    local @SIG{qw(TERM INT HUP)} = (sub { $stop->(); exit 130 }) x 3;
    local $SIG{ALRM} = sub { $stop->(); exit 124 };
    alarm $limit;
    waitpid($pid, 0);
    my $status = $?;
    alarm 0;
    kill "KILL", -$pid;
    exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
  ' "$SESSION_SECONDS" "$GRACE_SECONDS" "$@"
}

# A Ctrl-C, TERM or HUP to this script stops the running session, then the loop. The session
# runs in the background so that wait returns at once and this trap runs.
session_pid=
stop_session() {
  [ -n "$session_pid" ] || return 0
  kill -TERM "$session_pid" 2>/dev/null || true
  wait "$session_pid" 2>/dev/null || true
  session_pid=
}
trap 'stop_session; echo "autopilot: stopped by a signal; the session was stopped too." >&2; exit 2' INT TERM HUP

# A session stopped in the middle of a git command, or the user's own interrupted work, can leave
# a lock or a half-done merge, rebase, cherry-pick or revert, and a session would fail on it.
# Checked before and after each session.
check_git_state() {
  local left
  for left in index.lock MERGE_HEAD rebase-merge rebase-apply CHERRY_PICK_HEAD REVERT_HEAD sequencer; do
    if [ -e "$gitdir/$left" ]; then
      echo "autopilot: $gitdir/$left is present; finish or abort that git operation, then run again."
      exit 2
    fi
  done
}

# Stop when a session said only the user's decisions are left.
check_waiting() {
  [ -e "$waiting" ] || return 0
  local reason
  reason=$(head -n 1 "$waiting" | tr -d '\000-\037\177' | cut -c "1-$MAX_REASON")
  echo "autopilot: waiting for the user: $reason. Answer the Open decisions in HANDOFF.md, then remove $waiting."
  exit 2
}

echo "autopilot: $root, up to $MAX_RUNS sessions. To stop after the current one: touch $stop"
idle=0
for ((run = 1; run <= MAX_RUNS; run++)); do
  if [ -e "$stop" ]; then
    echo "autopilot: stop file found; stopping. Remove $stop to run again."
    exit 2
  fi
  check_waiting
  check_git_state
  if ! has_handoff; then
    [ "$run" -eq 1 ] && echo "autopilot: no HANDOFF.md in $root, so nothing to do. Write one with the handoff skill first." \
                     || echo "autopilot: HANDOFF.md is gone: backlog done after $((run - 1)) sessions."
    exit 0
  fi
  before=$(state)
  log="$logs/run-$run.log"
  echo "autopilot: session $run of $MAX_RUNS, log in $log"
  rc=0
  (cd "$root" && CLAUDE_AUTOPILOT=1 run_limited "$CLAUDE_BIN" -p "$PROMPT" --permission-mode "$MODE" \
    ${limits[@]+"${limits[@]}"} < /dev/null > "$log" 2>&1) &
  session_pid=$!
  wait "$session_pid" || rc=$?
  session_pid=
  if [ "$rc" -eq 124 ]; then
    echo "autopilot: session $run ran past $SESSION_SECONDS seconds and was stopped; see $log"
  elif [ "$rc" -ne 0 ]; then
    echo "autopilot: session $run exited with $rc; see $log"
  fi
  check_git_state
  check_waiting
  if [ "$(state)" = "$before" ]; then
    idle=$((idle + 1))
    if [ "$idle" -ge "$MAX_IDLE_RUNS" ]; then
      echo "autopilot: no progress in $idle sessions in a row (no new commit); stopping. Read $log."
      exit 2
    fi
  else
    idle=0
  fi
done
if has_handoff; then
  echo "autopilot: reached the limit of $MAX_RUNS runs with HANDOFF.md still there; stopping. Set AUTOPILOT_MAX_RUNS to allow more."
  exit 2
fi
echo "autopilot: HANDOFF.md is gone: backlog done after $MAX_RUNS sessions."
