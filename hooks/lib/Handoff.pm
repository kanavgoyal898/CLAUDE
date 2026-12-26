package Handoff;
# Shared by offer-handoff.pl and restore-context.pl, so both trust the same HANDOFF.md: one
# test, and the quiet git it needs. Paths here are UTF-8 bytes, as the file system and git take
# them; each hook decodes what it prints. scripts/autopilot.sh keeps a shell copy of the test.
use strict;
use warnings;

our $FILE = 'HANDOFF.md';

# Run git without a shell and return its trimmed stdout as bytes, or undef when it fails.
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

# Whether the repo root $root has a handoff a session left: an untracked HANDOFF.md, spelled
# exactly so, and a plain file. A handoff committed with a cloned repo is never trusted.
sub trusted {
    my ($root) = @_;
    # macOS file systems fold case, Unicode included, so -f would also accept a committed
    # Handoff.md or HANDO<U+FB00>.md. Require a root entry spelled exactly HANDOFF.md.
    opendir(my $dh, $root) or return 0;
    my $exact = grep { $_ eq $FILE } readdir $dh;
    closedir $dh;
    my $path = "$root/$FILE";
    # A link could point anywhere, and a folder is not a handoff.
    return 0 if !$exact || -l $path || !-f $path;
    # The rule says never commit it, so a tracked copy came with the repo, not from a session,
    # and its text is not trusted as instructions. macOS file systems ignore case, so a committed
    # Handoff.md also passes the -f test above: match the tracked name in any case.
    my $tracked = git($root, 'ls-files', '--', ":(icase,top)$FILE");
    return defined $tracked && !length $tracked;
}

1;
