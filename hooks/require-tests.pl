#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "new logic and bug fixes
# ship with tests written first": it blocks `gh pr create` for a feat or fix PR that changes code
# but no test file. The type comes from the PR title when the command gives one, otherwise from
# the branch's commits. Docs-only and config-only PRs change no code, so they run, and so do
# other types, such as refactor, whose rule is that the same tests pass. A commit trailer
# `No-Tests: <reason>` lets a PR through, in plain sight of the review. Exit 2 blocks.
#
# It is a backstop, not a gate: a PR it cannot compare runs.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use PrRange;
use File::Basename qw(basename);

# Files that hold code, by extension, and the paths that hold tests.
my $CODE = qr/\.(?:pl|pm|sh|bash|zsh|py|js|jsx|ts|tsx|mjs|cjs|go|rs|rb|java|kt|kts|swift|c|h|cc|cpp|hpp|cs|php|scala|ex|exs|erl|clj|lua|dart|vue|svelte|sql)$/i;
my $TEST = qr{(?:^|/)(?:tests?|__tests__|specs?|testing)/|(?:^|/)test_[^/]*$|[._-](?:test|spec)\.[^/]+$|_test\.[^/]+$}i;
my $NEEDS_TESTS = qr/^(?:feat|fix)(?:\([^)]*\))?!?:/;
my $MAX_SHOWN = 5;                                  # code files named in the message

my ($command, $cwd) = BashCommand::read_input() or exit 0;
for my $cmd (BashCommand::commands($command, $cwd)) {
    check($cmd) if PrRange::is_create($cmd);
}
exit 0;

sub check {
    my ($cmd) = @_;
    my $pr = PrRange::range($cmd, 'require-tests', 'tests') or return;
    my ($where, $head, $base_ref, $fork) = @$pr{qw(where head base_ref fork)};
    my $log = BashCommand::git_out($where, 'log', '--format=%B%x00', "$fork..$head");
    return if $log =~ /^No-Tests:[ \t]*\S/m;
    my $title = title(@{ $cmd->{words} }[3 .. $#{ $cmd->{words} }]);
    my @types = defined $title ? ($title) : map { (split /\n/, $_)[0] // '' } split /\0\n?/, $log;
    return unless grep { /$NEEDS_TESTS/ } @types;

    my @files = grep { length } split /\0/,
        BashCommand::git_out($where, 'diff', '--name-only', '-z', '--no-renames', '--diff-filter=d', $fork, $head);
    return if grep { /$TEST/ } @files;
    my @code = grep { /$CODE/ } @files;
    return unless @code;
    my $shown = join ', ', @code[0 .. ($#code < $MAX_SHOWN - 1 ? $#code : $MAX_SHOWN - 1)];
    $shown .= ' and ' . (@code - $MAX_SHOWN) . ' more' if @code > $MAX_SHOWN;
    print STDERR "Blocked by require-tests: this feat or fix PR changes code ($shown) since $base_ref,\n",
        "but no test file. Your rules say new logic and bug fixes ship with tests written first.\n",
        "Add or change a test that fails without the change, commit it on this branch and push,\n",
        "then run gh pr create again. If no test can cover it, add a commit with the trailer\n",
        "No-Tests: <reason>, and say why in the PR's Known limits.\n";
    exit 2;
}

# The --title value of gh pr create: as a separate word, after =, or attached to -t.
sub title {
    my @args = @_;
    my $title;
    while (@args) {
        my $arg = shift @args;
        if    ($arg eq '--title' || $arg eq '-t') { $title = shift @args }
        elsif ($arg =~ /^(?:--title=|-t=?)(.+)$/s) { $title = $1 }
    }
    return $title;
}
