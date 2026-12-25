#!/usr/bin/env bash
# autopilot.sh [repo]: work through a backlog unattended, one fresh Claude Code session at a time.
# Each session runs the autopilot skill from HANDOFF.md, hands off before its context runs low,
# and ends; then this loop starts the next one. It stops when HANDOFF.md is gone (the backlog is
# done), when the stop file appears, after two runs in a row with no new commit and no change to
# HANDOFF.md, or at the run limit.
#
# Exit codes: 0 done or nothing to do, 1 bad usage, 2 stopped before the backlog was done.
#
# Settings, from the environment:
#   AUTOPILOT_MAX_RUNS          sessions to start at most (default 20)
#   AUTOPILOT_PERMISSION_MODE   the --permission-mode for each session (default auto)
#   CLAUDE_BIN                  the claude command (default claude)
set -euo pipefail

MAX_RUNS=${AUTOPILOT_MAX_RUNS:-20}
MAX_IDLE_RUNS=2
MODE=${AUTOPILOT_PERMISSION_MODE:-auto}
CLAUDE_BIN=${CLAUDE_BIN:-claude}
PROMPT='Run the autopilot skill: continue the work in HANDOFF.md.'

repo=${1:-.}
if ! root=$(git -C "$repo" rev-parse --show-toplevel 2>/dev/null); then
  echo "autopilot: $repo is not a git repo. Run it from the repo, or pass the repo's path." >&2
  exit 1
fi
gitdir=$(git -C "$root" rev-parse --absolute-git-dir)
stop="$gitdir/autopilot-stop"                           # inside .git, so it is never committed
logs="$gitdir/autopilot"
mkdir -p "$logs"

# What a session changed: the commit HEAD names and the handoff's contents.
state() {
  printf '%s %s\n' "$(git -C "$root" rev-parse HEAD 2>/dev/null || echo none)" \
    "$({ cksum < "$root/HANDOFF.md"; } 2>/dev/null || echo gone)"
}

echo "autopilot: $root, up to $MAX_RUNS sessions. To stop after the current one: touch $stop"
idle=0
for ((run = 1; run <= MAX_RUNS; run++)); do
  if [ -e "$stop" ]; then
    echo "autopilot: stop file found; stopping. Remove $stop to run again."
    exit 2
  fi
  if [ ! -f "$root/HANDOFF.md" ]; then
    [ "$run" -eq 1 ] && echo "autopilot: no HANDOFF.md in $root, so nothing to do. Write one with the handoff skill first." \
                     || echo "autopilot: HANDOFF.md is gone: backlog done after $((run - 1)) sessions."
    exit 0
  fi
  before=$(state)
  log="$logs/run-$run.log"
  echo "autopilot: session $run of $MAX_RUNS, log in $log"
  rc=0
  (cd "$root" && CLAUDE_AUTOPILOT=1 "$CLAUDE_BIN" -p "$PROMPT" --permission-mode "$MODE" > "$log" 2>&1) || rc=$?
  [ "$rc" -eq 0 ] || echo "autopilot: session $run exited with $rc; see $log"
  if [ "$(state)" = "$before" ]; then
    idle=$((idle + 1))
    if [ "$idle" -ge "$MAX_IDLE_RUNS" ]; then
      echo "autopilot: no progress in $idle sessions in a row (no new commit, HANDOFF.md unchanged); stopping. Read $log."
      exit 2
    fi
  else
    idle=0
  fi
done
if [ -f "$root/HANDOFF.md" ]; then
  echo "autopilot: reached the limit of $MAX_RUNS runs with HANDOFF.md still there; stopping. Set AUTOPILOT_MAX_RUNS to allow more."
  exit 2
fi
echo "autopilot: HANDOFF.md is gone: backlog done after $MAX_RUNS sessions."
