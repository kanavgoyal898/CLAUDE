#!/usr/bin/env bash
# Tests for scripts/check.sh. Each case builds a throwaway git repo, then checks the exit code
# and, when given, a pattern that the output must contain.
set -uo pipefail
script="$(cd "$(dirname "$0")/.." && pwd)/scripts/check.sh"
failures=0

fail() { echo "FAIL $1"; failures=$((failures + 1)); }

# Run check.sh in a fresh repo after a setup function, and compare its exit code and output.
expect() {
  local want=$1 name=$2 setup=$3 pattern=${4:-}
  local dir out got=0 rc setup_out
  # A failed step must stop here: otherwise setup would run in the caller's directory
  # and could overwrite the real CLAUDE.md.
  dir=$(mktemp -d) && [ -d "$dir" ] || { fail "$name: mktemp failed"; return; }
  # set -e is ignored inside an if condition, so read the subshell's status afterwards.
  setup_out=$(
    exec 2>&1
    set -e
    cd "$dir"
    git init -q
    mkdir scripts
    cp "$script" scripts/
    printf 'line\n' > CLAUDE.md
    $setup
    git add -A
  )
  rc=$?
  if [ "$rc" -ne 0 ]; then
    fail "$name: setup failed"; echo "$setup_out" | sed 's/^/  /'; rm -rf "$dir"; return
  fi
  out=$("$dir/scripts/check.sh" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    fail "$name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'
  elif [ -n "$pattern" ] && ! printf '%s\n' "$out" | grep -qF -- "$pattern"; then
    fail "$name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'
  else
    echo "ok   $name"
  fi
  rm -rf "$dir"
}

# yes | head would exit with SIGPIPE, which pipefail turns into a setup failure.
lines()            { awk -v n="$1" 'BEGIN { for (i = 0; i < n; i++) print "line" }'; }
clean()            { :; }
claude_199()       { lines 199 > CLAUDE.md; }
claude_200()       { lines 200 > CLAUDE.md; }
claude_200_no_nl() { lines 199 > CLAUDE.md; printf 'last' >> CLAUDE.md; }
rocket()           { printf 'go \xf0\x9f\x9a\x80\n' > a.md; }
alarm_clock()      { printf 'wake \xe2\x8f\xb0\n' > a.md; }
heart_selector()   { printf 'love \xe2\x9d\xa4\xef\xb8\x8f\n' > a.md; }
keycap()           { printf 'n 1\xef\xb8\x8f\xe2\x83\xa3\n' > k.md; }
text_symbols()     { printf 'ok \xe2\x9c\x93 \xe2\x98\x85 \xe2\x98\x90 \xe2\x86\x92 \xe2\x97\x8f \xe2\x84\xa2\n' > a.md; }
binary_file()      { printf '\x89PNG\r\n\x1a\n\0\0\xf0\x9f\x9a\x80' > bin.png; }
empty_file()       { : > empty.txt; }
latin1_file()      { printf 'caf\xe9\n' > latin1.txt; }
quote_name()       { printf 'x\n' > 'a"b.txt'; }
dollar_emoji()     { printf '\xf0\x9f\x9a\x80\n' > 'c$d.txt'; }
two_emoji_lines()  { printf 'a\nb\n\xf0\x9f\x9a\x80\n\xe2\x8f\xb0\n' > a.md; }
# "hi " then a rocket (surrogate pair D83D DE80), little-endian with a byte order mark.
utf16_emoji()      { printf '\xff\xfeh\0i\0 \0\x3d\xd8\x80\xde\n\0' > u.txt; }
# The same text in UTF-32 little-endian: its mark FF FE 00 00 begins like UTF-16's.
utf32_emoji()      { printf '\xff\xfe\0\0h\0\0\0\x80\xf6\x01\0\n\0\0\0' > u.txt; }
# Binary data that starts like a UTF-16 mark: U+0001, then bytes that would decode to a rocket.
bom_binary()       { printf '\xff\xfe\x01\0\x3d\xd8\x80\xde' > data.bin; }
symlink_file()     { ln -s CLAUDE.md link.md; }
dangling_symlink() { ln -s nowhere.md dangling.md; }
submodule()        { git init -q sub; git -C sub -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m init; }
# skip-worktree keeps the final git add -A from staging the deletion.
missing_file()     { printf 'x\n' > gone.md; git add gone.md; git update-index --skip-worktree gone.md; rm gone.md; }
# Claude Code reads a permission rule ending in :* as the old prefix syntax, so its * stops
# being a wildcard. A :* followed by more text is a plain wildcard.
rule_prefix()      { printf '      "Bash(git push*--force*)", "Bash(git push* :*)",\n' > README.md; }
rule_wildcard()    { printf '      "Bash(git push* :**)", "Bash(npm publish*)"\n' > README.md; }
rule_in_table()    { printf '| Push | `git push* :*` |\n' > README.md; }
# A trailing :* with no other * is the old prefix syntax used on purpose, and is valid.
rule_legacy()      { printf '      "Bash(npm run:*)"\n' > README.md; }

expect 0 "clean repo passes"                    clean
expect 0 "199-line CLAUDE.md passes"            claude_199
expect 1 "200-line CLAUDE.md fails"             claude_200       "keep it under 200"
expect 1 "200 lines without final newline fail" claude_200_no_nl "has 200 lines"
expect 1 "rocket emoji fails"                   rocket           "a.md:1: contains an emoji"
expect 1 "alarm clock emoji fails"              alarm_clock
expect 1 "heart with selector fails"            heart_selector
expect 1 "keycap emoji fails"                   keycap           "k.md:1: contains an emoji"
expect 0 "text symbols pass"                    text_symbols
expect 0 "binary file is skipped"               binary_file
expect 0 "empty file passes"                    empty_file
expect 0 "latin-1 file passes"                  latin1_file
expect 0 "file name with quote passes"          quote_name
expect 1 "file name with dollar is checked"     dollar_emoji     "c\$d.txt:1: contains an emoji"
expect 1 "emoji reports its line number"        two_emoji_lines  "a.md:3: contains an emoji"
expect 1 "every emoji line is reported"         two_emoji_lines  "a.md:4: contains an emoji"
expect 1 "utf-16 file is checked"               utf16_emoji      "u.txt:1: contains an emoji"
expect 1 "utf-32 file is checked"               utf32_emoji      "u.txt:1: contains an emoji"
expect 0 "binary file with a utf-16 mark is skipped" bom_binary
expect 0 "symlink passes"                       symlink_file
expect 0 "dangling symlink passes"              dangling_symlink
expect 0 "submodule passes"                     submodule
expect 1 "missing tracked file fails"           missing_file     "gone.md: tracked but missing"
expect 1 "a rule ending in :* fails"            rule_prefix      'README.md:1: permission rule Bash(git push* :*) mixes * with a trailing :*'
expect 0 "a :* inside a rule passes"            rule_wildcard
expect 0 "a :* outside a quoted rule passes"    rule_in_table
expect 0 "a plain prefix rule passes"           rule_legacy

# The harness itself: a failing setup must be reported, and its writes must land in the
# temp repo. A sentinel file, not CLAUDE.md, shows where they went, so a broken guard
# cannot damage the real instructions.
sentinel="$(pwd)/harness_sentinel"
broken_setup() { printf 'x\n' > harness_sentinel; false; }
saved=$failures
expect 0 "harness: (expected to report a setup failure)" broken_setup > /dev/null
if [ "$failures" -eq $((saved + 1)) ] && [ ! -e "$sentinel" ]; then
  failures=$saved; echo "ok   harness reports a failed setup and keeps its writes in the temp repo"
else
  failures=$((saved + 1)); echo "FAIL harness did not report a failed setup, or wrote to $(pwd)"
  rm -f "$sentinel"
fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
