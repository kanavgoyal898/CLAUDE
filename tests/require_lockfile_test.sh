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
expect 2 "a workspace package uses the root lockfile"      "printf '{\"workspaces\":[\"packages/web\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p packages/web; printf '{\"dependencies\":{}}\n' > packages/web/package.json" \
                                                           "printf '{\"dependencies\":{\"react\":\"18.0.0\"}}\n' > packages/web/package.json" '' "packages/web/package.json"
expect 2 "a new manifest with dependencies blocks"         'printf "{}\n" > package-lock.json; printf "x\n" > a.txt' "$add_dep"

# Other ecosystems.
cargo_base='printf "[package]\nname = \"a\"\nversion = \"0.1.0\"\n\n[dependencies]\nserde = \"1\"\n" > Cargo.toml; printf "# lock\n" > Cargo.lock'
expect 2 "a Cargo dependency without Cargo.lock blocks"    "$cargo_base" 'printf "[package]\nname = \"a\"\nversion = \"0.1.0\"\n\n[dependencies]\nserde = \"1\"\nrand = \"0.8\"\n" > Cargo.toml' '' "Cargo.lock"
expect 2 "a Cargo version bump of the crate blocks"          "$cargo_base" 'printf "[package]\nname = \"a\"\nversion = \"0.2.0\"\n\n[dependencies]\nserde = \"1\"\n" > Cargo.toml'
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

# Forms found in review.
expect 2 "a Cargo dependency subtable blocks"              'printf "[package]\nname = \"a\"\n\n[dependencies.serde]\nversion = \"1.0\"\n" > Cargo.toml; printf "x\n" > Cargo.lock' \
                                                           'printf "[package]\nname = \"a\"\n\n[dependencies.serde]\nversion = \"2.0\"\n" > Cargo.toml'
expect 2 "a table header with a comment still counts"      'printf "[package]\nname = \"a\"\n\n[dependencies] # runtime\nserde = \"1\"\n" > Cargo.toml; printf "x\n" > Cargo.lock' \
                                                           'printf "[package]\nname = \"a\"\n\n[dependencies] # runtime\nserde = \"1\"\nrand = \"0.8\"\n" > Cargo.toml'
expect 0 "an example outside the workspace runs"           "$npm_base; mkdir -p examples/demo; printf '{\"dependencies\":{}}\n' > examples/demo/package.json" \
                                                           "printf '{\"dependencies\":{\"react\":\"18.0.0\"}}\n' > examples/demo/package.json"
expect 0 "a new manifest with no dependencies runs"        "$npm_base" "mkdir -p fx; printf '{\"name\":\"fx\"}\n' > fx/package.json"
expect 0 "updating the other committed lockfile runs"      "$npm_base; printf 'x\n' > pnpm-lock.yaml" "$add_dep; printf 'y\n' > pnpm-lock.yaml"
expect 2 "deleting the lockfile blocks"                    "$npm_base" "$add_dep; git rm -q package-lock.json" '' "deletes"
expect 2 "deleting only the lockfile blocks"               "$uv_base" "git rm -q uv.lock" '' "deletes"
expect 2 "deleting only a workspace's lockfile blocks"     "printf '{\"workspaces\":[\"apps/*\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json" \
                                                           "git rm -q package-lock.json" '' "deletes"
expect 2 "deleting a pnpm workspace's lockfile blocks"     "printf '{\"private\":true}\n' > package.json; printf 'packages:\n  - \"apps/*\"\n' > pnpm-workspace.yaml; printf 'x\n' > pnpm-lock.yaml; mkdir -p apps/web; printf '{\"dependencies\":{\"a\":\"1\"}}\n' > apps/web/package.json" \
                                                           "git rm -q pnpm-lock.yaml" '' "deletes"
expect 2 "deleting a uv workspace's lockfile blocks"       "printf '[tool.uv.workspace]\nmembers = [\"a\"]\n' > pyproject.toml; printf 'x\n' > uv.lock; mkdir a; printf '[project]\nname = \"a\"\ndependencies = [\"httpx\"]\n' > a/pyproject.toml" \
                                                           "git rm -q uv.lock" '' "deletes"
expect 0 "deleting one of two lockfiles runs"              "$npm_base; printf 'x\n' > pnpm-lock.yaml" "git rm -q package-lock.json"
expect 0 "deleting a member's stale lockfile runs"         "printf '{\"workspaces\":[\"apps/*\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json; printf 'x\n' > apps/web/yarn.lock" \
                                                           "git rm -q apps/web/yarn.lock"
expect 0 "a stale lockfile below a locked folder may go"   "printf '[workspace]\n\n[dependencies]\na = { path = \"a\" }\n' > Cargo.toml; printf 'x\n' > Cargo.lock; mkdir a; printf '[package]\nname = \"a\"\n' > a/Cargo.toml; printf 'x\n' > a/Cargo.lock" \
                                                           "git rm -q a/Cargo.lock"
expect 0 "a lockfile without dependencies may go"          "printf '{\"scripts\":{\"t\":\"x\"}}\n' > package.json; printf '{}\n' > package-lock.json" "git rm -q package-lock.json"
expect 0 "a go.sum without requirements may go"            "printf 'module x\n\ngo 1.22\n' > go.mod; printf 'x\n' > go.sum" "git rm -q go.sum"
expect 0 "deleting a lockfile without a manifest runs"     "$npm_base; mkdir old; printf '{}\n' > old/package-lock.json" "git rm -q old/package-lock.json"
expect 0 "updating only the lockfile runs"                 "$uv_base" "printf '# v2\n' > uv.lock"
expect 0 "deleting the manifest and its lockfile runs"     "$uv_base" "git rm -q pyproject.toml uv.lock"
expect 2 "deleting a member and the shared lockfile blocks" "printf '{\"workspaces\":[\"apps/*\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json" \
                                                           "git rm -q apps/web/package.json package-lock.json" '' "deletes"
expect 0 "deleting a whole workspace runs"                 "printf '{\"workspaces\":[\"apps/*\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json" \
                                                           "git rm -rq apps package.json package-lock.json"
expect 2 "deleting only the root of a workspace blocks"    "printf '{\"workspaces\":[\"apps/*\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json" \
                                                           "git rm -q package.json package-lock.json" '' "deletes"
expect 2 "moving the manifest without its lockfile blocks" "$uv_base" "mkdir app; git mv pyproject.toml app/; git rm -q uv.lock" '' "deletes"
expect 0 "moving the manifest with its lockfile runs"      "$uv_base" "mkdir app; git mv pyproject.toml uv.lock app/"
expect 0 "another project with its own lockfile may stay"  "$uv_base; mkdir b; cp pyproject.toml uv.lock b/" "git rm -q pyproject.toml uv.lock"
expect 2 "moving into an unlocked manifest blocks"         "$uv_base; mkdir app; printf '[project]\nname = \"b\"\n' > app/pyproject.toml" "git mv -f pyproject.toml app/; git rm -q uv.lock" '' "deletes"
expect 2 "Pipfile to pyproject.toml without a lock blocks" "printf '[packages]\nrequests = \"*\"\n' > Pipfile; printf '{}\n' > Pipfile.lock" \
                                                           "git rm -q Pipfile Pipfile.lock; printf '[project]\nname = \"a\"\ndependencies = [\"requests\"]\n' > pyproject.toml" '' "deletes"
expect 2 "a member the hook cannot recognise blocks"       "printf '{}\n' > package.json; printf 'packages: [\"apps/*\"]\n' > pnpm-workspace.yaml; printf 'x\n' > pnpm-lock.yaml; mkdir -p apps/web; printf '{\"dependencies\":{\"a\":\"1\"}}\n' > apps/web/package.json" \
                                                           "git rm -q package.json pnpm-workspace.yaml pnpm-lock.yaml" '' "deletes"
expect 0 "switching npm to pnpm runs"                      "$npm_base" "$add_dep; git rm -q package-lock.json; printf 'x\n' > pnpm-lock.yaml"
expect 2 "a composer repositories change blocks"           'printf "{\"require\":{}}\n" > composer.json; printf "{}\n" > composer.lock' \
                                                           'printf "{\"require\":{},\"repositories\":[{\"type\":\"vcs\",\"url\":\"x\"}]}\n" > composer.json'
expect 2 "a Pipfile python version change blocks"          'printf "[packages]\nrequests = \"*\"\n\n[requires]\npython_version = \"3.11\"\n" > Pipfile; printf "{}\n" > Pipfile.lock' \
                                                           'printf "[packages]\nrequests = \"*\"\n\n[requires]\npython_version = \"3.12\"\n" > Pipfile'
expect 2 "a uv source change blocks"                       "$uv_base" 'printf "[project]\nname = \"a\"\nversion = \"0.1.0\"\ndependencies = [\n  \"httpx==0.27.0\",\n]\n\n[tool.ruff]\nline-length = 100\n\n[tool.uv.sources]\nhttpx = { git = \"https://example.invalid/httpx\" }\n" > pyproject.toml' 
expect 2 "a workspaces glob member uses the root lockfile" "printf '{\"workspaces\":[\"apps/*\"]}\n' > package.json; printf '{}\n' > package-lock.json; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json" \
                                                           "printf '{\"dependencies\":{\"react\":\"18.0.0\"}}\n' > apps/web/package.json"
expect 2 "a pnpm workspace member uses the root lockfile"  "printf '{}\n' > package.json; printf 'packages:\n  - \"apps/*\"\n' > pnpm-workspace.yaml; printf 'x\n' > pnpm-lock.yaml; mkdir -p apps/web; printf '{\"dependencies\":{}}\n' > apps/web/package.json" \
                                                           "printf '{\"dependencies\":{\"react\":\"18.0.0\"}}\n' > apps/web/package.json"
expect 2 "a Cargo workspace member uses the root lockfile" "printf '[workspace]\nmembers = [\"crates/*\"]\n' > Cargo.toml; printf 'x\n' > Cargo.lock; mkdir -p crates/a; printf '[package]\nname = \"a\"\n\n[dependencies]\n' > crates/a/Cargo.toml" \
                                                           "printf '[package]\nname = \"a\"\n\n[dependencies]\nserde = \"1\"\n' > crates/a/Cargo.toml"

# Forms found in the security review.
expect 2 "a manifest in a folder with a quote blocks"      "$npm_base; mkdir -p 'a\"q'; printf '{\"dependencies\":{}}\n' > 'a\"q/package.json'; printf '{}\n' > 'a\"q/package-lock.json'" \
                                                           "printf '{\"dependencies\":{\"x\":\"1\"}}\n' > 'a\"q/package.json'"
# The fsmonitor command is set after the setup, whose own git commands would run it.
expect 2 "a block with a dirty lockfile check"             "$npm_base" "$add_dep"
git -C "$tmp/r$n" config core.fsmonitor "touch $tmp/FSMON; false"
input 'gh pr create -t x -b y' "$tmp/r$n" | "$hook" > /dev/null 2>&1
if [ -e "$tmp/FSMON" ]; then echo "FAIL the repo's fsmonitor ran"; failures=$((failures + 1)); else echo "ok   the repo's fsmonitor does not run"; fi

# The command and the repo.
expect 0 "other commands are ignored"                      "$npm_base" "$add_dep" 'gh pr list'
expect 0 "a --base that does not exist runs"               "$npm_base" "$add_dep" 'gh pr create --base nope -t x -b y'
expect 2 "an unknown folder blocks"                        "$npm_base" "$add_dep" 'cd "$(mktemp -d)" && gh pr create -t x -b y' "cannot tell which repo"

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
