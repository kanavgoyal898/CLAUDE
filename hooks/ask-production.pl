#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It asks the user before a command that changes
# a live system: a deploy, or a change to a cluster or to infrastructure, such as kubectl apply,
# terraform apply or vercel --prod. Reads, plans and dry runs do not ask. The rules are in
# ask-production.policy next to this file, or the file ASK_PRODUCTION_POLICY names.
# hooks/lib/AskPolicy.pm reads them and prints the "ask" decision.
#
# The hook cannot tell a production target from a staging one, so it asks for both. It is a
# guardrail, not a security boundary: a script, an alias or bash -c "..." can get past it.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use AskPolicy;

AskPolicy::run(
    name   => 'ask-production',
    policy => "$FindBin::RealBin/ask-production.policy",
    env    => 'ASK_PRODUCTION_POLICY',
    # Help for a command changes nothing: terraform apply -help, firebase deploy --help. Only
    # the words before a -- count: after it they belong to a command run elsewhere, as in
    # kubectl exec web -- app --help.
    skip   => sub {
        for my $word (@{ $_[0]{words} }) { last if $word eq '--'; return 1 if $word eq '--help' || $word eq '-help' }
        return 0;
    },
);
