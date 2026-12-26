#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Edit, Write, MultiEdit and NotebookEdit tools. It asks the
# user before an edit of a file that can leak a secret or change the guardrails: .env files,
# private keys, token files, Claude Code's settings.json, git's config and hooks, and CI
# workflows. The rules are in ask-protected.policy next to this file, or the file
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

my %TOOLS = map { $_ => 1 } qw(Edit Write MultiEdit NotebookEdit);
my %o = (name => 'ask-protected', env => 'ASK_PROTECTED_POLICY', what => 'this edit');
my $policy = $ENV{ $o{env} } || "$FindBin::RealBin/ask-protected.policy";

my $input = eval { decode_json(do { local $/; <STDIN> } // '') };
exit 0 unless ref $input eq 'HASH' && $TOOLS{ $input->{tool_name} // '' } && ref $input->{tool_input} eq 'HASH';
my $path = $input->{tool_input}{file_path} // $input->{tool_input}{notebook_path};
exit 0 unless defined $path && !ref $path && length $path;
$path = File::Spec->rel2abs($path, $input->{cwd}) unless File::Spec->file_name_is_absolute($path);

my @rules = AskPolicy::load_policy($policy, \%o);
AskPolicy::ask(\%o, "cannot be checked, because the policy file $policy has no rules", "fix $o{env} or restore the file")
    unless @rules;
my @paths = ($path);
my $real = -e $path ? realpath($path) : undef;
push @paths, $real if defined $real && $real ne $path;

# ~/ in a rule means the home folder, as given and with its links resolved.
my @homes = grep { defined && length } ($ENV{HOME}, defined $ENV{HOME} && -d $ENV{HOME} ? realpath($ENV{HOME}) : undef);
for my $rule (@rules) {
    my $re = $rule->{re};
    my @res = $rule->{text} =~ m{^\^~/} ? map { my $h = quotemeta $_; my $t = $rule->{text}; $t =~ s{^\^~/}{^$h/}; qr/$t/ } @homes
                                        : ($re);
    for my $candidate (@paths) {
        for my $r (@res) {
            AskPolicy::ask(\%o, "changes a file that $rule->{reason}", $candidate) if $candidate =~ $r;
        }
    }
}
exit 0;
