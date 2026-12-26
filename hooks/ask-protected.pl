#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Edit, Write, MultiEdit and NotebookEdit tools. It asks the
# user before an edit of a file that can leak a secret or change the guardrails: .env files,
# private keys, token files, Claude Code's settings.json, these hooks, git's config and hooks,
# and CI workflows. The rules are in ask-protected.policy next to this file, or the file
# ASK_PROTECTED_POLICY names. hooks/lib/AskPolicy.pm reads them and prints the "ask" decision.
#
# It checks only these tools: a Bash command such as echo > .env gets past it.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use AskPolicy;
use Cwd qw(realpath);
use File::Spec;
use JSON::PP qw(decode_json);
use Encode qw(decode);

my %TOOLS = map { $_ => 1 } qw(Edit Write MultiEdit NotebookEdit);
use constant MAX_LINKS => 16;                  # symlinks followed for one path, so a loop ends

my %o = (name => 'ask-protected', env => 'ASK_PROTECTED_POLICY', what => 'this edit');
my $policy = $ENV{ $o{env} } || "$FindBin::RealBin/ask-protected.policy";

my $input = eval { decode_json(do { local $/; <STDIN> } // '') };
exit 0 unless ref $input eq 'HASH' && $TOOLS{ $input->{tool_name} // '' } && ref $input->{tool_input} eq 'HASH';
my $path = $input->{tool_input}{file_path} // $input->{tool_input}{notebook_path};
exit 0 unless defined $path && !ref $path && length $path;
# Work in UTF-8 bytes, as HOME and the file system do; decode only for the prompt.
utf8::encode($path);
my $cwd = defined $input->{cwd} && !ref $input->{cwd} ? $input->{cwd} : '/';
my $home = length($ENV{HOME} // '') ? $ENV{HOME} : (getpwuid $<)[7];
$path =~ s{^~(?=/|$)}{$home} if defined $home;        # ~/.ssh/x names the home folder, not ./~
$path = File::Spec->rel2abs($path, $cwd) unless File::Spec->file_name_is_absolute($path);

my @rules = AskPolicy::load_policy($policy, \%o);
AskPolicy::ask(\%o, "cannot be checked, because the policy file $policy has no rules", "fix $o{env} or restore the file")
    unless @rules;

my $logical = tidy($path);
my %seen;
my $links = 0;
my @paths = grep { defined && !$seen{$_}++ } ($path, $logical, resolve($path));

# A rule that starts with ~/ matches below the home folder, and one that starts with @HOOKS@/
# below this hook's folder, each as given and with its links resolved. A HOME that is unset
# falls back to the account's home folder, so the ~/ rules never turn off.
my %prefix = ('~' => [ roots($home) ], '@HOOKS@' => [ roots($FindBin::Bin), roots($FindBin::RealBin) ]);
for my $rule (@rules) {
    my $text = $rule->{text};
    my @res;
    if ($text =~ m{^\^?(~|\@HOOKS\@)/(.*)$}s) {
        my ($name, $rest) = ($1, $2);
        @res = map { my $root = quotemeta $_; eval { qr/^$root\/$rest/i } // () } @{ $prefix{$name} };
    } else {
        @res = eval { qr/$text/i } // ();
    }
    # Case is ignored: macOS file systems fold it, so .Env names the same file as .env.
    for my $candidate (@paths) {
        for my $re (@res) {
            AskPolicy::ask(\%o, "changes a file that $rule->{reason}", decode('UTF-8', $candidate)) if $candidate =~ $re;
        }
    }
}
exit 0;

# The folder as given and with its links resolved.
sub roots {
    my ($dir) = @_;
    return () unless defined $dir && length $dir;
    my $real = -d $dir ? realpath($dir) : undef;
    return grep { defined } ($dir, defined $real && $real ne $dir ? $real : undef);
}

# An absolute path with //, /./ and .. removed, without touching the disk.
sub tidy {
    my ($p) = @_;
    my @parts;
    for my $part (split m{/+}, $p) {
        next if $part eq '' || $part eq '.';
        if ($part eq '..') { pop @parts; next }
        push @parts, $part;
    }
    return '/' . join '/', @parts;
}

# Where the path really goes, found one part at a time as the kernel does: a symlink is followed
# where it appears, even when its target does not exist yet, so a .. after a linked folder goes
# to the link target's parent. Once a part does not exist, the rest is joined as text.
sub resolve {
    my ($p) = @_;
    my @todo = grep { length && $_ ne '.' } split m{/+}, $p;
    my $at = '';
    while (@todo) {
        my $part = shift @todo;
        if ($part eq '..') { $at =~ s{/[^/]*$}{}; next }
        my $next = "$at/$part";
        if (-l $next && $links++ < MAX_LINKS) {
            my $target = readlink $next;
            if (defined $target) {
                $at = '' if $target =~ m{^/};
                unshift @todo, grep { length && $_ ne '.' } split m{/+}, $target;
                next;
            }
        }
        if (!-e $next) { return tidy(join '/', $next, @todo) }
        $at = $next;
    }
    return length $at ? $at : '/';
}
