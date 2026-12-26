#!/usr/bin/env bash
# Tests for scripts/install.sh and scripts/uninstall.sh. Each case runs them with HOME set to a
# fresh temp folder, never the real one, and checks the links and settings.json they leave.
# They run from a copy of the clone, so a bug cannot move or delete files of the real one.
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
failures=0
tmp=$(mktemp -d)
tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
repo="$tmp/CLAUDE"; mkdir -p "$repo"
tar -C "$src" --exclude=./.git -cf - . | tar -C "$repo" -xf -
n=0

ok()   { echo "ok   $1"; }
fail() { echo "FAIL $1"; failures=$((failures + 1)); }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }
fresh() { home="$tmp/h$((++n))"; mkdir -p "$home"; }
run()   { HOME="$home" "$repo/scripts/$1.sh" "${@:2}" 2>&1; }
# json expr: prints the value of a Perl expression over settings.json, as $s.
json()  { perl -MJSON::PP -e 'local $/; open my $f, "<", $ARGV[0] or exit 1; my $s = decode_json(<$f>); print eval $ARGV[1]' "$home/.claude/settings.json" "$1"; }
hooks() { json 'join " ", map { (split m{/}, $_->{command})[-1] } map { @{ $_->{hooks} } } map { @{ $s->{hooks}{$_} } } sort keys %{ $s->{hooks} }'; }
asks()  { json 'join ",", @{ $s->{permissions}{ask} }'; }
skills=$(ls "$repo/skills" | wc -l | tr -d ' ')
rules=$(perl -MJSON::PP -e 'local $/; print scalar @{ decode_json(<STDIN>)->{permissions}{ask} }' < "$repo/scripts/install-settings.json")

# A dry run changes nothing.
fresh
out=$(run install)
check "a dry run lists the changes"         'printf "%s" "$out" | grep -q "Dry run: nothing changed"'
check "a dry run makes no folder"           '[ ! -e "$home/.claude" ]'

# --apply installs everything.
fresh
out=$(run install --apply)
check "CLAUDE.md is linked"                 '[ "$(readlink "$home/.claude/CLAUDE.md")" = "$repo/CLAUDE.md" ]'
check "agents are linked"                   '[ "$(readlink "$home/.claude/agents")" = "$repo/agents" ]'
check "each skill is linked"                '[ "$(find "$home/.claude/skills" -type l | wc -l | tr -d " ")" = "$skills" ]'
check "the hooks are in settings.json"      'hooks | grep -q "guard-main.pl.*ask-protected.pl.*offer-handoff.pl restore-context.pl"'
check "the Edit matcher is set"             '[ "$(json "\$s->{hooks}{PreToolUse}[1]{matcher}")" = "Edit|Write|MultiEdit|NotebookEdit" ]'
check "the hook paths are absolute"         'json "\$s->{hooks}{PreToolUse}[0]{hooks}[0]{command}" | grep -qx "$repo/hooks/guard-main.pl"'
check "every ask rule is added"             '[ "$(json "scalar @{\$s->{permissions}{ask}}")" = "$rules" ]'
check "the opt-in hooks are left out"       '! hooks | grep -q "check-completion\|gate-quality"'
check "~/.claude.json is not touched"       '[ ! -e "$home/.claude.json" ]'
check "every installed hook exists"         'for h in $(hooks); do [ -x "$repo/hooks/$h" ] || return 1; done'

# A second run has nothing to do.
cp "$home/.claude/settings.json" "$tmp/before.json"
out=$(run install --apply)
check "a second run has nothing to do"      'printf "%s" "$out" | grep -q "^Nothing to do"'
check "a second run leaves settings.json"   'cmp -s "$tmp/before.json" "$home/.claude/settings.json"'
check "a second run makes no backup"        '[ -z "$(ls "$home/.claude" | grep bak)" ]'

# Your own settings stay, and what is in the way is backed up.
fresh
mkdir -p "$home/.claude/skills/merge" "$home/.claude/skills/pdf" "$home/.claude/agents"
printf 'my rules\n' > "$home/.claude/CLAUDE.md"
printf 'x\n' > "$home/.claude/skills/merge/SKILL.md"
printf '{"model":"opus","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/opt/mine.sh"},{"type":"command","command":"%s/hooks/no-emoji.pl"}]}]},"permissions":{"allow":["Bash(ls)"],"ask":["Bash(rm*)","Bash(docker push*)"]}}\n' "$repo" > "$home/.claude/settings.json"
out=$(run install --apply)
check "your model setting stays"            '[ "$(json "\$s->{model}")" = "opus" ]'
check "your own hook stays"                 'hooks | grep -q "^mine.sh guard-main.pl"'
check "your allow rule stays"               '[ "$(json "\$s->{permissions}{allow}[0]")" = "Bash(ls)" ]'
check "your ask rule stays, none doubled"   '[ "$(json "scalar @{\$s->{permissions}{ask}}")" = "$((rules + 1))" ]'
check "a hook under an old name is removed" '! hooks | grep -q no-emoji'
check "the old CLAUDE.md is backed up"      'cat "$home"/.claude/CLAUDE.md.bak.* | grep -q "my rules"'
check "a real skill folder is backed up"    '[ -f "$(ls -d "$home"/.claude/skills.bak/merge.* | head -1)/SKILL.md" ]'
check "another skill is left alone"         '[ -d "$home/.claude/skills/pdf" ] && [ ! -L "$home/.claude/skills/pdf" ]'
check "the old settings are backed up"      'grep -q no-emoji "$home"/.claude/settings.json.bak.*'
check "the agents folder is backed up"      '[ -d "$(ls -d "$home"/.claude/agents.bak.* | head -1)" ]'

# A settings.json that is not JSON stops the run before anything changes.
fresh
mkdir -p "$home/.claude"; printf '{"model": opus}\n' > "$home/.claude/settings.json"
got=0; out=$(run install --apply) || got=$?
check "bad JSON stops the run"              '[ "$got" -ne 0 ] && printf "%s" "$out" | grep -q "not a JSON object"'
check "bad JSON is left as it was"          'grep -q "opus}" "$home/.claude/settings.json"'
check "bad JSON links nothing"              '[ ! -e "$home/.claude/CLAUDE.md" ]'

# A settings.json that is a link stays a link.
fresh
mkdir -p "$home/.claude" "$home/dotfiles"; printf '{}\n' > "$home/dotfiles/settings.json"
ln -s "$home/dotfiles/settings.json" "$home/.claude/settings.json"
run install --apply > /dev/null
check "a linked settings.json stays linked" '[ -L "$home/.claude/settings.json" ] && grep -q guard-main "$home/dotfiles/settings.json"'

# Uninstall takes away only what install added.
fresh
mkdir -p "$home/.claude/skills/pdf"
printf '{"model":"opus","hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/opt/mine.sh"}]}]},"permissions":{"ask":["Bash(rm*)"]}}\n' > "$home/.claude/settings.json"
run install --apply > /dev/null

out=$(run uninstall)
check "uninstall is a dry run by default"   '[ -L "$home/.claude/CLAUDE.md" ] && printf "%s" "$out" | grep -q "Dry run"'
run uninstall --apply > /dev/null
check "uninstall removes the links"         '[ ! -e "$home/.claude/CLAUDE.md" ] && [ ! -e "$home/.claude/agents" ] && [ -z "$(find "$home/.claude/skills" -type l)" ]'
check "uninstall keeps other skills"        '[ -d "$home/.claude/skills/pdf" ]'
check "uninstall keeps your hook"           '[ "$(hooks)" = "mine.sh" ]'
check "uninstall keeps your ask rule"       '[ "$(asks)" = "Bash(rm*)" ]'
check "uninstall keeps your model"          '[ "$(json "\$s->{model}")" = "opus" ]'
out=$(run uninstall --apply)
check "a second uninstall has nothing to do" 'printf "%s" "$out" | grep -q "^Nothing to do"'

# A link to another clone is left alone by uninstall.
fresh
mkdir -p "$home/.claude"; ln -s /elsewhere/CLAUDE.md "$home/.claude/CLAUDE.md"
run uninstall --apply > /dev/null
check "a link elsewhere is kept"            '[ "$(readlink "$home/.claude/CLAUDE.md")" = /elsewhere/CLAUDE.md ]'

# A ~/.claude/skills that links into the clone, from a whole-folder install, is replaced; the
# clone's own skills are never moved.
fresh
mkdir -p "$home/.claude"; ln -s "$repo/skills" "$home/.claude/skills"
run install --apply > /dev/null
check "a skills link into the clone is replaced" '[ -d "$home/.claude/skills" ] && [ ! -L "$home/.claude/skills" ] && [ -L "$home/.claude/skills/merge" ]'
check "the clone's skills stay in place"      'for d in "$repo"/skills/*; do [ -f "$d/SKILL.md" ] && [ ! -L "$d" ] || return 1; done'

# Hooks from a clone that was moved away are removed; a link made through a linked folder counts
# as this clone's.
fresh
mkdir -p "$home/.claude"; ln -s "$repo" "$home/via"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/gone/CLAUDE/hooks/guard-main.pl"}]}]}}\n' > "$home/.claude/settings.json"
ln -s "$home/via/CLAUDE.md" "$home/.claude/CLAUDE.md"
out=$(run install --apply)
check "a moved clone's hook is removed"     '! grep -q /gone/ "$home/.claude/settings.json"'
check "a link through a linked folder is kept" '[ "$(readlink "$home/.claude/CLAUDE.md")" = "$home/via/CLAUDE.md" ]'
run uninstall --apply > /dev/null
check "uninstall removes a link through a linked folder" '[ ! -e "$home/.claude/CLAUDE.md" ]'

# A home folder with a space in its path works.
home="$tmp/with space"; mkdir -p "$home"
run install --apply > /dev/null; run uninstall --apply > /dev/null
check "uninstall works under a home with a space" '[ -z "$(find "$home/.claude/skills" -type l)" ]'

# A clone that is ~/.claude itself, or holds it, is refused before anything changes.
fresh
cp -R "$repo" "$home/.claude"
got=0; out=$(HOME="$home" "$home/.claude/scripts/install.sh" --apply 2>&1) || got=$?
check "a clone at ~/.claude is refused"     '[ "$got" -ne 0 ] && [ -f "$home/.claude/CLAUDE.md" ] && [ ! -L "$home/.claude/CLAUDE.md" ] && [ -z "$(ls "$home/.claude" | grep bak)" ]'

# A link of your own is backed up, not replaced without a trace.
fresh
mkdir -p "$home/.claude/skills" "$home/dotfiles/agents" "$home/dotfiles/merge"
ln -s "$home/dotfiles/agents" "$home/.claude/agents"; ln -s "$home/dotfiles/merge" "$home/.claude/skills/merge"
run install --apply > /dev/null
check "your own agents link is backed up"   '[ "$(readlink "$home"/.claude/agents.bak.*)" = "$home/dotfiles/agents" ]'
check "your own skill link is backed up"    '[ "$(readlink "$home"/.claude/skills.bak/merge.*)" = "$home/dotfiles/merge" ]'

# Ask rules you had before install stay after uninstall.
fresh
mkdir -p "$home/.claude"; printf '{"permissions":{"ask":["Bash(npm publish*)","Bash(rm*)"]}}\n' > "$home/.claude/settings.json"
run install --apply > /dev/null; run uninstall --apply > /dev/null
check "your own copy of a shipped rule stays" '[ "$(asks)" = "Bash(npm publish*),Bash(rm*)" ]'

# Backups are readable only by you, and two runs in a row keep both backups.
fresh
mkdir -p "$home/.claude"; printf '{"env":{"TOKEN":"placeholder"}}\n' > "$home/.claude/settings.json"; chmod 600 "$home/.claude/settings.json"
(umask 022; run install --apply > /dev/null; run uninstall --apply > /dev/null)
check "a settings backup is private"        '[ -z "$(find "$home/.claude" -name "settings.json.bak*" -perm -004)" ]'
check "settings.json stays private"         '[ -z "$(find "$home/.claude" -name settings.json -perm -004)" ]'
check "two runs in a second keep two backups" '[ "$(ls "$home"/.claude/settings.json.bak* | wc -l | tr -d " ")" = 2 ]'
check "the first backup is the original"    'grep -q placeholder "$(ls "$home"/.claude/settings.json.bak* | head -1)" && ! grep -q guard-main "$(ls "$home"/.claude/settings.json.bak* | head -1)"'

# A settings.json that cannot be written back stops the run before anything changes.
fresh
mkdir -p "$home/.claude"; printf '{"e":1e400}\n' > "$home/.claude/settings.json"
got=0; out=$(run install --apply) || got=$?
check "a number JSON cannot hold stops the run" '[ "$got" -ne 0 ] && [ ! -e "$home/.claude/CLAUDE.md" ]'
fresh
mkdir -p "$home/.claude" "$home/ro"; printf '{}\n' > "$home/ro/settings.json"; ln -s "$home/ro/settings.json" "$home/.claude/settings.json"; chmod 555 "$home/ro"
got=0; out=$(run install --apply) || got=$?
chmod 755 "$home/ro"
check "a read-only settings folder stops the run first" '[ "$got" -ne 0 ] && [ ! -e "$home/.claude/CLAUDE.md" ]'

# Second review: words such as nan in a value, dangling links, a skills link of your own, hooks
# under another matcher or another path, and a missing hook of your own.
fresh
mkdir -p "$home/.claude"; printf '{"env":{"MODE":"NaN","DIR":"/inf/x"}}\n' > "$home/.claude/settings.json"
got=0; run install --apply > /dev/null || got=$?
check "nan or inf in a value is fine"       '[ "$got" -eq 0 ]'
mkdir -p "$repo/skills/zzgone"; printf -- '---\nname: zzgone\n---\n' > "$repo/skills/zzgone/SKILL.md"
run install --apply > /dev/null; rm -rf "$repo/skills/zzgone"
run install --apply > /dev/null
check "install removes a link to a skill that is gone" '[ ! -L "$home/.claude/skills/zzgone" ]'
mkdir -p "$repo/skills/zzgone"; printf -- '---\nname: zzgone\n---\n' > "$repo/skills/zzgone/SKILL.md"
run install --apply > /dev/null; rm -rf "$repo/skills/zzgone"
run uninstall --apply > /dev/null
check "uninstall removes a dangling link into the clone" '[ ! -L "$home/.claude/skills/zzgone" ]'

fresh
mkdir -p "$home/.claude" "$home/dotfiles/skills/notes"; ln -s "$home/dotfiles/skills" "$home/.claude/skills"
got=0; out=$(run install --apply) || got=$?
check "a skills link of your own is refused" '[ "$got" -ne 0 ] && [ -L "$home/.claude/skills" ] && [ ! -e "$home/.claude/CLAUDE.md" ]'

fresh
mkdir -p "$home/.claude"; ln -s "$repo/skills" "$home/.claude/skills"
run uninstall --apply > /dev/null
check "uninstall removes a skills folder link into the clone" '[ ! -e "$home/.claude/skills" ]'

fresh
mkdir -p "$home/.claude"; ln -s "$repo" "$home/via"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash|Edit","hooks":[{"type":"command","command":"%s/hooks/guard-main.pl"}]},{"matcher":"Bash","hooks":[{"type":"command","command":"%s/via/hooks/block-emoji.pl"}]}]}}\n' "$repo" "$home" > "$home/.claude/settings.json"
run install --apply > /dev/null
check "a hook under another matcher is not added twice" '[ "$(hooks | tr " " "\n" | grep -c "^guard-main.pl$")" = 1 ]'
check "a hook through a linked path is not added twice" '[ "$(hooks | tr " " "\n" | grep -c "^block-emoji.pl$")" = 1 ]'
run uninstall --apply > /dev/null
check "uninstall removes a hook through a linked path" '! grep -q hooks/ "$home/.claude/settings.json"'

fresh
mkdir -p "$home/.claude"
printf '{"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/Volumes/work/tools/hooks/block-secrets.pl"}]}]}}\n' > "$home/.claude/settings.json"
run install --apply > /dev/null
check "a missing hook of your own stays"    'grep -q /Volumes/work/tools/hooks/block-secrets.pl "$home/.claude/settings.json"'

# An unknown option is refused.
fresh
got=0; out=$(run install --force) || got=$?
check "an unknown option is refused"        '[ "$got" -ne 0 ] && printf "%s" "$out" | grep -q Usage'

# The README's settings example matches the file install uses.
check "README hooks match install-settings.json" 'perl -MJSON::PP -e '"'"'
  local $/; open my $r, "<", $ARGV[0]; my $md = <$r>; open my $f, "<", $ARGV[1]; my $want = decode_json(<$f>);
  my @blocks = map { decode_json($_) } $md =~ /```json\n(.*?)```/sg;
  my ($h) = grep { $_->{hooks} && $_->{hooks}{SessionStart} } @blocks; my ($p) = grep { $_->{permissions} } @blocks;
  my $j = JSON::PP->new->canonical; (my $hooks = $j->encode($h->{hooks})) =~ s{/path/to/CLAUDE/hooks/}{\@HOOKS\@/}g;
  exit !($hooks eq $j->encode($want->{hooks}) && $j->encode($p->{permissions}) eq $j->encode($want->{permissions}));
'"'"' "$repo/README.md" "$repo/scripts/install-settings.json"'

[ "$failures" -eq 0 ] && echo "All tests passed." || echo "$failures test(s) failed."
exit $(( failures > 0 ))
