#!/usr/bin/env bash
# Tests for hooks/require-lockfile.pl. Each case builds a repo whose main has a manifest and a
# lockfile, makes a feature branch with one change, then feeds the hook the JSON Claude Code
# sends before `gh pr create` and checks the exit code: 2 blocks, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/require-lockfile.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
n=0

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => "Bash", tool_input => {command => $ARGV[0]}, cwd => $ARGV[1]})' "$@"
}
commit() { git -c user.name=t -c user.email=t@example.invalid commit -q -m "$1"; }

# expect code name base change [command] [pattern]: base sets up main, change makes the branch.
expect() {
  local want=$1 name=$2 base=$3 change=$4 cmd=${5:-'gh pr create -t x -b y'} pattern=${6:-} dir got=0 out
  dir="$tmp/r$((++n))"; mkdir -p "$dir"
  ( cd "$dir" && git init -q -b main && eval "$base" && git add -A && commit init &&
    git switch -q -c feat/x && eval "$change" && { git add -A; git diff --cached --quiet || commit change; } ) > /dev/null 2>&1
  out=$(input "$cmd" "$dir" | "$hook" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s' "$out" | grep -F -- "$pattern" > /dev/null; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else echo "ok   $name"; fi
}

npm_base='printf "{\"name\":\"a\",\"scripts\":{\"t\":\"x\"},\"dependencies\":{\"left-pad\":\"1.3.0\"}}\n" > package.json; printf "{}\n" > package-lock.json'
add_dep='printf "{\"name\":\"a\",\"scripts\":{\"t\":\"x\"},\"dependencies\":{\"left-pad\":\"1.3.0\",\"chalk\":\"5.3.0\"}}\n" > package.json'
bump_dep='printf "{\"name\":\"a\",\"scripts\":{\"t\":\"x\"},\"dependencies\":{\"left-pad\":\"1.3.1\"}}\n" > package.json'
dev_dep='printf "{\"name\":\"a\",\"scripts\":{\"t\":\"x\"},\"dependencies\":{\"left-pad\":\"1.3.0\"},\"devDependencies\":{\"vitest\":\"1.0.0\"}}\n" > package.json'
script_only='printf "{\"name\":\"a\",\"scripts\":{\"t\":\"y\"},\"dependencies\":{\"left-pad\":\"1.3.0\"}}\n" > package.json'
lock_too="$add_dep; printf '{\"v\":2}\n' > package-lock.json"

# npm and other JavaScript lockfiles.
expect 2 "a new dependency without the lockfile blocks"    "$npm_base" "$add_dep" '' "package-lock.json"
expect 2 "a version bump without the lockfile blocks"      "$npm_base" "$bump_dep"
expect 2 "a dev dependency without the lockfile blocks"    "$npm_base" "$dev_dep"
expect 0 "a dependency with the lockfile runs"             "$npm_base" "$lock_too"
expect 0 "a scripts-only change runs"                      "$npm_base" "$script_only"
expect 0 "a change elsewhere runs"                         "$npm_base" 'printf "x\n" > README.md'
expect 0 "a repo without a lockfile runs"                  'printf "{\"dependencies\":{}}\n" > package.json' "$add_dep"
expect 2 "pnpm-lock.yaml is required too"                  "${npm_base/package-lock.json/pnpm-lock.yaml}" "$add_dep" '' "pnpm install"
expect 2 "yarn.lock is required too"                       "${npm_base/package-lock.json/yarn.lock}" "$add_dep" '' "yarn install"
expect 2 "a workspace package uses the root lockfile"      "$npm_base; mkdir -p packages/web; printf '{\"dependencies\":{}}\n' > packages/web/package.json" \
                                                           "printf '{\"dependencies\":{\"react\":\"18.0.0\"}}\n' > packages/web/package.json" '' "packages/web/package.json"
expect 2 "a new manifest with dependencies blocks"         'printf "{}\n" > package-lock.json; printf "x\n" > a.txt' "$add_dep"

# Other ecosystems.
cargo_base='printf "[package]\nname = \"a\"\nversion = \"0.1.0\"\n\n[dependencies]\nserde = \"1\"\n" > Cargo.toml; printf "# lock\n" > Cargo.lock'
expect 2 "a Cargo dependency without Cargo.lock blocks"    "$cargo_base" 'printf "[package]\nname = \"a\"\nversion = \"0.1.0\"\n\n[dependencies]\nserde = \"1\"\nrand = \"0.8\"\n" > Cargo.toml' '' "Cargo.lock"
expect 0 "a Cargo version bump of the crate runs"          "$cargo_base" 'printf "[package]\nname = \"a\"\nversion = \"0.2.0\"\n\n[dependencies]\nserde = \"1\"\n" > Cargo.toml'
uv_base='printf "[project]\nname = \"a\"\nversion = \"0.1.0\"\ndependencies = [\n  \"httpx==0.27.0\",\n]\n\n[tool.ruff]\nline-length = 100\n" > pyproject.toml; printf "# lock\n" > uv.lock'
expect 2 "a uv dependency without uv.lock blocks"          "$uv_base" 'printf "[project]\nname = \"a\"\nversion = \"0.1.0\"\ndependencies = [\n  \"httpx==0.27.0\",\n  \"rich==13.7.0\",\n]\n\n[tool.ruff]\nline-length = 100\n" > pyproject.toml' '' "uv lock"
expect 0 "a ruff setting change runs"                      "$uv_base" 'printf "[project]\nname = \"a\"\nversion = \"0.1.0\"\ndependencies = [\n  \"httpx==0.27.0\",\n]\n\n[tool.ruff]\nline-length = 120\n" > pyproject.toml'
poetry_base='printf "[tool.poetry.dependencies]\npython = \"^3.12\"\n" > pyproject.toml; printf "# lock\n" > poetry.lock'
expect 2 "a poetry dependency without poetry.lock blocks"  "$poetry_base" 'printf "[tool.poetry.dependencies]\npython = \"^3.12\"\nrequests = \"^2\"\n" > pyproject.toml' '' "poetry lock"
go_base='printf "module x\n\ngo 1.22\n\nrequire github.com/a/b v1.0.0\n" > go.mod; printf "x\n" > go.sum'
expect 2 "a go module without go.sum blocks"               "$go_base" 'printf "module x\n\ngo 1.22\n\nrequire github.com/a/b v1.1.0\n" > go.mod' '' "go mod tidy"
expect 0 "a go comment change runs"                        "$go_base" 'printf "// x\nmodule x\n\ngo 1.22\n\nrequire github.com/a/b v1.0.0\n" > go.mod'
expect 2 "a gem without Gemfile.lock blocks"               'printf "source \"https://rubygems.org\"\ngem \"rails\"\n" > Gemfile; printf "x\n" > Gemfile.lock' \
                                                           'printf "source \"https://rubygems.org\"\ngem \"rails\"\ngem \"pg\"\n" > Gemfile' '' "bundle install"
expect 2 "composer without composer.lock blocks"           'printf "{\"require\":{\"a/b\":\"1.0\"}}\n" > composer.json; printf "{}\n" > composer.lock' \
                                                           'printf "{\"require\":{\"a/b\":\"1.1\"}}\n" > composer.json' '' "composer update"

# The command and the repo.
expect 0 "other commands are ignored"                      "$npm_base" "$add_dep" 'gh pr list'
expect 0 "a --base that does not exist runs"               "$npm_base" "$add_dep" 'gh pr create --base nope -t x -b y'
expect 2 "an unknown folder blocks"                        "$npm_base" "$add_dep" 'cd "$(mktemp -d)" && gh pr create -t x -b y' "cannot tell which repo"

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
