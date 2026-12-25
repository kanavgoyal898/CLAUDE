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
use Cwd qw(getcwd);
use File::Spec;
use File::Basename qw(basename);

my %PROTECTED = map { $_ => 1 } qw(main master);

# Words that run the command after them, so `exec git commit` is still a git commit.
my %WRAPPERS = map { $_ => 1 } qw(exec command builtin env nohup time sudo { ! if then else elif do while until);

# git global options that take a separate value, so the value is not read as the subcommand.
my %GIT_OPTS_WITH_VALUE = map { $_ => 1 } qw(-c --config-env --namespace --exec-path --super-prefix --work-tree);
my %PUSH_OPTS_WITH_VALUE = map { $_ => 1 } qw(-o --push-option --repo --receive-pack --exec);

my $raw = do { local $/; <STDIN> } // '';
my $input = eval { decode_json($raw) };
exit 0 unless ref $input eq 'HASH';                     # unreadable input: never block everything
exit 0 unless ($input->{tool_name} // '') eq 'Bash';
my $command = $input->{tool_input}{command};
exit 0 unless defined $command && length $command;

my $dir = $input->{cwd} // getcwd();   # undef once a cd goes somewhere the hook cannot know
my $prev_dir = $dir;
my %vars;

for my $words (segments($command)) {
    my @w = @$words;
    # Assignments: remember NAME=value for later $NAME, and skip them as a command prefix.
    while (@w && $w[0] =~ /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/s) {
        $vars{$1} = $2;
        shift @w;
    }
    while (@w && $WRAPPERS{$w[0]}) {
        my $wrapper = shift @w;
        shift @w while $wrapper eq 'env' && @w && ($w[0] =~ /^-/ || $w[0] =~ /^[A-Za-z_][A-Za-z0-9_]*=/);
    }
    next unless @w;

    if ($w[0] eq 'cd') {
        shift @w;
        shift @w while @w && $w[0] =~ /^-[LPe@]+$/;
        my $target = $w[0] // $ENV{HOME};
        my $new = $target eq '-' ? $prev_dir : resolve($dir, $target);
        ($prev_dir, $dir) = ($dir, $new);
        next;
    }
    next unless basename($w[0]) eq 'git';
    check_git($dir, @w[1 .. $#w]);
}
exit 0;

# Split a command into simple commands, each a list of unquoted words. Separators count only
# outside quotes, and the bodies of top-level heredocs are skipped.
sub segments {
    my ($s) = @_;
    my (@segments, @words, @heredocs);
    my ($word, $in_word) = ('', 0);
    my $finish_word = sub { push @words, $word if $in_word; ($word, $in_word) = ('', 0) };
    my $finish_segment = sub { $finish_word->(); push @segments, [@words] if @words; @words = () };
    my $i = 0;
    my $n = length $s;
    while ($i < $n) {
        my $c = substr($s, $i, 1);
        if ($c eq "'") {
            my $end = index($s, "'", $i + 1);
            $end = $n if $end < 0;
            $word .= substr($s, $i + 1, $end - $i - 1);
            $in_word = 1;
            $i = $end + 1;
        } elsif ($c eq '"') {
            $i++;
            while ($i < $n && substr($s, $i, 1) ne '"') {
                my $d = substr($s, $i, 1);
                if ($d eq '\\' && $i + 1 < $n) { $word .= substr($s, $i + 1, 1); $i += 2; next }
                $word .= $d;
                $i++;
            }
            $in_word = 1;
            $i++;
        } elsif ($c eq '\\' && $i + 1 < $n) {
            my $next = substr($s, $i + 1, 1);
            $word .= $next unless $next eq "\n";
            $in_word = 1 unless $next eq "\n";
            $i += 2;
        } elsif (substr($s, $i) =~ /^<<-?\s*(['"]?)([A-Za-z0-9_]+)\1/) {
            push @heredocs, $2;                          # the body starts after this line
            $i += length $&;
        } elsif ($c eq "\n") {
            $finish_segment->();
            $i++;
            for my $delim (@heredocs) {                 # skip each body up to its end line
                my $rest = substr($s, $i);
                if ($rest =~ /^(.*?)^\t*\Q$delim\E[ \t]*(?:\n|\z)/ms) { $i += length $& }
                else { $i = $n }
            }
            @heredocs = ();
        } elsif ($c =~ /[;&|()]/) {
            $finish_segment->();
            $i++;
        } elsif ($c =~ /\s/) {
            $finish_word->();
            $i++;
        } else {
            $word .= $c;
            $in_word = 1;
            $i++;
        }
    }
    $finish_segment->();
    return @segments;
}

# Expand ~ and $NAME from earlier assignments or the environment. undef means the path
# depends on something the hook cannot know, such as $(mktemp -d).
sub expand {
    my ($path) = @_;
    $path =~ s{^~(?=/|$)}{$ENV{HOME} // '~'}e;
    $path =~ s/\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)/
        my $name = $1 \/\/ $2; $vars{$name} \/\/ $ENV{$name} \/\/ "\0"/ge;
    return undef if $path =~ /[\0\$`]/;
    return $path;
}

sub resolve {
    my ($base, $path) = @_;
    return undef unless defined $base;
    $path = expand($path);
    return undef unless defined $path;
    return File::Spec->file_name_is_absolute($path) ? $path : File::Spec->catdir($base, $path);
}

sub git_out {
    my ($where, @args) = @_;
    # git's own errors (not a repo, no upstream) are expected here and are not for Claude.
    open(my $saved_err, '>&', \*STDERR) or return '';
    open(STDERR, '>', File::Spec->devnull) or return '';
    my $ok = open(my $fh, '-|', 'git', @$where, @args);
    open(STDERR, '>&', $saved_err);
    return '' unless $ok;
    my $out = <$fh> // '';
    close $fh;
    chomp $out;
    return $out;
}

sub check_git {
    my ($repo, @args) = @_;
    my $git_dir;
    my $sub;
    while (@args) {
        my $arg = shift @args;
        if ($arg eq '-C')                { $repo = resolve($repo, shift(@args) // '.'); next }
        if ($arg =~ /^-C(.+)$/s)         { $repo = resolve($repo, $1); next }
        if ($arg eq '--git-dir')         { $git_dir = resolve($repo, shift(@args) // '.') // "\0"; next }
        if ($arg =~ /^--git-dir=(.*)$/s) { $git_dir = resolve($repo, $1) // "\0"; next }
        if ($GIT_OPTS_WITH_VALUE{$arg})  { shift @args; next }
        next if $arg =~ /^-/;
        $sub = $arg;
        last;
    }
    return unless defined $sub && ($sub eq 'commit' || $sub eq 'push');

    if (!defined $repo || (defined $git_dir && $git_dir eq "\0")) {
        unknown("git $sub");
    }
    my @where = defined $git_dir ? ("--git-dir=$git_dir") : -d $repo ? ('-C', $repo) : ();
    return unless @where;                                # not a repo: git itself will fail
    my $where_name = $git_dir // $repo;
    my $branch = git_out(\@where, 'symbolic-ref', '--quiet', '--short', 'HEAD');

    if ($sub eq 'commit') {
        block("git commit", $branch, $where_name) if $PROTECTED{$branch};
        return;
    }

    my @positional;
    while (@args) {
        my $arg = shift @args;
        block("git push $arg", 'every branch', $where_name) if $arg =~ /^--(?:mirror|all|branches)$/;
        if ($PUSH_OPTS_WITH_VALUE{$arg}) { shift @args; next }
        next if $arg =~ /^-/;
        push @positional, $arg;
    }
    my (undef, @refspecs) = @positional;                 # the first one is the remote
    if (!@refspecs) {
        # Where a bare push goes depends on push.default and the upstream, so ask git.
        my $target = git_out(\@where, 'rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{push}');
        $target =~ s{^[^/]+/}{} if length $target;         # origin/main -> main
        $target = $branch unless length $target;
        block("git push", $target, $where_name) if $PROTECTED{$target} || $PROTECTED{$branch};
        return;
    }
    for my $spec (@refspecs) {
        (my $dst = $spec) =~ s/^\+//;
        $dst = $1 if $dst =~ /:(.*)$/;
        $dst = $branch if $dst eq 'HEAD' || $dst eq '@';
        $dst =~ s{^refs/heads/}{};
        block("git push $spec", $dst, $where_name) if $PROTECTED{$dst};
    }
}

sub block {
    my ($what, $target, $repo) = @_;
    print STDERR "Blocked by guard-main: \"$what\" would change $target in $repo.\n",
        "Your rules say never to commit to main directly. Create a feature branch first,\n",
        "for example: git switch -c feat/<name>. Then commit there and open a PR.\n";
    exit 2;
}

sub unknown {
    my ($what) = @_;
    print STDERR "Blocked by guard-main: cannot tell which repo \"$what\" runs in, because a\n",
        "path in the command depends on a value only the shell knows, such as \$(mktemp -d).\n",
        "Run it again with the repo's absolute path, or with git -C <path>.\n";
    exit 2;
}
