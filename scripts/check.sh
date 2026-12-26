#!/usr/bin/env bash
# Repo checks: CLAUDE.md stays under the line limit, no tracked text file contains emoji,
# every subagent file in agents/ has a role name, a description, the limit-agents hook, a purpose
# paragraph and the required sections in order, every
# skill folder in skills/ has a one-word name and a SKILL.md with a matching name, a
# description and one line that says whether agents may run it, every hook in hooks/ has a verb-object name and a test file,
# no permission rule in the README mixes * with a trailing :*, a method skill's files have no
# git, gh or ask-the-user step, templates/LESSONS.md has its sections and this repo has no
# LESSONS.md of its own, and every rule in hooks/*.policy compiles.
set -euo pipefail
cd "$(dirname "$0")/.."

LINE_LIMIT=256
AGENT_SECTIONS='## Skills and agents|## How you work|## Works with|## Escalate|## Report back|## Limits'
# Naming rules: an agent is named for a job role, a skill is one word, a hook is a verb and an object.
AGENT_NAME='^[a-z]+(-[a-z]+)*-(engineer|scientist|architect|reviewer|designer|intern)$'
SKILL_NAME='^[a-z]+$'
HOOK_NAME='^[a-z]+-[a-z]+$'
status=0

# awk counts a last line that has no trailing newline; wc -l does not.
lines=$(awk 'END { print NR }' CLAUDE.md)
if [ "$lines" -ge "$LINE_LIMIT" ]; then
  echo "CLAUDE.md has $lines lines; keep it under $LINE_LIMIT (it loads into every session)."
  status=1
fi

# A character is an emoji if it has emoji presentation by default (rocket, alarm clock,
# star), is a pictograph followed by the emoji variation selector U+FE0F (red heart), or
# is the keycap mark U+20E3, whose base is a plain digit, # or *.
# Text symbols such as check marks, arrows, bullets and the trademark sign are allowed.
# File names arrive as data on stdin, never inside the Perl source.
git ls-files -z | perl -0 -e '
  use strict; use warnings; use Encode qw(decode);
  my $bad = 0;
  while (my $name = <STDIN>) {
    chomp $name;
    next if -l $name || -d $name;  # symlinks hold a path; a tracked directory is a submodule
    if (!-f $name) { print "$name: tracked but missing\n"; $bad = 1; next }
    open(my $fh, "<:raw", $name) or do { print "$name: cannot read: $!\n"; $bad = 1; next };
    # UTF-16 and UTF-32 text is full of NUL bytes, so -B would call it binary; a byte order
    # mark says otherwise. Test the UTF-32 marks first: FF FE 00 00 begins like UTF-16LE.
    read($fh, my $head, 4);
    my $encoding = $head =~ /\A(?:\xFF\xFE\0\0|\0\0\xFE\xFF)/ ? "UTF-32"
                 : $head =~ /\A(?:\xFF\xFE|\xFE\xFF)/          ? "UTF-16" : "UTF-8";
    if ($encoding eq "UTF-8" && -B $name) { close $fh; next }  # skip binary files unread
    seek($fh, 0, 0);
    my $raw = do { local $/; <$fh> } // "";
    close $fh;
    my $text = decode($encoding, $raw);  # malformed UTF-8 becomes U+FFFD, never fatal
    # Binary data can start with a byte order mark by chance; it decodes to control characters.
    next if $encoding ne "UTF-8" && $text =~ /[\x00-\x08\x0E-\x1F\x{FFFD}]/;
    my $n = 0;
    for my $line (split /\n/, $text) {
      $n++;
      if ($line =~ /\p{Emoji_Presentation}|\p{Extended_Pictographic}\x{FE0F}|\x{20E3}/) {
        print "$name:$n: contains an emoji\n"; $bad = 1;
      }
    }
  }
  exit $bad;
' || status=1

# Subagent files in agents/: Claude Code skips a file without frontmatter or a description,
# and a name that differs from the file name makes the agent hard to find. Without the
# limit-agents.pl hook, an agent could start any other agent. README.md is docs.
while IFS= read -r -d '' file; do
  [ "$(basename "$file")" = README.md ] && continue
  # Print the name, the description and whether the hook is wired in, from the frontmatter only,
  # after a first line that says it is closed; nothing if it is missing or unclosed.
  front=$(awk '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { closed = 1; exit }
    /^name:/        { sub(/^name:[ \t]*/, "");        name = $0 }
    /^description:/ { sub(/^description:[ \t]*/, ""); desc = $0 }
    /limit-agents\.pl/ { hook = 1 }
    END { if (closed) printf "closed\n%s\n%s\n%s\n", name, desc, hook }
  ' "$file")
  if [ -z "$front" ]; then
    echo "$file: no frontmatter; start the file with --- lines around name and description"
    status=1; continue
  fi
  name=$(printf '%s\n' "$front" | sed -n 2p)
  desc=$(printf '%s\n' "$front" | sed -n 3p)
  hook=$(printf '%s\n' "$front" | sed -n 4p)
  if [ "$name" != "$(basename "$file" .md)" ]; then
    echo "$file: name '$name' does not match the file name"; status=1
  fi
  if ! printf '%s\n' "$(basename "$file" .md)" | grep -Eq "$AGENT_NAME"; then
    echo "$file: name '$(basename "$file" .md)' must be kebab case and end in a job role (engineer, scientist, architect, reviewer, designer, intern)"; status=1
  fi
  if [ -z "$desc" ]; then
    echo "$file: missing description; Claude uses it to decide when to delegate"; status=1
  fi
  if [ -z "$hook" ]; then
    echo "$file: no limit-agents.pl hook in its frontmatter; copy the hooks block from another agent"; status=1
  fi
  # Every agent opens with a purpose paragraph and has the same sections, so the main session
  # finds its scope, hand-offs and stop rules in the same place in each one. Other sections
  # may sit between them.
  awk -v file="$file" -v required="$AGENT_SECTIONS" -v q="'" '
    NR == 1 { next }
    !body { if ($0 == "---") body = 1; next }
    /^## / { if (!seen_heading) seen_heading = 1; headings[++n] = $0; next }
    !seen_heading && NF && !/^#/ { purpose = 1 }
    END {
      bad = 0
      if (!purpose) { print file ": no purpose paragraph before the first section; start with \"You are the ...\""; bad = 1 }
      k = split(required, want, "|")
      i = 1
      for (h = 1; h <= n && i <= k; h++) if (headings[h] == want[i]) i++
      if (i <= k) {
        found = 0
        for (h = 1; h <= n; h++) if (headings[h] == want[i]) found = 1
        if (found) print file ": section " q want[i] q " is out of order; agents need these sections in this order: " required
        else       print file ": missing section " q want[i] q "; agents need these sections in this order: " required
        bad = 1
      }
      exit bad
    }
  ' "$file" || status=1
done < <(git ls-files -z -- 'agents/*.md')

# Skill folders in skills/: Claude Code loads skills/<name>/SKILL.md, finds it by its name and
# decides when to use it from its description, which it cuts at 1024 characters.
SKILL_DESC_LIMIT=1024
# Steps only the main session takes: git that changes history, branches or a remote, gh, and
# asking the user. A line that forbids the step, such as "Never git push", does not count.
PROCEDURE_STEP='\bgit (commit|push|tag|merge|rebase|reset|checkout|switch|branch|cherry-pick|revert|stash)\b|\bgh [a-z]|\bask (the user|me|you)\b|confirm with the user|AskUserQuestion'
FORBIDS="\b(never|do not|don't|must not)\b"
while IFS= read -r dir; do
  file="$dir/SKILL.md"
  if ! printf '%s\n' "$(basename "$dir")" | grep -Eq "$SKILL_NAME"; then
    echo "$dir: name must be one lowercase word"; status=1
  fi
  if ! git ls-files --error-unmatch -- "$file" > /dev/null 2>&1; then
    echo "$dir: no SKILL.md; each skill folder needs one"; status=1; continue
  fi
  front=$(awk '
    NR == 1 { if ($0 != "---") exit; next }
    $0 == "---" { closed = 1; exit }
    /^name:/        { sub(/^name:[ \t]*/, "");        name = $0 }
    /^description:/ { sub(/^description:[ \t]*/, ""); desc = $0 }
    END { if (closed) printf "closed\n%s\n%s\n", name, desc }
  ' "$file")
  if [ -z "$front" ]; then
    echo "$file: no frontmatter; start the file with --- lines around name and description"
    status=1; continue
  fi
  name=$(printf '%s\n' "$front" | sed -n 2p)
  desc=$(printf '%s\n' "$front" | sed -n 3p)
  if [ "$name" != "$(basename "$dir")" ]; then
    echo "$file: name '$name' does not match the folder name"; status=1
  fi
  # Count characters, not bytes, so a description with non-ASCII text is measured fairly.
  length=$(printf '%s' "$desc" | perl -CI -e 'local $/; my $s = <STDIN> // ""; print length $s')
  if [ "$length" -eq 0 ]; then
    echo "$file: missing description; Claude uses it to decide when to load the skill"; status=1
  elif [ "$length" -gt "$SKILL_DESC_LIMIT" ]; then
    echo "$file: description has $length characters; keep it to $SKILL_DESC_LIMIT"; status=1
  fi
  # Each skill says who may run it, in exactly one line. A procedure skill asks the user,
  # commits, pushes or runs gh, which subagents never do. A method skill has none of those
  # steps, so agents may load it too.
  body=$(awk 'n >= 2; /^---$/ && n < 2 { n++ }' "$file")
  procedure=$(printf '%s\n' "$body" | grep -c '^Main session only\.' || true)
  method=$(printf '%s\n' "$body" | grep -c '^Agents may use this skill\.' || true)
  if [ $((procedure + method)) -ne 1 ]; then
    echo "$file: say who may run it, in one line: 'Main session only.' or 'Agents may use this skill.'"; status=1
  elif [ "$method" -eq 1 ]; then
    # Every file in a method skill's folder, since SKILL.md may send the agent to another one.
    while IFS= read -r part; do
      text=$(if [ "$part" = "$file" ]; then printf '%s\n' "$body"; else cat "$part"; fi)
      if printf '%s\n' "$text" | grep -Eiv "$FORBIDS" | grep -Eiq "$PROCEDURE_STEP"; then
        echo "$part: a method skill has a git, gh or ask-the-user step; mark it 'Main session only.' or move the step out"; status=1
      fi
    done < <(git ls-files -- "$dir/")
  fi
done < <(git ls-files -- 'skills/*/*' | awk -F/ '{ print $1 "/" $2 }' | sort -u)

# templates/LESSONS.md: the retro skill copies it into a project, so when templates/ exists it
# must hold the three sections in order. This repo keeps no process files of its own.
LESSONS_SECTIONS='## Lessons|## Patterns|## Anti-patterns'
if [ -n "$(git ls-files -- templates/)" ]; then
  if ! git ls-files --error-unmatch -- templates/LESSONS.md > /dev/null 2>&1; then
    echo "templates/LESSONS.md: missing; the retro skill starts a project's LESSONS.md from it"; status=1
  else
    got=$(tr -d '\r' < templates/LESSONS.md | { grep -E "^($LESSONS_SECTIONS)\$" || true; } | paste -sd '|' -)
    if [ "$got" != "$LESSONS_SECTIONS" ]; then
      echo "templates/LESSONS.md: needs the sections '## Lessons', '## Patterns' and '## Anti-patterns', in that order"; status=1
    fi
  fi
fi
if git ls-files --error-unmatch -- LESSONS.md > /dev/null 2>&1; then
  echo "LESSONS.md: this repo keeps no LESSONS.md of its own; the template lives in templates/"; status=1
fi

# Hooks in hooks/ (not hooks/lib/): a verb and an object, such as guard-main.pl, so the name says
# what the hook does. Each one has its own test file, which CI runs with the others.
while IFS= read -r file; do
  base=$(basename "$file" .pl)
  if ! printf '%s\n' "$base" | grep -Eq "$HOOK_NAME"; then
    echo "$file: name must be a verb and an object in lowercase kebab case, such as guard-main.pl"; status=1
  fi
  test_file="tests/$(printf '%s' "$base" | tr - _)_test.sh"
  if ! git ls-files --error-unmatch -- "$test_file" > /dev/null 2>&1; then
    echo "$file: no test file $test_file"; status=1
  fi
done < <(git ls-files -- 'hooks/*.pl' | awk -F/ 'NF == 2')

# A hook skips a policy rule that does not compile, so one typo cannot stop every command.
# Catch the typo here instead. The rule is the text before "  # reason".
while IFS= read -r file; do
  perl -ne '
    next if /^\s*(?:#|$)/;
    s/\r?\n\z//;
    my $p = /^(.*?)\s{2,}#\s/ ? $1 : $_;
    unless (eval { qr/$p/; 1 }) { print "$ARGV:$.: rule does not compile: $p\n"; $bad = 1 }
    END { exit($bad ? 1 : 0) }
  ' "$file" || status=1
done < <(git ls-files -- 'hooks/*.policy')

# Claude Code reads a permission rule that ends in :* as the old prefix syntax. If the rule has
# another * before that, the * stops being a wildcard and the rule matches almost nothing.
# A plain prefix rule such as Bash(npm run:*) is fine. Check the README's settings examples.
if [ -f README.md ]; then
  perl -ne '
    while (/"((?:Bash|Read|Edit|Write|WebFetch)\([^"]*\*[^"]*:\*\))"/g) {
      print "README.md:$.: permission rule $1 mixes * with a trailing :*, so Claude Code reads it as a literal prefix; end it with ** instead\n";
      $bad = 1;
    }
    END { exit($bad ? 1 : 0) }
  ' README.md || status=1
fi

[ "$status" -eq 0 ] && echo "All checks passed."
exit "$status"
