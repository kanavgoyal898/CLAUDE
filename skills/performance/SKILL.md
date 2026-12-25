---
name: performance
description: Make code faster, lighter or able to do more, with measurements that beat the noise - agree on the metric and the target, build a repeatable benchmark, profile to find the hot spot, change one thing at a time, A/B test old against new in alternating runs, and keep only gains bigger than run-to-run noise. Use for slow commands, endpoints, builds or tests, high memory or CPU, "make it faster", "make it scale" or "make it do more", even if the user does not say "performance". Not for a live outage (incident).
---

# Performance

Measure first, change one thing, and keep it only if the numbers say so. More load or more code
is not the same as a better result.

Agents may use this skill. It has no git, `gh` or user step: a subagent reports instead of
committing, and puts questions in its report.

## 1. Agree on the metric

- Name one target metric and how it is read: wall time of a command, p95 latency of an
  endpoint, peak memory, throughput, build time, cost per run. Name the workload it is measured
  on, taken from real use, not a toy input.
- Give the target, such as "p95 under 200 ms at 50 requests per second", and the metrics that
  must not get worse: correctness, memory, startup time, readability.
- When the caller has not given a target, propose one in the report; do not invent a goal and
  then claim to meet it.

## 2. Build a repeatable benchmark

- Script it, so every run is the same: the same input, data size, warm-up, machine and settings.
  Save the script in the scratchpad, or in the repo when the repo keeps benchmarks.
- Run the baseline at least 5 times and report the median and the spread (min and max, or the
  standard deviation). The spread is the noise floor: a smaller change than that is not a result.
- Pin what you control: warm the caches the same way each run, and turn off debug builds and
  logging that production does not have. Note the heavy programs and the power state you see,
  but never close a program you did not start or change system settings. Report what you could
  not pin.

## 3. Profile to find the hot spot

- Profile before you guess. Use the language's profiler (`py-spy`, `cProfile`, `perf`,
  Instruments, `node --cpu-prof`, `go tool pprof`, the browser's performance panel) or timing
  around each stage when no profiler is installed. Install profilers only in the scratchpad.
- Find where the time or memory goes, with numbers: "68% of wall time in `parse_rows`, called
  12 000 times". Look for the usual causes: work repeated in a loop, N+1 queries, a missing
  index, a big copy, a sync call that blocks, a cache that never hits, too much logging.
- Estimate the best possible gain first: speeding up a part that takes 5% of the time can save
  at most 5%.

## 4. Change one thing at a time

- Pick the change with the biggest expected gain for its risk. Prefer removing work (a better
  algorithm, a query, a cache with a clear invalidation rule) to doing the same work faster.
- Keep behavior the same: the full check passes before and after, and a test covers any code
  path the change adds.

## 5. A/B test old against new

- Keep the old version runnable from its own path: a scratch clone of the code before the change
  (`git clone --local --no-hardlinks <repo> <scratchpad>/a`), built the same way as the new one.
  Run both from fixed paths, never by swapping files in the working tree.
- Run old and new in the same session, from matched starting conditions, alternating:
  A, B, A, B, at least 5 runs each. Alternating spreads drift, such as heat or a background job,
  over both sides.
- Report the median of each side, the difference in percent, and the spread. Keep the change
  only if the gain is bigger than the noise of both sides. Say when a number comes from a
  single run.
- Check the metrics that must not get worse, the same way.

## 6. Keep or drop

- Keep a change only if it beats the noise and meets or moves toward the target. Drop it
  otherwise, by copying the files back from the scratch clone of the old version, even if it looks clever, and say so in the report: what did not help is a result.
- Stop when the target is met, or when the next hot spot is too small to matter.

## Report

Lead with the result: the metric before and after, as medians with spread and the number of
runs, against the target. Then give the workload and the benchmark script's path, the profile
that found the hot spot, each change kept with its own gain, each change tried and dropped, the
full check result, and what you could not measure, such as production load.
