#!/usr/bin/env perl
# Claude Code SessionStart hook for the rule "the next session reads HANDOFF.md, finishes the
# work, then deletes it". The handoff skill writes the file; this hook makes sure a new session
# notices it, because a skill runs only when Claude thinks of it. It prints SessionStart JSON
# whose context points to the file, and never blocks a session: any problem means no output.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use Handoff;
use JSON::PP qw(decode_json encode_json);
use Encode qw(decode encode);

# After compaction the same session goes on, and may be the one that just wrote the file.
my %SKIP_SOURCES = map { $_ => 1 } qw(compact);

my $raw = do { local $/; <STDIN> } // '';
my $input = eval { decode_json($raw) };
exit 0 unless ref $input eq 'HASH';
exit 0 if $SKIP_SOURCES{ $input->{source} // '' };
my $cwd = $input->{cwd};
exit 0 unless defined $cwd && !ref $cwd;
# Paths stay UTF-8 bytes for the file system and git, and are decoded once for the context,
# so a non-ASCII path is named as it is.
$cwd = encode('UTF-8', $cwd);
exit 0 unless -d $cwd;

my $root = Handoff::git($cwd, 'rev-parse', '--show-toplevel');
exit 0 unless defined $root && length $root;
exit 0 unless Handoff::trusted($root);
my $path = "$root/$Handoff::FILE";

print encode_json({
    hookSpecificOutput => {
        hookEventName     => 'SessionStart',
        additionalContext => "A previous session left a handoff at " . decode('UTF-8', $path) . ". Read it first, "
          . "finish the work it lists, then delete it. Never commit it.",
    },
}), "\n";
exit 0;
