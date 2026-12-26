#!/usr/bin/env bash
# Tests for hooks/block-emoji.pl. Each case sets up a throwaway repo, feeds the hook the JSON
# that Claude Code sends before a Bash tool call, and checks the exit code: 2 blocks, 0 runs.
# Emoji are written as byte escapes, so this file itself holds none.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/block-emoji.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

rocket=$'\xf0\x9f\x9a\x80'
heart=$'\xe2\x9d\xa4\xef\xb8\x8f'
keycap=$'1\xef\xb8\x8f\xe2\x83\xa3'
symbols=$'done \xe2\x9c\x93 -> next \xe2\x86\x92 \xe2\x98\x85'

git_q() { git -c user.name=test -c user.email=test@example.invalid "$@"; }

# A fresh repo with one commit; the case's setup runs inside it.
fresh() {
  repo="$tmp/$1"
  git init -q -b feat "$repo"
  printf 'base\n' > "$repo/base.txt"
  git_q -C "$repo" add base.txt
  git_q -C "$repo" commit -q -m init
}

# Encode the hook input, decoding the command as UTF-8 so emoji stay intact in the JSON.
input() {
  perl -CA -MJSON::PP -e 'print JSON::PP->new->utf8->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

expect() {
  local want=$1 name=$2 cmd=$3 tool=${4:-Bash} got=0 out
  out=$(input "$tool" "$cmd" "$repo" | "$hook" 2>&1) || got=$?
  if [ "$got" -eq "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

fresh m1;  expect 2 "an emoji in -m is blocked"                "git commit -m \"feat: launch $rocket\""
fresh m2;  expect 2 "an emoji in a heredoc message is blocked" "git commit -m \"\$(cat <<'EOF'"$'\n'"feat: x $rocket"$'\n'"EOF"$'\n'")\""
fresh m3;  expect 2 "a heart with its selector is blocked"     "git commit -m \"love $heart\""
fresh m4;  expect 2 "a keycap is blocked"                      "git commit -m \"step $keycap\""
fresh m5;  printf 'fix: x %s\n' "$rocket" > "$tmp/msg.txt"
           expect 2 "an emoji in a -F file is blocked"         "git commit -F $tmp/msg.txt"
fresh s1;  printf 'hi %s\n' "$rocket" > "$repo/a.md"; git -C "$repo" add a.md
           expect 2 "an emoji in a staged file is blocked"     "git commit -m ok"
fresh s1b; printf 'hi %s\n' "$rocket" > "$repo/a.md"; git -C "$repo" add a.md; mkdir -p "$tmp/elsewhere"
           expect 2 "a subshell cd does not skip the file scan"  "(cd $tmp/elsewhere && ls); git commit -m ok"
fresh s1c; expect 2 "a commit in an unknown folder is blocked"  'cd "$(mktemp -d)" && git commit --allow-empty -m ok'
fresh s2;  printf 'hi %s\n' "$rocket" > "$repo/new.md"
           expect 2 "add then commit checks untracked files"   "git add -A && git commit -m ok"
fresh s3;  printf 'base %s\n' "$rocket" > "$repo/base.txt"
           expect 2 "commit -a checks unstaged changes"        "git commit -am ok"
fresh s4;  printf 'x\n' > "$repo/f.txt"; git -C "$repo" add f.txt; printf 'y %s\n' "$rocket" > "$repo/f.txt"
           expect 2 "commit --all checks unstaged changes"     "git commit --all -m ok"
repo="$tmp/s5"; git init -q -b feat "$repo"; printf 'hi %s\n' "$rocket" > "$repo/a.md"; git -C "$repo" add a.md
           expect 2 "the first commit in a repo is checked"    "git commit -m init"
fresh s6;  printf 'hi %s\n' "$rocket" > "$repo/a.md"; git -C "$repo" add a.md
           expect 2 "git -C into the repo is checked"          "cd / && git -C $repo commit -m ok"
fresh g1;  expect 2 "an emoji in a gh pr body is blocked"      "gh pr create --title x --body \"done $rocket\""
fresh g2;  expect 2 "an emoji in a gh issue comment is blocked" "gh issue comment 3 --body \"thanks $rocket\""

# Review findings on #17.
fresh r1;  mkdir "$repo/sub"; printf 'hi %s\n' "$rocket" > "$repo/top.md"
           expect 2 "add from a subfolder checks the whole repo" "cd sub && git add -A && git commit -m ok"
fresh r2;  printf 'hi %s\n' "$rocket" > "$repo/notes.md"
           expect 2 "add of a named file checks it"            "git add notes.md && git commit -m ok"
fresh r3;  printf 'base %s\n' "$rocket" > "$repo/base.txt"
           expect 2 "commit with a pathspec checks it"         "git commit base.txt -m ok"
fresh r4;  printf '++ counter %s\n' "$rocket" > "$repo/a.md"; git -C "$repo" add a.md
           expect 2 "an added line starting with ++ is checked" "git commit -m ok"
fresh r5;  expect 2 "an emoji in gh pr merge is blocked"       "gh pr merge 17 --squash --body \"done $rocket\""
fresh r6;  printf 'done %s\n' "$rocket" > "$tmp/body.md"
           expect 2 "an emoji in a gh --body-file is blocked"  "gh pr create --title x --body-file $tmp/body.md"
fresh r6b; printf 'done %s\n' "$rocket" > "$repo/body.md"
           expect 2 "a relative --body-file is checked"        "gh pr create --title x --body-file body.md"
# gh api and gh release publish text too: the merge skill edits a PR body with gh api.
fresh gh1; expect 2 "an emoji in a gh api -f field is blocked"   "gh api -X PATCH repos/o/r/pulls/1 -f body=\"done $rocket\""
fresh gh2; printf 'done %s\n' "$rocket" > "$repo/body.md"
           expect 2 "an emoji in a gh api -F @file is blocked"   "gh api -X PATCH repos/o/r/pulls/1 -F body=@body.md"
           expect 2 "an emoji in a gh api --field @file is blocked" "gh api repos/o/r/pulls/1 --field=body=@body.md"
           expect 2 "an emoji in a gh api --input file is blocked" "gh api repos/o/r/pulls/1 --input body.md"
           expect 2 "an emoji in gh release notes is blocked"    "gh release create v1 --notes \"x $rocket\""
           expect 2 "an emoji in a release --notes-file is blocked" "gh release create v1 --notes-file body.md"
           expect 2 "an emoji in a release -F file is blocked"   "gh release edit v1 -F body.md"
           expect 2 "an emoji in an attached release -F file is blocked" "gh release create v1 -Fbody.md"
           expect 2 "an emoji in a release -F= file is blocked"  "gh release edit v1 -F=body.md"
           expect 2 "an emoji in an attached pr -F file is blocked" "gh pr create -t x -Fbody.md"
fresh gh3; expect 0 "a plain gh api field runs"                  "gh api -X PATCH repos/o/r/pulls/1 -f body=ok -F draft=false"
           expect 0 "plain gh release notes run"                 "gh release create v1 --notes ok"
           expect 0 "gh release list is not checked"             "gh release list"
fresh r6c; expect 0 "an unknown folder does not block plain gh text" "case a in a) :;; esac; gh pr comment 1 --body ok"
# A body file from $(mktemp) cannot be read, and one the same command writes does not exist yet.
fresh r6g; expect 2 "a --body-file from \$(mktemp) blocks"        "F=\$(mktemp); gh pr create --title x --body-file \$F"
           expect 2 "a commit -F from \$(mktemp) blocks"          "F=\$(mktemp); git commit --allow-empty -F \$F"
fresh r6h; expect 2 "an emoji in a body file the command writes is blocked" "cat > $tmp/new.md <<'EOF'"$'\n'"done $rocket"$'\n'"EOF"$'\n'"gh pr create --title x --body-file $tmp/new.md"
           expect 0 "a clean body file the command writes runs"   "cat > $tmp/new2.md <<'EOF'"$'\n'"done"$'\n'"EOF"$'\n'"gh pr create --title x --body-file $tmp/new2.md"
fresh r6i; printf 'done %s\n' "$rocket" > "$repo/notes.md"
           expect 2 "an emoji in a gist file is blocked"          "gh gist create notes.md"
fresh r7;  expect 2 "an emoji in a -aF file is blocked"        "git commit -aF $tmp/msg.txt"
fresh r8;  mkdir "$repo/sub"; printf 'hi %s\n' "$rocket" > "$repo/top.md"; git -C "$repo" add top.md
           git -C "$repo" config diff.relative true
           expect 2 "diff.relative does not hide files"        "cd sub && git commit -m ok"
repo="$tmp/r9"; git init -q -b feat "$repo"; printf 'clean\n' > "$repo/a.md"; git -C "$repo" add a.md
           printf 'hi %s\n' "$rocket" > "$repo/a.md"
           expect 2 "commit -a before the first commit is checked" "git commit -am init"
fresh r10; printf 'hi %s\n' "$rocket" | iconv -f UTF-8 -t UTF-16 > "$repo/u.txt"; git -C "$repo" add u.txt
           expect 2 "a staged UTF-16 file is checked"          "git commit -m ok"
fresh r11; printf 'hi %s\n' "$rocket" | iconv -f UTF-8 -t UTF-16 > "$repo/u.txt"
           expect 2 "an untracked UTF-16 file is checked"      "git add -A && git commit -m ok"
fresh r12; expect 2 "a top-level heredoc message is checked"   "git commit -F - <<'EOF'"$'\n'"fix: x $rocket"$'\n'"EOF"
fresh r13; expect 2 "a message piped to -F - is checked"       "printf 'x $rocket' | git commit -F -"
fresh r14; expect 0 "an emoji in another command runs"         "echo \"deployed $rocket\"; git commit --allow-empty -m \"fix: x\""
fresh r15; expect 0 "an emoji after a gh command runs"         "gh pr create --title x --body ok && echo \"$rocket\""
fresh r16; printf 'hi %s\n' "$rocket" > "$repo/notes.md"; printf 'clean\n' > "$repo/a.md"
           expect 0 "an untracked file not added runs"         "git add a.md && git commit -m ok"
fresh r17; printf 'hi %s\n' "$rocket" > "$repo/notes.md"
           expect 0 "git rm does not scan untracked files"     "git rm -q base.txt && git commit -m ok"

fresh c1;  printf 'clean\n' > "$repo/a.md"; git -C "$repo" add a.md
           expect 0 "a clean commit runs"                      "git commit -m \"feat: add a\""
fresh c2;  expect 0 "text symbols in the message run"          "git commit --allow-empty -m \"$symbols\""
fresh c3;  printf 'old %s\n' "$rocket" > "$repo/old.md"; git_q -C "$repo" add old.md; git_q -C "$repo" commit -q -m old
           printf 'clean\n' >> "$repo/old.md"; git -C "$repo" add old.md
           expect 0 "an emoji already committed does not block" "git commit -m ok"
fresh c4;  printf 'hi %s\n' "$rocket" > "$repo/scratch.md"; printf 'clean\n' > "$repo/a.md"; git -C "$repo" add a.md
           expect 0 "an untracked file is ignored without add" "git commit -m ok"
fresh c5;  printf '\x89PNG\r\n\x1a\n\0\0\xf0\x9f\x9a\x80' > "$repo/i.png"; git -C "$repo" add i.png
           expect 0 "a binary staged file is skipped"          "git commit -m ok"
fresh c6;  expect 0 "an emoji outside a commit runs"           "echo \"$rocket\""
fresh c7;  expect 0 "gh pr list runs"                          "gh pr list --search \"$rocket\""
fresh c8;  expect 0 "other tools are ignored"                  "git commit -m \"x $rocket\"" Write

got=0; printf 'not json' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   invalid input runs"; else echo "FAIL invalid input: want exit 0, got $got"; failures=$((failures + 1)); fi

# Parser robustness: odd inputs that once fooled the parser, kept as regression cases.
repo="$tmp/r6b"
           expect 2 "a relative --body-file in an unknown folder blocks" "case a in a) :;; esac; gh pr create --title x --body-file body.md"
repo="$tmp/gh2"
           expect 2 "an emoji in a gh api -F= @file is blocked"  "gh api repos/o/r/pulls/1 -F=body=@body.md"
fresh r6d; printf 'done %s\n' "$rocket" > "$repo/body.md"
           expect 2 "a --body-file from an unknown variable blocks" "F=$repo/body.md; (F=x); gh pr create --title x --body-file \$F"
fresh r6e; printf 'fix: x %s\n' "$rocket" > "$repo/msg.txt"
           expect 2 "a commit -F from an unknown variable blocks" "F=$repo/msg.txt; (F=x); git commit --allow-empty -F \$F"
fresh r6f; printf 'done %s\n' "$rocket" > "$repo/body.md"
           expect 2 "a variable that points to an unknown one blocks" "F=$repo/body.md; (F=x); G=\$F; gh pr create --title x --body-file \$G"

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
