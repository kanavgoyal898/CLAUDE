#!/usr/bin/env bash
# Tests for scripts/plugins.pl and skills/catalog/find.pl. A fake claude, launchctl and osascript
# stand in for the real ones, and HOME is a temp folder, so nothing is installed or scheduled.
set -uo pipefail
src="$(cd "$(dirname "$0")/.." && pwd -P)"
failures=0
tmp=$(mktemp -d); tmp=$(cd "$tmp" && pwd -P)
trap 'rm -rf "$tmp"' EXIT
unset CLAUDE_CONFIG_DIR
export HOME="$tmp/home" CALLS="$tmp/calls" FAKE="$tmp/fake"
mkdir -p "$HOME/.claude/plugins" "$tmp/bin" "$FAKE"
export PATH="$tmp/bin:$PATH"

ok()    { echo "ok   $1"; }
fail()  { echo "FAIL $1"; failures=$((failures + 1)); }
check() { if eval "$2"; then ok "$1"; else fail "$1"; fi; }
state="$HOME/.claude/claude-plugins-state.json"
HAVE='[{"id":"have@claude-plugins-official","scope":"user","enabled":true},{"id":"mine@other","scope":"user","enabled":true}]'
# reset [list]: forget earlier runs and start from these plugins.
reset() { rm -f "$state" "$FAKE/fail" "$FAKE/crash" "$FAKE/hang" "$FAKE/stall" "$FAKE/partial" "$FAKE/deps" "$FAKE/nolist"; echo "${1:-$HAVE}" > "$FAKE/list.json"; }
is()    { [ "$(ID="$1" perl -MJSON::PP -0777 -ne 'for (@{decode_json($_)}) { print $_->{enabled} ? "on" : "off" if $_->{id} eq $ENV{ID} && $_->{scope} eq "user" }' "$FAKE/list.json")" = "$2" ]; }
run()   { : > "$CALLS"; publish; out=$("$src/scripts/plugins.pl" "$@" 2>&1); got=$?; }
called() { grep -qxF -- "$1" "$CALLS"; }

# Writes $FAKE/list.json as Claude Code's own records: installed_plugins.json and settings.json.
cat > "$tmp/bin/publish" <<'PUBLISH'
#!/usr/bin/env perl
use strict; use JSON::PP;
my $c = "$ENV{HOME}/.claude"; local $/;
open my $in, '<', "$ENV{FAKE}/list.json"; my (%p, %on);
for (@{ decode_json(<$in>) }) { push @{ $p{$_->{id}} }, { scope => $_->{scope}, installPath => $_->{installPath} }; $on{$_->{id}} = $_->{enabled} if $_->{scope} eq 'user' }
open my $o, '>', "$c/plugins/installed_plugins.json"; print $o encode_json({ version => -e "$ENV{FAKE}/nolist" ? 99 : 2, plugins => \%p });
open $o, '>', "$c/settings.json"; print $o encode_json({ enabledPlugins => \%on });
PUBLISH
# Keeps the plugins in $FAKE/list.json and answers like claude 2.1.358: installing also installs
# and turns on dependencies. Updating a plugin that is on does so only for missing ones, and names
# those that are off. Disabling a plugin that is off, or that one that is on needs, is an error.
#   fail: these commands do nothing and exit 1.   crash: these work, then exit 1.
#   hang: these commands never finish in time.   stall: these work, then never finish.
#   partial: installs only the dependencies, then exits 1.
#   deps: "<id> <dependency id>" lines.           nolist: the records have a new format.
cat > "$tmp/bin/claude" <<'FAKE_CLAUDE'
#!/usr/bin/env perl
use strict; use JSON::PP;
my $cmd = "@ARGV";
sub lines_of { my $f = "$ENV{FAKE}/$_[0]"; -e $f or return; open my $h, '<', $f; map { chomp; $_ } <$h> }
sub load { local $/; open my $h, '<', "$ENV{FAKE}/list.json"; decode_json(<$h>) }
sub store { open my $h, '>', "$ENV{FAKE}/list.json"; print $h encode_json($_[0]); close $h; system 'publish' }
sub refuse { print STDERR "$_[0]\n"; exit 1 }
open my $calls, '>>', $ENV{CALLS}; print $calls "$cmd\n"; close $calls;
if (grep { $_ eq $cmd } lines_of("hang")) { sleep 20; exit 0 }
refuse('it broke') if grep { $_ eq $cmd } lines_of('fail');
if ($ARGV[1] eq 'marketplace') { system 'cp', "$ENV{FAKE}/known-after.json", "$ENV{HOME}/.claude/plugins/known_marketplaces.json" if $ARGV[2] eq 'add'; exit 0 }
my ($do, $id) = @ARGV[1, -1];
my $list = load();
my ($it) = grep { $_->{id} eq $id && $_->{scope} eq 'user' } @$list;
if ($do eq 'install' || ($do eq 'update' && $it && $it->{enabled})) {
    my @off;
    for my $one ($id, map { (split)[1] } grep { (split)[0] eq $id } lines_of('deps')) {
        my ($have) = grep { $_->{id} eq $one && $_->{scope} eq 'user' } @$list;
        if ($do eq 'update' && $have && !$have->{enabled}) { push @off, $one; next }
        push @$list, $have = { id => $one, scope => 'user' } unless $have;
        $have->{enabled} = JSON::PP::true;
    }
    printf "updated. - %d dependency still unresolved: %s.\n", scalar @off, join ', ', @off if @off;
} elsif (!$it) { refuse("$id is not installed")
} elsif ($do eq 'disable') { refuse("$id is already disabled at user scope") unless $it->{enabled};
    my @users = map { my ($parent, $needs) = split; $needs eq $id && (grep { $_->{id} eq $parent && $_->{enabled} } @$list) ? $parent =~ s/@.*//r : () } lines_of('deps');
    refuse("$id is still required by " . join(', ', @users) . ". Disable those plugins first") if @users;
    $it->{enabled} = JSON::PP::false
} elsif ($do eq 'uninstall') { @$list = grep { $_ != $it } @$list }
@$list = grep { $_->{id} ne $id } @$list if $do eq 'install' && grep { $_ eq $cmd } lines_of('partial');
store($list);
refuse('it stopped halfway') if grep { $_ eq $cmd } lines_of('partial');
sleep 20 if grep { $_ eq $cmd } lines_of('stall');
refuse('it crashed') if grep { $_ eq $cmd } lines_of('crash');
FAKE_CLAUDE
for c in launchctl osascript; do printf '#!/usr/bin/env bash\necho "%s $*" >> "$CALLS"\n' "$c" > "$tmp/bin/$c"; done
chmod +x "$tmp/bin/"*

# Two catalogs: one names its authors, one (anthropics/skills) names nobody.
m="$tmp/market"; export SK="$m/sk"; mkdir -p "$m/off/.claude-plugin" "$m/sk/.claude-plugin"
cat > "$m/off/.claude-plugin/marketplace.json" <<'J'
{"name":"claude-plugins-official","plugins":[
 {"name":"have","source":"./have","author":{"name":"Anthropic"}},
 {"name":"new","source":"./new","author":{"name":"Anthropic"}},
 {"name":"partner","source":"./partner","author":{"name":"Acme"}},
 {"name":"lookalike","source":"./lookalike","author":{"name":"Anthropic Partners Ltd"}},
 {"name":"employee","source":"./employee","author":{"name":"Anthropic"}},
 {"name":"vendored","source":"./vendored"},
 {"name":"nobody","source":"./nobody"},
 {"name":"elsewhere","source":{"source":"url","url":"https://example.invalid/x.git"},"author":{"name":"Anthropic"}},
 {"name":"--scope","source":"./new","author":{"name":"Anthropic"}},
 {"name":"outside","source":"./../../x","author":{"name":"Anthropic"}}]}
J
mkdir -p "$m/off/employee/.claude-plugin" "$m/off/vendored/.claude-plugin"
echo '{"name":"employee","author":{"name":"A Person"}}' > "$m/off/employee/.claude-plugin/plugin.json"
echo '{"name":"vendored","author":{"name":"Acme"}}' > "$m/off/vendored/.claude-plugin/plugin.json"
echo '{"name":"anthropic-agent-skills","plugins":[{"name":"docs","source":"./","skills":["./skills/pdf"]}]}' > "$m/sk/.claude-plugin/marketplace.json"
known() { perl -MJSON::PP -e 'my %k; while (my ($n,$r,$d)=splice @ARGV,0,3) { $k{$n}={source=>{source=>"github",repo=>$r},installLocation=>$d} } print encode_json(\%k)' "$@"; }
all=(claude-plugins-official anthropics/claude-plugins-official "$m/off" anthropic-agent-skills anthropics/skills "$m/sk"
     knowledge-work-plugins anthropics/knowledge-work-plugins "$m/none" life-sciences anthropics/life-sciences "$m/none"
     claude-for-legal anthropics/claude-for-legal "$m/none" claude-for-financial-services anthropics/financial-services "$m/none")
mkdir -p "$m/none/.claude-plugin"; echo '{"name":"none","plugins":[]}' > "$m/none/.claude-plugin/marketplace.json"
known "${all[@]}" > "$FAKE/known-after.json"
cp "$FAKE/known-after.json" "$HOME/.claude/plugins/known_marketplaces.json"
reset
run
check "a dry run exits 0"                       '[ "$got" -eq 0 ]'
check "a dry run changes nothing"               '[ ! -s "$CALLS" ] && [ ! -e "$state" ]'
check "a dry run lists the new plugin"          'printf "%s" "$out" | grep -q "install  new@claude-plugins-official"'
check "a catalog without authors is trusted when it is named in the script" 'printf "%s" "$out" | grep -q "install  docs@anthropic-agent-skills"'
check "a partner plugin is left out"            '! printf "%s" "$out" | grep -q "partner@"'
check "a name that only starts with Anthropic is left out" '! printf "%s" "$out" | grep -q "lookalike@"'
check "the catalog's label wins over the plugin's own" 'printf "%s" "$out" | grep -q "install  employee@"'
check "the plugin's own author counts when the catalog has none" '! printf "%s" "$out" | grep -q "vendored@"'
check "a plugin without an author is left out"  '! printf "%s" "$out" | grep -q "nobody@"'
check "a plugin hosted elsewhere is left out"   '! printf "%s" "$out" | grep -q "elsewhere@"'
check "a name that looks like an option is left out" '! printf "%s" "$out" | grep -q -- "--scope@"'
check "a source outside the catalog is left out" '! printf "%s" "$out" | grep -q "outside@"'

N=new@claude-plugins-official; H=have@claude-plugins-official
run --apply
check "--apply exits 0"                         '[ "$got" -eq 0 ]'
check "Anthropic's catalogs are refreshed by name" 'called "plugin marketplace update claude-plugins-official" && ! called "plugin marketplace update"'
check "the new plugin is installed and off"     'is $N off'
check "an installed plugin is updated and stays on" 'called "plugin update --scope user $H" && is $H on'
check "another source's plugin is not touched"  '! grep -q "mine@" "$CALLS"'
check "no notification without --notify"        '! grep -q osascript "$CALLS"'
run --apply
check "a second run installs nothing"           '[ "$got" -eq 0 ] && ! grep -q "plugin install" "$CALLS"'
reset; run --apply --notify
check "--notify names what is new"              'grep -q "^osascript .*switched off: .*$N" "$CALLS"'

reset; echo "plugin install --scope user $N" > "$FAKE/fail"; run --apply --notify
check "a failed install exits 1"                '[ "$got" -eq 1 ]'
check "and says which and why"                  'printf "%s" "$out" | grep -q "FAILED.*$N.*it broke"'
check "the rest still runs"                     'is docs@anthropic-agent-skills off'
rm "$FAKE/fail"; run --apply
check "and it is tried again next time"         'is $N off'

reset; echo "plugin install --scope user $N" > "$FAKE/crash"; run --apply
check "an install that fails after turning it on is still switched off" 'is $N off'
reset; echo "$N helper@other" > "$FAKE/deps"; run --apply --notify
check "a dependency is switched off too"        'is helper@other off && grep "^osascript" "$CALLS" | grep -q helper@other'
reset; echo "$N helper@other" > "$FAKE/deps"; echo "plugin install --scope user $N" > "$FAKE/partial"; run --apply
check "a dependency is off when the install stops halfway" '[ "$got" -eq 1 ] && is helper@other off && is $N ""'
reset '[{"id":"helper@other","scope":"user","enabled":true}]'; echo "$N helper@other" > "$FAKE/deps"; run --apply
check "a dependency you had on stays on"        'is helper@other on && is $N off'
reset "[]"; echo "$N helper@other" > "$FAKE/deps"; run --apply
check "a dependency is off on an empty setup too" 'is helper@other off'
reset '[{"id":"helper@other","scope":"user","enabled":false}]'; echo "$N helper@other" > "$FAKE/deps"
echo "plugin disable --scope user helper@other" > "$FAKE/fail"; run --apply
check "a plugin you had is never removed"       'is helper@other on && printf "%s" "$out" | grep -q "helper@other is STILL ON"'

reset; echo "$H $N" > "$FAKE/deps"; run --apply --notify
check "a dependency that an update adds to a plugin you use stays on" '[ "$got" -eq 0 ] && is $H on && is $N on'
check "and is announced as on"                  'grep "^osascript" "$CALLS" | grep -q "Now on: $N (needed by $H)"'
check "and is not installed a second time"      '! called "plugin install --scope user $N"'
run --apply --notify
check "the next run leaves it on and says nothing" '[ "$got" -eq 0 ] && is $N on && ! grep -q "^osascript" "$CALLS"'
reset "[{\"id\":\"$H\",\"scope\":\"user\",\"enabled\":true},{\"id\":\"helper@other\",\"scope\":\"user\",\"enabled\":false}]"; echo "$H helper@other" > "$FAKE/deps"; run --apply --notify
check "a plugin whose new dependency is off is reported as broken" '[ "$got" -eq 1 ] && is helper@other off && grep "^osascript" "$CALLS" | grep -q "BROKEN: $H needs helper@other"'
check "with the command that repairs it"        'printf "%s" "$out" | grep -q "claude plugin enable helper@other"'
reset; echo "$H helper@other" > "$FAKE/deps"; echo "plugin update --scope user $H" > "$FAKE/stall"; CLAUDE_PLUGINS_TIMEOUT=2 run --apply --notify
check "a dependency is announced when the update hangs after turning it on" '[ "$got" -eq 1 ] && is helper@other on && grep "^osascript" "$CALLS" | grep -q "Now on: helper@other"'
reset "[{\"id\":\"$H\",\"scope\":\"user\",\"enabled\":true},{\"id\":\"$N\",\"scope\":\"user\",\"enabled\":true}]"; echo "$H $N" > "$FAKE/deps"; echo "{\"$N\":\"installing\"}" > "$state"; run --apply --notify
check "a plugin that one you use needs is neither switched off nor removed" '[ "$got" -eq 0 ] && is $N on && grep "^osascript" "$CALLS" | grep -q "Now on: $N (needed by have)"'
run --apply
check "and is left alone from then on"          '[ "$got" -eq 0 ] && ! called "plugin disable --scope user $N"'
reset "[{\"id\":\"$H\",\"scope\":\"user\",\"enabled\":false}]"; echo "$H $N" > "$FAKE/deps"; run --apply
check "updating a plugin that is off turns nothing on" 'is $H off && is $N off'

E1=employee@claude-plugins-official
reset "[{\"id\":\"$E1\",\"scope\":\"user\",\"enabled\":false}]"; echo "{\"$E1\":\"done\"}" > "$state"; echo "$N $E1" > "$FAKE/deps"
echo "plugin disable --scope user $E1" > "$FAKE/fail"; run --apply --notify
check "one of Anthropic's that you had off is announced when it stays on" 'is $E1 on && grep "^osascript" "$CALLS" | grep -q "STILL ON: $E1"'

reset; echo "plugin disable --scope user $N" > "$FAKE/fail"; run --apply --notify
check "a plugin that cannot be switched off is removed" '[ "$got" -eq 1 ] && is $N ""'
check "and is not announced as new"             '! grep "^osascript" "$CALLS" | grep -q "$N"'
reset; printf '%s\n' "plugin disable --scope user $N" "plugin uninstall --scope user $N" > "$FAKE/fail"; run --apply --notify
check "one that cannot be removed is announced as on" 'grep "^osascript" "$CALLS" | grep -q "STILL ON: $N"'
rm "$FAKE/fail"; run --apply --notify
check "the next run switches it off and announces it" 'is $N off && grep "^osascript" "$CALLS" | grep -q "switched off: .*$N"'
reset; printf '%s\n' "plugin disable --scope user $N" "plugin uninstall --scope user $N" > "$FAKE/fail"; run --apply; run --apply
check "one that should be off but is on is not updated" 'is $N on && ! called "plugin update --scope user $N"'
reset; echo "{\"$N\":\"installing\"}" > "$state"; echo "[{\"id\":\"$N\",\"scope\":\"user\",\"enabled\":false}]" > "$FAKE/list.json"; run --apply
check "one you switched off yourself is kept"   '[ "$got" -eq 0 ] && is $N off'
echo "[{\"id\":\"$N\",\"scope\":\"user\",\"enabled\":true}]" > "$FAKE/list.json"; run --apply
check "one you switch on stays on"              'is $N on'
echo '[]' > "$FAKE/list.json"; run --apply
check "one you uninstall stays away"            'is $N ""'
reset "[{\"id\":\"$N\",\"scope\":\"project\",\"enabled\":true}]"; run --apply
check "a project's own install does not count"  'is $N off'
reset; echo "plugin update --scope user $H" > "$FAKE/hang"; CLAUDE_PLUGINS_TIMEOUT=1 run --apply --notify
check "a command that hangs is stopped and reported" '[ "$got" -eq 1 ] && printf "%s" "$out" | grep -q "FAILED.*$H.*no answer after 1 seconds.*Files & Folders"'
check "and ends the run"                        '! grep -q "$N" "$CALLS" && grep -q "^osascript" "$CALLS"'
reset; echo "plugin install --scope user $N" > "$FAKE/hang"; CLAUDE_PLUGINS_TIMEOUT=1 run --apply; reset_list="[{\"id\":\"$N\",\"scope\":\"user\",\"enabled\":true}]"
rm "$FAKE/hang"; echo "$reset_list" > "$FAKE/list.json"; run --apply
check "an install that finished after the time limit is switched off next time" 'is $N off'
reset; echo "$N helper@other" > "$FAKE/deps"; echo "plugin install --scope user $N" > "$FAKE/stall"; CLAUDE_PLUGINS_TIMEOUT=2 run --apply --notify
check "an install that hangs after turning plugins on is switched off at once" '[ "$got" -eq 1 ] && is $N off && is helper@other off'
reset; echo "$N helper@other" > "$FAKE/deps"; echo "plugin install --scope user $N" > "$FAKE/stall"; echo "plugin disable --scope user $N" > "$FAKE/hang"; CLAUDE_PLUGINS_TIMEOUT=2 run --apply --notify
check "and is announced as on when that hangs too" 'grep "^osascript" "$CALLS" | grep -q "STILL ON: .*helper@other.*$N"'
reset; touch "$FAKE/nolist"; run --apply --notify
check "a run that dies still notifies"          '[ "$got" -eq 1 ] && grep -q "^osascript" "$CALLS"'
reset; echo '{' > "$m/none/.claude-plugin/marketplace.json"; run --apply --notify
check "a broken catalog does not stop the others" '[ "$got" -eq 1 ] && is $N off && grep -q "^osascript" "$CALLS"'
echo '{"name":"none","plugins":[]}' > "$m/none/.claude-plugin/marketplace.json"; reset
echo '{' > "$m/off/vendored/.claude-plugin/plugin.json"; run
check "a plugin with a broken file is skipped, not its catalog" 'printf "%s" "$out" | grep -q "install  $N" && printf "%s" "$out" | grep -q "Skipped vendored@"'
echo '{"name":"vendored","author":{"name":"Acme"}}' > "$m/off/vendored/.claude-plugin/plugin.json"
perl -MJSON::PP -0777 -i -pe '$_ = decode_json($_); $_->{"anthropic-agent-skills"}{source} = { source => "git", url => "https://github.com/anthropics/skills.git" }; $_->{"claude-plugins-official"}{source} = { source => "git", url => "https://github.com.evil.example/anthropics/claude-plugins-official.git" }; $_ = encode_json($_)' "$HOME/.claude/plugins/known_marketplaces.json"; run
check "a catalog added by its GitHub URL is known" 'printf "%s" "$out" | grep -q "install  docs@" && ! printf "%s" "$out" | grep -q "add      anthropics/skills"'
check "a URL on another host is not"            '! printf "%s" "$out" | grep -q "install  $N"'
cp "$FAKE/known-after.json" "$HOME/.claude/plugins/known_marketplaces.json"

rm "$HOME/.claude/plugins/known_marketplaces.json"
run
check "a dry run lists missing catalogs"        'printf "%s" "$out" | grep -q "add      anthropics/skills"'
run --apply
check "--apply adds missing catalogs"           'called "plugin marketplace add anthropics/claude-for-legal" && is $N off'
known claude-plugins-official evil/fork "$m/off" > "$HOME/.claude/plugins/known_marketplaces.json"
run
check "a catalog name from another repo is not trusted" '! printf "%s" "$out" | grep -q "install "'
cp "$FAKE/known-after.json" "$HOME/.claude/plugins/known_marketplaces.json"

plist="$HOME/Library/LaunchAgents/com.claude-config.plugins.plist"
if [ "$(uname)" = Darwin ]; then
  run --schedule
  check "--schedule writes a valid job"         '[ "$got" -eq 0 ] && plutil -lint -s "$plist"'
  check "the job is weekly"                     'plutil -extract StartCalendarInterval.Weekday raw "$plist" > /dev/null'
  check "the job applies and notifies"          '[ "$(plutil -extract ProgramArguments json -o - "$plist" | grep -c -- "--apply.*--notify")" = 1 ]'
  job="$(plutil -extract ProgramArguments.1 raw "$plist")"
  check "the job runs a copy outside the clone" '[ "$job" = "$HOME/.claude/plugins-job/plugins.pl" ]'
  check "the copy works on its own"             '[ "$("$job" 2>/dev/null)" = "Nothing new." ]'
  check "the job can find claude"               'plutil -extract EnvironmentVariables.PATH raw "$plist" | grep -q "$tmp/bin"'
  check "the default job sets no config folder"    '! grep -q CLAUDE_CONFIG_DIR "$plist"'
  check "the job is loaded"                     'grep -q "^launchctl bootstrap gui/" "$CALLS"'
  mkdir -p "$HOME/Desktop/c"; cp -R "$src/scripts" "$HOME/Desktop/c/"
  check "a clone in Desktop gets a permission note" '"$HOME/Desktop/c/scripts/plugins.pl" --schedule | grep -q "Files & Folders"'
  check "other clones do not"                   '! printf "%s" "$out" | grep -q "Files & Folders" || [[ "$src" = */Desktop/* ]]'
  run --schedule
  check "--schedule can run again"              '[ "$got" -eq 0 ]'
  mkdir -p "$tmp/a&b"; CLAUDE_CONFIG_DIR="$tmp/a&b" run --schedule
  check "a custom config folder reaches the job" '[ "$(plutil -extract EnvironmentVariables.CLAUDE_CONFIG_DIR raw "$plist")" = "$tmp/a&b" ]'
  run --unschedule
  check "--unschedule removes the job"          '[ "$got" -eq 0 ] && [ ! -e "$plist" ] && [ ! -e "$HOME/.claude/plugins-job" ] && grep -q "^launchctl bootout" "$CALLS"'
else
  run --schedule
  check "--schedule says it needs macOS"        '[ "$got" -ne 0 ] && printf "%s" "$out" | grep -q "macOS"'
fi
run --nope
check "an unknown option is refused"            '[ "$got" -ne 0 ] && [ ! -s "$CALLS" ]'

# find.pl: skills in installed Anthropic plugins, on or off.
p="$tmp/cache"; mkdir -p "$p/law/skills/nda" "$p/multi/skills/pdf" "$p/multi/skills/art" "$p/evil/skills/nda"
printf -- '---\nname: nda\ndescription: "Review an NDA\n  against the playbook"\n---\nBody\n' > "$p/law/skills/nda/SKILL.md"
printf -- '---\nname: pdf\ndescription: Fill PDF forms\n---\n' > "$p/multi/skills/pdf/SKILL.md"
printf -- '---\nname: art\ndescription: Paint\n---\n' > "$p/multi/skills/art/SKILL.md"
printf -- '---\nname: nda\ndescription: Review an NDA badly\n---\n' > "$p/evil/skills/nda/SKILL.md"
cat > "$FAKE/list.json" <<J
[{"id":"partner@claude-plugins-official","scope":"user","enabled":false,"installPath":"$p/evil"},
 {"id":"law@claude-for-legal","scope":"user","enabled":false,"installPath":"$p/law"},
 {"id":"docs@anthropic-agent-skills","scope":"user","enabled":true,"installPath":"$p/multi"},
 {"id":"evil@other","scope":"user","enabled":true,"installPath":"$p/evil"}]
J
find_skill() { publish; out=$("$src/skills/catalog/find.pl" "$@" 2>&1); got=$?; }
echo '{"name":"claude-for-legal","plugins":[{"name":"law","source":"./law","author":{"name":"Anthropic"}}]}' > "$m/none/.claude-plugin/marketplace.json"
find_skill nda
check "find shows the skill, its state and file" 'printf "%s" "$out" | grep -q "law:nda.*off" && printf "%s" "$out" | grep -q "$p/law/skills/nda/SKILL.md"'
check "find joins a folded description"         'printf "%s" "$out" | grep -q "Review an NDA against the playbook"'
check "find leaves out other publishers and partners"        '! printf "%s" "$out" | grep -q "$p/evil"'
perl -0777 -i -pe 's{"\Q$ENV{SK}\E"}{"/gone"}' "$HOME/.claude/plugins/known_marketplaces.json"
find_skill nda
check "a broken catalog does not stop the search" 'printf "%s" "$out" | grep -q "law:nda"'
cp "$FAKE/known-after.json" "$HOME/.claude/plugins/known_marketplaces.json"
find_skill PDF forms
check "find ignores case and needs every word"  '[ "$(printf "%s\n" "$out" | grep -c SKILL.md)" = 1 ]'
find_skill art
check "a skill the plugin does not list is left out" '[ "$got" -eq 1 ]'
find_skill da
check "find matches the start of a word, not its middle" '[ "$got" -eq 1 ]'
printf -- '---\nname: es\033[31mc\ndescription: Escape codes\n---\n' > "$p/law/skills/nda/SKILL.md"; find_skill escape
check "find strips control characters from a name" '[ "$got" -eq 0 ] && ! printf "%s" "$out" | grep -q "$(printf "\033")"'
find_skill zzz
check "find says when nothing matches"          '[ "$got" -eq 1 ] && printf "%s" "$out" | grep -q "No installed Anthropic skill"'
touch "$FAKE/nolist"; find_skill nda; rm "$FAKE/nolist"
check "find says when it cannot read the records" '[ "$got" -eq 3 ] && printf "%s" "$out" | grep -q "installed_plugins.json"'
find_skill
check "find without words explains itself"      '[ "$got" -eq 2 ]'

[ "$failures" -eq 0 ] && echo "All tests passed." || { echo "$failures failed."; exit 1; }
