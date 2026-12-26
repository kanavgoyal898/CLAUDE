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
run()   { : > "$CALLS"; out=$("$src/scripts/plugins.pl" "$@" 2>&1); got=$?; }
called() { grep -qxF -- "$1" "$CALLS"; }

cat > "$tmp/bin/claude" <<'FAKE_CLAUDE'
#!/usr/bin/env bash
echo "$*" >> "$CALLS"
[ "$*" = "plugin list --json" ] && { echo "a warning" >&2; [ -e "$FAKE/nolist" ] && exit 1; cat "$FAKE/list.json"; exit 0; }
[ -e "$FAKE/fail" ] && grep -qxF -- "$*" "$FAKE/fail" && { echo "it broke" >&2; exit 1; }
[ "$2 $3" = "marketplace add" ] && cp "$FAKE/known-after.json" "$HOME/.claude/plugins/known_marketplaces.json"
exit 0
FAKE_CLAUDE
for c in launchctl osascript; do printf '#!/usr/bin/env bash\necho "%s $*" >> "$CALLS"\n' "$c" > "$tmp/bin/$c"; done
chmod +x "$tmp/bin/"*

# Two catalogs: one names its authors, one (anthropics/skills) names nobody.
m="$tmp/market"; mkdir -p "$m/off/.claude-plugin" "$m/sk/.claude-plugin"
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
echo '[{"id":"have@claude-plugins-official","scope":"user","enabled":true},{"id":"mine@other","scope":"user","enabled":true}]' > "$FAKE/list.json"

run
check "a dry run exits 0"                       '[ "$got" -eq 0 ]'
check "a dry run changes nothing"               '[ "$(cat "$CALLS")" = "plugin list --json" ] && [ ! -e "$state" ]'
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

run --apply
check "--apply exits 0"                         '[ "$got" -eq 0 ]'
check "catalogs are refreshed"                  'called "plugin marketplace update"'
check "the new plugin is installed"             'called "plugin install --scope user new@claude-plugins-official"'
check "and switched off"                        'called "plugin disable --scope user new@claude-plugins-official"'
check "an installed plugin is updated"          'called "plugin update --scope user have@claude-plugins-official"'
check "an installed plugin keeps its on or off state" '! grep -q "able have@" "$CALLS"'
check "another source's plugin is not touched"  '! grep -q "mine@" "$CALLS"'
check "no notification without --notify"        '! grep -q osascript "$CALLS"'
rm -f "$state"; run --apply --notify
check "--notify names what is new"              'grep -q "^osascript .*new@claude-plugins-official" "$CALLS"'

echo "plugin install --scope user new@claude-plugins-official" > "$FAKE/fail"
rm -f "$state"; run --apply --notify
check "a failed install exits 1"                '[ "$got" -eq 1 ]'
check "and says which and why"                  'printf "%s" "$out" | grep -q "FAILED.*new@claude-plugins-official.*it broke"'
check "the rest still runs"                     'called "plugin install --scope user docs@anthropic-agent-skills"'
check "a plugin that did not install is not disabled" '! called "plugin disable --scope user new@claude-plugins-official"'
echo "plugin disable --scope user new@claude-plugins-official" > "$FAKE/fail"
rm -f "$state"; run --apply --notify
check "a plugin that cannot be switched off is removed" '[ "$got" -eq 1 ] && called "plugin uninstall --scope user new@claude-plugins-official"'
check "and is not announced as new"             '! grep "^osascript" "$CALLS" | grep -q "switched off: [^.]*new@"'
echo "plugin uninstall --scope user new@claude-plugins-official" >> "$FAKE/fail"
rm -f "$state"; run --apply --notify
check "one that cannot be removed is announced as on" 'grep "^osascript" "$CALLS" | grep -q "STILL ON: new@claude-plugins-official"'
rm "$FAKE/fail"; cp "$FAKE/list.json" "$FAKE/list.bak"
echo '[{"id":"new@claude-plugins-official","scope":"user","enabled":true}]' > "$FAKE/list.json"
run --apply
check "the next run switches it off"            'called "plugin disable --scope user new@claude-plugins-official"'
run --apply
check "and then leaves its state to you"        '! called "plugin disable --scope user new@claude-plugins-official"'
echo '[]' > "$FAKE/list.json"; run --apply
check "a plugin you uninstalled stays away"     '! called "plugin install --scope user new@claude-plugins-official"'
echo '[{"id":"new@claude-plugins-official","scope":"project","enabled":true}]' > "$FAKE/list.json"
rm -f "$state"; run --apply
check "a project's own install does not count"  'called "plugin install --scope user new@claude-plugins-official"'
mv "$FAKE/list.bak" "$FAKE/list.json"; rm -f "$state"
touch "$FAKE/nolist"; run --apply --notify; rm "$FAKE/nolist"
check "a run that dies still notifies"          '[ "$got" -eq 1 ] && grep -q "^osascript" "$CALLS"'
echo '{' > "$m/none/.claude-plugin/marketplace.json"; run --apply --notify
check "a broken catalog does not stop the others" '[ "$got" -eq 1 ] && called "plugin install --scope user new@claude-plugins-official" && grep -q "^osascript" "$CALLS"'
echo '{"name":"none","plugins":[]}' > "$m/none/.claude-plugin/marketplace.json"; rm -f "$state"

rm "$HOME/.claude/plugins/known_marketplaces.json"
run
check "a dry run lists missing catalogs"        'printf "%s" "$out" | grep -q "add      anthropics/skills"'
run --apply
check "--apply adds missing catalogs"           'called "plugin marketplace add anthropics/claude-for-legal" && called "plugin install --scope user new@claude-plugins-official"'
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
  check "the job can find claude"               'plutil -extract EnvironmentVariables.PATH raw "$plist" | grep -q "$tmp/bin"'
  check "the default job sets no config folder"    '! grep -q CLAUDE_CONFIG_DIR "$plist"'
  check "the job is loaded"                     'grep -q "^launchctl bootstrap gui/" "$CALLS"'
  run --schedule
  check "--schedule can run again"              '[ "$got" -eq 0 ]'
  mkdir -p "$tmp/a&b"; CLAUDE_CONFIG_DIR="$tmp/a&b" run --schedule
  check "a custom config folder reaches the job" '[ "$(plutil -extract EnvironmentVariables.CLAUDE_CONFIG_DIR raw "$plist")" = "$tmp/a&b" ]'
  run --unschedule
  check "--unschedule removes the job"          '[ "$got" -eq 0 ] && [ ! -e "$plist" ] && grep -q "^launchctl bootout" "$CALLS"'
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
find_skill() { out=$("$src/skills/catalog/find.pl" "$@" 2>&1); got=$?; }
echo '{"name":"claude-for-legal","plugins":[{"name":"law","source":"./law","author":{"name":"Anthropic"}}]}' > "$m/none/.claude-plugin/marketplace.json"
find_skill nda
check "find shows the skill, its state and file" 'printf "%s" "$out" | grep -q "law:nda.*off" && printf "%s" "$out" | grep -q "$p/law/skills/nda/SKILL.md"'
check "find joins a folded description"         'printf "%s" "$out" | grep -q "Review an NDA against the playbook"'
check "find leaves out other publishers and partners"        '! printf "%s" "$out" | grep -q "$p/evil"'
find_skill PDF forms
check "find ignores case and needs every word"  '[ "$(printf "%s\n" "$out" | grep -c SKILL.md)" = 1 ]'
find_skill art
check "a skill the plugin does not list is left out" '[ "$got" -eq 1 ]'
find_skill da
check "find matches the start of a word, not its middle" '[ "$got" -eq 1 ]'
find_skill zzz
check "find says when nothing matches"          '[ "$got" -eq 1 ] && printf "%s" "$out" | grep -q "No installed Anthropic skill"'
touch "$FAKE/nolist"; find_skill nda; rm "$FAKE/nolist"
check "find says when claude fails"             '[ "$got" -eq 3 ] && printf "%s" "$out" | grep -q "claude plugin list"'
find_skill
check "find without words explains itself"      '[ "$got" -eq 2 ]'

[ "$failures" -eq 0 ] && echo "All tests passed." || { echo "$failures failed."; exit 1; }
