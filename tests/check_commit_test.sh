#!/usr/bin/env bash
# Tests for hooks/check-commit.pl. Each case sets up a throwaway repo, feeds the hook the
# JSON that Claude Code sends before a Bash tool call, and checks the exit code: 2 blocks,
# 0 runs.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/check-commit.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

trailer='Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>'
long="feat: $(printf 'x%.0s' {1..67})"                 # 73 characters

# A fresh repo with a remote, so its commits may be published and the rules apply.
fresh() {
  repo="$tmp/$1"
  git init -q -b feat "$repo"
  git -C "$repo" remote add origin https://example.invalid/repo.git
}

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

expect() {
  local want=$1 name=$2 cmd=$3 tool=${4:-Bash} got=0 out
  out=$(input "$tool" "$cmd" "$repo" | "$hook" 2>&1) || got=$?
  if [ "$got" -eq "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

heredoc() { printf 'git commit -m "$(cat <<%sEOF%s\n%s\nEOF\n)"' "'" "'" "$1"; }

fresh b1;  expect 2 "a subject without a type is blocked"     "git commit -m \"add stuff\" -m \"$trailer\""
fresh b2;  expect 2 "an unknown type is blocked"              "git commit -m \"feature: x\" -m \"$trailer\""
fresh b3;  expect 2 "a type without a space is blocked"       "git commit -m \"feat:x\" -m \"$trailer\""
fresh b4;  expect 2 "a subject over 72 characters is blocked" "git commit -m \"$long\" -m \"$trailer\""
fresh b5;  expect 2 "a missing trailer is blocked"            "git commit -m \"feat: x\""
fresh b6;  expect 2 "a heredoc without a trailer is blocked"  "$(heredoc $'feat: x\n\nWhy it is needed.')"
fresh b7;  printf 'add x\n\n%s\n' "$trailer" > "$tmp/msg.txt"
           expect 2 "a bad subject in a -F file is blocked"   "git commit -F $tmp/msg.txt"
fresh b8;  expect 2 "a bad subject in -F - is blocked"        "git commit -F - <<'EOF'"$'\n'"add x"$'\n\n'"$trailer"$'\n'"EOF"
fresh b9;  expect 2 "a bad subject after -am is blocked"      "git commit -am \"fix x\" -m \"$trailer\""
fresh b10; expect 2 "amend with a bad message is blocked"     "git commit --amend -m \"oops\" -m \"$trailer\""
fresh b11; expect 2 "--message= is checked"                   "git commit --message=\"oops\" -m \"$trailer\""
fresh b12; expect 2 "a bad PR title is blocked"               "gh pr create --title \"add x\" --body ok"
fresh b13; expect 2 "a bad squash subject is blocked"         "gh pr merge 3 --squash --subject \"x\""
fresh b14; expect 2 "a long PR title is blocked"              "gh pr edit 3 -t \"$long\""

# Review findings on #19.
fresh r1;  expect 0 "-unormal is not read as -m"              "git commit -unormal -m \"feat: x\" -m \"$trailer\""
fresh r2;  expect 2 "-S<keyid> does not skip the check"       "git commit -SABCDEF12 -m \"oops\" -m \"$trailer\""
fresh r3;  mkdir "$repo/sub"; printf 'bad\n' > "$repo/m.txt"; printf 'feat: x\n\n%s\n' "$trailer" > "$repo/sub/m.txt"
           expect 0 "-F follows git -C"                       "git -C sub commit -F m.txt"
fresh r4;  mkdir "$repo/sub"; printf 'feat: x\n\n%s\n' "$trailer" > "$repo/m.txt"; printf 'bad\n' > "$repo/sub/m.txt"
           expect 2 "-F under git -C reads that folder"       "git -C sub commit -F m.txt"
fresh r5;  expect 0 "a --trailer counts"                      "git commit -m \"feat: x\" --trailer \"$trailer\""
fresh r6;  expect 0 "a --trailer= with = counts"              "git commit -m \"feat: x\" --trailer=\"Co-Authored-By=Claude <noreply@anthropic.com>\""
fresh r7;  printf 'feat: %s\n\n%s\n' "$(printf '\xe2\x80\x94%.0s' {1..30})" "$trailer" > "$tmp/dash.txt"
           expect 0 "a -F subject is counted in characters"   "git commit -F $tmp/dash.txt"
fresh r8;  expect 2 "a single-quoted \$ is still checked"     "git commit -m 'oops \$HOME' -m \"$trailer\""
fresh r9;  expect 0 "a good single-quoted \$ runs"            "git commit -m 'fix: quote \$HOME in paths' -m \"$trailer\""
fresh r10; expect 2 "an escaped \$ is still checked"          "git commit -m \"oops \\\$5\" -m \"$trailer\""

fresh g1;  expect 0 "a good message runs"                     "git commit -m \"feat: add x\" -m \"$trailer\""
fresh g2;  expect 0 "a good heredoc runs"                     "$(heredoc $'fix: handle y\n\nWhy it is needed.\n\n'"$trailer")"
fresh g3;  expect 0 "a scope and ! run"                       "git commit -m \"feat(hooks)!: drop v1\" -m \"$trailer\""
fresh g4;  printf 'docs: explain z\n\n%s\n' "$trailer" > "$tmp/good.txt"
           expect 0 "a good -F file runs"                     "git commit -F $tmp/good.txt"
fresh g5;  expect 0 "a lower-case trailer runs"               "git commit -m \"chore: tidy\" -m \"Co-authored-by: Claude <noreply@anthropic.com>\""
fresh g6;  expect 0 "amend --no-edit runs"                    "git commit --amend --no-edit"
fresh g7;  expect 0 "a fixup commit runs"                     "git commit --fixup HEAD"
fresh g8;  expect 0 "a message only the shell knows runs"     "git commit -m \"\$(cat msg.txt)\""
fresh g9;  expect 0 "a good PR title runs"                    "gh pr create --title \"feat: add x\" --body ok"
fresh g10; expect 0 "a commit grep runs"                      "git log --grep \"add stuff\""
fresh g11; expect 0 "echoing a commit runs"                   "echo \"git commit -m bad\""
fresh g12; expect 0 "other tools are ignored"                 "git commit -m bad" Write
repo="$tmp/g13"; git init -q -b feat "$repo"
           expect 0 "a repo with no remote runs"              "git commit -m init"

# A quote, an apostrophe or a ) in the body of a "$(cat <<'EOF' ...)" message.
fresh q1; expect 2 "a bad heredoc subject with quotes is blocked" "$(heredoc $'add "a b"; y\n\n'"$trailer")"
fresh q2; expect 0 "a good heredoc with quotes runs"              "$(heredoc $'fix: say "hi; there"\n\nIt\'s (now) fine.\n\n'"$trailer")"
fresh q3; expect 2 "a heredoc with an apostrophe and no trailer is blocked" "$(heredoc $'fix: y\n\nIt\'s "a b" (now) fine.')"

# A commit inside bash -c or eval is checked too.
fresh n1; expect 2 "a bad subject inside bash -c is blocked"  "bash -c 'git commit -m \"add stuff\"'"
fresh n2; expect 2 "a bad subject after eval is blocked"      "eval 'git commit -m \"add stuff\"'"
fresh n3; expect 2 "an unreadable program that commits is blocked" 'eval "$GIT commit -m x"'

fresh n4; expect 0 "a pre-commit hook from a variable path runs" "bash -c '\$VENV/bin/pre-commit run'"
fresh n5; expect 2 "an unreadable program that edits a PR is blocked" "bash -c '\"\$GH\" pr edit 3 --title bad'"

fresh x1; expect 2 "a bad subject after xargs is blocked"      "echo x | xargs git commit -m \"add stuff\""
fresh x2; expect 2 "a bad PR title under op run is blocked"    "op run -- gh pr create --title \"add x\" --body ok"

fresh x3; expect 0 "an xargs -I placeholder message runs"     "git log -1 --format=%B main | xargs -0 -I{} git commit -m {}"
fresh x4; expect 0 "an xargs -I placeholder PR title runs"    "echo 'feat: x' | xargs -I{} gh pr create --title {}"

got=0; printf 'not json' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   invalid input runs"; else echo "FAIL invalid input: want exit 0, got $got"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
