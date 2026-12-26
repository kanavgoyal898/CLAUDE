#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "both commit the
# lockfile": it blocks `gh pr create` when the branch changes the dependencies in a manifest,
# such as package.json, pyproject.toml or Cargo.toml, but not the lockfile the repo already
# commits for it. A manifest change that leaves the dependencies alone, such as a new script,
# does not count. Exit 2 blocks the command and shows stderr to Claude.
#
# It is a backstop, not a gate: a repo without a lockfile, or a PR it cannot compare, runs.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use PrRange;
use File::Basename qw(basename dirname);
use JSON::PP;

# Each manifest: its lockfiles with the command that updates each one, and how to read its
# dependencies, so only a dependency change asks for a new lockfile.
my %MANIFESTS = (
    'package.json'   => { read => \&json_deps, keys => [qw(dependencies devDependencies optionalDependencies
                                                         peerDependencies overrides resolutions)],
                          locks => [ ['package-lock.json', 'npm install'], ['npm-shrinkwrap.json', 'npm install'],
                                     ['pnpm-lock.yaml', 'pnpm install'], ['yarn.lock', 'yarn install'],
                                     ['bun.lock', 'bun install'], ['bun.lockb', 'bun install'] ] },
    'composer.json'  => { read => \&json_deps, keys => [qw(require require-dev)],
                          locks => [ ['composer.lock', 'composer update --lock'] ] },
    'pyproject.toml' => { read => \&toml_deps,
                          locks => [ ['uv.lock', 'uv lock'], ['poetry.lock', 'poetry lock'], ['pdm.lock', 'pdm lock'] ] },
    'Cargo.toml'     => { read => \&toml_deps, locks => [ ['Cargo.lock', 'cargo update --workspace'] ] },
    'Pipfile'        => { read => \&toml_deps, locks => [ ['Pipfile.lock', 'pipenv lock'] ] },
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
    my %changed = map { $_ => 1 } grep { length } split /\n/,
        BashCommand::git_out($where, '-c', 'core.quotePath=false', 'diff', '--name-only', '--no-renames', $fork, $head);
    for my $manifest (sort keys %changed) {
        my $kind = $MANIFESTS{ basename($manifest) } or next;
        my ($lock, $update) = find_lock($where, $head, $manifest, $kind) or next;
        next if $changed{$lock};
        my $old = $kind->{read}->(show($where, $fork, $manifest), $kind);
        my $new = $kind->{read}->(show($where, $head, $manifest), $kind);
        next if $old eq $new;
        my $dirty = BashCommand::git_out($where, 'status', '--porcelain', '--', $lock) =~ /\S/;
        print STDERR "Blocked by require-lockfile: $manifest changes its dependencies since $base_ref,\n",
            "but $lock does not change. Your rules say to commit the lockfile with the manifest, so\n",
            "every install gets the same versions. Run $update, commit $lock on this branch and\n",
            "push, then run gh pr create again.\n",
            $dirty ? "Your $lock changes are not committed yet, so the PR would not include them.\n" : "";
        exit 2;
    }
}

# The lockfile the repo commits for a manifest, at the PR's head: in the manifest's folder or
# the nearest folder above it, since a workspace keeps one lockfile at its root.
sub find_lock {
    my ($where, $head, $manifest, $kind) = @_;
    my $dir = dirname($manifest);
    while (1) {
        for my $lock (@{ $kind->{locks} }) {
            my $path = $dir eq '.' ? $lock->[0] : "$dir/$lock->[0]";
            return ($path, $lock->[1]) if length PrRange::line($where, 'rev-parse', '--verify', '--quiet', "$head:$path");
        }
        last if $dir eq '.';
        $dir = dirname($dir);
    }
    return;
}

sub show {
    my ($where, $rev, $path) = @_;
    return BashCommand::git_out($where, 'cat-file', '-p', "$rev:$path");
}

# The dependency keys of a JSON manifest, in a fixed order. A file that does not parse counts
# as its text, so any change to it asks for the lockfile.
sub json_deps {
    my ($text, $kind) = @_;
    return '' unless length $text;
    my $data = eval { decode_json($text) };
    return $text unless ref $data eq 'HASH';
    return JSON::PP->new->canonical->encode({ map { $_ => $data->{$_} } grep { exists $data->{$_} } @{ $kind->{keys} } });
}

# The lines of a TOML manifest that set dependencies: every table whose name says dependencies
# ([dependencies], [tool.poetry.group.dev.dependencies], [dependency-groups], [packages] in a
# Pipfile), and the dependencies arrays of [project].
sub toml_deps {
    my ($text) = @_;
    my ($table, $in_array, @keep) = ('', 0);
    for my $line (split /\n/, $text) {
        next if $line =~ /^\s*(?:#|$)/;
        if ($line =~ /^\s*\[\[?\s*([^\]]+?)\s*\]\]?\s*$/) { $table = $1; $in_array = 0; next }
        if ($table =~ /(?:^|[.-])dependencies$|^dependency-groups$|^(?:dev-)?packages$|^project\.optional-dependencies$|^workspace\.dependencies$/) {
            push @keep, "$table: $line";
        } elsif ($table eq 'project' && ($in_array || $line =~ /^\s*dependencies\s*=/)) {
            push @keep, "$table: $line";
            $in_array = $line !~ /\]\s*(?:#.*)?$/;
        }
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
