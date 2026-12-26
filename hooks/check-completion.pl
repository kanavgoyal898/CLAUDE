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
use Encode qw(decode encode);

my $MAX_FILES = 10;                                 # files named in the message
my $NAME_OK = qr/^[\w.\/@+-]{1,100}$/;              # names shown as written; others are only counted

my $input = eval { decode_json(do { local $/; <STDIN> } // '') };
exit 0 unless ref $input eq 'HASH';
exit 0 if $input->{stop_hook_active};
my $cwd = $input->{cwd};
exit 0 unless defined $cwd && !ref $cwd && -d $cwd;
my $top = (split /\n/, BashCommand::git_out(['-C', $cwd], 'rev-parse', '--show-toplevel'))[0];
exit 0 unless defined $top && length $top;
my @where = ('-C', $top);

# git status runs the repo's fsmonitor and its clean and process filters; turn each one off,
# so a repo's own config runs nothing here.
my @GIT = ('-c', 'core.fsmonitor=false', '--no-optional-locks');
my %filters = map { /^filter\.(.+)\.(?:clean|process)$/s ? ($1 => 1) : () }
    split /\0/, BashCommand::git_out(\@where, 'config', '-z', '--name-only', '--get-regexp', '^filter\..*\.(clean|process)$');
push @GIT, map { ('-c', "filter.$_.clean=", '-c', "filter.$_.process=") } sort keys %filters;

my @files;
for my $entry (split /\0/, BashCommand::git_out(\@where, @GIT, 'status', '--porcelain', '-z', '--no-renames', '--untracked-files=all')) {
    next unless length $entry > 3;
    my $path = substr($entry, 3);
    next if $path eq 'HANDOFF.md' && substr($entry, 0, 2) eq '??';
    push @files, $path;
}
# Commits the upstream does not have; for a branch with no upstream, commits on no remote at all.
# A repo with no remote has nowhere to push, so its commits count as saved.
my ($ahead, $where_to) = (0, "the branch's upstream");
if (length BashCommand::git_out(\@where, 'rev-parse', '--abbrev-ref', '--symbolic-full-name', '@{upstream}')) {
    ($ahead) = BashCommand::git_out(\@where, 'rev-list', '--count', '@{upstream}..HEAD') =~ /(\d+)/;
} elsif (BashCommand::git_out(\@where, 'remote') =~ /\S/) {
    ($ahead) = BashCommand::git_out(\@where, 'rev-list', '--count', 'HEAD', '--not', '--remotes') =~ /(\d+)/;
    $where_to = 'any remote';
}
$ahead //= 0;
exit 0 unless @files || $ahead;

my @lines = ("Before you stop: this repo has work that is not saved.");
if (@files) {
    my @shown = @files > $MAX_FILES ? @files[0 .. $MAX_FILES - 1] : @files;
    # A file name is text from the repo that Claude reads: show only plain names, so a name
    # cannot pass itself off as an instruction. git gives bytes; decode them as UTF-8 first.
    $_ = decode('UTF-8', $_) for @shown;
    my $odd = grep { !/$NAME_OK/ } @shown;
    @shown = map { "`$_`" } grep { /$NAME_OK/ } @shown;
    push @shown, "$odd odd name(s) not shown" if $odd;
    push @lines, scalar(@files) . " file(s) not committed: " . join(', ', @shown)
        . (@files > $MAX_FILES ? ", and " . (@files - $MAX_FILES) . " more" : '') . '.';
}
push @lines, $where_to eq 'any remote' ? "$ahead commit(s) not on any remote: this branch has no upstream yet."
                                     : "$ahead commit(s) not pushed to $where_to." if $ahead;
push @lines, "Commit what passes and push it, or say in your reply why it stays as it is. Then stop.";
print STDERR encode('UTF-8', join("\n", @lines) . "\n");
exit 2;
