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

my ($command, $cwd) = BashCommand::read_input() or exit 0;
my $policy = $ENV{ASK_DESTRUCTIVE_POLICY} || "$FindBin::RealBin/ask-destructive.policy";
my @rules = load_policy($policy);
for my $cmd (BashCommand::commands($command, $cwd)) {
    my $line = normalize($cmd) // next;
    for my $rule (@rules) {
        ask($rule->{reason}, $line) if $line =~ $rule->{re};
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
sub normalize {
    my ($cmd) = @_;
    my @words = @{ $cmd->{words} } or return;
    my $program = basename($words[0]);
    if ($program eq 'git') {
        my $git = BashCommand::git_parts($cmd);
        return unless defined $git->{sub};
        @words = ('git', $git->{sub}, @{ $git->{rest} });
    } else {
        $words[0] = $program;
    }
    push @words, $cmd->{heredoc} if length($cmd->{heredoc} // '');
    my $from = $cmd->{piped} ? $cmd->{from} : undef;
    if ($from && @{ $from->{words} } && $from->{words}[0] =~ /^(?:echo|printf|cat)$/) {
        push @words, @{ $from->{words} }[1 .. $#{ $from->{words} }];
        push @words, $from->{heredoc} if length($from->{heredoc} // '');
    }
    return join ' ', map { (my $w = $_) =~ s/\s/WORD_SPACE/ge; $w } @words;
}

sub ask {
    my ($reason, $line) = @_;
    (my $shown = $line) =~ s/\x1f/ /g;
    $shown =~ s/\p{Cc}/ /g;
    $shown = substr($shown, 0, MAX_SHOWN) . '...' if length $shown > MAX_SHOWN;
    print JSON::PP->new->utf8->canonical->encode({ hookSpecificOutput => {
        hookEventName            => 'PreToolUse',
        permissionDecision       => 'ask',
        permissionDecisionReason => "ask-destructive: this command $reason: $shown",
    } }), "\n";
    exit 0;
}
