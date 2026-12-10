#!/usr/bin/env bash
# Tests for scripts/check.sh. Each case builds a throwaway git repo and checks the exit code.
set -uo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/scripts/check.sh"
failures=0

# Run check.sh in a fresh repo after a setup function, and compare its exit code.
expect() {
  local want=$1 name=$2 setup=$3
  local dir; dir=$(mktemp -d)
  (
    cd "$dir" && git init -q && mkdir scripts && cp "$script" scripts/
    printf 'line\n' > CLAUDE.md
    $setup
    git add -A
  )
  local got=0; out=$("$dir/scripts/check.sh" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else
    echo "ok   $name"
  fi
  rm -rf "$dir"
}

clean()            { :; }
claude_199()       { yes line | head -199 > CLAUDE.md; }
claude_200()       { yes line | head -200 > CLAUDE.md; }
claude_200_no_nl() { yes line | head -199 > CLAUDE.md; printf 'last' >> CLAUDE.md; }
rocket()           { printf 'go \xf0\x9f\x9a\x80\n' > a.md; }
alarm_clock()      { printf 'wake \xe2\x8f\xb0\n' > a.md; }
heart_selector()   { printf 'love \xe2\x9d\xa4\xef\xb8\x8f\n' > a.md; }
text_symbols()     { printf 'ok \xe2\x9c\x93 \xe2\x98\x85 \xe2\x98\x90 \xe2\x86\x92 \xe2\x97\x8f \xe2\x84\xa2\n' > a.md; }
binary_file()      { head -c 2048 /dev/urandom > bin.png; printf '\0' >> bin.png; }
latin1_file()      { printf 'caf\xe9\n' > latin1.txt; }
quote_name()       { printf 'x\n' > 'a"b.txt'; }
dollar_emoji()     { printf '\xf0\x9f\x9a\x80\n' > 'c$d.txt'; }

expect 0 "clean repo passes"                    clean
expect 0 "199-line CLAUDE.md passes"            claude_199
expect 1 "200-line CLAUDE.md fails"             claude_200
expect 1 "200 lines without final newline fail" claude_200_no_nl
expect 1 "rocket emoji fails"                   rocket
expect 1 "alarm clock emoji fails"              alarm_clock
expect 1 "heart with selector fails"            heart_selector
expect 0 "text symbols pass"                    text_symbols
expect 0 "binary file is skipped"               binary_file
expect 0 "latin-1 file passes"                  latin1_file
expect 0 "file name with quote passes"          quote_name
expect 1 "file name with dollar is checked"     dollar_emoji

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
