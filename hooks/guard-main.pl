#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It blocks `git commit` while the repo is on
# main or master, and `git push` that would update main or master. Exit 2 blocks the command
# and shows stderr to Claude; exit 0 lets it run.
#
# This is a guardrail, not a security boundary: it reads the command as text, so an alias or
# a script that runs git inside can get past it. Branch protection on GitHub is the backstop.
use strict;
use warnings;
use JSON::PP qw(decode_json);
use Text::ParseWords qw(shellwords);
use Cwd qw(getcwd);
use File::Spec;

my @PROTECTED = qw(main master);
my %PROTECTED = map { $_ => 1 } @PROTECTED;

# git options that take a separate value, so the value is not read as the subcommand.
my %GIT_OPTS_WITH_VALUE = map { $_ => 1 } qw(-C -c --git-dir --work-tree --namespace --exec-path);
my %PUSH_OPTS_WITH_VALUE = map { $_ => 1 } qw(-o --push-option --repo --receive-pack --exec);

my $raw = do { local $/; <STDIN> } // '';
my $input = eval { decode_json($raw) };
exit 0 unless ref $input eq 'HASH';                     # unreadable input: never block everything
exit 0 unless ($input->{tool_name} // '') eq 'Bash';
my $command = $input->{tool_input}{command};
exit 0 unless defined $command && length $command;

my $dir = $input->{cwd} // getcwd();

# Split on shell separators. Quoted separators are rare in git commands; a miss only lets
# a command run, which the GitHub branch protection still catches.
for my $segment (split /&&|\|\||;|\||\n/, $command) {
    my @words = shellwords($segment);
    shift @words while @words && $words[0] =~ /^[A-Za-z_][A-Za-z0-9_]*=/;  # FOO=bar prefix
    next unless @words;

    if ($words[0] eq 'cd') {
        $dir = resolve($dir, $words[1] // $ENV{HOME});
        next;
    }
    next unless $words[0] eq 'git';
    check_git($dir, @words[1 .. $#words]);
}
exit 0;

sub resolve {
    my ($base, $path) = @_;
    $path =~ s{^~(?=/|$)}{$ENV{HOME}};
    return File::Spec->file_name_is_absolute($path) ? $path : File::Spec->catdir($base, $path);
}

sub current_branch {
    my ($repo) = @_;
    return '' unless -d $repo;
    open(my $fh, '-|', 'git', '-C', $repo, 'symbolic-ref', '--quiet', '--short', 'HEAD') or return '';
    my $branch = <$fh> // '';
    close $fh;
    chomp $branch;
    return $branch;
}

sub check_git {
    my ($repo, @args) = @_;
    my $sub;
    while (@args) {
        my $arg = shift @args;
        if ($arg eq '-C') { $repo = resolve($repo, shift(@args) // '.'); next }
        if ($GIT_OPTS_WITH_VALUE{$arg}) { shift @args; next }
        next if $arg =~ /^-/;
        $sub = $arg;
        last;
    }
    return unless defined $sub;

    my $branch = current_branch($repo);
    if ($sub eq 'commit') {
        block("git commit", $branch, $repo) if $PROTECTED{$branch};
        return;
    }
    return unless $sub eq 'push';

    my @positional;
    while (@args) {
        my $arg = shift @args;
        if ($arg eq '--mirror' || $arg eq '--all' || $arg eq '--branches') {
            block("git push $arg", 'every branch', $repo);
        }
        if ($PUSH_OPTS_WITH_VALUE{$arg}) { shift @args; next }
        next if $arg =~ /^-/;
        push @positional, $arg;
    }
    my (undef, @refspecs) = @positional;               # the first one is the remote
    if (!@refspecs) {
        block("git push", $branch, $repo) if $PROTECTED{$branch};
        return;
    }
    for my $spec (@refspecs) {
        (my $dst = $spec) =~ s/^\+//;
        $dst = $1 if $dst =~ /:(.*)$/;
        $dst = $branch if $dst eq 'HEAD';
        $dst =~ s{^refs/heads/}{};
        block("git push $spec", $dst, $repo) if $PROTECTED{$dst};
    }
}

sub block {
    my ($what, $target, $repo) = @_;
    print STDERR "Blocked by guard-main: \"$what\" would change $target in $repo.\n",
        "Your rules say never to commit to main directly. Create a feature branch first,\n",
        "for example: git switch -c feat/<name>. Then commit there and open a PR.\n";
    exit 2;
}
