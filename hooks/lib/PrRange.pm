package PrRange;
# Shared by the hooks that check a PR before `gh pr create` opens it: find the repo, the branch
# the PR comes from, the base it merges into, and the commit where the branch left the base.
# The hook then compares the base and the branch as it needs.
use strict;
use warnings;
use BashCommand;
use File::Basename qw(basename);

my $DEFAULT_BASES = [qw(main master)];

# True for a `gh pr create` command.
sub is_create {
    my ($cmd) = @_;
    my @w = @{ $cmd->{words} };
    return @w >= 3 && basename($w[0]) eq 'gh' && $w[1] eq 'pr' && $w[2] eq 'create';
}

# The PR as { where => [git args], top, head, base_ref, fork }, or undef when there is no
# repo, branch or base to compare. A folder the hook cannot know blocks, as the other hooks do;
# hook names the hook and what the thing it cannot check.
sub range {
    my ($cmd, $hook, $what) = @_;
    my $dir = $cmd->{dir};
    if (!defined $dir) {
        print STDERR "Blocked by $hook: cannot tell which repo \"gh pr create\" runs in, so its $what\n",
            "cannot be checked. A path in the command depends on a value only the shell knows, or a\n",
            "subshell changed the folder. Run it as its own command, or cd to the repo's absolute path.\n";
        exit 2;
    }
    return unless -d $dir;
    my $top = line(['-C', $dir], 'rev-parse', '--show-toplevel');
    return unless length $top;
    # git reads a path relative to the folder it runs in, so run it from the root.
    my @where = ('-C', $top);
    my ($base, $head) = flags(@{ $cmd->{words} }[3 .. $#{ $cmd->{words} }]);
    $head = 'HEAD' unless defined $head && length $head;
    return unless ref_ok(\@where, $head);
    my $base_ref = base_ref(\@where, $base);
    return unless defined $base_ref;
    my $fork = line(\@where, 'merge-base', $base_ref, $head);
    return unless length $fork;
    return { where => \@where, top => $top, head => $head, base_ref => $base_ref, fork => $fork };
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

1;
