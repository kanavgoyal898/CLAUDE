#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "a dated LOG.md entry in
# each PR a session opens": it blocks `gh pr create` when the repo has a LOG.md and the
# branch's commits since its base do not change it. The pr skill writes the entry; this hook
# catches a PR opened without it. Exit 2 blocks the command and shows stderr to Claude.
#
# It is a backstop, not a gate: when it cannot tell the repo, the base or the branch, it lets
# the command run, because a missing log entry is easy to add after the PR opens.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use File::Basename qw(basename);

my $LOG = 'LOG.md';
my $DEFAULT_BASES = [qw(main master)];

my ($command, $cwd) = BashCommand::read_input() or exit 0;
for my $cmd (BashCommand::commands($command, $cwd)) {
    my @w = @{ $cmd->{words} };
    next unless @w >= 3 && basename($w[0]) eq 'gh' && $w[1] eq 'pr' && $w[2] eq 'create';
    check($cmd);
}
exit 0;

sub check {
    my ($cmd) = @_;
    my $dir = $cmd->{dir};
    if (!defined $dir) {                                 # fail closed, as the other hooks do
        print STDERR "Blocked by require-log: cannot tell which repo \"gh pr create\" runs in, so its $LOG\n",
            "cannot be checked. A path in the command depends on a value only the shell knows, or a\n",
            "subshell changed the folder. Run it as its own command, or cd to the repo's absolute path.\n";
        exit 2;
    }
    return unless -d $dir;
    my @where = ('-C', $dir);
    my $top = line(\@where, 'rev-parse', '--show-toplevel');
    return unless length $top;
    # LOG.md lives at the root, and git reads a path relative to the folder it runs in.
    @where = ('-C', $top);

    my ($base, $head) = flags(@{ $cmd->{words} }[3 .. $#{ $cmd->{words} }]);
    $head = 'HEAD' unless defined $head && length $head;
    return unless ref_ok(\@where, $head);
    # A repo without a LOG.md at the PR's head has no log rule to back up.
    return unless length line(\@where, 'rev-parse', '--verify', '--quiet', "$head:$LOG");

    my $base_ref = base_ref(\@where, $base);
    return unless defined $base_ref;
    my $fork = line(\@where, 'merge-base', $base_ref, $head);
    return unless length $fork;
    my $changed = BashCommand::git_out(\@where, 'diff', '--name-only', $fork, $head, '--', $LOG);
    return if $changed =~ /\S/;

    my $dirty = BashCommand::git_out(\@where, 'status', '--porcelain', '--', $LOG) =~ /\S/;
    print STDERR "Blocked by require-log: this PR does not change $LOG since $base_ref.\n",
        "Your rules say each PR a session opens adds a dated $LOG entry: what was done, what was\n",
        "learned, what failed. Use the pr skill, or add a dated entry at the end of LOG.md,\n",
        "commit it on this branch and push, then run gh pr create again.\n",
        $dirty ? "Your $LOG changes are not committed yet, so the PR would not include them.\n" : "";
    exit 2;
}

# The --base and --head values of gh pr create: as a separate word, after =, or attached to -B or -H.
sub flags {
    my @args = @_;
    my ($base, $head);
    while (@args) {
        my $arg = shift @args;
        if    ($arg eq '--base' || $arg eq '-B') { $base = shift @args }
        elsif ($arg =~ /^(?:--base=|-B=?)(.+)$/s) { $base = $1 }   # --base=x, -Bx, -B=x
        elsif ($arg eq '--head' || $arg eq '-H') { $head = shift @args }
        elsif ($arg =~ /^(?:--head=|-H=?)(.+)$/s) { $head = $1 }
    }
    $head =~ s/^[^:]+:// if defined $head;              # owner:branch -> branch
    return ($base, $head);
}

# The ref to compare against: the remote copy of the base when there is one, since that is
# what the PR merges into. Without --base, gh uses the default branch, which origin/HEAD names.
sub base_ref {
    my ($where, $base) = @_;
    my @names = defined $base && length $base ? ($base) : ();
    if (!@names) {
        my $default = line($where, 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD');
        $default =~ s{^origin/}{};
        @names = length $default ? ($default) : @$DEFAULT_BASES;
    }
    for my $name (@names) {
        for my $ref ("origin/$name", $name) {
            return $ref if ref_ok($where, $ref);
        }
    }
    return undef;
}

sub ref_ok {
    my ($where, $ref) = @_;
    return length line($where, 'rev-parse', '--verify', '--quiet', "$ref^{object}");
}

sub line {
    my ($where, @args) = @_;
    my ($first) = split /\n/, BashCommand::git_out($where, @args);
    return $first // '';
}
