#!/usr/bin/env bash
# Tests for hooks/no-secrets.pl. Each case sets up a throwaway repo, feeds the hook the JSON
# that Claude Code sends before a Bash tool call, and checks the exit code: 2 blocks, 0 runs.
# Fake tokens are built at run time, so this file never holds a whole one that a secret
# scanner or GitHub push protection would flag.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/no-secrets.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

repeat() { local out='' i; for ((i = 0; i < $2; i++)); do out+=$1; done; printf '%s' "$out"; }
aws="AKIA$(repeat Q 16)"
github="ghp_$(repeat a 36)"
anthropic="sk-ant-$(repeat b 32)"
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
fresh t1;  expect 2 "a token in the message is blocked"         "git commit --allow-empty -m \"use $anthropic\""
fresh t2;  expect 2 "a token in a gh pr body is blocked"        "gh pr create --title x --body \"token $github\""

fresh c1;  stage a.md 'clean'
           expect 0 "a clean commit runs"                       "git commit -m \"feat: add a\""
fresh c2;  stage .env.example 'API_KEY=replace-me'
           expect 0 ".env.example runs"                         "git commit -m ok"
fresh c3;  stage id_rsa.pub 'ssh-ed25519 AAAA'
           expect 0 "a public key runs"                         "git commit -m ok"
fresh c4;  stage .env 'X=1'; git_q -C "$repo" commit -q -m old; git -C "$repo" rm -q .env
           expect 0 "deleting a tracked .env runs"              "git commit -m ok"
fresh c5;  stage a.py "fake = '$aws'  # no-secrets: allow"
           expect 0 "a line marked no-secrets: allow runs"      "git commit -m ok"
fresh c6;  stage old.py "k = '$aws'  # no-secrets: allow"; git_q -C "$repo" commit -q -m old
           printf 'clean\n' >> "$repo/base.txt"; git -C "$repo" add base.txt
           expect 0 "an earlier commit does not block"          "git commit -m ok"
fresh c7;  expect 0 "a token outside a commit runs"             "echo $github; git commit --allow-empty -m ok"
fresh c8;  printf '.env\n' > "$repo/.gitignore"; git_q -C "$repo" add .gitignore; git_q -C "$repo" commit -q -m ignore
           printf 'X=1\n' > "$repo/.env"
           expect 0 "an ignored .env with add -A runs"          "git add -A && git commit -m ok"
fresh c9;  expect 0 "other tools are ignored"                   "git commit -m \"$github\"" Write

got=0; printf 'not json' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   invalid input runs"; else echo "FAIL invalid input: want exit 0, got $got"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
