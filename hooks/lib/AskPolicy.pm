package AskPolicy;
# Shared code for the ask-* hooks: load a policy file of regex rules, read each simple command
# of a Bash call the way the rules expect, and print the PreToolUse "ask" decision for the first
# rule that matches. The decision exits 0, so the command still runs once the user approves; in
# a headless claude -p session nobody can approve, so Claude Code refuses it.
use strict;
use warnings;
use BashCommand;
use File::Basename qw(basename);
use JSON::PP;

use constant MAX_SHOWN => 200;                 # characters of the command shown in the prompt
use constant WORD_SPACE => "\x1f";             # stands for a space inside one word, so \s skips it

# xargs options that take a separate value, so the value is not read as the command.
my %XARGS_OPTS_WITH_VALUE = map { $_ => 1 } qw(-n -P -L -s -I -E -d -a --max-args --max-procs
    --max-lines --max-chars --replace --eof --delimiter --arg-file);

# Check the Bash call on stdin and exit. name is the hook's name, policy the default policy
# file, env the variable that names a replacement, and skip, when given, a function that is
# true for a simple command no rule should see.
sub run {
    my (%o) = @_;
    my ($command, $cwd) = BashCommand::read_input() or exit 0;
    my $policy = $ENV{ $o{env} } || $o{policy};
    my @rules = load_policy($policy, \%o);
    ask(\%o, "cannot be checked, because the policy file $policy has no rules", "fix $o{env} or restore the file")
        unless @rules;
    for my $cmd (BashCommand::commands($command, $cwd)) {
        for my $line (lines($cmd, $o{skip})) {
            for my $rule (@rules) {
                ask(\%o, $rule->{reason}, $line) if $line =~ $rule->{re};
            }
        }
    }
    exit 0;
}

# Each rule as { re, reason }. A rule that does not compile is skipped, so one typo in the
# policy cannot stop every command; scripts/check.sh checks the shipped policies compile.
sub load_policy {
    my ($path, $o) = @_;
    # A policy that cannot be read would turn the hook off without a sign, so ask every time.
    open(my $fh, '<', $path) or ask($o, "cannot be checked, because the policy file $path cannot be read",
                                    "fix $o->{env} or restore the file");
    my @rules;
    while (my $text = <$fh>) {
        $text =~ s/\r?\n\z//;
        next if $text =~ /^\s*(?:#|$)/;
        my ($pattern, $reason) = $text =~ /^(.*?)\s{2,}#\s+(.*?)\s*$/ ? ($1, $2) : ($text, "it matches the $o->{name} policy");
        my $re = eval { qr/$pattern/ } or next;
        push @rules, { re => $re, reason => $reason };
    }
    return @rules;
}

# The command as the policies read it: words joined by spaces, the program without its folder,
# and git without its global options. A heredoc, or the words of an echo, printf or cat piped
# in, come last as one more word, so `psql <<EOF` is checked too. Under xargs, the command xargs
# runs is read too, without the xargs options, so `... | xargs git branch -D` is checked as
# git branch -D. The xargs form stays, for rules about xargs itself.
sub lines {
    my ($cmd, $skip) = @_;
    my @words = @{ $cmd->{words} } or return;
    my @lines = normalize($cmd, $skip);
    if (basename($words[0]) eq 'xargs') {
        my $i = 1;
        while ($i < @words && $words[$i] =~ /^-/) {
            last if $words[$i++] eq '--';
            $i++ if $XARGS_OPTS_WITH_VALUE{ $words[$i - 1] };
        }
        if ($i < @words) {
            my %inner = (%$cmd, words => [ @words[$i .. $#words] ],
                         expands => [ @{ $cmd->{expands} // [] }[$i .. $#words] ], heredoc => '', piped => 0);
            push @lines, lines(\%inner, $skip);
        }
    }
    return grep { defined } @lines;
}

sub normalize {
    my ($cmd, $skip) = @_;
    my @words = @{ $cmd->{words} } or return;
    return if $skip && $skip->($cmd);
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
    if ($from && @{ $from->{words} } && basename($from->{words}[0]) =~ /^(?:echo|printf|cat)$/) {
        push @words, @{ $from->{words} }[1 .. $#{ $from->{words} }];
        push @words, $from->{heredoc} if length($from->{heredoc} // '');
    }
    return join ' ', map { (my $w = $_) =~ s/\s/WORD_SPACE/ge; $w } @words;
}

sub ask {
    my ($o, $reason, $line) = @_;
    (my $shown = $line) =~ s/\x1f/ /g;
    $shown =~ s/[\p{Cc}\p{Cf}]/ /g;
    $shown = substr($shown, 0, MAX_SHOWN) . '...' if length $shown > MAX_SHOWN;
    print JSON::PP->new->utf8->canonical->encode({ hookSpecificOutput => {
        hookEventName            => 'PreToolUse',
        permissionDecision       => 'ask',
        permissionDecisionReason => "$o->{name}: this command $reason: $shown",
    } }), "\n";
    exit 0;
}

1;
