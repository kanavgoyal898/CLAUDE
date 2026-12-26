#!/usr/bin/env perl
# Claude Code Stop hook, opt-in. When Claude is about to end its turn in a git repo with work
# that is not saved, it asks Claude once to go on: commit what passes, push, or say in the reply
# why the work stays as it is. Unsaved work is a changed, staged or new file that git does not
# ignore, or a commit the branch's upstream does not have. An untracked HANDOFF.md is left out,
# since it is never committed. Exit 2 sends the message to Claude as the reason to go on.
#
# It is a heuristic, so it is off by default: a turn that only answers a question can end with
# uncommitted work on purpose. It asks once per stop: when Claude Code is already going on
# because of a stop hook, stop_hook_active is true and the hook lets Claude stop.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use JSON::PP qw(decode_json);

my $MAX_FILES = 10;                                 # files named in the message
my @GIT = ('-c', 'core.fsmonitor=false', '--no-optional-locks');   # the repo's config runs nothing

my $input = eval { decode_json(do { local $/; <STDIN> } // '') };
exit 0 unless ref $input eq 'HASH';
exit 0 if $input->{stop_hook_active};
my $cwd = $input->{cwd};
exit 0 unless defined $cwd && !ref $cwd && -d $cwd;
my $top = (split /\n/, BashCommand::git_out(['-C', $cwd], 'rev-parse', '--show-toplevel'))[0];
exit 0 unless defined $top && length $top;
my @where = ('-C', $top);

my @files;
for my $entry (split /\0/, BashCommand::git_out(\@where, @GIT, 'status', '--porcelain', '-z', '--no-renames', '--untracked-files=all')) {
    next unless length $entry > 3;
    my $path = substr($entry, 3);
    next if $path eq 'HANDOFF.md' && substr($entry, 0, 2) eq '??';
    push @files, $path;
}
my $ahead = 0;
if (length BashCommand::git_out(\@where, 'rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{upstream}')) {
    ($ahead) = BashCommand::git_out(\@where, 'rev-list', '--count', '@{upstream}..HEAD') =~ /(\d+)/;
    $ahead //= 0;
}
exit 0 unless @files || $ahead;

my @lines = ("Before you stop: this repo has work that is not saved.");
if (@files) {
    my @shown = @files > $MAX_FILES ? @files[0 .. $MAX_FILES - 1] : @files;
    s/\p{Cc}/ /g for @shown;
    push @lines, scalar(@files) . " file(s) not committed: " . join(', ', @shown)
        . (@files > $MAX_FILES ? ", and " . (@files - $MAX_FILES) . " more" : '') . '.';
}
push @lines, "$ahead commit(s) not pushed to the branch's upstream." if $ahead;
push @lines, "Commit what passes and push it, or say in your reply why it stays as it is. Then stop.";
print STDERR join("\n", @lines), "\n";
exit 2;
