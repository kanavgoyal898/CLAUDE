#!/usr/bin/env bash
# Tests for hooks/block-secrets.pl. Each case sets up a throwaway repo, feeds the hook the JSON
# that Claude Code sends before a Bash tool call, and checks the exit code: 2 blocks, 0 runs.
# Fake tokens are built at run time, so this file never holds a whole one that a secret
# scanner or GitHub push protection would flag.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/block-secrets.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

repeat() { local out='' i; for ((i = 0; i < $2; i++)); do out+=$1; done; printf '%s' "$out"; }
aws="AKIA$(repeat Q 16)"
github="ghp_$(repeat a 36)"
anthropic="sk-ant-$(repeat b 32)"
aws_secret="wJalrXUtnFEMI/K7MDENG/bPxRfi$(repeat Q 12)"
key_header="-----BEGIN RSA PRIVATE"" KEY-----"

git_q() { git -c user.name=test -c user.email=test@example.invalid "$@"; }

# A fresh repo with one commit; the case's setup runs inside it.
fresh() {
  repo="$tmp/$1"
  git init -q -b feat "$repo"
  printf 'base\n' > "$repo/base.txt"
  git_q -C "$repo" add base.txt
  git_q -C "$repo" commit -q -m init
}

input() {
  perl -CA -MJSON::PP -e 'print JSON::PP->new->utf8->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

expect() {
  local want=$1 name=$2 cmd=$3 tool=${4:-Bash} got=0 out
  out=$(input "$tool" "$cmd" "$repo" | "$hook" 2>&1) || got=$?
  if [ "$got" -eq "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

stage() { printf '%s\n' "$2" > "$repo/$1"; git -C "$repo" add "$1"; }

fresh f1;  stage .env 'API_KEY=abc'
           expect 2 "a staged .env file is blocked"             "git commit -m ok"
fresh f2;  : > "$repo/.env"; git -C "$repo" add .env
           expect 2 "an empty .env file is blocked"             "git commit -m ok"
fresh f3;  mkdir "$repo/config"; stage config/.env.local 'X=1'
           expect 2 "a nested .env.local is blocked"            "git commit -m ok"
fresh f4;  stage id_rsa 'key'
           expect 2 "an ssh private key file is blocked"        "git commit -m ok"
fresh f5;  stage server.pem 'cert'
           expect 2 "a .pem file is blocked"                    "git commit -m ok"
fresh f6;  printf 'X=1\n' > "$repo/.env"
           expect 2 "add then commit checks untracked files"    "git add -A && git commit -m ok"
fresh f7;  printf '.env\n' > "$repo/.gitignore"; git_q -C "$repo" add .gitignore; git_q -C "$repo" commit -q -m ignore
           printf 'X=1\n' > "$repo/.env"
           expect 2 "a forced add of an ignored .env is blocked" "git add -f .env && git commit -m ok"
fresh l1;  stage a.txt "$key_header"
           expect 2 "a private key block is blocked"            "git commit -m ok"
fresh l2;  stage a.py "aws_key = '$aws'"
           expect 2 "an AWS access key is blocked"              "git commit -m ok"
fresh l3;  stage a.sh "export GH_TOKEN=$github"
           expect 2 "a GitHub token is blocked"                 "git commit -m ok"
fresh l4;  printf 'base %s\n' "$anthropic" > "$repo/base.txt"
           expect 2 "commit -a checks unstaged changes"         "git commit -am ok"
fresh l5;  printf 'k=%s\n' "$github" > "$repo/new.txt"
           expect 2 "a token in an untracked file is blocked"   "git add new.txt && git commit -m ok"
# An AWS secret access key has no prefix, so it counts only next to its name, as AWS writes it.
fresh w1;  stage config.ini "aws_secret_access_key = $aws_secret"
           expect 2 "an AWS secret key in a credentials file is blocked" "git commit -m ok"
fresh w2;  stage setup.sh "export AWS_SECRET_ACCESS_KEY=$aws_secret"
           expect 2 "an AWS secret key in an export is blocked"          "git commit -m ok"
fresh w3;  stage creds.json "  \"SecretAccessKey\": \"$aws_secret\","
           expect 2 "an AWS secret key in JSON is blocked"               "git commit -m ok"
fresh w6;  stage deploy.yml "          aws-secret-access-key: $aws_secret"
           expect 2 "an AWS secret key as a workflow input is blocked"   "git commit -m ok"
fresh w7;  stage setup.sh "aws configure set aws_secret_access_key $aws_secret"
           expect 2 "an AWS secret key in aws configure set is blocked"  "git commit -m ok"
fresh w8;  stage vars.yml "aws_secret_key: \"$aws_secret\""
           expect 2 "an AWS secret key under aws_secret_key is blocked"  "git commit -m ok"
fresh w9;  stage config.rb "  :secret_access_key => '$aws_secret',"
           expect 2 "an AWS secret key in a Ruby hash is blocked"        "git commit -m ok"
fresh w10; stage setup.py "os.environ[\"AWS_SECRET_ACCESS_KEY\"] = \"$aws_secret\""
           expect 2 "an AWS secret key set through os.environ is blocked" "git commit -m ok"
fresh w4;  stage notes.md "commit $(repeat a 40) fixed it"
           expect 0 "a 40-character hash on its own runs"                "git commit -m ok"
fresh w5;  stage setup.sh 'export AWS_SECRET_ACCESS_KEY="$AWS_SECRET"'
           expect 0 "an AWS secret key read from a variable runs"        "git commit -m ok"
fresh t1;  expect 2 "a token in the message is blocked"         "git commit --allow-empty -m \"use $anthropic\""
fresh t2;  expect 2 "a token in a gh pr body is blocked"        "gh pr create --title x --body \"token $github\""

# Review findings on #18.
fresh r1;  mkdir "$repo/donn"$'\xc3\xa9'"es"; printf 'X=1\n' > "$repo/donn"$'\xc3\xa9'"es/.env"; git -C "$repo" add .
           expect 2 "a .env under a non-ASCII folder is blocked" "git commit -m ok"
fresh r2;  printf '.env\n' > "$repo/.gitignore"; git_q -C "$repo" add .gitignore; git_q -C "$repo" commit -q -m ignore
           printf 'X=1\n' > "$repo/.env"
           expect 2 "add -f -A of an ignored .env is blocked"   "git add -f -A && git commit -m ok"
fresh r3;  stage Server.PEM 'cert'
           expect 2 "an upper-case .PEM is blocked"             "git commit -m ok"
fresh r4;  stage prod.env.local 'Y=1'
           expect 2 "prod.env.local is blocked"                 "git commit -m ok"
fresh r5;  stage a.py "k = '$aws'  # block-secrets: allow"
           expect 2 "the marker outside a test file is ignored" "git commit -m ok"
fresh r6;  expect 2 "the marker in a message is ignored"       "git commit --allow-empty -m \"$github block-secrets: allow\""
fresh r7;  stage .envrc 'export DB_PASSWORD=x'
           expect 2 "a direnv .envrc is blocked"                "git commit -m ok"
fresh r8;  stage id_ed25519_work 'key'
           expect 2 "a suffixed ssh key is blocked"             "git commit -m ok"
fresh r9;  stage server.ppk 'key'
           expect 2 "a PuTTY key is blocked"                    "git commit -m ok"
fresh r10; stage id_ed25519_work.pub 'ssh-ed25519 AAAA'
           expect 0 "a suffixed public key runs"                "git commit -m ok"
fresh r11; stage env.py 'import os'
           expect 0 "a file named env.py runs"                  "git commit -m ok"

fresh c1;  stage a.md 'clean'
           expect 0 "a clean commit runs"                       "git commit -m \"feat: add a\""
fresh c2;  stage .env.example 'API_KEY=replace-me'
           expect 0 ".env.example runs"                         "git commit -m ok"
fresh c3;  stage id_rsa.pub 'ssh-ed25519 AAAA'
           expect 0 "a public key runs"                         "git commit -m ok"
fresh c4;  stage .env 'X=1'; git_q -C "$repo" commit -q -m old; git -C "$repo" rm -q .env
           expect 0 "deleting a tracked .env runs"              "git commit -m ok"
fresh b1;  expect 2 "a token in a body file the command writes is blocked" "cat > $tmp/new.md <<'EOF'"$'\n'"token $github"$'\n'"EOF"$'\n'"gh pr create --title x --body-file $tmp/new.md"
fresh b2;  printf 'old clean body\n' > "$tmp/old.md"
           expect 2 "a token in a heredoc that rewrites an old body file is blocked" "cat > $tmp/old.md <<'EOF'"$'\n'"token $github"$'\n'"EOF"$'\n'"gh pr create --title x --body-file $tmp/old.md"
           expect 0 "an old clean body file with no heredoc runs" "gh pr create --title x --body-file $tmp/old.md"
fresh b3;  expect 2 "a body file another tool writes is blocked" "cp $repo/base.txt $tmp/copied.md && gh pr create --title x --body-file $tmp/copied.md"
fresh c5;  mkdir "$repo/tests"; stage tests/fake.py "fake = '$aws'  # block-secrets: allow"
           expect 0 "a marked line in a test file runs"      "git commit -m ok"
fresh c5b; mkdir "$repo/tests"; stage tests/old.py "fake = '$aws'  # no-secrets: allow"
           expect 0 "the marker's old name still works"       "git commit -m ok"
fresh c6;  stage old.py "k = '$aws'  # block-secrets: allow"; git_q -C "$repo" commit -q -m old
           printf 'clean\n' >> "$repo/base.txt"; git -C "$repo" add base.txt
           expect 0 "an earlier commit does not block"          "git commit -m ok"
fresh c7;  expect 0 "a token outside a commit runs"             "echo $github; git commit --allow-empty -m ok"
fresh c8;  printf '.env\n' > "$repo/.gitignore"; git_q -C "$repo" add .gitignore; git_q -C "$repo" commit -q -m ignore
           printf 'X=1\n' > "$repo/.env"
           expect 0 "an ignored .env with add -A runs"          "git add -A && git commit -m ok"
fresh s1;  stage .env 'API_KEY=abc'
           expect 2 "a cd inside ( ) does not skip the scan"    "(cd $tmp && ls); git commit -m ok"
fresh s3;  printf 'base\n' > "$repo/config.py"; git_q -C "$repo" add config.py; git_q -C "$repo" commit -q -m cfg
           printf 'k = "%s"\n' "$github" >> "$repo/config.py"; mkdir -p "$tmp/elsewhere"
           expect 2 "a subshell folder does not skip a git add scan" "(cd $tmp/elsewhere && ls); git add config.py && git commit -m ok"
fresh s4;  printf 'k = "%s"\n' "$github" > "$repo/new.py"
           expect 2 "a subshell folder does not skip a new file scan" "(cd $tmp/elsewhere && ls); git add new.py && git commit -m ok"
fresh s6;  expect 2 "a commit in an unknown folder is blocked"  'cd "$(mktemp -d)" && git commit --allow-empty -m ok'
fresh gh1; expect 2 "a token in a gh api field is blocked"      "gh api -X PATCH repos/o/r/pulls/1 -f body=\"key $github\""
fresh gh2; printf 'notes %s\n' "$github" > "$repo/notes.md"
           expect 2 "a token in a release notes file is blocked" "gh release create v1 --notes-file notes.md"
# Files that gh release and gh gist publish: assets get the file-name check, gists their text too.
fresh p1;  mkdir -p "$repo/dist"; printf 'bin\n' > "$repo/dist/app.tar.gz"; printf 'k\n' > "$repo/dist/server.pem"; printf 'X=1\n' > "$repo/.env"
           expect 2 "a .env release asset is blocked"            "gh release upload v1 $repo/.env"
           expect 2 "a key file among release assets is blocked" "gh release create v1 dist/app.tar.gz 'dist/server.pem#cert' --notes ok"
           expect 2 "a key file in a release asset glob is blocked" "gh release upload v1 --clobber dist/*"
           expect 0 "a plain release asset runs"                 "gh release create v1 dist/app.tar.gz --title v1 --notes ok"
fresh p2;  printf 'token %s\n' "$github" > "$repo/notes.txt"; printf 'plain notes\n' > "$repo/clean.md"; printf '{}\n' > "$repo/credentials.json"
           expect 2 "a token in a gist file is blocked"          "gh gist create notes.txt --desc notes"
           expect 2 "a secret file as a gist is blocked"         "gh gist create --public credentials.json"
           expect 0 "a clean gist runs"                          "gh gist create -d 'my notes' clean.md"
           expect 2 "a gist file only the shell knows is blocked" "F=\$(mktemp); gh gist create \$F"
# Review findings on #51.
fresh p3;  expect 2 "a token in a gist the command writes is blocked" "cat > $tmp/snip.md <<'EOF'"$'\n'"key = $anthropic"$'\n'"EOF"$'\n'"gh gist create $tmp/snip.md"
           expect 2 "a gist file another tool writes is blocked"     "cp $repo/base.txt $tmp/copy.txt && gh gist create $tmp/copy.txt"
           expect 2 "a .env asset the command copies is blocked"     "cp $repo/base.txt $tmp/prod.env && gh release upload v1 $tmp/prod.env"
           expect 2 "a token piped into a gist is blocked"           "echo $github | gh gist create -"
           expect 2 "a token piped into a gist with no file is blocked" "echo $github | gh gist create"
fresh p4;  mkdir -p "$repo/tests" "$repo/d"; printf 'k = %s  # block-secrets: allow\n' "$github" > "$repo/tests/k.txt"; printf 'k\n' > "$repo/d/a.pem"
           expect 2 "the allow marker does not count in a gist"      "gh gist create tests/k.txt"
           expect 2 "a secret file added to a gist is blocked"       "gh gist edit abc123 --add d/a.pem"
fresh p6;  printf 'k = %s\n' "$github" > "$repo/notes.txt"; printf 'X=1\n' > "$repo/prod.env"; mkdir -p "$repo/d"; printf 'k\n' > "$repo/d/a.pem"
           expect 2 "a local file that replaces a gist file is checked" "gh gist edit abc123 notes.txt"
           expect 2 "an asset named through a variable is checked"     "F=prod.env; gh release upload v1 \$F"
           expect 2 "an asset glob through a variable is checked"      "D=d; gh release upload v1 \$D/*"
           expect 2 "a file piped into a gist is blocked"              "cat notes.txt | gh gist create"
           expect 2 "a token in a text release asset is blocked"       "gh release upload v1 notes.txt"
# A body read from stdin: a < redirect, or files cat pipes in, as the merge skill sends a PR body.
fresh i1;  printf '{"body": "token %s"}\n' "$github" > "$repo/body.json"; printf 'token %s\n' "$github" > "$repo/body.md"
           printf '{"body": "clean"}\n' > "$repo/clean.json"; printf 'clean body\n' > "$repo/clean.md"
           expect 2 "a token in a gh api --input redirect is blocked"  "gh api -X PATCH repos/o/r/pulls/1 --input - < body.json"
           expect 0 "a clean gh api --input redirect runs"             "gh api -X PATCH repos/o/r/pulls/1 --input - < clean.json"
           expect 2 "a token in a --body-file redirect is blocked"     "gh pr create --title x --body-file - <body.md"
           expect 2 "a token in a body cat pipes in is blocked"        "cat body.md | gh pr create --title x --body-file -"
           expect 0 "a clean body cat pipes in runs"                   "cat clean.md | gh pr create --title x --body-file -"
           expect 0 "a clean body printf pipes in runs"                "printf 'clean\n' | gh pr comment 1 --body-file -"
           expect 2 "a body a script pipes in is blocked"              "./make-body.sh | gh pr create --title x --body-file -"
           expect 2 "a body a script pipes into bash -c is blocked"    "./make-body.sh | bash -c \"gh pr create --title x --body-file -\""
           expect 2 "a body a script pipes into doppler run is blocked" "./make-body.sh | doppler run -- gh pr create --title x --body-file -"
           expect 2 "a token in a body piped through op run is blocked" "cat body.md | op run -- gh pr create --title x --body-file -"
           expect 2 "a token in a file sent to op run is blocked"    "op run -- gh pr create --title x --body-file - < body.md"
           expect 2 "a token in a commit message redirect is blocked"  "git commit --allow-empty -F - < body.md"
           expect 2 "a token in a gist redirect is blocked"            "gh gist create - < body.md"
           expect 0 "a clean gist redirect runs"                       "gh gist create - < clean.md"
           expect 2 "a body a script pipes to /dev/stdin is blocked"   "./make-body.sh | gh pr create --title x --body-file /dev/stdin"
           expect 0 "a clean body cat pipes to /dev/stdin runs"        "cat clean.md | gh pr create --title x --body-file /dev/stdin"
           expect 2 "a body piped into a subshell is checked"          "cat body.md | (cd $repo && gh pr create --title x --body-file -)"
fresh c9;  expect 0 "other tools are ignored"                   "git commit -m \"$github\"" Write

got=0; printf 'not json' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   invalid input runs"; else echo "FAIL invalid input: want exit 0, got $got"; failures=$((failures + 1)); fi

# Parser robustness: odd inputs that once fooled the parser, kept as regression cases.
fresh s2;  stage .env 'API_KEY=abc'; git -C "$repo" switch -q -c side
           expect 2 "a case after { does not skip the scan"     "cd $tmp; (cd $repo && { case a in a) :;; esac; } && git commit -m ok)"
fresh s5;  stage .env 'API_KEY=abc'
           expect 2 "a variable changed in a subshell blocks"   "( d=$repo; ts=\$(date +%s); cd \$d && git commit -m ok )"
repo="$tmp/p4"
           expect 2 "a key file in a brace list is blocked"          "gh release upload v1 d/{a.pem,b}"
           expect 2 "a ** glob blocks"                               "gh release upload v1 d/**/*.pem"
fresh 'p5[2]'; printf 'X=1\n' > "$repo/.env"
           expect 2 "a folder name with [ is not read as a glob"     "gh release upload v1 .env"
# Review findings on #52.
repo="$tmp/i1"
           expect 0 "a quoted < in a title is not a redirect"         "cat clean.md | gh pr create --title '<b>bold</b> fix' --body-file -"
           expect 2 "an echo of a command's output piped in is blocked" "echo \"\$(./make-body.sh)\" | gh pr comment 1 --body-file -"
           expect 2 "a cat that also reads a pipe is checked"          "./make-body.sh | cat - clean.md | gh pr create --title x --body-file -"
           expect 2 "a token in a <> redirect is blocked"              "gh pr create --title x --body-file - 0<> body.md"
           expect 2 "a here-string of a command's output is blocked"   "gh pr create --title x --body-file - <<<\"\$(./make-body.sh)\""

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
