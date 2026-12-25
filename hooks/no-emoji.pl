#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "no emoji anywhere":
# before `git commit` it checks the message and the lines being added, and before `gh pr` or
# `gh issue` create, edit, comment or review it checks the text. Exit 2 blocks the command
# and shows stderr to Claude; exit 0 lets it run.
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
my %GH_TEXT_ACTIONS = map { $_ => 1 } qw(create edit comment review);
my $MAX_UNTRACKED_BYTES = 1_000_000;                     # skip big untracked files, which are rarely text

my ($command, $cwd) = BashCommand::read_input() or exit 0;
my @cmds = BashCommand::commands($command, $cwd);

my $stages_files = 0;                                    # an earlier git add/rm/mv in this command
for my $cmd (@cmds) {
    my @w = @{ $cmd->{words} };
    if (BashCommand::is_git($cmd)) {
        my $git = BashCommand::git_parts($cmd);
        my $sub = $git->{sub} // '';
        if ($sub =~ /^(?:add|rm|mv|stage)$/) { $stages_files = 1; next }
        check_commit($git) if $sub eq 'commit';
    } elsif ($w[0] =~ m{(?:^|/)gh$} && @w >= 3 && ($w[1] eq 'pr' || $w[1] eq 'issue')
             && $GH_TEXT_ACTIONS{$w[2]}) {
        check_text("the gh $w[1] $w[2] command", $command);
    }
}
exit 0;

sub check_commit {
    my ($git) = @_;
    check_text('the commit message', $command);       # covers -m, heredocs and $(cat <<EOF)

    my @rest = @{ $git->{rest} };
    my $all = 0;
    while (@rest) {
        my $arg = shift @rest;
        if ($arg eq '-F' || $arg eq '--file') { check_file(shift(@rest), $git); next }
        if ($arg =~ /^--file=(.+)$/s)          { check_file($1, $git); next }
        $all = 1 if $arg eq '--all' || $arg =~ /^-[a-zA-Z]*a[a-zA-Z]*$/;
        shift @rest if $arg =~ /^-[a-zA-Z]*[mFCc]$/;       # an option whose value follows
    }

    my @where = @{ $git->{where} };
    return unless @where;                               # unknown or not a repo: message only
    my $has_head = length BashCommand::git_out(\@where, 'rev-parse', '--verify', '--quiet', 'HEAD');
    # Files staged in this same command are not staged yet, so look wider then.
    my $wide = $all || $stages_files;
    my @diff = ('diff', '--no-color', '--no-ext-diff', '-U0');
    push @diff, $wide && $has_head ? ('HEAD') : ('--cached');
    check_diff(BashCommand::git_out(\@where, @diff));
    check_untracked(\@where, $git->{name}) if $stages_files;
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
    my ($path, $git) = @_;
    return unless defined $path;
    my $file = BashCommand::resolve($git->{dir}, $path, $git->{vars});
    return unless defined $file && -f $file;
    open(my $fh, '<:raw', $file) or return;
    my $raw = do { local $/; <$fh> } // '';
    close $fh;
    check_text("the message file $path", decode('UTF-8', $raw));
}

# Added lines only: an emoji already in the repo is not this commit's doing.
sub check_diff {
    my ($diff) = @_;
    my ($file, $line) = ('', 0);
    for my $row (split /\n/, decode('UTF-8', $diff)) {
        if ($row =~ m{^\+\+\+ (?:b/)?(.*)$}) { $file = $1; next }
        if ($row =~ /^@@ -\S+ \+(\d+)/)       { $line = $1; next }
        next unless $row =~ /^\+(.*)$/s;
        my $text = $1;
        block($file, sprintf('line %d has %s', $line, codepoint($&))) if $text =~ $EMOJI;
        $line++;
    }
}

sub check_untracked {
    my ($where, $root) = @_;
    my $top = BashCommand::git_out($where, 'rev-parse', '--show-toplevel');
    chomp $top;
    return unless length $top;
    for my $name (split /\0/, BashCommand::git_out($where, 'ls-files', '--others', '--exclude-standard', '-z')) {
        my $path = File::Spec->catfile($top, $name);
        next if -l $path || !-f $path || -s $path > $MAX_UNTRACKED_BYTES || -B $path;
        open(my $fh, '<:raw', $path) or next;
        my $raw = do { local $/; <$fh> } // '';
        close $fh;
        my $n = 0;
        for my $text (split /\n/, decode('UTF-8', $raw)) {
            $n++;
            block($name, sprintf('line %d has %s', $n, codepoint($&))) if $text =~ $EMOJI;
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
