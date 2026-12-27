#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "both commit the
# lockfile": it blocks `gh pr create` when the branch changes the dependencies in a manifest,
# such as package.json, pyproject.toml or Cargo.toml, but not the lockfile the repo already
# commits for it, or deletes that lockfile. A manifest change that leaves the dependencies
# alone, such as a new script, does not count. Exit 2 blocks the command and shows stderr to Claude.
#
# It is a backstop, not a gate: a repo without a lockfile, or a PR it cannot compare, runs.
# When it cannot tell which repo the command runs in, it blocks, as the other hooks do.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use PrRange;
use File::Basename qw(basename dirname);
use JSON::PP;

# Each manifest: how to read what its lockfile depends on, the lockfiles with the command that
# updates each one, and, for a workspace tool, how to tell whether a folder is a member of the
# workspace above it, which keeps the one lockfile.
my @NPM_LOCKS = (['package-lock.json', 'npm install'], ['npm-shrinkwrap.json', 'npm install'],
                 ['pnpm-lock.yaml', 'pnpm install'], ['yarn.lock', 'yarn install'],
                 ['bun.lock', 'bun install'], ['bun.lockb', 'bun install']);
my %MANIFESTS = (
    'package.json'   => { read => \&json_deps, member => \&npm_member, locks => \@NPM_LOCKS,
                          keys => [qw(dependencies devDependencies optionalDependencies peerDependencies
                                      overrides resolutions workspaces pnpm.overrides pnpm.patchedDependencies)] },
    'composer.json'  => { read => \&json_deps, locks => [ ['composer.lock', 'composer update --lock'] ],
                          keys => [qw(require require-dev repositories minimum-stability prefer-stable config.platform)] },
    'pyproject.toml' => { read => \&toml_deps, member => \&uv_member,
                          locks => [ ['uv.lock', 'uv lock'], ['poetry.lock', 'poetry lock'], ['pdm.lock', 'pdm lock'] ],
                          tables => qr/^(?:dependency-groups|tool\.uv\.sources|tool\.uv\.index|tool\.poetry\.source|tool\.pdm\.source)$/,
                          keys => { project => [qw(dependencies requires-python)],
                                    'tool.uv' => [qw(dev-dependencies override-dependencies constraint-dependencies)] },
                          # uv.lock records the project's own name and version too.
                          lock_keys => { 'uv.lock' => { project => [qw(name version)] } } },
    'Cargo.toml'     => { read => \&toml_deps, member => \&cargo_member,
                          locks => [ ['Cargo.lock', 'cargo update --workspace'] ],
                          tables => qr/^(?:patch|replace)(?:\.|$)/,
                          # Cargo.lock records each workspace crate's name and version.
                          keys => { package => [qw(name version)], workspace => [qw(members)] } },
    'Pipfile'        => { read => \&toml_deps, locks => [ ['Pipfile.lock', 'pipenv lock'] ],
                          tables => qr/^(?:packages|dev-packages|source|requires)$/ },
    'Gemfile'        => { read => \&gem_deps, locks => [ ['Gemfile.lock', 'bundle install'] ] },
    'go.mod'         => { read => \&go_deps, locks => [ ['go.sum', 'go mod tidy'] ] },
);

my ($command, $cwd) = BashCommand::read_input() or exit 0;
for my $cmd (BashCommand::commands($command, $cwd)) {
    check($cmd) if PrRange::is_create($cmd);
}
exit 0;

sub check {
    my ($cmd) = @_;
    my $pr = PrRange::range($cmd, 'require-lockfile', 'lockfiles') or return;
    my ($where, $head, $base_ref, $fork) = @$pr{qw(where head base_ref fork)};
    # -z: git quotes a path with a quote, a backslash or a newline in it, even with quotePath off.
    my %changed = map { $_ => 1 } grep { length } split /\0/,
        BashCommand::git_out($where, 'diff', '--name-only', '-z', '--no-renames', $fork, $head);
    # A lockfile can be deleted without a change to the manifest beside it, so check that one too.
    my %check = %changed;
    my @deleted = split /\0/, BashCommand::git_out($where, 'diff', '--name-only', '-z',
        '--no-renames', '--diff-filter=D', $fork, $head);
    for my $path (@deleted) {
        for my $name (keys %MANIFESTS) {
            next unless grep { $_->[0] eq basename($path) } @{ $MANIFESTS{$name}{locks} };
            my $manifest = in_dir(dirname($path), $name);
            $check{$manifest} = 1 if needs_lock($where, $head, $manifest, $MANIFESTS{$name});
        }
    }
    for my $manifest (sort keys %check) {
        my $kind = $MANIFESTS{ basename($manifest) } or next;
        my @locks = find_locks($where, $head, $manifest, $kind);
        if (!@locks) {
            # The lockfile the base commits is gone at the head: the branch deletes it.
            my @gone = grep { $changed{ $_->[0] } } find_locks($where, $fork, $manifest, $kind);
            block($manifest, $gone[0], $base_ref, $where, 'deletes')
                if @gone && has_unlocked($where, $head, $manifest);
            next;
        }
        next if grep { $changed{ $_->[0] } } @locks;
        my @names = map { basename($_->[0]) } @locks;
        my $old = $kind->{read}->(show($where, $fork, $manifest), $kind, @names);
        my $new = $kind->{read}->(show($where, $head, $manifest), $kind, @names);
        block($manifest, $locks[0], $base_ref, $where, 'keeps') if $old ne $new;
    }
}

sub block {
    my ($manifest, $lock, $base_ref, $where, $how) = @_;
    my ($path, $update) = @$lock;
    my $dirty = PrRange::dirty($where, $path);
    print STDERR $how eq 'deletes'
        ? "Blocked by require-lockfile: this PR deletes $path, which $base_ref commits for $manifest.\n"
        : "Blocked by require-lockfile: $manifest changes what its lockfile depends on since $base_ref,\n"
          . "but $path does not change.\n",
        "Your rules say to commit the lockfile with the manifest, so every install gets the same\n",
        "versions. Run $update, commit $path on this branch and push, then run gh pr create again.\n",
        $dirty ? "Your $path changes are not committed yet, so the PR would not include them.\n" : "";
    exit 2;
}

# True when a manifest exists, has something to lock and has no lockfile in a folder above. A
# lockfile above usually serves it, in a workspace form that find_locks may not recognise.
sub needs_lock {
    my ($where, $rev, $manifest, $kind) = @_;
    return 0 unless exists_at($where, $rev, $manifest);
    my $dir = dirname($manifest);
    my $text = show($where, $rev, $manifest);
    # The root of a workspace may list no dependencies itself, but its lockfile serves the members.
    my $is_root = $text =~ /^\s*\[tool\.uv\.workspace\]/m
        || basename($manifest) eq 'package.json' && exists_at($where, $rev, in_dir($dir, 'pnpm-workspace.yaml'));
    return 0 if !$is_root && $kind->{read}->($text, $kind) eq $kind->{read}->('', $kind);
    while ($dir ne '.') {
        $dir = dirname($dir);
        return 0 if grep { exists_at($where, $rev, in_dir($dir, $_->[0])) } @{ $kind->{locks} };
    }
    return 1;
}

# True when the revision has a manifest of the same language without a lockfile beside it. Only a
# project that has none left may delete its lockfile. This does not work out which manifests the
# lockfile served: a wrong guess would let a project lose its lockfile unnoticed.
sub has_unlocked {
    my ($where, $rev, $manifest) = @_;
    my $python = qr/^(?:pyproject\.toml|Pipfile)$/;
    my $name = basename($manifest);
    my $same = $name =~ $python ? $python : qr/^\Q$name\E$/;
    my %files = map { $_ => 1 } split /\0/,
        BashCommand::git_out($where, 'ls-tree', '-r', '-z', '--name-only', '--full-tree', $rev);
    for my $path (grep { basename($_) =~ $same } keys %files) {
        my $locks = $MANIFESTS{ basename($path) }{locks};
        return 1 unless grep { $files{ in_dir(dirname($path), $_->[0]) } } @$locks;
    }
    return 0;
}

# The lockfiles the repo commits for a manifest at a revision, each as [path, update command]:
# those in the manifest's own folder, or else those of the nearest folder above it that has
# any, when the manifest is a member of that folder's workspace. A folder outside the
# workspace, such as an example, has no lockfile of its own to keep.
sub find_locks {
    my ($where, $rev, $manifest, $kind) = @_;
    my $dir = dirname($manifest);
    my $start = $dir;
    while (1) {
        my @found;
        for my $lock (@{ $kind->{locks} }) {
            my $path = $dir eq '.' ? $lock->[0] : "$dir/$lock->[0]";
            push @found, [$path, $lock->[1]] if exists_at($where, $rev, $path);
        }
        if (@found) {
            return @found if $dir eq $start;
            my $rel = substr($start, $dir eq '.' ? 0 : length($dir) + 1);
            return $kind->{member} && $kind->{member}->($where, $rev, $dir, $rel) ? @found : ();
        }
        last if $dir eq '.';
        $dir = dirname($dir);
    }
    return;
}

sub exists_at {
    my ($where, $rev, $path) = @_;
    return length BashCommand::git_line($where, 'rev-parse', '--verify', '--quiet', "$rev:$path");
}

sub show {
    my ($where, $rev, $path) = @_;
    return BashCommand::git_out($where, 'cat-file', '-p', "$rev:$path");
}

sub in_dir { my ($dir, $file) = @_; return $dir eq '.' ? $file : "$dir/$file" }

# True when a workspace glob such as packages/* or crates/** names the folder. A ! glob
# leaves a folder out.
sub matches_globs {
    my ($rel, @globs) = @_;
    my $member = 0;
    for my $glob (@globs) {
        my $negate = $glob =~ s/^!//;
        $glob =~ s{^\./}{};
        $glob =~ s{/+$}{};
        my $re = join '', map { $_ eq '**' ? '.*' : $_ eq '*' ? '[^/]*' : quotemeta } split /(\*\*|\*)/, $glob;
        $member = !$negate if $rel =~ /^$re$/;
    }
    return $member;
}

# npm, yarn and bun list members in package.json workspaces; pnpm in pnpm-workspace.yaml.
sub npm_member {
    my ($where, $rev, $dir, $rel) = @_;
    my $data = eval { decode_json(show($where, $rev, in_dir($dir, 'package.json'))) } // {};
    my $ws = ref $data eq 'HASH' ? $data->{workspaces} : undef;
    $ws = $ws->{packages} if ref $ws eq 'HASH';
    my @globs = ref $ws eq 'ARRAY' ? grep { defined && !ref } @$ws : ();
    my $yaml = show($where, $rev, in_dir($dir, 'pnpm-workspace.yaml'));
    push @globs, $yaml =~ /^\s*-\s*['"]?([^'"#\s]+)/mg;
    return matches_globs($rel, @globs);
}

# Cargo lists members in [workspace] members, and uv in [tool.uv.workspace] members.
sub cargo_member { return toml_member(@_, 'Cargo.toml', 'workspace') }
sub uv_member    { return toml_member(@_, 'pyproject.toml', 'tool.uv.workspace') }
sub toml_member {
    my ($where, $rev, $dir, $rel, $file, $table) = @_;
    my $text = show($where, $rev, in_dir($dir, $file));
    my ($members) = $text =~ /^\s*\[\Q$table\E\]\s*(?:#.*)?$(?:(?!^\s*\[).)*?^\s*members\s*=\s*\[(.*?)\]/ms or return 0;
    return matches_globs($rel, $members =~ /["']([^"']+)["']/g);
}

# The dependency keys of a JSON manifest, in a fixed order; a key with a dot, such as
# pnpm.overrides, is a nested one. A missing file and a file with none of the keys read the
# same, so adding a manifest without dependencies runs. A file that does not parse counts as
# its text, so any change to it asks for the lockfile.
sub json_deps {
    my ($text, $kind) = @_;
    my $data = length $text ? eval { decode_json($text) } : {};
    return $text unless ref $data eq 'HASH';
    my %keep;
    for my $key (@{ $kind->{keys} }) {
        my $value = $data;
        for my $part (split /\./, $key) { $value = ref $value eq 'HASH' ? $value->{$part} : undef }
        $keep{$key} = $value if defined $value;
    }
    return JSON::PP->new->canonical->encode(\%keep);
}

# The lines of a TOML manifest that its lockfile depends on: every table whose name has a
# dependencies part ([dependencies], [dependencies.serde], [tool.poetry.group.dev.dependencies]),
# the manifest's own tables, and the keys it names in other tables, such as the dependencies
# array of [project]. A value that spans lines, such as an array, is followed to its end.
sub toml_deps {
    my ($text, $kind, @locks) = @_;
    my %keys = %{ $kind->{keys} // {} };
    for my $lock (@locks) {
        my $extra = ($kind->{lock_keys} // {})->{$lock} or next;
        push @{ $keys{$_} }, @{ $extra->{$_} } for keys %$extra;
    }
    my ($table, $depth, @keep) = ('', 0);
    for my $line (split /\n/, $text) {
        next if $line =~ /^\s*(?:#|$)/;
        if ($depth == 0 && $line =~ /^\s*\[\[?\s*([^\]]+?)\s*\]\]?\s*(?:#.*)?$/) { $table = $1; next }
        my $whole = $table =~ /(?:^|[.-])dependencies(?:\.|$)/ || ($kind->{tables} && $table =~ $kind->{tables});
        my ($key) = $line =~ /^\s*["']?([A-Za-z0-9_.-]+)["']?\s*=/;
        my $wanted = $depth > 0 || (defined $key && grep { $_ eq $key } @{ $keys{$table} // [] });
        next unless $whole || $wanted;
        push @keep, "$table: $line";
        (my $code = $line) =~ s/"(?:[^"\\]|\\.)*"|'[^']*'//g;   # brackets in strings do not count
        $code =~ s/#.*$//;
        $depth += () = $code =~ /[\[{]/g;
        $depth -= () = $code =~ /[\]}]/g;
        $depth = 0 if $depth < 0;
    }
    return join "\n", @keep;
}
# A Gemfile is Ruby, so every line but comments can change the gems.
sub gem_deps {
    my ($text) = @_;
    return join "\n", grep { !/^\s*(?:#|$)/ } split /\n/, $text;
}

# go.mod without comments and without the module, go and toolchain lines.
sub go_deps {
    my ($text) = @_;
    return join "\n", grep { !/^\s*(?:\/\/|$|module\s|go\s|toolchain\s)/ } map { s{\s*//.*$}{}r } split /\n/, $text;
}
