package PrRange;
# Shared by the hooks that check a PR before `gh pr create` opens it: find the repo, the branch
# the PR comes from, the base it merges into, and the commit where the branch left the base.
# The hook then compares the base and the branch as it needs.
use strict;
use warnings;
use BashCommand;
use File::Basename qw(basename);

my $DEFAULT_BASES = [qw(main master)];

# gh pr create options that take a value, short and long, so a value such as a body that
# starts with -t is never read as another option. The ones the hooks read are named.
my %VALUE_OPTS = (
    '-t' => 'title', '--title' => 'title', '-B' => 'base', '--base' => 'base', '-H' => 'head', '--head' => 'head',
    map { $_ => '' } qw(-b --body -F --body-file -a --assignee -l --label -m --milestone -p --project
                        -r --reviewer -T --template -R --repo --recover),
);

# For a `gh pr create` command, or its alias `gh pr new`, the index of its first option;
# otherwise 0. gh's -R or --repo may come before pr.
sub is_create {
    my ($cmd) = @_;
    my @w = @{ $cmd->{words} };
    return 0 unless @w && basename($w[0]) eq 'gh';
    my $i = 1;
    while ($i < @w && $w[$i] =~ /^-/) { $i += $w[$i] =~ /^(?:-R|--repo)$/ ? 2 : 1 }
    return 0 unless ($w[$i] // '') eq 'pr' && ($w[$i + 1] // '') =~ /^(?:create|new)$/;
    return $i + 2;
}

# The options of a gh pr create command, from is_create.
sub create_args {
    my ($cmd) = @_;
    my $start = is_create($cmd) or return ();
    return @{ $cmd->{words} }[$start .. $#{ $cmd->{words} }];
}

# The PR as { where => [git args], head, base_ref, fork }, or undef when there is no
# repo, branch or base to compare. A folder the hook cannot know blocks, as the other hooks do;
# hook names the hook and what the thing it cannot check.
sub range {
    my ($cmd, $hook, $what) = @_;
    my $dir = $cmd->{dir};
    block_unknown_repo($hook, " $what\ncannot be checked.") unless defined $dir;
    return unless -d $dir;
    my $top = BashCommand::git_line(['-C', $dir], 'rev-parse', '--show-toplevel');
    return unless length $top;
    # git reads a path relative to the folder it runs in, so run it from the root.
    my @where = ('-C', $top);
    my ($base, $head) = @{ flags(create_args($cmd)) }{qw(base head)};
    $head = 'HEAD' unless defined $head && length $head;
    return unless ref_ok(\@where, $head);
    my $base_ref = base_ref(\@where, $base);
    return unless defined $base_ref;
    my $fork = BashCommand::git_line(\@where, 'merge-base', $base_ref, $head);
    return unless length $fork;
    return { where => \@where, head => $head, base_ref => $base_ref, fork => $fork };
}

# The title, base and head of gh pr create, as { title, base, head }: each as a separate word,
# after =, or attached to its short option, as in -Bmain or -t=x. Every value-taking option
# skips its value, so `--body "-t docs"` sets no title. The last one given wins, as in gh.
sub flags {
    my @args = @_;
    my %got;
    while (@args) {
        my $arg = shift @args;
        last if $arg eq '--';
        if (exists $VALUE_OPTS{$arg}) {
            my $value = shift @args;
            $got{ $VALUE_OPTS{$arg} } = $value if length $VALUE_OPTS{$arg};
        } elsif ($arg =~ /^(--[a-z-]+)=(.*)$/s && exists $VALUE_OPTS{$1}) {
            $got{ $VALUE_OPTS{$1} } = $2 if length $VALUE_OPTS{$1};
        } elsif ($arg =~ /^(-[a-zA-Z])=?(.+)$/s && exists $VALUE_OPTS{$1}) {
            $got{ $VALUE_OPTS{$1} } = $2 if length $VALUE_OPTS{$1};
        }
    }
    delete $got{''};
    $got{head} =~ s/^[^:]+:// if defined $got{head};     # owner:branch -> branch
    return \%got;
}

# The ref to compare against: the remote copy of the base when there is one, since that is
# what the PR merges into. Without --base, gh uses the default branch, which origin/HEAD names.
sub base_ref {
    my ($where, $base) = @_;
    my @names = defined $base && length $base ? ($base) : ();
    if (!@names) {
        my $default = BashCommand::git_line($where, 'symbolic-ref', '--quiet', '--short', 'refs/remotes/origin/HEAD');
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
    return length BashCommand::git_line($where, 'rev-parse', '--verify', '--quiet', "$ref^{object}");
}

# Block a gh pr create whose folder the hook cannot know, with the same advice from every PR
# hook. $result ends the first line and starts the second, as each hook has always worded it.
sub block_unknown_repo {
    my ($hook, $result) = @_;
    print STDERR "Blocked by $hook: cannot tell which repo \"gh pr create\" runs in, so its$result",
        " A path in the command depends on a value only the shell knows, or a\n",
        "subshell changed the folder. Run it as its own command, or cd to the repo's absolute path.\n";
    exit 2;
}

# Whether the work tree has uncommitted changes to $path, so a block can say the fix is not
# committed yet. The repo's config must not run a command through git status, so fsmonitor is off.
sub dirty {
    my ($where, $path) = @_;
    return BashCommand::git_out($where, '-c', 'core.fsmonitor=false', '--no-optional-locks',
                                'status', '--porcelain', '--', $path) =~ /\S/;
}

1;
