#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It asks the user before a command that destroys
# work git or the trash cannot bring back, such as rm -rf, git reset --hard or git clean -f. The
# rules are in ask-destructive.policy next to this file, or the file ASK_DESTRUCTIVE_POLICY names.
# It prints an "ask" decision and exits 0, so the command still runs once the user approves;
# in a headless claude -p session nobody can approve, so Claude Code refuses it.
#
# This is a guardrail, not a security boundary: it reads the command as text, so a script, an
# alias or bash -c "..." can get past it.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use File::Basename qw(basename);
use JSON::PP;

use constant MAX_SHOWN => 200;                 # characters of the command shown in the prompt
use constant WORD_SPACE => "\x1f";             # stands for a space inside one word, so \s skips it

# Folders a build or an install makes again, which a recursive rm may delete without asking when
# they are named directly, as in rm -rf node_modules dist. Claude deletes these often, and a prompt
# that comes that often gets approved unread.
my %REBUILT = map { $_ => 1 } qw(node_modules dist build out target coverage .venv venv __pycache__
    .pytest_cache .mypy_cache .ruff_cache .tox .next .nuxt .turbo .parcel-cache .gradle .cache);
# Temporary folders: a path below one, never the folder itself, may be deleted without asking.
# Fixed system folders only: TMPDIR can name any folder, such as the home folder. macOS's own
# TMPDIR is below /var/folders.
my @TEMP_ROOTS = qw(/tmp /private/tmp /var/folders /private/var/folders);
# xargs options that take a separate value, so the value is not read as the command.
my %XARGS_OPTS_WITH_VALUE = map { $_ => 1 } qw(-n -P -L -s -I -E -d -a --max-args --max-procs
    --max-lines --max-chars --replace --eof --delimiter --arg-file);

my ($command, $cwd) = BashCommand::read_input() or exit 0;
my $policy = $ENV{ASK_DESTRUCTIVE_POLICY} || "$FindBin::RealBin/ask-destructive.policy";
my @rules = load_policy($policy);
ask("cannot be checked, because the policy file $policy has no rules", "fix ASK_DESTRUCTIVE_POLICY or restore the file")
    unless @rules;
for my $cmd (BashCommand::commands($command, $cwd)) {
    for my $line (lines($cmd)) {
        for my $rule (@rules) {
            ask($rule->{reason}, $line) if $line =~ $rule->{re};
        }
    }
}
exit 0;

# Each rule as { re, reason }. A rule that does not compile is skipped, so one typo in the
# policy cannot stop every command; scripts/check.sh checks the shipped policy compiles.
sub load_policy {
    my ($path) = @_;
    # A policy that cannot be read would turn the hook off without a sign, so ask every time.
    open(my $fh, '<', $path) or ask("cannot be checked, because the policy file $path cannot be read",
                                    "fix ASK_DESTRUCTIVE_POLICY or restore the file");
    my @rules;
    while (my $text = <$fh>) {
        $text =~ s/\r?\n\z//;
        next if $text =~ /^\s*(?:#|$)/;
        my ($pattern, $reason) = $text =~ /^(.*?)\s{2,}#\s+(.*?)\s*$/ ? ($1, $2) : ($text, 'it matches the ask-destructive policy');
        my $re = eval { qr/$pattern/ } or next;
        push @rules, { re => $re, reason => $reason };
    }
    return @rules;
}

# The command as the policy reads it: words joined by spaces, the program without its folder,
# and git without its global options. The SQL a database shell reads from a heredoc, or from an
# echo or printf piped into it, is added as one more word, so `psql <<EOF` is checked too.
# Under xargs, the command xargs runs is read too, without the xargs options, so
# `... | xargs git branch -D` is checked as git branch -D. The xargs form stays, for the rule
# that asks about xargs rm with any flags.
sub lines {
    my ($cmd) = @_;
    my @words = @{ $cmd->{words} } or return;
    my @lines = normalize($cmd);
    if (basename($words[0]) eq 'xargs') {
        my $i = 1;
        while ($i < @words && $words[$i] =~ /^-/) {
            last if $words[$i++] eq '--';
            $i++ if $XARGS_OPTS_WITH_VALUE{ $words[$i - 1] };
        }
        if ($i < @words) {
            my %inner = (%$cmd, words => [ @words[$i .. $#words] ],
                         expands => [ @{ $cmd->{expands} // [] }[$i .. $#words] ], heredoc => '', piped => 0);
            push @lines, lines(\%inner);
        }
    }
    return grep { defined } @lines;
}

# True for a recursive rm whose every target is a rebuilt folder named directly, or a path
# below a temporary folder. A target the shell expands, or one with .., is never safe.
sub safe_rm {
    my ($cmd) = @_;
    my @words = @{ $cmd->{words} };
    my @expands = @{ $cmd->{expands} // [] };
    my ($targets, $options_done) = (0, 0);
    for my $i (1 .. $#words) {
        my $word = $words[$i];
        if (!$options_done && $word eq '--') { $options_done = 1; next }
        next if !$options_done && $word =~ /^-/;
        return 0 if $expands[$i] || $word =~ m{(?:^|/)\.\.(?:/|$)};
        (my $path = $word) =~ s{/+$}{};
        $path =~ s{^(?:\./)+}{};
        my $under_temp = grep { index($path, "$_/") == 0 && length $path > length("$_/") } @TEMP_ROOTS;
        return 0 unless $REBUILT{$path} || $under_temp;
        $targets++;
    }
    return $targets > 0;
}

sub normalize {
    my ($cmd) = @_;
    my @words = @{ $cmd->{words} } or return;
    my $program = basename($words[0]);
    return if $program eq 'rm' && safe_rm($cmd);
    if ($program eq 'git') {
        my $git = BashCommand::git_parts($cmd);
        return unless defined $git->{sub};
        @words = ('git', $git->{sub}, @{ $git->{rest} });
    } else {
        $words[0] = $program;
    }
    push @words, $cmd->{heredoc} if length($cmd->{heredoc} // '');
    my $from = $cmd->{piped} ? $cmd->{from} : undef;
    if ($from && @{ $from->{words} } && basename($from->{words}[0]) =~ /^(?:echo|printf|cat)$/) {
        push @words, @{ $from->{words} }[1 .. $#{ $from->{words} }];
        push @words, $from->{heredoc} if length($from->{heredoc} // '');
    }
    return join ' ', map { (my $w = $_) =~ s/\s/WORD_SPACE/ge; $w } @words;
}

sub ask {
    my ($reason, $line) = @_;
    (my $shown = $line) =~ s/\x1f/ /g;
    $shown =~ s/[\p{Cc}\p{Cf}]/ /g;
    $shown = substr($shown, 0, MAX_SHOWN) . '...' if length $shown > MAX_SHOWN;
    print JSON::PP->new->utf8->canonical->encode({ hookSpecificOutput => {
        hookEventName            => 'PreToolUse',
        permissionDecision       => 'ask',
        permissionDecisionReason => "ask-destructive: this command $reason: $shown",
    } }), "\n";
    exit 0;
}
