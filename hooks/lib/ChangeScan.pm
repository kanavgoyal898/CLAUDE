package ChangeScan;
# Shared by the hooks that check what a Bash command is about to publish. For `git commit` it
# finds the message and the lines and files the commit adds; for `gh pr` or `gh issue`
# create, edit, comment, review or merge, `gh release` create, edit or upload, `gh gist`
# create or edit, and `gh api` it finds the text and the files they publish. It hands each piece to the
# hook's callbacks, which block by exiting 2:
#   text => sub { my ($what, $text) = @_ }        a message, a gh text or a message file
#   line => sub { my ($file, $n, $line) = @_ }    a line the commit adds
#   file => sub { my ($file) = @_ }               a file the commit adds or changes
#   unknown => sub { my ($what) = @_ }           a commit or a file the hook cannot find, so it
#                                                 cannot be read; it blocks if left out
use strict;
use warnings;
use BashCommand;
use Encode qw(decode);
use File::Spec;
use File::Basename qw(basename);
use File::Glob qw(bsd_glob);

my %GH_TEXT_ACTIONS = map { $_ => 1 } qw(create edit comment review merge);
# Options that take a value, for the gh commands that publish files, so the value is not read
# as a file. Every other option is a flag.
my %PUBLISH_VALUE = (
    'release create' => { map { $_ => 1 } qw(-n --notes -F --notes-file -t --title --target
                          --discussion-category --notes-start-tag -R --repo) },
    'release upload' => { map { $_ => 1 } qw(-R --repo) },
    'gist create'    => { map { $_ => 1 } qw(-d --desc -f --filename) },
    'gist edit'      => { map { $_ => 1 } qw(-d --desc -f --filename -r --remove) },
);
# Paths that read stdin, as - does, when the command opens them.
my %STDIN_PATH = map { $_ => 1 } qw(- /dev/stdin /dev/fd/0 /proc/self/fd/0);
my $MAX_UNTRACKED_BYTES = 1_000_000;                     # skip big untracked files, which are rarely text

# git commit options whose value follows, so the value is not read as a pathspec.
my %COMMIT_SHORT_VALUE = map { $_ => 1 } qw(m F C c t);
my %COMMIT_LONG_VALUE = map { $_ => 1 } qw(--message --file --reuse-message --reedit-message --template
    --author --date --fixup --squash --trailer --cleanup --pathspec-from-file);

# Plain diff output whatever the user's git config says: no color, no external or textconv
# drivers, paths from the repo top with fixed prefixes, and non-ASCII paths left unquoted.
my @DIFF = ('-c', 'core.quotePath=false', 'diff', '--no-color', '--no-ext-diff', '--no-textconv', '--no-relative',
            '--src-prefix=a/', '--dst-prefix=b/', '-U0');

sub scan {
    my ($command, $cwd, $on) = @_;
    my $s = {
        command => $command,
        on => { text => sub {}, line => sub {}, file => sub {}, unknown => \&block_unknown, %$on },
        # What earlier `git add` commands in this same command will stage: every change, or
        # only these absolute paths. force: ignored files named there are staged too.
        add_all => 0, add_force => 0, add_paths => [],
    };
    for my $cmd (BashCommand::commands($command, $cwd)) {
        my @w = @{ $cmd->{words} };
        if (BashCommand::is_git($cmd)) {
            my $git = BashCommand::git_parts($cmd);
            my $sub = $git->{sub} // '';
            if ($sub eq 'add' || $sub eq 'stage') { note_add($s, $git); next }
            scan_commit($s, $cmd, $git) if $sub eq 'commit';
        } elsif ($w[0] =~ m{(?:^|/)gh$} && @w >= 2 && is_gh_text(@w)) {
            scan_gh($s, $cmd);
        }
    }
}

# The default for unknown: block, naming the hook from its script name, as guard-main does.
sub block_unknown {
    my ($what) = @_;
    my $hook = basename($0, '.pl');
    print STDERR "Blocked by $hook: cannot check $what. A path in the command depends on a value\n",
        "only the shell knows, such as \$(mktemp -d), or a subshell changed the folder or a variable.\n",
        "Run the command on its own, or use absolute paths: cd /abs/path, git -C /abs/path, or an\n",
        "absolute --body-file or -F file.\n";
    exit 2;
}

# The text one command carries: its words, then the heredocs it reads.
sub own_text {
    my ($cmd) = @_;
    return join(' ', @{ $cmd->{words} }) . "\n" . $cmd->{heredoc};
}

sub note_add {
    my ($s, $git) = @_;
    my @rest = @{ $git->{rest} };
    my @paths;
    while (@rest) {
        my $arg = shift @rest;
        if ($arg eq '--') { push @paths, @rest; last }
        if ($arg =~ /^--pathspec-from-file/) { $s->{add_all} = 1; return }
        $s->{add_force} = 1 if $arg eq '--force' || $arg =~ /^-[a-zA-Z]*f/;
        next if $arg =~ /^-/;
        push @paths, $arg;
    }
    if (!@paths) { $s->{add_all} = 1; return }           # git add -A, -u: the whole tree
    for my $path (@paths) {
        my $abs = BashCommand::resolve($git->{dir}, $path, $git->{vars});
        if (!defined $abs) { $s->{add_all} = 1; return } # a path only the shell knows
        push @{ $s->{add_paths} }, $abs;
    }
}

# gh commands that publish text: pr and issue create, edit, comment, review and merge; release
# create, edit and upload; gist create and edit; and api, which can send any field, as the merge
# skill does to edit a PR body.
sub is_gh_text {
    my (@w) = @_;
    return 1 if $w[1] eq 'api';
    return 0 unless @w >= 3;
    return $GH_TEXT_ACTIONS{$w[2]} if $w[1] eq 'pr' || $w[1] eq 'issue';
    return 1 if $w[1] eq 'gist' && ($w[2] eq 'create' || $w[2] eq 'edit');
    return $w[1] eq 'release' && ($w[2] eq 'create' || $w[2] eq 'edit' || $w[2] eq 'upload');
}

# The words and every file the command reads its text from: --body-file or -F for pr and
# issue, --notes-file or -F for release, and --input or a -F or --field value of key=@file
# for api, whose -F is a field, not a file.
sub scan_gh {
    my ($s, $cmd) = @_;
    my @w = @{ $cmd->{words} };
    my $api = $w[1] eq 'api';
    my $what = $api ? 'the gh api command' : "the gh $w[1] $w[2] command";
    my $long = $api ? 'input' : $w[1] eq 'release' ? 'notes-file' : 'body-file';
    $s->{on}{text}->($what, own_text($cmd));
    for (my $j = 2; $j < @w; $j++) {
        my $file;
        if ($w[$j] eq "--$long" || (!$api && $w[$j] eq '-F')) { $file = $w[++$j] }
        elsif ($w[$j] =~ /^--\Q$long\E=(.*)$/s)                  { $file = $1 }
        elsif (!$api && $w[$j] =~ /^-F=?(.+)$/s)                 { $file = $1 }  # -Ffile, -F=file
        elsif ($api && ($w[$j] eq '-F' || $w[$j] eq '--field'))  { ($file) = ($w[++$j] // '') =~ /^[^=]*=@(.+)$/s }
        elsif ($api && $w[$j] =~ /^(?:--field=|-F=?)[^=]*=@(.+)$/s) { $file = $1 }
        next unless defined $file;
        if ($STDIN_PATH{$file}) { scan_stdin($s, $cmd, $what) }
        else { scan_file($s, $file, $cmd, "the file $file") }
    }
    scan_published($s, $cmd) if !$api && $PUBLISH_VALUE{"$w[1] $w[2]"};
}

# The files gh release create and upload attach, and the files gh gist create and gist edit
# --add share. Each one gets the file check, which finds secret files by name, on the path
# as written, so a file the command has not made yet is still checked. A gist's text is
# public gh text, read like a body file, so a test file's allow marker does not count there,
# and a gist from stdin is checked through the whole command. A release asset may end in
# #label. Globs and {a,b} lists are expanded here, because the hook runs before the shell
# does it; ** is blocked, because zsh and bsd_glob read it differently.
sub scan_published {
    my ($s, $cmd) = @_;
    my ($words) = split_redirects($cmd);
    my @w = @$words;
    my $value = $PUBLISH_VALUE{"$w[1] $w[2]"};
    my $gist = $w[1] eq 'gist';
    my (@paths, @args);
    my $options = 1;
    for (my $j = 3; $j < @w; $j++) {
        my $arg = $w[$j];
        if ($options && $arg eq '--') { $options = 0; next }
        if ($options && ($arg eq '-a' || $arg eq '--add')) { push @paths, $w[++$j] if defined $w[$j + 1]; next }
        if ($options && $arg =~ /^(?:-a|--add=)(.+)$/s) { push @paths, $1; next }
        if ($options && $arg =~ /^-./) { $j++ if $value->{$arg}; next }  # --x=y and -xy hold their value
        push @args, $arg;
    }
    shift @args if $w[1] eq 'release' || $w[2] eq 'edit';   # the tag, or the gist id
    push @paths, @args;
    scan_stdin($s, $cmd, 'the gist from stdin')
        if $gist && ($w[2] eq 'create' && !@paths || grep { $STDIN_PATH{$_} } @paths);
    for my $word (@paths) {
        next if $STDIN_PATH{$word};
        my $path = BashCommand::expand($word, $cmd->{vars});
        if (!defined $path) { $s->{on}{unknown}->("the file $word"); next }
        $path =~ s/#.*\z//s unless $gist;
        if ($path =~ m{(?:^|/)\*\*(?:/|\z)}) { $s->{on}{unknown}->("the files $path, since ** expands differently in each shell"); next }
        my @files = ($path);
        if ($path =~ /[*?[{]/) {
            my $base = $cmd->{dir};
            if (!defined $base && !File::Spec->file_name_is_absolute($path)) { $s->{on}{unknown}->("the files $path"); next }
            # Glob only the argument: the folder's own name may hold [ or *.
            (my $quoted = $base // '') =~ s/([\\*?[\]{}])/\\$1/g;
            my @found = bsd_glob(File::Spec->file_name_is_absolute($path) ? $path : "$quoted/$path");
            @files = @found if @found;
        }
        for my $file (@files) {
            $s->{on}{file}->($file);
            if ($gist) { scan_file($s, $file, $cmd, "the gist file $file"); next }
            # A text asset is published as it is, so check its text too; binaries decode to undef.
            my $abs = BashCommand::resolve($cmd->{dir}, $file, {});
            next unless defined $abs && -f $abs && -s $abs <= $MAX_UNTRACKED_BYTES;
            my $text = decode_text(read_raw($abs) // '');
            $s->{on}{text}->("the release asset $file", $text) if defined $text;
        }
    }
}

# The words of a command without its redirects, and the file a < redirect feeds its stdin, if
# any. Only a word whose < or > is unquoted is a redirect. A <& duplicate is not read.
sub split_redirects {
    my ($cmd) = @_;
    my @w = @{ $cmd->{words} };
    my (@words, $stdin);
    for (my $j = 0; $j < @w; $j++) {
        if ($j > 0 && $cmd->{kinds}[$j] eq 'r' && $w[$j] =~ /^([0-9]*)(<>|<&|>>|>&|>\||&>>|&>|<|>)(.*)$/s) {
            my ($fd, $op, $target) = ($1, $2, $3);
            $target = $w[++$j] // '' unless length $target;
            $stdin = $target if ($op eq '<' || $op eq '<>') && ($fd eq '' || $fd eq '0');
            next;
        }
        push @words, $w[$j];
    }
    return (\@words, $stdin);
}

# Text a command reads on stdin, for a -F - or --body-file - value: the file a < redirect
# names, or the files a cat before a | reads. A heredoc, a here-string, or echo or printf
# before a | puts the text in the command, so the whole command is checked, unless the
# here-string or the echo expands, as $(cmd) does. Text any other command pipes in cannot be
# read here, so it is unknown.
sub scan_stdin {
    my ($s, $cmd, $what) = @_;
    my $unknown = "$what, piped in from another command; write it to a file first";
    my (undef, $file) = split_redirects($cmd);
    if (defined $file) { scan_file($s, $file, $cmd, "$what from $file"); return }
    my @kinds = @{ $cmd->{kinds} };
    if (grep { $kinds[$_] eq 'h' && $cmd->{expands}[$_] } 0 .. $#kinds) { $s->{on}{unknown}->($what); return }
    $s->{on}{text}->($what, $s->{command});
    return unless $cmd->{piped};
    my $from = $cmd->{from};
    my @args = $from ? @{ (split_redirects($from))[0] } : ();
    my $name = @args ? basename($args[0]) : '';
    if ($name eq 'echo' || $name eq 'printf') {
        $s->{on}{unknown}->($unknown) if grep { $_ } @{ $from->{expands} };
        return;
    }
    if ($name eq 'cat') {
        my @files = grep { !/^-./ } @args[1 .. $#args];     # options, but not a lone -
        my $reads_stdin = !@files || grep { $STDIN_PATH{$_} } @files;
        scan_file($s, $_, $from, "$what from $_") for grep { !$STDIN_PATH{$_} } @files;
        scan_stdin($s, $from, $what) if $reads_stdin;       # cat < f, a heredoc or a pipe
        return;
    }
    $s->{on}{unknown}->($unknown);
}

sub scan_commit {
    my ($s, $cmd, $git) = @_;
    $s->{on}{text}->('the commit message', own_text($cmd));   # -m, $(cat <<EOF) and heredocs

    my @rest = @{ $git->{rest} };
    my ($all, @paths) = (0);
    my $message_file = sub {
        my ($file) = @_;
        return unless defined $file;
        if ($STDIN_PATH{$file}) { scan_stdin($s, $cmd, 'the commit message') }
        else { scan_file($s, $file, $git, "the message file $file") }
    };
    while (@rest) {
        my $arg = shift @rest;
        if ($arg eq '--') { push @paths, @rest; last }
        if ($arg =~ /^--file=(.*)$/s) { $message_file->($1); next }
        if ($arg =~ /^--/) {
            $all = 1 if $arg eq '--all';
            next unless $COMMIT_LONG_VALUE{$arg};
            my $value = shift @rest;
            $message_file->($value) if $arg eq '--file';
            next;
        }
        if ($arg =~ /^-(.+)$/s) {                        # a group of short options, such as -aF
            my @chars = split //, $1;
            while (@chars) {
                my $c = shift @chars;
                $all = 1 if $c eq 'a';
                next unless $COMMIT_SHORT_VALUE{$c};
                my $value = @chars ? join('', @chars) : shift @rest;
                @chars = ();
                $message_file->($value) if $c eq 'F';
            }
            next;
        }
        push @paths, $arg;
    }

    my @where = @{ $git->{where} };
    $s->{on}{unknown}->('the changes git commit adds') if $git->{unknown};  # fail closed: its changes cannot be read
    return unless @where;                               # not a repo: message only
    my @commit_paths;
    for my $path (@paths) {
        my $abs = BashCommand::resolve($git->{dir}, $path, $git->{vars});
        if (!defined $abs) { $all = 1; next }
        push @commit_paths, $abs;
    }
    my $top = BashCommand::git_out(\@where, 'rev-parse', '--show-toplevel');
    chomp $top;
    my $has_head = length BashCommand::git_out(\@where, 'rev-parse', '--verify', '--quiet', 'HEAD');
    my $wide = $all || $s->{add_all};                   # unstaged changes are about to be staged
    my @named = (@{ $s->{add_paths} }, @commit_paths);

    if ($has_head) {
        scan_diff($s, \@where, $top, $wide ? 'worktree' : 'index', 'HEAD', $wide ? 'HEAD' : '--cached');
        scan_diff($s, \@where, $top, 'worktree', 'HEAD', 'HEAD', '--', @named) if @named && !$wide;
    } else {
        scan_diff($s, \@where, $top, 'index', undef, '--cached');
        scan_diff($s, \@where, $top, 'worktree', 'index', '--', ($wide ? () : @named)) if $wide || @named;
    }
    scan_untracked($s, $top, $s->{add_force}) if $s->{add_all};
    scan_untracked($s, $top, $s->{add_force}, @{ $s->{add_paths} }) if @{ $s->{add_paths} };
}

# Decode file bytes as scripts/check.sh does: UTF-16 or UTF-32 when a byte order mark says
# so, otherwise UTF-8. undef means binary.
sub decode_text {
    my ($raw) = @_;
    my $encoding = $raw =~ /\A(?:\xFF\xFE\0\0|\0\0\xFE\xFF)/ ? 'UTF-32'
                 : $raw =~ /\A(?:\xFF\xFE|\xFE\xFF)/          ? 'UTF-16' : 'UTF-8';
    return undef if $encoding eq 'UTF-8' && $raw =~ /\0/;
    my $text = decode($encoding, $raw);
    return undef if $encoding ne 'UTF-8' && $text =~ /[\x00-\x08\x0E-\x1F\x{FFFD}]/;
    return $text;
}

sub read_raw {
    my ($path) = @_;
    open(my $fh, '<:raw', $path) or return undef;
    my $raw = do { local $/; <$fh> } // '';
    close $fh;
    return $raw;
}

sub scan_file {
    my ($s, $path, $ctx, $what) = @_;
    my $file = BashCommand::resolve($ctx->{dir}, $path, $ctx->{vars});
    # A path only the shell knows, such as F=$(mktemp), or one the subshell rule made unknown,
    # cannot be read, so fail closed.
    $s->{on}{unknown}->($what) unless defined $file;
    # A heredoc in the command may write this file, as in cat > body.md <<EOF, whether or not an
    # old copy exists, so its text is checked too. A file that does not exist yet and no
    # heredoc writes comes from cp, curl or a script, so it cannot be read: fail closed.
    my $heredoc = $s->{command} =~ /<<-?\s*['"]?[A-Za-z0-9_]/;
    $s->{on}{text}->($what, $s->{command}) if $heredoc;
    if (!-e $file) {
        $s->{on}{unknown}->("$what, which does not exist yet; write it in an earlier command") unless $heredoc;
        return;
    }
    return unless -f $file;
    my $text = decode_text(read_raw($file) // '');
    $s->{on}{text}->($what, $text) if defined $text;
}

# Added lines only: a line already in the repo is not this commit's doing. $new and $old say
# where the two sides of the diff live, for files git shows as binary (UTF-16 text).
sub scan_diff {
    my ($s, $where, $top, $new, $old, @args) = @_;
    my ($file, $line, $in_header, $deleted) = ('', 0, 0, 0);
    my $end_header = sub { $s->{on}{file}->($file) if $in_header && !$deleted; $in_header = 0 };
    for my $row (split /\n/, decode('UTF-8', BashCommand::git_out($where, @DIFF, @args))) {
        if ($row =~ m{^diff --git a/(.*) b/(.*)$}) {
            $end_header->();
            ($file, $in_header, $deleted) = ($2, 1, 0);
            next;
        }
        if ($in_header) {
            if ($row =~ m{^\+\+\+ b/(.*)$})            { $file = $1 }
            elsif ($row =~ /^deleted file mode/)        { $deleted = 1 }
            elsif ($row =~ /^Binary files .* differ$/)  { scan_blob($s, $where, $top, $file, $new, $old) unless $deleted }
            elsif ($row =~ /^@@ -\S+ \+(\d+)/)          { $line = $1; $end_header->() }
            next;
        }
        if ($row =~ /^@@ -\S+ \+(\d+)/) { $line = $1; next }
        next unless $row =~ /^\+(.*)$/s;
        $s->{on}{line}->($file, $line, $1);
        $line++;
    }
    $end_header->();
}

# A file git calls binary may be UTF-16 or UTF-32 text: pass on its lines that are new.
sub scan_blob {
    my ($s, $where, $top, $file, $new, $old) = @_;
    my $blob = sub {
        my ($side) = @_;
        return '' unless defined $side;
        return BashCommand::git_out($where, 'cat-file', 'blob', $side eq 'HEAD' ? "HEAD:$file" : ":$file")
            if $side ne 'worktree';
        return length $top ? read_raw(File::Spec->catfile($top, $file)) // '' : '';
    };
    my $text = decode_text($blob->($new));
    return unless defined $text;
    my %before = map { $_ => 1 } split /\n/, decode_text($blob->($old)) // '';
    my $n = 0;
    for my $row (split /\n/, $text) {
        $n++;
        $s->{on}{line}->($file, $n, $row) unless $before{$row};
    }
}

sub scan_untracked {
    my ($s, $top, $force, @paths) = @_;
    return unless length $top;
    my @list = ('ls-files', '--others', ($force ? () : '--exclude-standard'), '-z', '--', @paths);
    for my $name (split /\0/, BashCommand::git_out(['-C', $top], @list)) {
        my $path = File::Spec->catfile($top, $name);
        next if -l $path || !-f $path;
        $s->{on}{file}->($name);
        next if -s $path > $MAX_UNTRACKED_BYTES;
        my $text = decode_text(read_raw($path) // '');
        next unless defined $text;
        my $n = 0;
        for my $row (split /\n/, $text) {
            $n++;
            $s->{on}{line}->($name, $n, $row);
        }
    }
}

1;
