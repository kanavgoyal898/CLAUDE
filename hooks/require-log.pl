#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "a dated LOG.md entry in
# each PR a session opens": it blocks `gh pr create` when the repo has a LOG.md and the
# branch's commits since its base do not change it. The pr skill writes the entry; this hook
# catches a PR opened without it. Exit 2 blocks the command and shows stderr to Claude.
#
# It is a backstop, not a gate: when it cannot tell the base or the branch, it lets the command
# run, because a missing log entry is easy to add after the PR opens. When it cannot tell which
# repo the command runs in, it blocks, as the other hooks do.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use PrRange;

my $LOG = 'LOG.md';

my ($command, $cwd) = BashCommand::read_input() or exit 0;
for my $cmd (BashCommand::commands($command, $cwd)) {
    check($cmd) if PrRange::is_create($cmd);
}
exit 0;

sub check {
    my ($cmd) = @_;
    my $pr = PrRange::range($cmd, 'require-log', $LOG) or return;
    my ($where, $head, $base_ref, $fork) = @$pr{qw(where head base_ref fork)};
    # A repo without a LOG.md at the PR's head has no log rule to back up.
    return unless length PrRange::line($where, 'rev-parse', '--verify', '--quiet', "$head:$LOG");
    my $changed = BashCommand::git_out($where, 'diff', '--name-only', $fork, $head, '--', $LOG);
    return if $changed =~ /\S/;

    # The repo's config must not run a command through git status, so fsmonitor is off.
    my $dirty = BashCommand::git_out($where, '-c', 'core.fsmonitor=false', '--no-optional-locks',
                                     'status', '--porcelain', '--', $LOG) =~ /\S/;
    print STDERR "Blocked by require-log: this PR does not change $LOG since $base_ref.\n",
        "Your rules say each PR a session opens adds a dated $LOG entry: what was done, what was\n",
        "learned, what failed. Use the pr skill, or add a dated entry at the end of LOG.md,\n",
        "commit it on this branch and push, then run gh pr create again.\n",
        $dirty ? "Your $LOG changes are not committed yet, so the PR would not include them.\n" : "";
    exit 2;
}
