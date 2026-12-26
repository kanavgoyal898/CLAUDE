#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "new logic and bug fixes
# ship with tests written first": it blocks `gh pr create` for a feat or fix PR that changes code
# but no test file. The type comes from the PR title when the command gives one, otherwise from
# the branch's commits. Docs-only and config-only PRs change no code, so they run, and so do
# other types, such as refactor, whose rule is that the same tests pass. A commit trailer
# `No-Tests: <reason>` lets a PR through, in plain sight of the review. Exit 2 blocks.
#
# It is a backstop, not a gate: a PR it cannot compare runs. When it cannot tell which repo
# the command runs in, it blocks, as the other hooks do.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use PrRange;
use File::Basename qw(basename);

# Files that hold code, by extension, and the paths that hold tests.
my $CODE = qr/\.(?:pl|pm|t|sh|bash|zsh|py|js|jsx|ts|tsx|mjs|cjs|go|rs|rb|java|kt|kts|swift|c|h|cc|cpp|hpp|cs|php|scala|ex|exs|erl|clj|lua|dart|vue|svelte|sql)$/i;
# A test file is a code file in a test folder, or one named the way test runners collect them.
my $TEST = qr{(?:^|/)(?:tests?|t|__tests__|specs?|testing|e2e)/|(?:^|/)test_[^/]*$|[._](?:test|spec|cy)\.[^/]+$|_unittest\.[^/]+$|[a-z0-9]Tests?\.[^/]+$};
my $NEEDS_TESTS = qr/^(?:feat|fix)(?:\([^)]*\))?!?:/i;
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
    # Only a real trailer counts, not a body line that happens to start with No-Tests:.
    my $exempt = BashCommand::git_out($where, 'log', '--format=%(trailers:key=No-Tests,valueonly)', "$fork..$head");
    return if $exempt =~ /\S/;
    my $title = PrRange::flags(PrRange::create_args($cmd))->{title};
    # A title the shell builds, such as "$(git log -1 --format=%s)", is unknown here.
    my $known = defined $title && length $title && $title !~ /\$/;
    my @types = $known ? ($title)
                       : split /\n/, BashCommand::git_out($where, 'log', '--format=%s', "$fork..$head");
    return unless grep { /$NEEDS_TESTS/ } @types;

    my @files = grep { length } split /\0/,
        BashCommand::git_out($where, 'diff', '--name-only', '-z', '--no-renames', '--diff-filter=d', $fork, $head);
    return if grep { /$TEST/ && /$CODE/ } @files;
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
