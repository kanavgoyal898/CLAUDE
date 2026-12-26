#!/usr/bin/env bash
# Tests for hooks/require-tests.pl. Each case builds a repo with a main branch, makes a feature
# branch with one commit, then feeds the hook the JSON Claude Code sends before `gh pr create`
# and checks the exit code: 2 blocks, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/require-tests.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
n=0

input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => "Bash", tool_input => {command => $ARGV[0]}, cwd => $ARGV[1]})' "$@"
}

# expect code name subject change [command] [pattern]: change makes the branch's one commit.
expect() {
  local want=$1 name=$2 subject=$3 change=$4 cmd=${5:-'gh pr create --fill'} pattern=${6:-} dir got=0 out
  dir="$tmp/r$((++n))"; mkdir -p "$dir"
  ( cd "$dir" && git init -q -b main && mkdir -p src tests docs && printf 'x\n' > src/app.py && printf 'x\n' > tests/test_app.py &&
    git add -A && git -c user.name=t -c user.email=t@example.invalid commit -q -m init &&
    git switch -q -c feat/x && eval "$change" && git add -A &&
    git -c user.name=t -c user.email=t@example.invalid commit -q -m "$subject" ) > /dev/null 2>&1
  out=$(input "$cmd" "$dir" | "$hook" 2>&1) || got=$?
  if [ "$got" -ne "$want" ]; then
    echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  elif [ -n "$pattern" ] && ! printf '%s' "$out" | grep -F -- "$pattern" > /dev/null; then
    echo "FAIL $name: output lacks '$pattern'"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1))
  else echo "ok   $name"; fi
}
code='printf "y\n" >> src/app.py'
code_and_test='printf "y\n" >> src/app.py; printf "y\n" >> tests/test_app.py'

# feat and fix PRs that change code need a test change.
expect 2 "a feat with code and no test blocks"       'feat: add x'  "$code" '' "src/app.py"
expect 2 "a fix with code and no test blocks"        'fix: crash'   "$code"
expect 2 "a feat! breaking change blocks"            'feat!: drop x' "$code"
expect 2 "a scoped fix blocks"                       'fix(api): x'  "$code"
expect 0 "a feat with a test runs"                   'feat: add x'  "$code_and_test"
expect 0 "a new test file counts"                    'feat: add x'  "$code; printf 'z\n' > tests/test_new.py"
expect 0 "a .test.ts file counts"                    'feat: add x'  "printf 'x\n' > src/a.ts; printf 'x\n' > src/a.test.ts"
expect 0 "a _test.go file counts"                    'fix: x'       "printf 'x\n' > main.go; printf 'x\n' > main_test.go"
expect 0 "a spec folder counts"                      'feat: x'      "printf 'x\n' > lib.rb; mkdir -p spec; printf 'x\n' > spec/lib_spec.rb"

# Other PRs run.
expect 0 "a docs-only feat runs"                     'feat: docs'   'printf "y\n" >> docs/guide.md; printf "y\n" >> README.md'
expect 0 "a config-only fix runs"                    'fix: config'  'printf "a: 1\n" > config.yml; printf "{}\n" > settings.json'
expect 0 "a refactor runs"                           'refactor: x'  "$code"
expect 0 "a chore runs"                              'chore: x'     "$code"
expect 0 "a No-Tests trailer runs"                   $'fix: x\n\nNo-Tests: only a log message changes' "$code"
expect 2 "an empty No-Tests trailer blocks"          $'fix: x\n\nNo-Tests:' "$code"

# The title decides when it is given; otherwise the commits do.
expect 2 "a feat title blocks a chore commit"        'chore: x'     "$code" 'gh pr create --title "feat: add x" --body y'
expect 0 "a docs title runs over a feat commit"      'feat: x'      "$code" 'gh pr create -t "docs: x" -b y'
expect 2 "a -t= title is read"                       'chore: x'     "$code" 'gh pr create -t=fix:\ x -b y'

# Forms found in review.
expect 2 "a doc in a specs folder is not a test"     'feat: x'      "$code; mkdir -p docs/specs; printf 'x\n' > docs/specs/design.md"
expect 2 "a fixture in tests is not a test"          'feat: x'      "$code; mkdir -p tests/fixtures; printf '{}\n' > tests/fixtures/a.json"
expect 2 "a body starting with -t is not the title"  'feat: x'      "$code" 'gh pr create --title "feat: x" --body "-t docs"'
expect 2 "an empty title falls back to the commits"  'feat: x'      "$code" 'gh pr create --title "" --body y'
expect 2 "a run-test.sh helper is not a test"        'fix: x'       "$code; mkdir -p scripts; printf 'x\n' > scripts/run-test.sh"

# Forms found in the security review.
expect 2 "gh pr new is checked too"                  'feat: x'      "$code" 'gh pr new --fill'
expect 2 "gh -R repo pr create is checked too"       'feat: x'      "$code" 'gh -R o/r pr create --fill'
expect 2 "No-Tests in a body line is not a trailer"  $'feat: x\n\nNo-Tests: means skip, we used to say\n\nSigned-off-by: t <t@example.invalid>' "$code"
expect 0 "a Perl t/ test counts"                     'feat: x'      "printf 'x\n' > lib.pm; mkdir -p t; printf 'x\n' > t/app.t"
expect 0 "a FooTest.java counts"                     'fix: x'       "printf 'x\n' > Foo.java; printf 'x\n' > FooTest.java"
expect 0 "a Cypress test counts"                     'feat: x'      "printf 'x\n' > src/a.ts; mkdir -p cypress/e2e; printf 'x\n' > cypress/e2e/a.cy.ts"
expect 0 "a C++ unittest counts"                     'fix: x'       "printf 'x\n' > foo.cc; printf 'x\n' > foo_unittest.cc"
expect 2 "a Feat: type in capitals blocks"           'Feat: add x'  "$code"
expect 2 "a title the shell builds uses the commits" 'feat: x'      "$code" 'gh pr create --title "$(git log -1 --format=%s)" --body y'

# The command and the repo.
expect 0 "other commands are ignored"                'feat: x'      "$code" 'gh pr list'
expect 2 "an unknown folder blocks"                  'feat: x'      "$code" 'cd "$(mktemp -d)" && gh pr create --fill' "cannot tell which repo"

got=0; out=$(printf 'not json' | "$hook" 2>&1) || got=$?
if [ "$got" -eq 0 ] && [ -z "$out" ]; then echo "ok   input that is not JSON runs quietly"
else echo "FAIL input that is not JSON: exit $got, output '$out'"; failures=$((failures + 1)); fi

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
