package BashCommand;
# Shared parsing for the Claude Code hooks in hooks/: read the PreToolUse input, split a Bash
# command into simple commands, follow cd and variables, and parse git's global options.
# It reads the command as text and runs nothing from it.
use strict;
use warnings;
use JSON::PP qw(decode_json);
use Cwd qw(getcwd);
use File::Spec;
use File::Basename qw(basename);

# Words that run the command after them, so `exec git commit` is still a git commit.
my %WRAPPERS = map { $_ => 1 } qw(exec command builtin env nohup time sudo { ! if then else elif do while until);

# git global options that take a separate value, so the value is not read as the subcommand.
my %GIT_OPTS_WITH_VALUE = map { $_ => 1 } qw(-c --config-env --namespace --exec-path --super-prefix --work-tree);

# The most folders a command is checked in after subshells; past it the folder is unknown.
use constant MAX_STATES => 16;
# A variable value that expand() cannot resolve, so a path built from it is unknown.
use constant UNKNOWN_VALUE => '$(unknown)';

# The Bash command and its folder from the hook input on stdin, or nothing for any other
# input. Unreadable input must never block every command.
sub read_input {
    my $raw = do { local $/; <STDIN> } // '';
    my $input = eval { decode_json($raw) };
    return unless ref $input eq 'HASH' && ($input->{tool_name} // '') eq 'Bash';
    my $command = $input->{tool_input}{command};
    return unless defined $command && length $command;
    return ($command, $input->{cwd} // getcwd());
}

# Each simple command as { words => [...], expands => [...], heredoc => text, dir => folder
# or undef, vars => {...} }, with assignments and wrapper words removed and cd applied.
# expands holds one flag per word: true when the shell would expand something in it, such
# as $HOME or $(cmd) outside single quotes. heredoc holds the bodies of heredocs the command
# reads. dir is undef once a cd goes somewhere the hook cannot know.
#
# A cd or an assignment inside ( ) or $( ) ends at its ) in Bash. The parser cannot always
# tell a subshell's ) from another ), such as a case pattern, a comment or ${x//(/}, so at
# each ) it keeps every folder the command may be in: the one inside and each one saved by
# a ( still open. A command is returned once for each folder, so a misread ) or ( can make
# the hooks check more, never less. A variable whose values differ there becomes unknown.
sub commands {
    my ($command, $dir) = @_;
    my @states = ({ dir => $dir, prev => $dir });
    my %vars;
    my (@saved, @out);
    for my $seg (segments($command)) {
        if ($seg->{open}) { push @saved, { states => [map { {%$_} } @states], vars => {%vars} }; next }
        if ($seg->{close}) {
            next unless @saved;
            my $closed = pop @saved;
            my @kept = ($closed, @saved);
            @states = merge_states(@states, map { @{ $_->{states} } } @kept);
            %vars = merge_vars(\%vars, map { $_->{vars} } @kept);
            next;
        }
        my @w = @{ $seg->{words} };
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
            for my $st (@states) {
                my $new = $target eq '-' ? $st->{prev} : resolve($st->{dir}, $target, \%vars);
                ($st->{prev}, $st->{dir}) = ($st->{dir}, $new);
            }
            @states = merge_states(@states);
            next;
        }
        # Words are only ever removed from the front, so the flags of the rest are the last ones.
        my @expands = @{ $seg->{expands} }[-@w .. -1];
        push @out, map { { words => [@w], expands => [@expands], heredoc => $seg->{heredoc},
                           dir => $_->{dir}, vars => {%vars} } } @states;
    }
    return @out;
}

# One state per folder. Two states in one folder with different cd - folders keep an unknown
# one. Past MAX_STATES the folder is unknown, which the hooks treat as a repo they cannot
# check, so a long command stays fast and still fails closed.
sub merge_states {
    my (%by_dir, @order);
    for my $st (@_) {
        my $key = $st->{dir} // "\0";
        if (my $have = $by_dir{$key}) {
            $have->{prev} = undef unless ($have->{prev} // "\0") eq ($st->{prev} // "\0");
            next;
        }
        push @order, $by_dir{$key} = { %$st };
    }
    return @order <= MAX_STATES ? @order : (@order[0 .. MAX_STATES - 2], { dir => undef, prev => undef });
}

# Variables as one map: a name with different values in the states merged is unknown.
sub merge_vars {
    my ($vars, @others) = @_;
    my %out = %$vars;
    for my $o (@others) {
        for my $name (keys %$o) {
            $out{$name} = UNKNOWN_VALUE unless defined $out{$name} && $out{$name} eq $o->{$name};
        }
        $out{$_} = UNKNOWN_VALUE for grep { !exists $o->{$_} } keys %out;
    }
    return %out;
}

# Split a command into simple commands, each { words => [unquoted words], expands => [flags],
# heredoc => text }. Separators count only outside quotes. Top-level heredoc bodies are not
# read as commands: each body is kept as text on the command that reads it.
sub segments {
    my ($s) = @_;
    my (@segments, @heredocs);
    my $new_segment = sub { { words => [], expands => [], heredoc => '' } };
    my $cur = $new_segment->();
    my ($word, $in_word, $expands) = ('', 0, 0);
    my $finish_word = sub {
        if ($in_word) { push @{ $cur->{words} }, $word; push @{ $cur->{expands} }, $expands }
        ($word, $in_word, $expands) = ('', 0, 0);
    };
    my $finish_segment = sub {
        $finish_word->();
        push @segments, $cur if @{ $cur->{words} };
        $cur = $new_segment->();
    };
    # Where the current (( )) arithmetic ends; << before it is a shift, not a heredoc.
    my $arith_end = 0;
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
                $expands = 1 if $d eq '$' || $d eq '`';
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
        } elsif (substr($s, $i, 3) eq '<<<') {          # a here-string reads one word, no body
            $finish_word->();
            $i += 3;
        } elsif (substr($s, $i, 2) eq '((') {           # $(( or ((: << in here is a shift
            my $end = arith_end($s, $i);
            $arith_end = $end if defined $end && $end > $arith_end;
            $finish_segment->();
            push @segments, { open => 1 }, { open => 1 };
            $i += 2;
        } elsif ($i >= $arith_end && substr($s, $i) =~ /^<<-?\s*(['"]?)([A-Za-z0-9_]+)\1/) {
            push @heredocs, [$2, $cur];                  # the body starts after this line
            $i += length $&;
        } elsif ($c eq "\n") {
            $finish_segment->();
            $i++;
            for my $h (@heredocs) {                     # skip each body up to its end line
                my ($delim, $owner) = @$h;
                my $rest = substr($s, $i);
                if ($rest =~ /^(.*?)^\t*\Q$delim\E[ \t]*(?:\n|\z)/ms) { $owner->{heredoc} .= $1; $i += length $& }
                # No end line: this << is more likely a misread shift than a body, so keep the
                # text on the owner and also read it as commands. A real body that never ends
                # can then only block more. Later heredocs on the line are still skipped.
                else { $owner->{heredoc} .= $rest }
            }
            @heredocs = ();
        } elsif ($c =~ /[;&|()]/) {
            $finish_segment->();
            push @segments, { open => 1 } if $c eq '(';
            push @segments, { close => 1 } if $c eq ')';
            $i++;
        } elsif ($c =~ /\s/) {
            $finish_word->();
            $i++;
        } else {
            $expands = 1 if $c eq '$' || $c eq '`';
            $word .= $c;
            $in_word = 1;
            $i++;
        }
    }
    $finish_segment->();
    return @segments;
}

# The index just past the )) that closes the (( at $i, or undef when that (( is not
# arithmetic: nested subshells such as ((a) && b) close with a single ), and an unclosed
# (( closes nothing. Only a balanced )) on the same line ends arithmetic, so a (( in a
# # comment cannot reach across a heredoc body to a )) on a later line. As in Bash,
# \ + newline joins two lines.
sub arith_end {
    my ($s, $i) = @_;
    my $depth = 2;
    for (my $j = $i + 2; $j < length $s; $j++) {
        my $c = substr($s, $j, 1);
        if ($c eq '\\') { $j++; next }               # an escaped character, \ + newline included
        if ($c eq "'") {                             # parens in quotes do not count
            $j = index($s, "'", $j + 1);
            return undef if $j < 0;
            next;
        }
        if ($c eq '"') {
            $j++;
            $j += substr($s, $j, 1) eq '\\' ? 2 : 1 while $j < length $s && substr($s, $j, 1) ne '"';
            return undef if $j >= length $s;
            next;
        }
        return undef if $c eq "\n";
        if ($c eq '(') { $depth++ }
        elsif ($c eq ')' && --$depth == 1) { return substr($s, $j + 1, 1) eq ')' ? $j + 2 : undef }
    }
    return undef;
}

# Expand ~ and $NAME from earlier assignments or the environment. undef means the path
# depends on something the hook cannot know, such as $(mktemp -d).
sub expand {
    my ($path, $vars) = @_;
    $path =~ s{^~(?=/|$)}{$ENV{HOME} // '~'}e;
    $path =~ s/\$\{([A-Za-z_][A-Za-z0-9_]*)\}|\$([A-Za-z_][A-Za-z0-9_]*)/
        my $name = $1 \/\/ $2; $vars->{$name} \/\/ $ENV{$name} \/\/ "\0"/ge;
    return undef if $path =~ /[\0\$`]/;
    return $path;
}

sub resolve {
    my ($base, $path, $vars) = @_;
    return undef unless defined $base;
    $path = expand($path, $vars);
    return undef unless defined $path;
    return File::Spec->file_name_is_absolute($path) ? $path : File::Spec->catdir($base, $path);
}

sub is_git { my ($cmd) = @_; return basename($cmd->{words}[0]) eq 'git' }

# Parse git's global options for one command. Returns { sub, rest => [...], where => [...],
# name, unknown }. where holds the git arguments that select the repo; it is empty when
# the folder is not there. unknown is true when the repo depends on a value only the shell knows.
sub git_parts {
    my ($cmd) = @_;
    my @args = @{ $cmd->{words} }[1 .. $#{ $cmd->{words} }];
    my ($repo, $vars) = ($cmd->{dir}, $cmd->{vars});
    my ($git_dir, $sub);
    while (@args) {
        my $arg = shift @args;
        if ($arg eq '-C')                { $repo = resolve($repo, shift(@args) // '.', $vars); next }
        if ($arg =~ /^-C(.+)$/s)         { $repo = resolve($repo, $1, $vars); next }
        if ($arg eq '--git-dir')         { $git_dir = resolve($repo, shift(@args) // '.', $vars) // "\0"; next }
        if ($arg =~ /^--git-dir=(.*)$/s) { $git_dir = resolve($repo, $1, $vars) // "\0"; next }
        if ($GIT_OPTS_WITH_VALUE{$arg})  { shift @args; next }
        next if $arg =~ /^-/;
        $sub = $arg;
        last;
    }
    my $unknown = !defined $repo || (defined $git_dir && $git_dir eq "\0");
    my @where = $unknown ? () : defined $git_dir ? ("--git-dir=$git_dir") : -d $repo ? ('-C', $repo) : ();
    return { sub => $sub, rest => \@args, where => \@where, name => $git_dir // $repo, unknown => $unknown,
             dir => $repo, vars => $vars };
}

# Run git with fixed arguments and return its output; git's own errors are not for Claude.
sub git_out {
    my ($where, @args) = @_;
    open(my $saved_err, '>&', \*STDERR) or return '';
    open(STDERR, '>', File::Spec->devnull) or return '';
    my $ok = open(my $fh, '-|', 'git', @$where, @args);
    open(STDERR, '>&', $saved_err);
    return '' unless $ok;
    local $/;
    my $out = <$fh> // '';
    close $fh;
    return $out;
}

1;
