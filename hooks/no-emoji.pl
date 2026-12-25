#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "no emoji anywhere":
# before `git commit` it checks the message and the lines being added, and before `gh pr` or
# `gh issue` create, edit, comment, review or merge it checks the text. Exit 2 blocks the
# command and shows stderr to Claude; exit 0 lets it run.
#
# The emoji test matches scripts/check.sh: a character with emoji presentation by default,
# a pictograph followed by U+FE0F, or the keycap mark U+20E3. Text symbols such as check
# marks, arrows and stars are allowed.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use Encode qw(decode);
use File::Spec;

my $EMOJI = qr/\p{Emoji_Presentation}|\p{Extended_Pictographic}\x{FE0F}|\x{20E3}/;
my %GH_TEXT_ACTIONS = map { $_ => 1 } qw(create edit comment review merge);
my $MAX_UNTRACKED_BYTES = 1_000_000;                     # skip big untracked files, which are rarely text

# git commit options whose value follows, so the value is not read as a pathspec.
my %COMMIT_SHORT_VALUE = map { $_ => 1 } qw(m F C c t);
my %COMMIT_LONG_VALUE = map { $_ => 1 } qw(--message --file --reuse-message --reedit-message --template
    --author --date --fixup --squash --trailer --cleanup --pathspec-from-file);

# Plain diff output whatever the user's git config says: no color, no external or textconv
# drivers, paths from the repo top with fixed prefixes.
my @DIFF = ('diff', '--no-color', '--no-ext-diff', '--no-textconv', '--no-relative',
            '--src-prefix=a/', '--dst-prefix=b/', '-U0');

my ($command, $cwd) = BashCommand::read_input() or exit 0;

# What earlier `git add` commands in this same command will stage: every change, or only
# these absolute paths.
my ($add_all, @add_paths) = (0);

for my $cmd (BashCommand::commands($command, $cwd)) {
    my @w = @{ $cmd->{words} };
    if (BashCommand::is_git($cmd)) {
        my $git = BashCommand::git_parts($cmd);
        my $sub = $git->{sub} // '';
        if ($sub eq 'add' || $sub eq 'stage') { note_add($git); next }
        check_commit($cmd, $git) if $sub eq 'commit';
    } elsif ($w[0] =~ m{(?:^|/)gh$} && @w >= 3 && ($w[1] eq 'pr' || $w[1] eq 'issue')
             && $GH_TEXT_ACTIONS{$w[2]}) {
        check_gh($cmd);
    }
}
exit 0;

# The text one command carries: its words, then the heredocs it reads.
sub own_text {
    my ($cmd) = @_;
    return join(' ', @{ $cmd->{words} }) . "\n" . $cmd->{heredoc};
}

sub note_add {
    my ($git) = @_;
    my @rest = @{ $git->{rest} };
    my @paths;
    while (@rest) {
        my $arg = shift @rest;
        if ($arg eq '--') { push @paths, @rest; last }
        if ($arg =~ /^--pathspec-from-file/) { $add_all = 1; return }
        next if $arg =~ /^-/;
        push @paths, $arg;
    }
    if (!@paths) { $add_all = 1; return }                # git add -A, -u: the whole tree
    for my $path (@paths) {
        my $abs = BashCommand::resolve($git->{dir}, $path, $git->{vars});
        if (!defined $abs) { $add_all = 1; return }      # a path only the shell knows
        push @add_paths, $abs;
    }
}

sub check_gh {
    my ($cmd) = @_;
    my @w = @{ $cmd->{words} };
    my $what = "the gh $w[1] $w[2] command";
    check_text($what, own_text($cmd));
    for (my $j = 3; $j < @w; $j++) {
        my $file;
        if ($w[$j] eq '--body-file' || $w[$j] eq '-F') { $file = $w[++$j] }
        elsif ($w[$j] =~ /^--body-file=(.*)$/s)         { $file = $1 }
        next unless defined $file;
        if ($file eq '-') { check_text($what, $command) }  # piped in: check all of it
        else { check_file($file, $cmd, "the body file $file") }
    }
}

sub check_commit {
    my ($cmd, $git) = @_;
    check_text('the commit message', own_text($cmd));   # -m, $(cat <<EOF) and heredocs

    my @rest = @{ $git->{rest} };
    my ($all, @paths) = (0);
    my $message_file = sub {
        my ($file) = @_;
        return unless defined $file;
        if ($file eq '-') { check_text('the commit message', $command) }  # piped in
        else { check_file($file, $git, "the message file $file") }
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
    return unless @where;                               # unknown or not a repo: message only
    my @commit_paths;
    for my $path (@paths) {
        my $abs = BashCommand::resolve($git->{dir}, $path, $git->{vars});
        if (!defined $abs) { $all = 1; next }
        push @commit_paths, $abs;
    }
    my $top = BashCommand::git_out(\@where, 'rev-parse', '--show-toplevel');
    chomp $top;
    my $has_head = length BashCommand::git_out(\@where, 'rev-parse', '--verify', '--quiet', 'HEAD');
    my $wide = $all || $add_all;                        # unstaged changes are about to be staged
    my @named = (@add_paths, @commit_paths);

    if ($has_head) {
        check_diff(\@where, $top, $wide ? 'worktree' : 'index', 'HEAD', $wide ? 'HEAD' : '--cached');
        check_diff(\@where, $top, 'worktree', 'HEAD', 'HEAD', '--', @named) if @named && !$wide;
    } else {
        check_diff(\@where, $top, 'index', undef, '--cached');
        check_diff(\@where, $top, 'worktree', 'index', '--', ($wide ? () : @named)) if $wide || @named;
    }
    check_untracked(\@where, $top, $add_all ? () : @add_paths) if $add_all || @add_paths;
}

# Decode file bytes as check.sh does: UTF-16 or UTF-32 when a byte order mark says so,
# otherwise UTF-8. undef means binary.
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

sub check_text {
    my ($what, $text) = @_;
    my $n = 0;
    for my $line (split /\n/, $text) {
        $n++;
        next unless $line =~ $EMOJI;
        block($what, sprintf('line %d has %s', $n, codepoint($&)));
    }
}

sub check_file {
    my ($path, $ctx, $what) = @_;
    my $file = BashCommand::resolve($ctx->{dir}, $path, $ctx->{vars});
    return unless defined $file && -f $file;
    my $text = decode_text(read_raw($file) // '');
    check_text($what, $text) if defined $text;
}

# Added lines only: an emoji already in the repo is not this commit's doing. $new and $old
# say where the two sides of the diff live, for files git shows as binary (UTF-16 text).
sub check_diff {
    my ($where, $top, $new, $old, @args) = @_;
    my ($file, $line, $in_header) = ('', 0, 0);
    for my $row (split /\n/, decode('UTF-8', BashCommand::git_out($where, @DIFF, @args))) {
        if ($row =~ m{^diff --git a/(.*) b/(.*)$}) { ($file, $in_header) = ($2, 1); next }
        if ($in_header) {
            if ($row =~ m{^\+\+\+ b/(.*)$})                { $file = $1 }
            elsif ($row =~ /^Binary files .* differ$/)      { check_blob($where, $top, $file, $new, $old) }
            elsif ($row =~ /^@@ -\S+ \+(\d+)/)              { ($line, $in_header) = ($1, 0) }
            next;
        }
        if ($row =~ /^@@ -\S+ \+(\d+)/) { $line = $1; next }
        next unless $row =~ /^\+(.*)$/s;
        my $text = $1;
        block($file, sprintf('line %d has %s', $line, codepoint($&))) if $text =~ $EMOJI;
        $line++;
    }
}

# A file git calls binary may be UTF-16 or UTF-32 text: check its lines that are new.
sub check_blob {
    my ($where, $top, $file, $new, $old) = @_;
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
        block($file, sprintf('line %d has %s', $n, codepoint($&))) if !$before{$row} && $row =~ $EMOJI;
    }
}

sub check_untracked {
    my ($where, $top, @paths) = @_;
    return unless length $top;
    my @list = ('ls-files', '--others', '--exclude-standard', '-z', '--', @paths);
    for my $name (split /\0/, BashCommand::git_out(['-C', $top], @list)) {
        my $path = File::Spec->catfile($top, $name);
        next if -l $path || !-f $path || -s $path > $MAX_UNTRACKED_BYTES;
        my $text = decode_text(read_raw($path) // '');
        next unless defined $text;
        my $n = 0;
        for my $row (split /\n/, $text) {
            $n++;
            block($name, sprintf('line %d has %s', $n, codepoint($&))) if $row =~ $EMOJI;
        }
    }
}

sub codepoint {
    my ($match) = @_;
    return join ' ', map { sprintf 'U+%04X', ord } split //, $match;
}

sub block {
    my ($where, $detail) = @_;
    print STDERR "Blocked by no-emoji: $where contains an emoji ($detail).\n",
        "Your rules say no emoji anywhere: code, docs, commits, PRs or issues. Replace it\n",
        "with words or a plain symbol such as -, * or ->, then run the command again.\n";
    exit 2;
}
