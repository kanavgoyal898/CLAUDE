#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Agent tool, wired into the subagents in agents/ through
# their frontmatter. It lets a subagent start only the built-in Explore agent, which is
# read-only. Claude Code ignores an Agent(Explore) list in a subagent's tools, so without this
# hook the rule would live only in the agents' instructions. Exit 2 blocks the call and shows
# stderr to Claude; exit 0 lets it run.
use strict;
use warnings;
use JSON::PP qw(decode_json);

my $ALLOWED = 'Explore';
# Agent is the current tool name; Task is the name older Claude Code versions use.
my %AGENT_TOOLS = map { $_ => 1 } qw(Agent Task);

my $raw = do { local $/; <STDIN> } // '';
my $input = eval { decode_json($raw) };
# This hook guards one narrow call, so input it cannot read blocks it rather than lets it run.
block("could not read the hook input, so the agent call was not checked") unless ref $input eq 'HASH';
exit 0 unless $AGENT_TOOLS{ $input->{tool_name} // '' };

my $tool_input = ref $input->{tool_input} eq 'HASH' ? $input->{tool_input} : {};
my $type = $tool_input->{subagent_type};
# With no subagent_type, Claude Code starts general-purpose, which can edit files.
block("the call names no agent type, so it would start general-purpose") unless defined $type && !ref $type;
exit 0 if $type eq $ALLOWED;
block("it asked for '$type'");

sub block {
    my ($why) = @_;
    print STDERR "Blocked: this agent may start only the built-in $ALLOWED agent, and $why. "
      . "Use subagent_type \"$ALLOWED\" for a read-only search. If the work needs another agent, "
      . "say so in your report and the main session will decide.\n";
    exit 2;
}
