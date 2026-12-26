#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It blocks `git commit` while the repo is on
# main or master, and `git push` that would update main or master. Exit 2 blocks the command
# and shows stderr to Claude; exit 0 lets it run.
#
# This is a guardrail, not a security boundary: it reads the command as text, so an alias or
# a script that runs git inside can get past it. Branch protection on GitHub is the backstop.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;

my %PROTECTED = map { $_ => 1 } qw(main master);
my %PUSH_OPTS_WITH_VALUE = map { $_ => 1 } qw(-o --push-option --repo --receive-pack --exec);

my ($command, $cwd) = BashCommand::read_input() or exit 0;
for my $cmd (BashCommand::commands($command, $cwd)) {
    hidden($cmd) if BashCommand::hidden_command($cmd, qr/ (?:commit|push) /);
    check_git($cmd) if BashCommand::is_git($cmd);
}
exit 0;

sub first_line {
    my ($where, @args) = @_;
    my ($line) = split /\n/, BashCommand::git_out($where, @args);
    return $line // '';
}

sub check_git {
    my ($cmd) = @_;
    my $git = BashCommand::git_parts($cmd);
    my $sub = $git->{sub};
    xargs('git') if !defined $sub && $cmd->{xargs};         # xargs gives git its subcommand
    return unless defined $sub && ($sub eq 'commit' || $sub eq 'push');
    unknown("git $sub") if $git->{unknown};
    # xargs adds arguments from its stdin, so the branch a push names is not known.
    xargs("git $sub") if $sub eq 'push' && $cmd->{xargs};
    my @where = @{ $git->{where} };
    return unless @where;                                # not a repo: git itself will fail
    my $name = $git->{name};
    my $branch = first_line(\@where, 'symbolic-ref', '--quiet', '--short', 'HEAD');

    if ($sub eq 'commit') {
        block("git commit", $branch, $name) if $PROTECTED{$branch};
        return;
    }

    my @args = @{ $git->{rest} };
    my @positional;
    while (@args) {
        my $arg = shift @args;
        block("git push $arg", 'every branch', $name) if $arg =~ /^--(?:mirror|all|branches)$/;
        if ($PUSH_OPTS_WITH_VALUE{$arg}) { shift @args; next }
        next if $arg =~ /^-/;
        push @positional, $arg;
    }
    my (undef, @refspecs) = @positional;                 # the first one is the remote
    if (!@refspecs) {
        # Where a bare push goes depends on push.default and the upstream, so ask git.
        my $target = first_line(\@where, 'rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{push}');
        $target =~ s{^[^/]+/}{} if length $target;         # origin/main -> main
        $target = $branch unless length $target;
        block("git push", $target, $name) if $PROTECTED{$target} || $PROTECTED{$branch};
        return;
    }
    for my $spec (@refspecs) {
        (my $dst = $spec) =~ s/^\+//;
        $dst = $1 if $dst =~ /:(.*)$/;
        $dst = $branch if $dst eq 'HEAD' || $dst eq '@';
        $dst =~ s{^refs/heads/}{};
        block("git push $spec", $dst, $name) if $PROTECTED{$dst};
    }
}

sub block {
    my ($what, $target, $repo) = @_;
    print STDERR "Blocked by guard-main: \"$what\" would change $target in $repo.\n",
        "Your rules say never to commit to main directly. Create a feature branch first,\n",
        "for example: git switch -c feat/<name>. Then commit there and open a PR.\n";
    exit 2;
}

sub hidden {
    my ($cmd) = @_;
    print STDERR "Blocked by guard-main: cannot tell what \"$cmd->{words}[0]\" runs. Its name comes from a\n",
        "value only the shell knows, inside eval, sh -c or \$( ), and the command names a commit or a push.\n",
        "Run git by name, as its own command.\n";
    exit 2;
}

sub xargs {
    my ($what) = @_;
    print STDERR "Blocked by guard-main: cannot tell what \"$what\" does under xargs, which adds\n",
        "arguments from its input. Run git as its own command, with the subcommand and branch named.\n";
    exit 2;
}

sub unknown {
    my ($what) = @_;
    print STDERR "Blocked by guard-main: cannot tell which repo \"$what\" runs in. A path in the\n",
        "command depends on a value only the shell knows, such as \$(mktemp -d), or a subshell\n",
        "changed the folder. Run it as its own command, or with the repo's absolute path:\n",
        "cd /abs/path or git -C /abs/path.\n";
    exit 2;
}
