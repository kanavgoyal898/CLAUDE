#!/usr/bin/env perl
# Installs or uninstalls this repo into ~/.claude. scripts/install.sh and scripts/uninstall.sh
# call it. By default it is a dry run that prints each change; --apply makes them.
#
# install links ~/.claude/CLAUDE.md, ~/.claude/agents and each skill in ~/.claude/skills to this
# clone, and merges the hooks and ask rules in scripts/install-settings.json into
# ~/.claude/settings.json. A real file or folder in the way is moved to a backup first, and so
# is settings.json before it changes. Running it again changes nothing.
#
# uninstall removes the links that point into this clone and, from settings.json, the hooks that
# run from this clone and the ask rules that install adds. It keeps everything else, and the
# backups.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname basename);
use File::Path qw(make_path);
use File::Copy qw(copy);
use JSON::PP;
use POSIX qw(strftime);

my $USAGE = "Usage: scripts/install.sh [--apply]  or  scripts/uninstall.sh [--apply]\n";
my $SAFE_PATH = qr{^[A-Za-z0-9_./@+-]+$};   # a path a hook command can hold without quotes

my ($mode, @args) = @ARGV;
die $USAGE unless defined $mode && $mode =~ /^(?:install|uninstall)$/;
my $apply = 0;
for (@args) { $_ eq '--apply' ? ($apply = 1) : die "Unknown option $_\n$USAGE" }

my $repo = abs_path(dirname(abs_path($0)) . '/..');
my $hooks_dir = "$repo/hooks";
my $home = $ENV{HOME};
die "HOME is not set. Set it to your home folder and run this again.\n" unless defined $home && length $home && -d $home;
my $claude = "$home/.claude";
my $stamp = strftime('%Y%m%d%H%M%S', localtime);
if ($hooks_dir !~ $SAFE_PATH) {
    die "This clone's path, $repo, has a character a hook command would need to quote.\n",
        "Move the clone to a path with only letters, digits and . _ / @ + -, then run this again.\n";
}

my @plan;          # [what, detail, code to run]
my $JSON = JSON::PP->new->utf8->pretty->indent_length(2)->canonical;

if ($mode eq 'install') {
    plan_link("$claude/CLAUDE.md", "$repo/CLAUDE.md", "$claude/CLAUDE.md.bak.$stamp");
    plan_link("$claude/agents", "$repo/agents", "$claude/agents.bak.$stamp");
    for my $skill (sort map { basename($_) } grep { -f "$_/SKILL.md" } glob "$repo/skills/*") {
        plan_link("$claude/skills/$skill", "$repo/skills/$skill", "$claude/skills.bak/$skill.$stamp");
    }
} else {
    for my $link ("$claude/CLAUDE.md", "$claude/agents", glob("$claude/skills/*")) {
        next unless -l $link && points_into_repo($link);
        push @plan, ['remove', "$link -> " . readlink($link), sub { unlink $link or die "Cannot remove $link: $!\n" }];
    }
}
plan_settings();

if (!@plan) {
    print "Nothing to do: ", ($mode eq 'install' ? "this clone is already installed" : "nothing from this clone is installed"), ".\n";
    exit 0;
}
my $width = 0;
$width < length $_->[0] and $width = length $_->[0] for @plan;
printf "%-*s  %s\n", $width, @$_[0, 1] for @plan;
if (!$apply) {
    print "\nDry run: nothing changed. Run it again with --apply to make these changes.\n";
    exit 0;
}
$_->[2]->() for @plan;
print "\nDone. Start a new Claude Code session, or run /hooks, to load the changes.\n";
exit 0;

# A link at $at to $to. A link that is already right needs nothing; another link is replaced;
# a real file or folder is moved to $backup first.
sub plan_link {
    my ($at, $to, $backup) = @_;
    if (-l $at) {
        return if readlink($at) eq $to;
        push @plan, ['relink', "$at -> $to (was " . readlink($at) . ")", sub { unlink $at or die "Cannot replace $at: $!\n"; make_link($at, $to) }];
        return;
    }
    if (-e $at) {
        push @plan, ['backup', "$at -> $backup", sub { make_path(dirname($backup)); rename $at, $backup or die "Cannot move $at to $backup: $!\n" }];
    }
    push @plan, ['link', "$at -> $to", sub { make_link($at, $to) }];
}

sub make_link {
    my ($at, $to) = @_;
    make_path(dirname($at));
    symlink $to, $at or die "Cannot link $at to $to: $!\n";
}

sub points_into_repo {
    my ($link) = @_;
    my $target = readlink($link);
    return defined $target && ($target eq $repo || index($target, "$repo/") == 0);
}

# A hook command that runs a script from this clone, as the path of the script.
sub repo_script {
    my ($command) = @_;
    return unless defined $command && !ref $command;
    return $command =~ m{^\Q$hooks_dir\E/([^/\s]+)$} ? $command : undef;
}

sub plan_settings {
    my $path = "$claude/settings.json";
    # Write through a link, such as one into a dotfiles repo, so the link stays.
    $path = abs_path($path) if -l $path && defined abs_path($path);
    my $settings = {};
    if (-e $path) {
        my $raw = do { open my $fh, '<:raw', $path or die "Cannot read $path: $!\n"; local $/; <$fh> };
        $settings = eval { $JSON->decode($raw) };
        if (ref $settings ne 'HASH') {
            die "$path is not a JSON object" . ($@ ? ": " . (split /\n/, $@)[0] : '') . ".\n",
                "Fix it, or move it away, then run this again. Nothing was changed.\n";
        }
    }
    my $wanted = do {
        my $file = "$repo/scripts/install-settings.json";
        open my $fh, '<:raw', $file or die "Cannot read $file: $!\n";
        my $text = do { local $/; <$fh> };
        $text =~ s/\@HOOKS\@/$hooks_dir/g;
        $JSON->decode($text);
    };
    my $before = $JSON->encode($settings);
    my @changes = $mode eq 'install' ? install_settings($settings, $wanted) : uninstall_settings($settings, $wanted);
    return unless @changes && $JSON->encode($settings) ne $before;
    push @plan, ['backup', "$path -> $path.bak.$stamp", sub { copy($path, "$path.bak.$stamp") or die "Cannot back up $path: $!\n" }] if -e $path;
    push @plan, map { ['settings', $_, sub {}] } @changes;
    push @plan, ['write', $path, sub { write_json($path, $settings) }];
}

sub install_settings {
    my ($settings, $wanted) = @_;
    my @changes;
    my $hooks = $settings->{hooks} //= {};
    die "settings.json has a \"hooks\" value that is not an object. Fix it, then run this again.\n" unless ref $hooks eq 'HASH';
    # Drop hooks from this clone whose script is gone, such as one under an old name.
    for my $event (sort keys %$hooks) {
        for my $group (ref $hooks->{$event} eq 'ARRAY' ? @{ $hooks->{$event} } : ()) {
            next unless ref $group eq 'HASH' && ref $group->{hooks} eq 'ARRAY';
            my @keep;
            for my $hook (@{ $group->{hooks} }) {
                my $script = ref $hook eq 'HASH' ? repo_script($hook->{command}) : undef;
                if (defined $script && !-e $script) { push @changes, "remove hook $event " . basename($script) . " (the script is gone)"; next }
                push @keep, $hook;
            }
            $group->{hooks} = \@keep;
        }
        prune($hooks, $event);
    }
    for my $event (sort keys %{ $wanted->{hooks} }) {
        for my $want (@{ $wanted->{hooks}{$event} }) {
            my $groups = $hooks->{$event} //= [];
            die "settings.json has hooks.$event that is not a list. Fix it, then run this again.\n" unless ref $groups eq 'ARRAY';
            my ($group) = grep { ref $_ eq 'HASH' && ($_->{matcher} // '') eq ($want->{matcher} // '') && ref $_->{hooks} eq 'ARRAY' } @$groups;
            if (!$group) {
                $group = { %$want, hooks => [] };
                push @$groups, $group;
            }
            my %have = map { (ref $_ eq 'HASH' ? $_->{command} // '' : '') => 1 } @{ $group->{hooks} };
            for my $hook (@{ $want->{hooks} }) {
                next if $have{ $hook->{command} };
                push @{ $group->{hooks} }, $hook;
                push @changes, "add hook $event" . (defined $want->{matcher} ? " ($want->{matcher})" : '') . ' ' . basename($hook->{command});
            }
        }
    }
    my $perms = $settings->{permissions} //= {};
    die "settings.json has a \"permissions\" value that is not an object. Fix it, then run this again.\n" unless ref $perms eq 'HASH';
    my $ask = $perms->{ask} //= [];
    die "settings.json has permissions.ask that is not a list. Fix it, then run this again.\n" unless ref $ask eq 'ARRAY';
    my %have = map { $_ => 1 } grep { !ref } @$ask;
    my @new = grep { !$have{$_} } @{ $wanted->{permissions}{ask} };
    push @$ask, @new;
    push @changes, "add " . scalar(@new) . " ask rule(s) to permissions.ask" if @new;
    return @changes;
}

sub uninstall_settings {
    my ($settings, $wanted) = @_;
    my @changes;
    my $hooks = $settings->{hooks};
    if (ref $hooks eq 'HASH') {
        for my $event (sort keys %$hooks) {
            for my $group (ref $hooks->{$event} eq 'ARRAY' ? @{ $hooks->{$event} } : ()) {
                next unless ref $group eq 'HASH' && ref $group->{hooks} eq 'ARRAY';
                my @keep;
                for my $hook (@{ $group->{hooks} }) {
                    my $script = ref $hook eq 'HASH' ? repo_script($hook->{command}) : undef;
                    if (defined $script) { push @changes, "remove hook $event " . basename($script); next }
                    push @keep, $hook;
                }
                $group->{hooks} = \@keep;
            }
            prune($hooks, $event);
        }
        delete $settings->{hooks} unless %$hooks;
    }
    my $perms = $settings->{permissions};
    if (ref $perms eq 'HASH' && ref $perms->{ask} eq 'ARRAY') {
        my %ours = map { $_ => 1 } @{ $wanted->{permissions}{ask} };
        my @keep = grep { ref || !$ours{$_} } @{ $perms->{ask} };
        my $gone = @{ $perms->{ask} } - @keep;
        push @changes, "remove $gone ask rule(s) from permissions.ask" if $gone;
        $perms->{ask} = \@keep;
        delete $perms->{ask} unless @keep;
        delete $settings->{permissions} unless %$perms;
    }
    return @changes;
}

# Drops the groups an event no longer needs, and the event when none is left.
sub prune {
    my ($hooks, $event) = @_;
    return unless ref $hooks->{$event} eq 'ARRAY';
    $hooks->{$event} = [ grep { !(ref $_ eq 'HASH' && ref $_->{hooks} eq 'ARRAY' && !@{ $_->{hooks} }) } @{ $hooks->{$event} } ];
    delete $hooks->{$event} unless @{ $hooks->{$event} };
}

# Writes beside the target, reads it back, then renames it over the target.
sub write_json {
    my ($path, $data) = @_;
    make_path(dirname($path));
    my $tmp = "$path.tmp.$$";
    my $text = $JSON->encode($data);
    open my $fh, '>:raw', $tmp or die "Cannot write $tmp: $!\n";
    print $fh $text or die "Cannot write $tmp: $!\n";
    close $fh or die "Cannot write $tmp: $!\n";
    my $back = eval { open my $in, '<:raw', $tmp or die; local $/; $JSON->decode(<$in>) };
    if (!$back || $JSON->encode($back) ne $text) { unlink $tmp; die "The new $path did not read back the same. Nothing was changed.\n" }
    chmod((stat $path)[2] & 07777, $tmp) if -e $path;
    rename $tmp, $path or do { unlink $tmp; die "Cannot replace $path: $!\n" };
}
