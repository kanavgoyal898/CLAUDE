#!/usr/bin/env bash
# Tests for hooks/offer-handoff.pl. Each case builds a throwaway repo, feeds the hook the JSON that
# Claude Code sends at session start, and checks the exit code and the context it prints.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/offer-handoff.pl"
failures=0
root=$(mktemp -d)
trap 'rm -rf "$root"' EXIT

# want: "context" (the hook must point to HANDOFF.md) or "silent" (it must print nothing).
expect() {
  local want=$1 name=$2 json=$3 pattern=${4:-} got=0 out
  out=$(printf '%s' "$json" | "$hook" 2>&1) || got=$?
  if [ "$got" -ne 0 ]; then
    echo "FAIL $name: want exit 0, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ "$want" = silent ] && [ -n "$out" ]; then
    echo "FAIL $name: want no output"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ "$want" = context ] && ! printf '%s\n' "$out" | grep -qF -- "${pattern:-HANDOFF.md}"; then
    echo "FAIL $name: output lacks '${pattern:-HANDOFF.md}'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
}

start() { printf '{"hook_event_name":"SessionStart","source":"%s","cwd":"%s"}' "$1" "$2"; }
repo() { local d="$root/$1"; mkdir -p "$d"; git -C "$d" init -q; printf '%s' "$d"; }

with=$(repo with); printf '# Handoff\n' > "$with/HANDOFF.md"; mkdir -p "$with/src/deep"
without=$(repo without)
tracked=$(repo tracked); printf '# Handoff\n' > "$tracked/HANDOFF.md"; git -C "$tracked" add HANDOFF.md
dirlike=$(repo dirlike); mkdir "$dirlike/HANDOFF.md"
linked=$(repo linked); printf 'x\n' > "$root/elsewhere.md"; ln -s "$root/elsewhere.md" "$linked/HANDOFF.md"
plain="$root/plain"; mkdir -p "$plain"; printf '# Handoff\n' > "$plain/HANDOFF.md"
quote=$(repo 'q"uote'); printf '# Handoff\n' > "$quote/HANDOFF.md"
# macOS file systems ignore case, so a committed Handoff.md also answers to HANDOFF.md.
cased=$(repo cased); printf '# Handoff\n' > "$cased/Handoff.md"; git -C "$cased" add Handoff.md
# APFS also folds non-ASCII letters: the ff ligature U+FB00 answers to "FF", which git's icase does not.
# Git prints a non-ASCII path as UTF-8 bytes; the context must name the same path.
accent=$(repo "proj$(printf '\303\251')"); printf '# Handoff\n' > "$accent/HANDOFF.md"
ligature=$(repo ligature); printf '# Handoff\n' > "$ligature/HANDO$(printf '\357\254\200').md"; git -C "$ligature" add -A

expect context "a new session sees the handoff"         "$(start startup "$with")"
expect context "the context names the full path"        "$(start startup "$with")" "$with/HANDOFF.md"
expect context "the context says to delete it"          "$(start startup "$with")" "delete it"
expect context "it is valid SessionStart JSON"          "$(start startup "$with")" '"hookEventName":"SessionStart"'
expect context "a subfolder finds the repo root file"   "$(start startup "$with/src/deep")" "$with/HANDOFF.md"
expect context "a resumed session sees it"              "$(start resume "$with")"
expect context "a cleared session sees it"              "$(start clear "$with")"
# After compaction the same session goes on, and may be the one that just wrote the file.
expect context "a non-ASCII repo path stays real"       "$(start startup "$accent")" "proj$(printf '\303\251')/HANDOFF.md"
expect silent  "compaction does not resume it"          "$(start compact "$with")"
expect silent  "no handoff file, no output"             "$(start startup "$without")"
# A committed HANDOFF.md came with the repo, not from a session, so its text is not trusted.
expect silent  "a tracked HANDOFF.md is ignored"        "$(start startup "$tracked")"
expect silent  "a tracked Handoff.md in other case is ignored" "$(start startup "$cased")"
expect silent  "a tracked name that folds to HANDOFF.md is ignored" "$(start startup "$ligature")"
expect silent  "a folder named HANDOFF.md is ignored"   "$(start startup "$dirlike")"
expect silent  "a symlinked HANDOFF.md is ignored"      "$(start startup "$linked")"
expect silent  "outside a git repo, no output"          "$(start startup "$plain")"
expect silent  "a missing folder, no output"            "$(start startup "$root/gone")"
expect silent  "no cwd, no output"                      '{"hook_event_name":"SessionStart","source":"startup"}'
expect silent  "malformed input, no output"             '{"cwd":'
expect silent  "empty input, no output"                 ''
expect context "a path with a quote stays valid JSON"   "$(printf '{"source":"startup","cwd":"%s"}' "${quote//\"/\\\"}")" 'q\"uote/HANDOFF.md'

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
