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

# Words that open and close a compound command. Piped or sent to the background, the whole
# group runs in a subshell, so a ; inside it must not end the pipeline or the list.
my %GROUP_OPEN  = map { $_ => 1 } qw({ if while until for case select);
my %GROUP_CLOSE = map { $_ => 1 } qw(} fi done esac);

# Words that run the command after them, so `exec git commit` is still a git commit.
my %WRAPPERS = map { $_ => 1 } qw(exec command builtin env nohup time sudo doas nice timeout { ! if then else elif do while until);

# Wrappers whose options come before the command, with the options that take a separate value,
# so `sudo -u root git commit` and `env -u X rm` still start with the command. timeout also takes
# a duration before it.
my %WRAPPER_OPTS_WITH_VALUE = (
    env     => { map { $_ => 1 } qw(-u -C -S -P --unset --chdir --split-string) },
    sudo    => { map { $_ => 1 } qw(-u -g -h -p -C -U -r -t -D -R -T --user --group --host --prompt --close-from --other-user --role --type --chdir --chroot --command-timeout) },
    doas    => { map { $_ => 1 } qw(-u -C) },
    nice    => { map { $_ => 1 } qw(-n --adjustment) },
    timeout => { map { $_ => 1 } qw(-s -k --signal --kill-after) },
    time    => {},
    command => {},                                      # command -p git commit
);
my %WRAPPER_POSITIONALS = (timeout => 1);

# Programs that run another command, and how to find it: the subcommand that runs it, the
# number of words after that (a profile or a folder), and the options that take a separate
# value, the option that names a folder to run in, and the options that give a command string.
# A -- among the runner's own options ends them; a later -- belongs to the command. So
# `aws-vault exec prod -- terraform apply` and `... | xargs git branch -D` give terraform apply
# and git branch -D as commands of their own.
my %RUNNERS = (
    # GNU --replace[=R] and --eof[=E] take a value only after =.
    xargs       => { opts => [qw(-n -P -L -s -I -E -d -a --max-args --max-procs --max-lines --max-chars
                                 --delimiter --arg-file)], placeholder => 1 },
    'aws-vault' => { sub => 'exec', words => 1, opts => [qw(-d --duration --region -t --mfa-token --prompt --backend)] },
    op          => { sub => 'run', opts => [qw(--env-file)] },
    doppler     => { sub => 'run', opts => [qw(-p -c --project --config)], string => ['--command'] },
    infisical   => { sub => 'run', opts => [qw(--env --path --projectId)], string => ['--command'] },
    dotenv      => { opts => [qw(-e -c -v)] },
    direnv      => { sub => 'exec', words => 1 },
    uv          => { sub => 'run', opts => [qw(--with -p --python --project --package)], dir => '--directory' },
    poetry      => { sub => 'run' },
    pipenv      => { sub => 'run' },
    npx         => { opts => [qw(-p --package)], string => [qw(-c --call)] },
    bunx        => {},
    pnpx        => {},
);

# git global options that take a separate value, so the value is not read as the subcommand.
my %GIT_OPTS_WITH_VALUE = map { $_ => 1 } qw(-c --config-env --namespace --exec-path --super-prefix --work-tree);
# git commit options whose value follows, short and long. check-commit.pl and ChangeScan.pm both
# skip these values, so one list keeps the two from reading a commit differently.
our %COMMIT_SHORT_VALUE = map { $_ => 1 } qw(m F C c t);
our %COMMIT_LONG_VALUE = map { $_ => 1 } qw(--message --file --reuse-message --reedit-message --template
    --author --date --fixup --squash --trailer --cleanup --pathspec-from-file);

# A variable value that expand() cannot resolve, so a path built from it is unknown.
use constant UNKNOWN_VALUE => '$(unknown)';
# The most subshells open at once that the parser follows; past it the folder is unknown, so a
# deeply nested command stays fast and still fails closed.
use constant MAX_OPEN_SUBSHELLS => 64;
# subst_end's answer when the text ends before the $( closes.
use constant SUBST_OPEN => -1;
# The most nested texts (sh -c, eval, $( )) read for one command. Past it, or past
# MAX_OPEN_SUBSHELLS levels, a text is kept unread as one command whose program is unknown, so
# a hook that cannot check it blocks it; the work stays bounded however the texts nest.
use constant MAX_NESTED_TEXTS => 256;
our $nested_left;                                       # a ref to the texts left, shared by levels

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

# Each simple command as { words => [...], expands => [...], kinds => [...], heredoc => text, dir => folder
# or undef, vars => {...}, piped => 0 or 1, from => command or undef }, with assignments and
# wrapper words removed and cd applied. piped is 1 when a | feeds the command's stdin, and from
# is then the simple command before the |, or undef when that is a group or a subshell.
# expands holds one flag per word: true when the shell would expand something in it, such
# as $HOME or $(cmd) outside single quotes. kinds holds one per word too: 'r' for a word
# that starts with an unquoted redirect, such as <f or 2>&1, 'h' for a here-string's word,
# and '' for the rest. heredoc holds the bodies of heredocs the command
# reads. dir is undef once a cd goes somewhere the hook cannot know.
#
# The commands a shell runs from text are read too, and marked nested => 1: the string after
# sh -c (also bash, zsh, dash, ksh), what a shell with no script reads on stdin (a heredoc, a
# here-string or a piped echo), the words of eval, and the inside of a quoted "$( )". Each is
# parsed from the folder and variables at that point. A cd or an assignment in a child shell
# or a $( ) ends with it; in eval, which runs in the same shell, they carry on.
#
# A cd or an assignment inside ( ) or $( ) ends at its ) in Bash. The parser cannot always
# tell a subshell's ) from another ), such as a case pattern, a comment or ${x//(/}, so a )
# never moves the folder somewhere else. If the folder differs from the one saved at any (
# still open, or the ) has no (, the folder becomes unknown, and so does each variable that
# differs. The hooks block a commit in an unknown folder, so a misread paren can make them
# block more, never check less. A cd to an absolute path makes the folder known again.
sub commands {
    my ($command, $dir, $vars_in, $level, $state) = @_;
    $level //= 0;
    local $nested_left = $level ? $nested_left : \(my $left = MAX_NESTED_TEXTS);
    my $prev_dir = $dir;
    my %vars = %{ $vars_in // {} };
    my (@saved, @out);
    my $too_deep = 0;                                   # opens past MAX_OPEN_SUBSHELLS
    # Each part of a pipeline, and each list that ends in &, runs in a subshell. These hold the
    # state where the current pipeline and the current list began, and whether the last
    # separator was a |.
    my $snap = sub { [$dir, $prev_dir, {%vars}] };
    my ($pipe_start, $list_start, $in_pipe) = ($snap->(), $snap->(), 0);
    # One entry per compound command open now: the pipeline and list state from before it, so
    # a ; inside the group refreshes only the group's own start, and its close restores the
    # outer start for the | or & that may follow.
    my @groups;
    # The command a | after it would feed, and whether the next command reads a pipe.
    my ($last, $piped, $from) = (undef, 0, undef);
    # One flag per ( still open: whether a | fed it. Every command inside reads that pipe, but
    # which one gets the text is not known, so they count as piped from an unknown command.
    my @piped_open;
    # As at a ), a value that differs from the snapshot becomes unknown, never the old value.
    my $forget = sub {
        my ($sdir, $sprev, $svars) = @{ $_[0] };
        ($dir, $prev_dir) = (undef, undef) unless same($dir, $sdir) && same($prev_dir, $sprev);
        for my $name (keys %vars, keys %$svars) {
            $vars{$name} = UNKNOWN_VALUE unless same($vars{$name}, $svars->{$name});
        }
    };
    # One simple command: drop assignments and wrappers, apply cd, add it to @out, then read the
    # command a runner runs and the text a shell runs. A runner's command ($child) runs in a child
    # process, so its assignments, cd and eval leave this shell as it was. Returns the innermost
    # command, which a | after it feeds from, or nothing for a cd or an empty command.
    my $simple;
    $simple = sub {
        my ($wr, $er, $kr, $heredoc, $piped_in, $from_in, $child) = @_;
        my @w = @$wr;
        my @e = @{$er}[-@w .. -1];
        my @k = @{$kr}[-@w .. -1];
        my $drop = sub { shift @e; shift @k; shift @w };
        my @keep = ($dir, $prev_dir, {%vars});
        my $done = sub { ($dir, $prev_dir, %vars) = ($keep[0], $keep[1], %{ $keep[2] }) if $child; return $_[0] };
        while (@w && $w[0] =~ /^([A-Za-z_][A-Za-z0-9_]*)=(.*)$/s) {
            $vars{$1} = $2;
            $drop->();
        }
        while (@w && $WRAPPERS{ basename($w[0]) }) {           # /usr/bin/env is env too
            my $wrapper = basename($drop->());
            my $with_value = $WRAPPER_OPTS_WITH_VALUE{$wrapper} or next;
            while (@w && ($w[0] =~ /^-/ || ($wrapper eq 'env' && $w[0] =~ /^[A-Za-z_][A-Za-z0-9_]*=/))) {
                my $opt = $drop->();
                last if $opt eq '--';
                $drop->() if $with_value->{$opt};
            }
            $drop->() for 1 .. ($WRAPPER_POSITIONALS{$wrapper} // 0);
        }
        return $done->(undef) unless @w;
        if ($w[0] eq 'cd') {
            $drop->();
            $drop->() while @w && $w[0] =~ /^-[LPe@]+$/;
            my $target = $w[0] // $ENV{HOME};
            my $new = $target eq '-' ? $prev_dir : resolve($dir, $target, \%vars);
            $new = undef if $too_deep;                     # past the cap, even an absolute cd
            ($prev_dir, $dir) = ($dir, $new);
            return $done->(undef);
        }
        my ($piped, $from) = ($piped_in, $from_in);
        ($piped, $from) = (1, undef) if !$piped && @piped_open && $piped_open[-1];
        my $this = { words => \@w, expands => \@e, kinds => \@k, heredoc => $heredoc, dir => $dir,
                     vars => {%vars}, piped => $piped, from => $from };
        push @out, $this;
        my $runner = runner_parts(@w);
        if ($runner) {
            # The command a runner runs is a command of its own. Under xargs it gets no stdin,
            # since xargs reads it, and its words hold arguments only xargs knows.
            my $xargs = basename($w[0]) eq 'xargs';
            my ($in_heredoc, $in_piped, $in_from) = $xargs ? ('', 0, undef) : ($heredoc, $piped, $from);
            my $outer_dir = $dir;                           # uv run --directory: only for its command
            $dir = resolve($dir, $runner->{dir}, \%vars) if defined $runner->{dir};
            my $first = @out;
            my $inner;
            if (defined $runner->{string}) {                # npx -c '...', doppler run --command '...'
                my @nested = nested($runner->{string}, $dir, {}, $level);
                @$_{qw(piped from)} = ($in_piped, $in_from) for grep { !$_->{piped} } @nested;
                push @out, @nested;
            } else {
                # Each place the command may start: where the runner's options end, and also past
                # a later --, in case an option the table does not know took a value.
                for my $start (@{ $runner->{starts} }) {
                    next if $start >= @w;
                    # A redirect gives the runner its stdin, which xargs reads and others pass on.
                    my @i = grep { !$xargs || $k[$_] ne 'r' } $start .. $#w;
                    my @ie = @e[@i];
                    if (defined $runner->{placeholder}) {
                        my $p = $runner->{placeholder};
                        $ie[$_] ||= index($w[ $i[$_] ], $p) >= 0 for 0 .. $#i;
                    }
                    my $got = $simple->([ @w[@i] ], \@ie, [ @k[@i] ], $in_heredoc, $in_piped, $in_from, 1);
                    $inner //= $got;
                }
            }
            # Marked nested, so a program only the shell knows, such as {} or "$GIT", is caught.
            $_->{nested} = 1 for @out[$first .. $#out];
            if ($xargs) { $_->{xargs} = 1 for @out[$first .. $#out] }
            $dir = $outer_dir;
            return $done->($inner // $this);
        }
        my ($text, $how) = shell_text(\@w, \@k, $heredoc, $piped ? $from : undef);
        if (defined $text && $how eq 'eval' && !$child) {   # eval: its cd and variables carry on
            my %end;
            push @out, nested($text, $dir, {%vars}, $level, \%end);
            ($dir, $prev_dir) = @end{qw(dir prev_dir)} if exists $end{dir};
            %vars = %{ $end{vars} } if $end{vars};
        } elsif (defined $text) {
            my @inner = nested($text, $dir, $how eq 'eval' ? {%vars} : {}, $level);
            # A child shell's commands read the stdin the shell gets, as in ... | bash -c '... -'.
            if ($how eq 'c' && $piped) {
                @$_{qw(piped from)} = (1, $from) for grep { !$_->{piped} } @inner;
            }
            push @out, @inner;
        }
        return $done->($this);
    };
    for my $seg (segments($command)) {
        if (my $sep = $seg->{sep}) {
            ($piped, $from) = $sep eq 'pipe' ? (1, $last) : (0, undef);
            $last = undef;
            $forget->($pipe_start) if $in_pipe || $sep eq 'pipe';
            $forget->($list_start) if $sep eq 'job';
            $in_pipe = $sep eq 'pipe';
            $pipe_start = $snap->() unless $in_pipe;
            $list_start = $snap->() if $sep eq 'end' || $sep eq 'job';
            next;
        }
        $last = undef;
        if ($seg->{open}) {
            if (@saved >= MAX_OPEN_SUBSHELLS) { ($dir, $prev_dir) = (undef, undef); $too_deep++; next }
            push @piped_open, ($piped || @piped_open && $piped_open[-1]) ? 1 : 0;
            push @saved, [$dir, $prev_dir, {%vars}, $pipe_start, $list_start, $in_pipe, [@groups]];
            ($pipe_start, $list_start, $in_pipe, @groups) = ($snap->(), $snap->(), 0);
            next;
        }
        if ($seg->{close}) {
            if ($too_deep) {                            # not compared, so nothing set inside is known
                $too_deep--;
                $vars{$_} = UNKNOWN_VALUE for keys %vars;
                next;
            }
            pop @piped_open;
            my @open = @saved ? (pop(@saved), @saved) : ([undef, undef, {}]);
            $forget->($_) for @open;
            if (@{ $open[0] } > 3) {
                ($pipe_start, $list_start, $in_pipe) = @{ $open[0] }[3 .. 5];
                @groups = @{ $open[0][6] };
            }
            next;
        }
        my @w = @{ $seg->{words} };
        # A $( ) runs before the command. In an eval's words it is read with the eval's text.
        my $k = 0;
        $k++ while $k < @w && ($w[$k] =~ /^[A-Za-z_][A-Za-z0-9_]*=/ || $WRAPPERS{ basename($w[$k]) });
        if (basename($w[$k] // '') ne 'eval') {
            push @out, nested($_, $dir, {%vars}, $level) for @{ $seg->{substs} };
        }
        # A closer can carry a redirect with no space, as in done</dev/null.
        if (@groups && $w[0] =~ /^(\}|fi|done|esac)(?:[0-9]*[<>&]|\z)/ && $GROUP_CLOSE{$1}) {
            ($pipe_start, $list_start, $in_pipe) = @{ pop @groups };
        }
        # Openers can follow wrapper words, as in `do if`, `then {` and `time {`.
        for my $word (@w) {
            last unless $GROUP_OPEN{$word} || $WRAPPERS{$word};
            next unless $GROUP_OPEN{$word};
            push @groups, [$pipe_start, $list_start, $in_pipe];
            ($pipe_start, $list_start, $in_pipe) = ($snap->(), $snap->(), 0);
        }
        my $this = $simple->(\@w, $seg->{expands}, $seg->{kinds}, $seg->{heredoc}, $piped, $from, 0) or next;
        ($last, $piped, $from) = ($this, 0, undef);
    }
    @$state{qw(dir prev_dir vars)} = ($dir, $prev_dir, {%vars}) if $state;
    return @out;
}

# How a runner runs its command, or undef for any other command: { starts => the indexes where
# the command's first word may be, dir => the folder it changes to first, string => a command string it runs
# as shell text, placeholder => the text xargs -I replaces }.
sub runner_parts {
    my (@words) = @_;
    my $runner = $RUNNERS{ basename($words[0]) } or return;
    my $i = 1;
    if (defined $runner->{sub}) {
        return unless ($words[$i] // '') eq $runner->{sub};
        $i++;
    }
    my %with_value = map { $_ => 1 } @{ $runner->{opts} // [] }, @{ $runner->{string} // [] },
                                     grep { defined } $runner->{dir};
    my %parts;
    my $ended = 0;
    my $skip_options = sub {
        while (!$ended && $i < @words && $words[$i] =~ /^-/) {
            my $opt = $words[$i++];
            $ended = 1 if $opt eq '--';
            my $value;
            if ($opt =~ /^(--[^=]+)=(.*)$/s) { ($opt, $value) = ($1, $2) }
            elsif ($with_value{$opt}) { $value = $words[$i++] }
            elsif ($opt =~ /^(-[A-Za-z])(.+)$/s && $with_value{$1}) { ($opt, $value) = ($1, $2) }   # -I{}
            next unless defined $value || $opt =~ /^(?:-i|--replace)$/;
            $parts{dir} = $value if defined $runner->{dir} && $opt eq $runner->{dir};
            $parts{string} = $value if grep { $opt eq $_ } @{ $runner->{string} // [] };
            if ($runner->{placeholder} && $opt =~ /^(?:-I|-i|--replace)$/) {
                $parts{placeholder} = $opt eq '-I' ? $value : (defined $value && length $value ? $value : '{}');
            }
        }
    };
    $skip_options->();
    $i += $runner->{words} // 0 unless $ended;
    $skip_options->() unless $ended;
    my @starts = ($i);
    if (!$ended) {
        my ($dashes) = grep { $words[$_] eq '--' } $i .. $#words;
        push @starts, $dashes + 1 if defined $dashes;
    }
    return { %parts, starts => \@starts };
}

# The commands in text a shell runs, each marked nested. Past MAX_OPEN_SUBSHELLS levels, none.
# state, when given, gets the folder and variables at the end.
sub nested {
    my ($text, $dir, $vars, $level, $state) = @_;
    if ($level >= MAX_OPEN_SUBSHELLS || $$nested_left-- <= 0) {
        my @w = ('$(not read)', split ' ', $text);
        @$state{qw(dir prev_dir vars)} = (undef, undef, {}) if $state;
        return { words => \@w, expands => [1, (0) x $#w], kinds => [('') x @w], heredoc => '', dir => undef,
                 vars => {}, piped => 0, from => undef, nested => 1 };
    }
    return map { $_->{nested} = 1; $_ } commands($text, $dir, $vars, $level + 1, $state);
}

my $SHELL = qr/^(?:ba|z|da|k|mk)?sh$/;

# The text a command gives a shell to run, and how: 'eval' for the joined words of eval, which
# run in the same shell; 'c' for the first word after the options of sh -c and the like; or
# 'stdin' for what a shell given no script file reads: its heredoc, its here-string, and the
# words of an echo or printf, or the heredoc of a cat, piped in. Otherwise nothing.
sub shell_text {
    my ($w, $kinds, $heredoc, $from) = @_;
    my @w = @$w;
    my $program = basename($w[0]);
    return (join(' ', @w[1 .. $#w]), 'eval') if $program eq 'eval' && @w > 1;
    return unless $program =~ $SHELL;
    my ($c, @stdin) = (0);
    for (my $j = 1; $j < @w; $j++) {
        my $arg = $w[$j];
        if ($kinds->[$j] eq 'h') { push @stdin, $arg; next }          # <<< 'text'
        if ($kinds->[$j] eq 'r') {                                     # 2>&1, <file, > file
            $j++ if $arg =~ /^[0-9]*(?:<|>|>>|<>|>\||&>|&>>)$/;
            next;
        }
        if ($arg =~ /^[-+][oO]$/ || $arg =~ /^--(?:rcfile|init-file)$/) { $j++; next }   # take a value
        next if $arg eq '--' || $arg =~ /^--/;
        if ($arg =~ /^[-+][A-Za-z]+$/) {
            $c = 1 if $arg =~ /^-[A-Za-z]*c/;
            last if $arg =~ /^-[A-Za-z]*s/;                          # -s: the rest are arguments
            next;
        }
        return $c ? ($arg, 'c') : ();                                  # the string, or a script file
    }
    return if $c;
    push @stdin, $heredoc if length($heredoc // '');
    if ($from && @{ $from->{words} }) {
        my ($feeder, @args) = @{ $from->{words} };
        $feeder = basename($feeder);
        shift @args while $feeder eq 'echo' && @args && $args[0] =~ /^-[neE]+$/;
        shift @args if $feeder eq 'printf' && @args > 1 && $args[0] =~ /%/;   # the format
        push @stdin, join ' ', @args if $feeder =~ /^(?:echo|printf)$/;
        push @stdin, $from->{heredoc} if $feeder eq 'cat' && length($from->{heredoc} // '');
    }
    return @stdin ? (join("\n", @stdin), 'stdin') : ();
}

# A nested command whose program only the shell knows, such as eval "$GIT commit", and whose
# other words match $what, such as commit or push as whole words. A hook that cannot check it
# blocks it.
sub hidden_command {
    my ($cmd, $what) = @_;
    my @w = @{ $cmd->{words} };
    return $cmd->{nested} && $cmd->{expands}[0] && join(' ', '', @w[1 .. $#w], '') =~ $what;
}

sub same { my ($x, $y) = @_; return defined $x ? defined $y && $x eq $y : !defined $y }

# Split a command into simple commands, each { words => [unquoted words], expands => [flags],
# kinds => [flags], heredoc => text }. Separators count only outside quotes. Top-level heredoc bodies are not
# read as commands: each body is kept as text on the command that reads it.
sub segments {
    my ($s) = @_;
    my (@segments, @heredocs);
    my $new_segment = sub { { words => [], expands => [], kinds => [], heredoc => '', substs => [] } };
    my $cur = $new_segment->();
    my ($word, $in_word, $expands) = ('', 0, 0);
    # The word's kind so far, and whether the next word is a here-string's.
    my ($kind, $here) = ('', 0);
    # True when the last character added was a plain, unquoted > or <, so a & or | after it
    # is part of a redirect. A quoted or escaped > is text, and the & after it a separator.
    my $redirect = 0;
    my $finish_word = sub {
        if ($in_word) {
            push @{ $cur->{words} }, $word;
            push @{ $cur->{expands} }, $expands;
            push @{ $cur->{kinds} }, $here ? 'h' : $kind;
            $here = 0;
        }
        ($word, $in_word, $expands, $redirect, $kind) = ('', 0, 0, 0, '');
    };
    my $finish_segment = sub {
        $finish_word->();
        push @segments, $cur if @{ $cur->{words} };
        $cur = $new_segment->();
    };
    # Where the current (( )) arithmetic ends; << before it is a shift, not a heredoc.
    my $arith_end = 0;
    # Set once a quoted $( ) cannot be read, so the rest of the command is not scanned again
    # and again: each failed scan may run to the end of the text.
    my $subst_failed = 0;
    my $i = 0;
    my $n = length $s;
    while ($i < $n) {
        my $c = substr($s, $i, 1);
        my $was_redirect = $redirect;
        $redirect = 0;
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
                # A $( ) inside the quotes is its own quoting context, so its quotes do not end
                # the string. Kept as text, so "$(cat <<'EOF' ... EOF)" stays one word.
                my $end = !$subst_failed && substr($s, $i, 2) eq '$(' && substr($s, $i, 3) ne '$(('
                    ? quoted_subst_end($s, $i) : undef;
                $subst_failed = 1 if !defined $end && substr($s, $i, 2) eq '$(';
                if (defined $end) {
                    push @{ $cur->{substs} }, substr($s, $i + 2, $end - $i - 3);
                    $word .= substr($s, $i, $end - $i);
                    $expands = 1;
                    $i = $end;
                    next;
                }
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
            $here = 1;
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
            # After a trailing |, && or ||, the next line continues the same pipeline or list.
            my $continues = (!@{ $cur->{words} } && !$in_word || $cur->{comment}) && @segments
                && ($segments[-1]{sep} // '') =~ /^(?:pipe|list)$/;
            $finish_segment->();
            push @segments, { sep => 'end' } unless $continues;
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
        } elsif (($c eq '&' && ($was_redirect || substr($s, $i + 1, 1) eq '>'))
                 || ($c eq '|' && $was_redirect && substr($word, -1) eq '>')) {
            $word .= $c;                                # >&2, 2>&1, <&3, &> and >| are redirects
            $in_word = 1;
            $i++;
        } elsif ($c =~ /[;&|()]/) {
            $finish_segment->();
            my $two = substr($s, $i, 2);
            if ($c eq '(') { push @segments, { open => 1 } }
            elsif ($c eq ')') { push @segments, { close => 1 } }
            elsif ($two eq '&&' || $two eq '||') { push @segments, { sep => 'list' }; $i++ }
            elsif ($c eq '|') { push @segments, { sep => 'pipe' }; $i++ if $two eq '|&' }
            elsif ($c eq '&') { push @segments, { sep => 'job' } }
            else { push @segments, { sep => 'end' } }
            $i++;
        } elsif ($c =~ /\s/) {
            $finish_word->();
            $i++;
        } else {
            # A # that starts the first word is a comment; only the line rule reads this.
            $cur->{comment} = 1 if $c eq '#' && !$in_word && !@{ $cur->{words} };
            $expands = 1 if $c eq '$' || $c eq '`';
            $redirect = $c eq '>' || $c eq '<';
            $kind = 'r' if $redirect && $word =~ /^[0-9]*&?\z/;
            $word .= $c;
            $in_word = 1;
            $i++;
        }
    }
    $finish_segment->();
    return @segments;
}

# The index just past the ) that closes the "$( at $i, when every shell closes it there, or
# undef; the caller then reads the text as it did before. A wrong end that is too late would
# hide real commands inside a word. Bash 5 and zsh skip heredoc bodies when they look for the
# ), but macOS /bin/bash 3.2 only matches parens and quotes, so a ) in a body ends it there.
# The end is used when both readings agree, or when the paren reading never closes: bash 3.2
# then fails with a syntax error and runs nothing.
sub quoted_subst_end {
    my ($s, $i) = @_;
    my $end = subst_end($s, $i, 1, 0);
    return undef unless defined $end && $end > 0;
    my $parens = subst_end($s, $i, 0, 0);
    return undef unless defined $parens;
    return $parens == $end || $parens == SUBST_OPEN ? $end : undef;
}

# The index just past the ) that closes the $( at $i, SUBST_OPEN when the text ends first, or
# undef for syntax this scan does not read. It reads only plain text, ( ), \ escapes, '...',
# "..." with its own $( ), and, when $heredocs is true, heredocs whose delimiter is a plain
# word, with end lines matched exactly (leading tabs only for <<-). # comments, `...`, $'...',
# ${...}, $(( )), $[ ] (zsh reads a << in it as a shift), (( )) and an unclear << give undef.
# Each step matches at a position, so a scan is linear.
sub subst_end {
    my ($s, $i, $heredocs, $level) = @_;
    return undef if $level >= MAX_OPEN_SUBSHELLS;
    my ($depth, @delims) = (1);
    pos($s) = $i + 2;
    while (1) {
        if ($s =~ /\G[^\\'"()<\n#`\$\{]+/gc) { next }
        if ($s =~ /\G\\./gcs || $s =~ /\G<(?!<)/gc || $s =~ /\G\$(?![('{\[])/gc) { next }
        if ($s =~ /\G'/gc) { return SUBST_OPEN unless $s =~ /\G[^']*'/gc; next }
        if ($s =~ /\G\$\((?!\()/gc) { $depth++; next }
        if ($s =~ /\G"/gc) {
            while (1) {
                if ($s =~ /\G[^\\"\$`]+/gc || $s =~ /\G\\./gcs || $s =~ /\G\$(?![('{])/gc) { next }
                if ($s =~ /\G\$\((?!\()/gc) {
                    my $end = subst_end($s, pos($s) - 2, $heredocs, $level + 1);
                    return $end unless defined $end && $end > 0;
                    pos($s) = $end;
                    next;
                }
                last;
            }
            next if $s =~ /\G"/gc;
            return pos($s) >= length $s ? SUBST_OPEN : undef;
        }
        if ($heredocs) {
            if ($s =~ /\G<<<[ \t]*/gc) { next }
            if ($s =~ /\G<<(-?)[ \t]*(['"]?)([A-Za-z0-9_]+)\2(?=[\s;&|<>()]|\z)/gc) {
                push @delims, [$3, $1 ? "\t*" : ''];
                next;
            }
            if ($s =~ /\G\n/gc) {
                for my $d (@delims) {
                    my ($word, $tabs) = @$d;
                    return undef unless $s =~ /\G.*?^$tabs\Q$word\E(?:\n|\z)/gcms;
                }
                @delims = ();
                next;
            }
        } elsif ($s =~ /\G(?:<<|\n)/gc) {
            next;
        }
        if ($s =~ /\G\((?!\()/gc) { $depth++; next }            # (( is arithmetic: not read here
        if ($s =~ /\G\)/gc) { return pos($s) if --$depth == 0; next }
        return pos($s) >= length $s ? SUBST_OPEN : undef;       # end of text, or syntax not read
    }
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
    $path = expand($path, $vars);
    return undef unless defined $path;
    return $path if File::Spec->file_name_is_absolute($path);  # known even when $base is not
    return undef unless defined $base;
    return File::Spec->catdir($base, $path);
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

# The first line of git_out, or '': most hooks ask git for one name, ref or path.
sub git_line {
    my ($where, @args) = @_;
    my ($first) = split /\n/, git_out($where, @args);
    return $first // '';
}

1;
