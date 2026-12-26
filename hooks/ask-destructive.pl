#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It asks the user before a command that destroys
# work git or the trash cannot bring back, such as rm -rf, git reset --hard or git clean -f. The
# rules are in ask-destructive.policy next to this file, or the file ASK_DESTRUCTIVE_POLICY names.
# hooks/lib/AskPolicy.pm reads them and prints the "ask" decision.
#
# This is a guardrail, not a security boundary: it reads the command as text, so a script, an
# alias or bash -c "..." can get past it.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use AskPolicy;
use File::Basename qw(basename);

# Folders a build or an install makes again, which a recursive rm may delete without asking when
# they are named directly, as in rm -rf node_modules dist. Claude deletes these often, and a prompt
# that comes that often gets approved unread.
my %REBUILT = map { $_ => 1 } qw(node_modules dist build out target coverage .venv venv __pycache__
    .pytest_cache .mypy_cache .ruff_cache .tox .next .nuxt .turbo .parcel-cache .gradle .cache);
# Temporary folders: a path below one, never the folder itself, may be deleted without asking.
# Fixed system folders only: TMPDIR can name any folder, such as the home folder. macOS's own
# TMPDIR is below /var/folders.
my @TEMP_ROOTS = qw(/tmp /private/tmp /var/folders /private/var/folders);

AskPolicy::run(
    name   => 'ask-destructive',
    policy => "$FindBin::RealBin/ask-destructive.policy",
    env    => 'ASK_DESTRUCTIVE_POLICY',
    skip   => sub { basename($_[0]{words}[0]) eq 'rm' && safe_rm($_[0]) },
);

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
