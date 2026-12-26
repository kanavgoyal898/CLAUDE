#!/usr/bin/env perl
# Claude Code SessionStart hook for the rule "the next session reads HANDOFF.md, finishes the
# work, then deletes it". The handoff skill writes the file; this hook makes sure a new session
# notices it, because a skill runs only when Claude thinks of it. It prints SessionStart JSON
# whose context points to the file, and never blocks a session: any problem means no output.
use strict;
use warnings;
use JSON::PP qw(decode_json encode_json);
use Encode qw(decode encode);

my $FILE = 'HANDOFF.md';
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

my $root = git($cwd, 'rev-parse', '--show-toplevel');
exit 0 unless defined $root && length $root;
my $path = "$root/$FILE";
# macOS file systems fold case, Unicode included, so -f would also accept a committed
# Handoff.md or HANDO<U+FB00>.md. Require a root entry spelled exactly HANDOFF.md.
opendir(my $dh, $root) or exit 0;
my $exact = grep { $_ eq $FILE } readdir $dh;
closedir $dh;
exit 0 unless $exact;
# A link could point anywhere, and a folder is not a handoff.
exit 0 if -l $path || !-f $path;
# The rule says never commit it, so a tracked copy came with the repo, not from a session,
# and its text is not trusted as instructions. macOS file systems ignore case, so a committed
# Handoff.md also passes the -f test above: match the tracked name in any case.
my $tracked = git($root, 'ls-files', '--', ":(icase,top)$FILE");
exit 0 unless defined $tracked;
exit 0 if length $tracked;

print encode_json({
    hookSpecificOutput => {
        hookEventName     => 'SessionStart',
        additionalContext => "A previous session left a handoff at " . decode('UTF-8', $path) . ". Read it first, "
          . "finish the work it lists, then delete it. Never commit it.",
    },
}), "\n";
exit 0;

# Run git without a shell and return its trimmed stdout, or undef when it fails.
sub git {
    my ($dir, @args) = @_;
    # Outside a repo git prints "fatal: not a git repository", which is not news to the user.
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
