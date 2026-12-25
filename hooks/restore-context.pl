#!/usr/bin/env perl
# Claude Code SessionStart hook for compaction. The rules say to commit at each passing step so
# work can resume from git, and the user prefers a fresh session to a compacted one. When a
# compaction happens anyway, the summary can drop where the work stands, so this hook puts the
# state back from git: the branch, the last commit, the uncommitted files and the handoff. In an
# autopilot run (CLAUDE_AUTOPILOT=1, set by scripts/autopilot.sh) it also says to hand off and end
# the session, so the loop starts a fresh one. It never blocks: any problem means no output.
use strict;
use warnings;
use JSON::PP qw(decode_json encode_json);

my $HANDOFF = 'HANDOFF.md';
my $MAX_FILES = 20;                                     # uncommitted files to list by name

my $raw = do { local $/; <STDIN> } // '';
my $input = eval { decode_json($raw) };
exit 0 unless ref $input eq 'HASH';
# Only compaction loses state inside a session; offer-handoff.pl covers the other sources.
exit 0 unless ($input->{source} // '') eq 'compact';
my $cwd = $input->{cwd};
exit 0 unless defined $cwd && !ref $cwd && -d $cwd;

my $root = git($cwd, 'rev-parse', '--show-toplevel');
exit 0 unless defined $root && length $root;
my $branch = git($root, 'branch', '--show-current');
$branch = 'a detached HEAD' unless defined $branch && length $branch;
my $last = git($root, 'log', '-1', '--format=%h %s') // '';
my @files = map { substr($_, 3) } grep { length } split /\n/, git($root, 'status', '--porcelain', '--untracked-files=all') // '';

my @lines = ("Context was compacted. Where the work stands now, from git in $root:",
             "- Branch: $branch", "- Last commit: " . (length $last ? $last : 'none'));
if (@files) {
    my @shown = @files > $MAX_FILES ? @files[0 .. $MAX_FILES - 1] : @files;
    my $more = @files > $MAX_FILES ? ', and ' . (@files - $MAX_FILES) . ' more' : '';
    push @lines, '- Uncommitted: ' . join(', ', @shown) . $more;
} else {
    push @lines, '- There are no uncommitted changes.';
}
push @lines, "- Handoff: $root/$HANDOFF. Read it again before the next step." if handoff_ok($root);
push @lines, 'Read your task list and the files you are changing again before you edit; the summary may have dropped details.';
push @lines, 'This is an autopilot run: finish or undo the current step, commit what passes, update '
    . "$HANDOFF with the handoff skill, and end this session. scripts/autopilot.sh starts a fresh one."
    if ($ENV{CLAUDE_AUTOPILOT} // '') eq '1';

print encode_json({
    hookSpecificOutput => { hookEventName => 'SessionStart', additionalContext => join("\n", @lines) },
}), "\n";
exit 0;

# An untracked HANDOFF.md at the root, spelled exactly so, and a plain file: the same test as
# offer-handoff.pl, so a handoff committed with a cloned repo is never offered.
sub handoff_ok {
    my ($dir) = @_;
    opendir(my $dh, $dir) or return 0;
    my $exact = grep { $_ eq $HANDOFF } readdir $dh;
    closedir $dh;
    my $path = "$dir/$HANDOFF";
    return 0 if !$exact || -l $path || !-f $path;
    my $tracked = git($dir, 'ls-files', '--', ":(icase,top)$HANDOFF");
    return defined $tracked && !length $tracked;
}

# Run git without a shell and return its trimmed stdout, or undef when it fails.
sub git {
    my ($dir, @args) = @_;
    open(my $saved, '>&', \*STDERR) or return undef;
    open(STDERR, '>', '/dev/null') or return undef;
    my $ok = open(my $fh, '-|', 'git', '-C', $dir, @args);
    open(STDERR, '>&', $saved);
    return undef unless $ok;
    my $out = do { local $/; <$fh> } // '';
    close $fh or return undef;
    chomp $out;
    return $out;
}
