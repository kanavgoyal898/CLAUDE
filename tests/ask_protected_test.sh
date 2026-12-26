#!/usr/bin/env bash
# Tests for hooks/ask-protected.pl. Each case feeds the hook the JSON that Claude Code sends
# before an Edit, Write, MultiEdit or NotebookEdit call, then checks whether it asks.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/ask-protected.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
home="$tmp/home"; mkdir -p "$home/.claude" "$tmp/repo/.github/workflows" "$tmp/repo/src"

input() {
  perl -MJSON::PP -e 'my ($tool, $key, $path) = @ARGV; print JSON::PP->new->encode({tool_name => $tool, tool_input => {$key => $path}, cwd => "/"})' "$@"
}

# expect ask|run name path [tool] [key]
expect() {
  local want=$1 name=$2 path=$3 tool=${4:-Edit} key=${5:-file_path} got=0 out saw=run
  out=$(input "$tool" "$key" "$path" | HOME="$home" ASK_PROTECTED_POLICY=${policy:-} "$hook" 2>&1) || got=$?
  printf '%s' "$out" | grep -F '"permissionDecision":"ask"' > /dev/null && saw=ask
  if [ "$got" -eq 0 ] && [ "$saw" = "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want $want, got $saw (exit $got)"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

r="$tmp/repo"
# Secrets.
expect ask ".env asks"                          "$r/.env"
expect ask ".env.production asks"               "$r/.env.production" Write
expect ask ".env.local asks"                    "$r/apps/web/.env.local"
expect ask "a private key asks"                 "$r/certs/server.key"
expect ask "a pem file asks"                    "$r/certs/server.pem"
expect ask "an ssh key asks"                    "$home/.ssh/id_ed25519"
expect ask "ssh config asks"                    "$home/.ssh/config"
expect ask ".npmrc asks"                        "$r/.npmrc"
expect ask ".pypirc asks"                       "$home/.pypirc"
expect ask "aws credentials asks"               "$home/.aws/credentials"
expect ask "a credentials.json asks"            "$r/credentials.json"
expect ask "a kubeconfig asks"                  "$home/.kube/config"
# Claude Code's own guardrails.
expect ask "user settings.json asks"            "$home/.claude/settings.json"
expect ask "project settings.json asks"         "$r/.claude/settings.json"
expect ask "settings.local.json asks"           "$r/.claude/settings.local.json" Write
# Git internals and CI.
expect ask ".git/config asks"                   "$r/.git/config"
expect ask "a git hook asks"                    "$r/.git/hooks/pre-commit" Write
expect ask "a CI workflow asks"                 "$r/.github/workflows/ci.yml"
expect ask "MultiEdit is checked"               "$r/.env" MultiEdit
expect ask "NotebookEdit is checked"            "$r/.env" NotebookEdit notebook_path

# Everyday files.
expect run ".env.example runs"                  "$r/.env.example"
expect run ".env.sample runs"                   "$r/.env.sample"
expect run "a source file runs"                 "$r/src/app.js"
expect run "a test about keys runs"             "$r/tests/key_test.sh"
expect run "a file named settings.json runs"    "$r/src/settings.json"
expect run "a CLAUDE.md runs"                   "$r/CLAUDE.md"
expect run "a skill file runs"                  "$home/.claude/skills/x/SKILL.md"
expect run "a docs page about .env runs"        "$r/docs/env.md"
expect run "dependabot.yml runs"                "$r/.github/dependabot.yml"
expect run "a pem in a name only runs"          "$r/src/pemfile.txt"
expect run "a Read call is ignored"             "$r/.env" Read
expect run "a Bash call is ignored"             "$r/.env" Bash

# A link to a protected file is checked where it points.
ln -s "$home/.claude/settings.json" "$r/src/linked.json"; : > "$home/.claude/settings.json"
expect ask "a symlink to settings.json asks"    "$r/src/linked.json"

# Path forms found in review.
ln -s "$r/.github/workflows" "$r/wf"
expect ask "a new file under a linked folder asks" "$r/wf/new.yml" Write
ln -s "$r/.env" "$r/dangling"
expect ask "a dangling link to .env asks"        "$r/dangling" Write
expect ask "a // in the path asks"               "$r/.github//workflows/x.yml" Write
expect ask "a .. in the path asks"               "$r/src/../.git/info/../config" Write
expect ask "a different case asks"               "$r/.GitHub/workflows/x.yml" Write
expect ask ".Env asks"                           "$r/.Env" Write
expect ask "a hook script asks"                  "$(cd "$(dirname "$hook")" && pwd)/guard-main.pl"
expect ask "a hook policy asks"                  "$(cd "$(dirname "$hook")" && pwd)/ask-protected.policy"
expect ask "the shared hook code asks"           "$(cd "$(dirname "$hook")" && pwd)/lib/AskPolicy.pm"
expect ask "a hook in ~/.claude/hooks asks"      "$home/.claude/hooks/x.sh" Write
out=$(input Write file_path "$(perl -e 'print +(getpwuid $<)[7]')/.ssh/authorized_keys" | env -u HOME "$hook")
if printf '%s' "$out" | grep -F '"ask"' > /dev/null; then echo "ok   with HOME unset, ~/ rules still work"
else echo "FAIL with HOME unset, a ~/.ssh edit ran"; failures=$((failures + 1)); fi
printf '~/\\.secrets/  # mine\n' > "$tmp/tilde"; policy="$tmp/tilde"
expect ask "a custom ~/ rule without ^ asks"     "$home/.secrets/x" Write
unset policy

# Files found in the security review.
expect ask "~/.claude.json asks"                 "$home/.claude.json"
expect ask ".mcp.json asks"                      "$r/.mcp.json"
expect ask ".envrc asks"                         "$r/.envrc"
expect ask "~/.gitconfig asks"                   "$home/.gitconfig"
expect ask "~/.config/git/config asks"           "$home/.config/git/config"
expect ask "~/.git-credentials asks"             "$home/.git-credentials"
expect ask "the gh token file asks"              "$home/.config/gh/hosts.yml"
expect ask "docker config asks"                  "$home/.docker/config.json"
expect ask "a husky hook asks"                   "$r/.husky/pre-commit"
expect ask ".pre-commit-config.yaml asks"        "$r/.pre-commit-config.yaml"
expect ask "a composite action asks"             "$r/.github/actions/setup/action.yml"
expect ask "a submodule git hook asks"           "$r/.git/modules/lib/hooks/post-checkout"
expect ask "terraform.tfvars asks"               "$r/infra/terraform.tfvars"
expect ask "terraform state asks"                "$r/infra/terraform.tfstate"
expect ask ".vault-token asks"                   "$home/.vault-token"
expect ask "a path given with ~ asks"            "~/.ssh/authorized_keys"
jhome="$tmp/jos$(printf '\xc3\xa9')"; mkdir -p "$jhome"
# Claude Code sends UTF-8 JSON, so write it as bytes here rather than through input().
out=$(printf '{"tool_name":"Write","tool_input":{"file_path":"%s/.aws/credentials"},"cwd":"/"}' "$jhome" | HOME="$jhome" "$hook")
if printf '%s' "$out" | grep -F '"ask"' > /dev/null; then echo "ok   a non-ASCII home folder still matches ~/ rules"
else echo "FAIL a non-ASCII home folder: $out"; failures=$((failures + 1)); fi
expect run "a terraform module file runs"        "$r/infra/main.tf"
expect run "a workflow-free .github file runs"   "$r/.github/CODEOWNERS"

# Forms found in the second review.
mkdir -p "$home/.ssh/sub"; ln -s "$home/.ssh/sub" "$r/sshlink"
expect ask "a linked folder then .. asks"        "$r/sshlink/../authorized_keys" Write
expect ask "a deep new path under a link asks"   "$r/wf/a/b/c/d/e/f/g/h/i/j/k/l/m/n/o/p/q/x.yml" Write
expect ask ".git/config.worktree asks"           "$r/.git/config.worktree" Write
expect ask "a worktree config asks"              "$r/.git/worktrees/feat/config" Write
expect ask "an XDG gh token file asks"           "$home/xdg/gh/hosts.yml"
expect ask "an XDG git config asks"              "$home/xdg/git/config"
expect run "a src/gitconfig.md runs"             "$r/src/gitconfig.md"

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

out=$(input Edit file_path "$r/.env" | HOME="$home" "$hook")
if printf '%s' "$out" | grep -F 'ask-protected:' | grep -F 'secret' > /dev/null; then echo "ok   the reason names the hook and the kind"
else echo "FAIL the reason: $out"; failures=$((failures + 1)); fi

policy="$tmp/missing"
expect ask "a missing policy file asks"         "$r/src/app.js"
printf '/schema\\.sql$  # the schema is generated\n' > "$tmp/mine"; policy="$tmp/mine"
expect ask "a custom policy rule asks"          "$r/db/schema.sql"
expect run "a custom policy drops the defaults" "$r/.env"
unset policy

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
