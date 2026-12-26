#!/usr/bin/env bash
# Tests for hooks/guard-main.pl. Each case feeds the hook the JSON that Claude Code sends
# before a Bash tool call, then checks the exit code: 2 blocks the command, 0 lets it run.
set -uo pipefail
hook="$(cd "$(dirname "$0")/.." && pwd)/hooks/guard-main.pl"
failures=0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Repos on main, on master, on a feature branch, and with a detached HEAD.
make_repo() {
  git init -q -b "$2" "$tmp/$1"
  git -C "$tmp/$1" -c user.name=test -c user.email=test@example.invalid commit -q --allow-empty -m init
}
make_repo on-main main
make_repo on-master master
make_repo on-feature main && git -C "$tmp/on-feature" switch -q -c feat/x
make_repo detached main && git -C "$tmp/detached" switch -q --detach
make_repo on-tracks main && git -C "$tmp/on-tracks" switch -q -c feat/t && git -C "$tmp/on-tracks" config branch.feat/t.remote . && git -C "$tmp/on-tracks" config branch.feat/t.merge refs/heads/main && git -C "$tmp/on-tracks" config push.default upstream
mkdir "$tmp/not-a-repo"

# Encode the hook input with Perl, so quotes and newlines in commands stay valid JSON.
input() {
  perl -MJSON::PP -e 'print JSON::PP->new->encode({tool_name => $ARGV[0], tool_input => {command => $ARGV[1]}, cwd => $ARGV[2]})' "$@"
}

expect() {
  local want=$1 name=$2 cwd=$3 cmd=$4 tool=${5:-Bash} got=0 out
  out=$(input "$tool" "$cmd" "$tmp/$cwd" | "$hook" 2>&1) || got=$?
  if [ "$got" -eq "$want" ]; then echo "ok   $name"
  else echo "FAIL $name: want exit $want, got $got"; echo "$out" | sed 's/^/  /'; failures=$((failures + 1)); fi
}

expect 2 "commit on main is blocked"                 on-main    'git commit -m x'
expect 2 "amend on main is blocked"                  on-main    'git commit --amend --no-edit'
expect 2 "commit on master is blocked"               on-master  'git commit -m x'
expect 2 "commit with a global -c option is blocked" on-main    'git -c user.name=x commit -m x'
expect 2 "sudo -u with a value before commit is blocked" on-main 'sudo -u root git commit -m x'
expect 2 "timeout before commit is blocked"         on-main    'timeout 60 git commit -m x'
expect 2 "bare push on main is blocked"              on-main    'git push'
expect 2 "push to the remote on main is blocked"     on-main    'git push origin'
expect 2 "push HEAD on main is blocked"              on-main    'git push origin HEAD'
expect 2 "push main from a branch is blocked"        on-feature 'git push origin main'
expect 2 "push HEAD:main is blocked"                 on-feature 'git push origin HEAD:main'
expect 2 "push to refs/heads/main is blocked"        on-feature 'git push origin feat/x:refs/heads/main'
expect 2 "force push to +main is blocked"            on-feature 'git push origin +feat/x:main'
expect 2 "push --mirror is blocked"                  on-feature 'git push --mirror origin'
expect 2 "git -C into a repo on main is blocked"     not-a-repo "git -C $tmp/on-main commit -m x"
expect 2 "cd into a repo on main is blocked"         not-a-repo "cd $tmp/on-main && git commit -m x"
expect 2 "a later part of a chain is checked"        on-main    'git add -A && git commit -m x'
expect 2 "an env prefix does not hide git"           on-main    'GIT_EDITOR=true git commit'
# Review findings on #15: quoting, wrappers, @, push targets, cd -, git options, variables.
expect 2 "a multi-line commit message is blocked"      on-main    $'git commit -m "feat: x\n\nbody"'
expect 2 "a heredoc commit message is blocked"         on-main    $'git commit -m "$(cat <<\'EOF\'\nfeat: x\nEOF\n)"'
expect 2 "a top-level heredoc message is blocked"      on-main    $'git commit -F - <<\'EOF\'\nfix: don\'t; break\nEOF'
expect 2 "a ; in the message is blocked"               on-main    'git commit -m "fix: a; b"'
expect 2 "&& and | in the message are blocked"         on-main    'git commit -m "a && b | c"'
expect 2 "a subshell is blocked"                       on-main    '(git commit -m x)'
expect 2 "a brace group is blocked"                    on-main    '{ git commit -m x; }'
expect 2 "exec git is blocked"                         on-main    'exec git commit -m x'
expect 2 "command git is blocked"                      on-main    'command git commit -m x'
expect 2 "env git is blocked"                          on-main    'env GIT_EDITOR=true git commit'
expect 2 "a full path to git is blocked"               on-main    '/usr/bin/git commit -m x'
expect 2 "push @ on main is blocked"                   on-main    'git push origin @'
expect 2 "push to an upstream of main is blocked"      on-tracks  'git push'
expect 2 "cd - back into a repo on main is blocked"    on-main    'cd /tmp && cd - && git commit -m x'
expect 2 "git -C<path> into main is blocked"           not-a-repo "git -C$tmp/on-main commit -m x"
expect 2 "--git-dir into main is blocked"              on-feature "git --git-dir=$tmp/on-main/.git commit -m x"
expect 2 "--git-dir with a space is blocked"           on-feature "git --git-dir $tmp/on-main/.git commit -m x"
expect 2 "--config-env does not hide the command"      not-a-repo "git --config-env foo.bar=X -C $tmp/on-main commit -m x"
expect 2 "a variable set earlier is followed"          not-a-repo "R=$tmp/on-main; cd \"\$R\" && git commit -m x"
expect 2 "an unknown repo path is blocked"             not-a-repo 'cd "$(mktemp -d)" && git commit -m x'
# Review finding: a cd or an assignment inside ( ) or $( ) ends with the subshell.
expect 2 "a cd inside ( ) does not leak out"            on-main    "(cd $tmp/not-a-repo && ls); git commit -m x"
expect 2 "a cd into a branch inside ( ) does not leak"  on-main    "(cd $tmp/on-feature); git commit -m x"
expect 2 'a cd inside $( ) does not leak out'           on-main    "echo \$(cd $tmp/on-feature); git commit -m x"
expect 2 "a variable set inside ( ) does not leak out"  on-main    "(R=$tmp/on-feature); cd \"\$R\" && git commit -m x"
expect 2 "a case pattern ) does not end a subshell"     on-feature "(cd $tmp/on-main && case x in x) true;; esac; git commit -m x)"
expect 2 "a case pattern ) keeps the cd before it"      on-feature "cd $tmp/on-main && case x in x) git commit -m x;; esac"
expect 0 "a cd inside ( ) applies inside it"            on-main    "(cd $tmp/on-feature && git commit -m x)"
expect 0 "a cd after ( ) still applies"                 on-main    "(ls); cd $tmp/on-feature && git commit -m x"
# Fail closed: a ) never moves the folder; if a subshell changed it, the folder is unknown.
expect 2 "a commit after a subshell cd is blocked"      on-feature "(cd $tmp/not-a-repo && ls); git commit -m x"
expect 2 "a ) with no ( makes the folder unknown"       on-feature "ls); git commit -m x"
expect 0 "a subshell that changes nothing runs"         on-feature "(ls); git commit -m x"
expect 0 "an absolute cd after a subshell cd runs"      on-main    "(cd $tmp/not-a-repo); cd $tmp/on-feature && git commit -m x"
expect 0 "git -C an absolute path after a subshell runs" on-main   "(cd $tmp/not-a-repo); git -C $tmp/on-feature commit -m x"
expect 2 "an absolute cd into main after a subshell is blocked" on-feature "(cd $tmp/not-a-repo); cd $tmp/on-main && git commit -m x"
# Each part of a pipeline and each & job runs in a subshell, so a cd there does not carry over.
expect 2 "a cd in the first part of a pipeline does not leak"  on-main    "cd $tmp/on-feature | true; git commit -m x"
expect 2 "a cd in the last part of a pipeline does not leak"   on-main    "true | cd $tmp/on-feature; git commit -m x"
expect 2 "a cd in a |& pipeline does not leak"                 on-main    "cd $tmp/on-feature |& true; git commit -m x"
expect 2 "a cd in a pipeline does not reach its next part"     on-main    "cd $tmp/on-feature | git commit -m x"
expect 2 "a cd in an & job does not leak"                      on-main    "cd $tmp/on-feature & git commit -m x"
expect 2 "a cd earlier in an & list does not leak"             on-main    "cd $tmp/on-feature && ls & git commit -m x"
expect 2 "a variable set in a pipeline does not leak"          on-main    "R=$tmp/on-feature | true; cd \$R; git commit -m x"
expect 0 "a cd before && still applies"                        on-main    "cd $tmp/on-feature && git commit -m x | cat"
expect 0 "a pipeline without a cd changes nothing"             on-feature "ls | wc -l; git commit -m x"
expect 0 "a background job without a cd changes nothing"       on-feature "sleep 0 & git commit -m x"
expect 0 "|| is not a pipeline"                                on-main    "cd $tmp/on-feature || exit 1; git commit -m x"
expect 0 ">&2 is a redirect, not a job"                        on-main    "cd $tmp/on-feature && echo hi >&2; git commit -m x"
expect 0 "2>&1 is a redirect, not a job"                       on-main    "cd $tmp/on-feature 2>&1; git commit -m x"
expect 0 ">| is a redirect, not a pipe"                        on-main    "cd $tmp/on-feature >|/dev/null; git commit -m x"
expect 0 "&> is a redirect, not a job"                         on-main    "cd $tmp/on-feature &>/dev/null; git commit -m x"
expect 0 "a cd in a { } group still applies"               on-main    "{ cd $tmp/on-feature; }; git commit -m x"
expect 0 "a cd in an if still applies"                     on-main    "if true; then cd $tmp/on-feature; fi; git commit -m x"
expect 0 "a # inside a word is not a comment"            on-main    "echo a#b; cd $tmp/on-feature && git commit -m x"
expect 0 "a multi-line message on a branch runs"       on-feature $'git commit -m "feat: x\n\nbody; more"'
expect 0 "a variable to a feature repo runs"           not-a-repo "R=$tmp/on-feature; cd \"\$R\" && git commit -m x"
expect 0 "an unknown path without git runs"            not-a-repo 'cd "$(mktemp -d)" && ls'
expect 0 "commit on a feature branch runs"           on-feature 'git commit -m x'
expect 0 "push a feature branch runs"                on-feature 'git push -u origin feat/x'
expect 0 "push a branch named like main runs"        on-feature 'git push origin main-docs'
expect 0 "status on main runs"                       on-main    'git status'
expect 0 "a commit grep on main runs"                on-main    'git log --grep commit'
expect 0 "echoing git commit on main runs"           on-main    'echo "git commit"'
expect 0 "gh pr merge on main runs"                  on-main    'gh pr merge 5 --squash'
expect 0 "cd into a feature repo runs"               on-main    "cd $tmp/on-feature && git commit -m x"
expect 0 "commit on a detached HEAD runs"            detached   'git commit -m x'
expect 0 "commit outside a repo runs"                not-a-repo 'git commit -m x'
expect 0 "other tools are ignored"                   on-main    'git commit -m x' Write

# A quote inside "$( )" starts a new quoting context: the heredoc body is one message.
expect 0 "a quoted push inside a heredoc message runs" on-feature $'git commit -m "$(cat <<\'EOF\'\nfix: say "hi; git push origin main; ok"\nEOF\n)"'
expect 2 "a push after a heredoc message is checked"   on-feature $'git commit -m "$(cat <<\'EOF\'\nfix: say "hi" ok\nEOF\n)" && git push origin main'

# The command inside sh -c, eval and a quoted $( ) is checked too.
expect 2 "bash -c commit on main is blocked"             on-main    "bash -c 'git commit -m x'"
expect 2 "sh -lc commit on main is blocked"              on-main    'sh -lc "git commit -m x"'
expect 2 "timeout bash -c commit on main is blocked"     on-main    "timeout 60 bash -c 'git commit -m x'"
expect 2 "eval with words commits on main is blocked"    on-main    'eval git commit -m x'
expect 2 "eval with a string commits on main is blocked" on-main    'eval "git commit -m x"'
expect 2 "command -p git commit is blocked"              on-main    'command -p git commit -m x'
expect 2 "a commit inside a quoted \$( ) is blocked"      on-main    'echo "$(git commit -m x)"'
expect 2 "a push inside an assigned \$( ) is blocked"     on-feature 'x="$(git push origin main)"'
expect 2 "cd inside bash -c is followed"                 not-a-repo "bash -c 'cd $tmp/on-main && git commit -m x'"
expect 2 "an unreadable program that commits is blocked" on-main    'eval "$GIT commit -m x"'
expect 0 "bash -c commit on a feature branch runs"       on-feature "bash -c 'git commit -m x'"
expect 0 "bash -c with other work runs on main"          on-main    "timeout 60 bash -c 'echo hi'"
expect 0 "find -exec sh -c runs on main"                 on-main    "find . -name x -exec sh -c 'echo {}' \;"
expect 0 "eval of pyenv init runs on main"               on-main    'eval "$(pyenv init -)"'
expect 0 "eval of ssh-agent runs on main"                on-main    'eval "$(ssh-agent)"'
expect 0 "an unreadable program that does not commit runs" on-main  'eval "$TOOL status"'

# Review findings on the nested-shell change.
expect 0 "a pre-commit run from a variable path runs"    on-main    "bash -c '\$HOME/.local/bin/pre-commit run --all-files'"
expect 2 "an unreadable program that pushes is blocked"  on-main    'eval "$GIT push origin main"'
expect 2 "a cd inside eval carries to the next command"  not-a-repo "eval cd $tmp/on-main; git commit -m x"
expect 2 "a quoted \$( ) sees the shell's variables"      not-a-repo "R=$tmp/on-main; x=\"\$(cd \$R && git commit -m x)\""
expect 2 "/usr/bin/env git commit is blocked"            on-main    '/usr/bin/env git commit -m x'
expect 2 "/usr/bin/env bash -c commit is blocked"        on-main    "/usr/bin/env bash -c 'git commit -m x'"
expect 2 "a heredoc to bash that commits is blocked"     on-main    $'bash <<\'EOF\'\ngit commit -m x\nEOF'
expect 2 "a here-string to sh that commits is blocked"   on-main    "sh <<< 'git commit -m x'"
expect 2 "echo piped to bash that commits is blocked"    on-main    "echo 'git commit -m x' | bash"
expect 0 "bash running a script file runs"               on-main    'bash scripts/check.sh'

# Review round 2 on the nested-shell change.
expect 2 "20 nested eval \$( ) levels are read fast"      on-main    'eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(eval "$(git commit -m x)")")")")")")")")")")")")")")")")")")")"'
expect 2 "70 evals deep is blocked, not skipped"         on-main    'eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval eval git commit -m x'
expect 2 "a heredoc to bash with a spaced redirect is blocked" on-main $'bash > out.log <<\'EOF\'\ngit commit -m x\nEOF'
expect 2 "cat of a heredoc piped to bash is blocked"     on-main    $'cat <<\'EOF\' | bash\ngit commit -m x\nEOF'
expect 2 "printf with a format piped to bash is blocked" on-main    "printf '%s\\n' 'git commit -m x' | bash"
expect 2 "echo -n piped to sh is blocked"                on-main    "echo -n 'git commit -m x' | sh"
expect 2 "cd - after an eval goes where bash goes"       not-a-repo "eval \"cd $tmp/on-main; cd $tmp/on-feature\"; cd -; git commit -m x"

# The command a runner such as xargs or aws-vault exec runs is checked too.
expect 2 "xargs git commit on main is blocked"           on-main    'echo x | xargs git commit -m x'
expect 2 "xargs -I sh -c commit on main is blocked"      on-main    "echo x | xargs -I{} sh -c 'git commit -m {}'"
expect 2 "aws-vault exec push to main is blocked"        on-feature 'aws-vault exec prod -- git push origin main'
expect 2 "uv run git commit on main is blocked"          on-main    'uv run git commit -m x'
expect 0 "xargs git commit on a feature branch runs"     on-feature 'echo x | xargs git commit -m x'
expect 0 "xargs grep on main runs"                       on-main    'git ls-files | xargs grep -n commit'

# Review findings on the runner change.
expect 2 "a cd in eval under a runner does not leave"    on-main    "uv run eval \"cd $tmp/on-feature\"; git commit -m x"
expect 2 "xargs push with names from stdin is blocked"   on-feature 'echo main | xargs git push origin'
expect 2 "xargs -I push is blocked"                      on-feature 'echo main | xargs -I{} git push origin {}'
expect 2 "a wrapper after a runner is unwrapped"         on-main    'xargs env git commit -m x </dev/null'
expect 2 "sudo after aws-vault exec is unwrapped"        on-feature 'aws-vault exec prod -- sudo git push origin main'
expect 2 "npx -c runs its string as shell text"          on-main    'npx -c "git commit -m x"'
expect 2 "doppler run --command is read"                 on-feature 'doppler run --command "git push origin main"'
expect 2 "a heredoc passes through a runner to bash"     on-feature $'aws-vault exec prod -- bash <<\'EOF\'\ngit push origin main\nEOF'
expect 2 "uv run --directory changes the folder"         on-feature "uv run --directory $tmp/on-main git commit -m x"
expect 2 "an echo under a runner piped to sh is read"    on-main    "op run -- echo 'git commit -m x' | sh"
expect 2 "xargs --replace does not hide git"             on-main    'echo x | xargs --replace git commit -m x'
expect 0 "uv run --directory only changes its command"   on-feature "uv run --directory $tmp/on-main pytest; git commit -m x"

expect 2 "a runner option it does not know before -- is passed" on-main 'op run --account me -- git commit -m x'
expect 2 "xargs giving git its subcommand is blocked"    on-main    'echo "commit -m x" | xargs git'
expect 2 "an xargs placeholder program that commits is blocked" on-main 'echo git | xargs -I{} {} commit -m x'
expect 2 "a variable program under a runner that commits is blocked" on-main 'uv run "$GIT" commit -m x'
expect 0 "a runner with -- for its command's own options runs" on-main 'uv run pytest -- -k commit'

# Input that is not JSON must not block every command.
got=0; printf 'not json' | "$hook" >/dev/null 2>&1 || got=$?
if [ "$got" -eq 0 ]; then echo "ok   invalid input runs"; else echo "FAIL invalid input: want exit 0, got $got"; failures=$((failures + 1)); fi

# Parser robustness: odd inputs that once fooled the parser, kept as regression cases.
# Review findings: a here-string or an arithmetic shift is not a heredoc, so later lines are commands.
expect 2 "a command after a here-string is blocked"   on-main    $'grep a <<<foo\ngit commit -m x'
expect 2 "a quoted here-string is not a heredoc"     on-main    $'cat <<< "EOF"\ngit commit -m x'
expect 2 'a command after $((1<<2)) is blocked'     on-main    $'echo $((1<<2))\ngit commit -m x'
expect 2 "a command after ((x<<2)) is blocked"     on-main    $'((x = 1<<2))\ngit commit -m x'
expect 0 "a heredoc after arithmetic still works"  on-main    $'echo $((1<<2)); cat <<EOF\ngit commit -m x\nEOF'
# Review finding on #36: nested subshells that open with (( are not arithmetic, so heredocs after them are still skipped.
expect 2 "an apostrophe in a heredoc after ((x) ) is skipped" on-main $'((true) && true); cat <<EOF\nit\'s\nEOF\ngit commit -m x'
expect 2 "a cd in a heredoc after ((x) ) is skipped"   on-main    $'((true) ); cat <<EOF\ncd /tmp\nEOF\ngit commit -m x'
expect 2 "an unclosed (( does not hide a heredoc"     on-main    $'((true; cat <<EOF\ncd /tmp\nEOF\ngit commit -m x'
expect 2 'a command substitution in $(( )) is checked' on-main    'echo $(( $(git commit -m x) ))'
expect 2 "a (( in a comment does not hide a heredoc"   on-main    $'true # ((\ncat <<EOF\nit\'s\nEOF\ngit commit -m x'
expect 2 "arithmetic does not run past a newline"    on-main    $'true # ((\ncat <<EOF\nit\'s\nEOF\necho ))\ngit commit -m x'
expect 2 'a continued line inside $(( )) is a shift'  on-main    $'echo $(( 1 \\\n<<2 ))\ngit commit -m x'
# An unterminated heredoc is more likely a misread << than a body, so its text is read as commands too.
expect 2 'a $(( )) over two lines does not hide later lines' on-main $'echo $((1\n<<2))\ngit commit -m x'
expect 2 'a quoted ) in $(( )) does not hide later lines'  on-main $'echo $(( $(echo ")") <<2 ))\ngit commit -m x'
expect 2 "a commit after an unterminated heredoc is blocked" on-main $'cat <<EOF\nhello\ngit commit -m x'
expect 2 "a heredoc after an unterminated one is skipped" on-main $'echo $(( $(echo ")") <<2 )); cat <<EOF\nit\'s\nEOF\ngit commit -m x'
expect 2 "a heredoc after let x=1<<2 is skipped"          on-main $'let x=1<<2; cat <<EOF\nit\'s\nEOF\ngit commit -m x'
expect 2 'a heredoc after $[1<<2] is skipped'             on-main $'echo $[1<<2]; cat <<EOF\nit\'s\nEOF\ngit commit -m x'
expect 2 "quoted parens do not stretch arithmetic"     on-main $'(( $(echo \'((\' >/dev/null; echo 1) )); cat <<EOF; echo "))"\nit\'s\nEOF\ngit commit -m x'
# Review findings on #37: opens inside a case, a case after a wrapper word, and ) in a comment.
expect 2 'a $( ) inside a case keeps the stack in step'  on-main    "(cd $tmp/on-feature; case x in x) y=\$(pwd);; esac); git commit -m x"
expect 2 "an (x) case pattern keeps the stack in step"   on-main    "(cd $tmp/on-feature; case x in (x) true;; esac); git commit -m x"
expect 2 "a subshell in a case arm keeps the stack"      on-main    "(cd $tmp/on-feature; case x in x) (true);; esac); git commit -m x"
expect 2 "a case after { is still a case"                on-feature "(cd $tmp/on-main && { case x in x) true;; esac; git commit -m x; })"
expect 2 "a case after then is still a case"             on-feature "(cd $tmp/on-main && if true; then case x in x) true;; esac; git commit -m x; fi)"
expect 2 "a ) in a comment does not end a subshell"      on-feature "(cd $tmp/on-main # done :)"$'\n'"git commit -m x)"
expect 2 'parens inside ${ } do not undo a cd'           on-feature "y=\${x//(/}; cd $tmp/on-main; z=\${x//)/}; git commit -m x"
expect 2 "a case after ! is still checked"               on-feature "( cd $tmp/on-main; ! case a in b) :;; esac; git commit -m x )"
expect 2 "a comment with ( and ) does not undo a cd"     on-feature "# step (1"$'\n'"cd $tmp/on-main"$'\n'"# done)"$'\n'"git commit -m x"
# Second review round on #37: an unmatched ( inside a subshell, and many subshells.
expect 2 'a ( in ${ } does not hide the outer folder'     on-main    "(cd $tmp/on-feature; echo \${x//(/}); git commit -m x"
expect 2 "a ( in a comment does not hide the outer folder" on-main   "(cd $tmp/on-feature # see (1"$'\n'"); git commit -m x"
many_cd=''; many_var=''; for i in $(seq 1 30); do mkdir -p "$tmp/d$i"; many_cd+="(cd $tmp/d$i); "; many_var+="(V$i=1); "; done
start=$SECONDS
expect 2 "30 subshells with a cd still block quickly"   on-feature "${many_cd}cd $tmp/on-main && git commit -m x"
expect 2 "30 subshells with a variable still block"     on-main    "${many_var}git commit -m x"
if [ $((SECONDS - start)) -le 5 ]; then echo "ok   30 subshells take under 5 s"
else echo "FAIL 30 subshells took $((SECONDS - start)) s"; failures=$((failures + 1)); fi
expect 2 "a case ) in a subshell does not let a cd leak" on-feature "cd /on-main; (case x in x) :;; esac; cd /on-feature); git commit -m x"
deep=''; for i in $(seq 1 300); do deep+="( x$i=1; "; done; for i in $(seq 1 300); do deep+=") "; done
start=$SECONDS
expect 2 "300 nested subshells still block"           on-feature "${deep}; git commit -m x"
if [ $((SECONDS - start)) -le 5 ]; then echo "ok   300 nested subshells take under 5 s"
else echo "FAIL 300 nested subshells took $((SECONDS - start)) s"; failures=$((failures + 1)); fi
opens=''; closes=''; for i in $(seq 1 64); do opens+="( "; closes+=") "; done
expect 2 "an absolute cd past the cap stays unknown"   on-feature "${opens}cd $tmp/on-main; ( cd $tmp/on-feature ); git commit -m x ${closes}"
expect 2 "a variable set past the cap does not leak"    on-feature "X=$tmp/on-main; ${opens}(X=$tmp/on-feature); cd \$X; git commit -m x ${closes}"
# Review findings on #47: a quoted > is not a redirect, a newline after | continues the
# pipeline, and a group or loop that is piped or sent to the background is a subshell.
expect 2 "a quoted > before | does not hide a command"     on-main    "echo '>'| git commit -m x"
expect 2 "a quoted > before & does not hide a command"     on-main    'echo ">"& git commit -m x'
expect 2 "an escaped > before & does not hide a command"   on-main    'echo \>& git commit -m x'
expect 2 "a quoted < before & does not hide a command"     on-main    "echo '<'& git commit -m x"
expect 2 "a quoted > before & does not hide a cd"          on-feature "echo '>'& cd $tmp/on-main; git commit -m x"
expect 2 "a newline after | continues the pipeline"        on-main    "true |"$'\n'"cd $tmp/on-feature"$'\n'"git commit -m x"
expect 2 "a newline after && continues the list"           on-main    "cd $tmp/on-feature &&"$'\n'"ls & git commit -m x"
expect 2 "a cd in a piped { } group does not leak"         on-main    "{ cd $tmp/on-feature; } | true; git commit -m x"
expect 2 "a cd in a background loop does not leak"         on-main    "while false; do cd $tmp/on-feature; done & git commit -m x"
expect 2 "a cd in a piped if does not leak"                on-main    "if true; then cd $tmp/on-feature; fi | cat; git commit -m x"
expect 2 "a cd in a nested piped group does not leak"      on-main    "while true; do if true; then cd $tmp/on-feature; fi; done | cat; git commit -m x"
expect 2 "a group after then is counted"                   on-main    "if a; then { cd $tmp/on-feature; }; fi | cat; git commit -m x"
expect 2 "a group after time is counted"                   on-main    "time { cd $tmp/on-feature; } | true; git commit -m x"
expect 2 "a piped group inside a group does not leak"      on-feature "{ cd $tmp/on-main; { cd $tmp/on-feature; cd $tmp/on-feature; } | true; git commit -m x; }"
expect 2 "a comment after | still continues the pipeline"  on-main    "true | # note"$'\n'"cd $tmp/on-feature"$'\n'"git commit -m x"
expect 2 "the last part of a pipeline into a group is a subshell" on-main "true | { cd $tmp/on-feature; }; git commit -m x"
expect 2 "a loop closed with a redirect still counts as one part" on-main "while read l; do cd $tmp/on-feature; done</dev/null | cat; git commit -m x"

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
