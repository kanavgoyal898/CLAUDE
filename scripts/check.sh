#!/usr/bin/env bash
# Repo checks: CLAUDE.md stays under the line limit, and no tracked text file contains emoji.
set -euo pipefail
cd "$(dirname "$0")/.."

MAX_LINES=199
status=0

# awk counts a last line that has no trailing newline; wc -l does not.
lines=$(awk 'END { print NR }' CLAUDE.md)
if [ "$lines" -gt "$MAX_LINES" ]; then
  echo "CLAUDE.md has $lines lines; keep it under 200 (it loads into every session)."
  status=1
fi

# A character is an emoji if it has emoji presentation by default (rocket, alarm clock,
# star), or is a pictograph followed by the emoji variation selector U+FE0F (red heart).
# Text symbols such as check marks, arrows, bullets and the trademark sign are allowed.
# File names arrive as data on stdin, never inside the Perl source.
git ls-files -z | perl -0 -e '
  use strict; use warnings; use Encode qw(decode);
  my $bad = 0;
  while (my $name = <STDIN>) {
    chomp $name;
    if (!-f $name) { print "$name: tracked but missing\n"; $bad = 1; next }
    next if -B $name;  # skip binary files
    open(my $fh, "<:raw", $name) or do { print "$name: cannot read: $!\n"; $bad = 1; next };
    my $n = 0;
    while (my $raw = <$fh>) {
      $n++;
      my $line = decode("UTF-8", $raw);  # malformed bytes become U+FFFD, never fatal
      if ($line =~ /\p{Emoji_Presentation}|\p{Extended_Pictographic}\x{FE0F}/) {
        print "$name:$n: contains an emoji\n"; $bad = 1;
      }
    }
  }
  exit $bad;
' || status=1

[ "$status" -eq 0 ] && echo "All checks passed."
exit "$status"
