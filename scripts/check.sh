#!/usr/bin/env bash
# Repo checks: CLAUDE.md stays under the line limit, and no tracked text file contains emoji.
set -euo pipefail
cd "$(dirname "$0")/.."

LINE_LIMIT=200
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
    my $raw = do { local $/; <$fh> } // "";
    close $fh;
    # UTF-16 text is full of NUL bytes, so -B would call it binary; its byte order mark says otherwise.
    my $encoding = $raw =~ /\A(?:\xFF\xFE|\xFE\xFF)/ ? "UTF-16" : "UTF-8";
    next if $encoding eq "UTF-8" && -B $name;  # skip binary files
    my $text = decode($encoding, $raw);  # malformed bytes become U+FFFD, never fatal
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

[ "$status" -eq 0 ] && echo "All checks passed."
exit "$status"
