#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "no emoji anywhere":
# before `git commit` it checks the message and the lines being added, and before `gh pr` or
# `gh issue` create, edit, comment, review or merge, `gh release` create, edit or upload,
# `gh gist` create or edit, and `gh api` it checks the text and the files they publish. Exit 2 blocks the
# command and shows stderr to Claude; exit 0 lets it run.
#
# The emoji test matches scripts/check.sh: a character with emoji presentation by default,
# a pictograph followed by U+FE0F, or the keycap mark U+20E3. Text symbols such as check
# marks, arrows and stars are allowed.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use ChangeScan;

my $EMOJI = qr/\p{Emoji_Presentation}|\p{Extended_Pictographic}\x{FE0F}|\x{20E3}/;

my ($command, $cwd) = BashCommand::read_input() or exit 0;
ChangeScan::scan($command, $cwd, {
    text => sub {
        my ($what, $text) = @_;
        my $n = 0;
        for my $line (split /\n/, $text) {
            $n++;
            block($what, $n, $&) if $line =~ $EMOJI;
        }
    },
    line => sub {
        my ($file, $n, $line) = @_;
        block($file, $n, $&) if $line =~ $EMOJI;
    },
});
exit 0;

sub block {
    my ($where, $n, $match) = @_;
    my $codepoint = join ' ', map { sprintf 'U+%04X', ord } split //, $match;
    print STDERR "Blocked by block-emoji: $where contains an emoji (line $n has $codepoint).\n",
        "Your rules say no emoji anywhere: code, docs, commits, PRs or issues. Replace it\n",
        "with words or a plain symbol such as -, * or ->, then run the command again.\n";
    exit 2;
}
