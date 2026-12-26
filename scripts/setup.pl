#!/usr/bin/env perl
# Installs or uninstalls this repo into ~/.claude. scripts/install.sh and scripts/uninstall.sh
# call it. By default it is a dry run that prints each change; --apply makes them.
#
# install links ~/.claude/CLAUDE.md, ~/.claude/agents and each skill in ~/.claude/skills to this
# clone, and merges the hooks and ask rules in scripts/install-settings.json into
# ~/.claude/settings.json. Anything in the way, a file, a folder or a link of your own, is moved
# to a backup first, and settings.json is copied to one before it changes. The ask rules it
# adds are listed in ~/.claude/claude-config-install.json. Running it again changes nothing.
#
# uninstall removes the links that resolve into this clone, the hooks that run from it, and the
# ask rules that file lists, so rules you had before install stay. It keeps the backups.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname basename);
use File::Path qw(make_path);
use Fcntl qw(O_WRONLY O_CREAT O_EXCL);
use JSON::PP;
use POSIX qw(strftime);
use B ();

my $USAGE = "Usage: scripts/install.sh [--apply]  or  scripts/uninstall.sh [--apply]\n";
my $SAFE_PATH = qr{^[A-Za-z0-9_./@+-]+$};   # a path a hook command can hold without quotes
my $STATE = 'claude-config-install.json';  # what install added, in ~/.claude

umask 077;                                  # backups and settings can hold tokens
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
my $claude_real = abs_path($claude) // $claude;
if (inside($claude_real, $repo) || inside($repo, $claude_real)) {
    die "This clone and ~/.claude overlap ($repo and $claude_real), so its links would point at\n",
        "themselves. Clone the repo somewhere else, such as ~/code/CLAUDE, then run this again.\n";
}

my @plan;          # [what, detail, code to run]
my %taken;         # backup names this run has used
my $JSON = JSON::PP->new->utf8->pretty->indent_length(2)->canonical;

# settings.json first: it is the step most likely to fail, and it checks itself before
# anything changes.
plan_settings();
if ($mode eq 'install') {
    plan_link("$claude/CLAUDE.md", "$repo/CLAUDE.md", "$claude/CLAUDE.md.bak");
    plan_link("$claude/agents", "$repo/agents", "$claude/agents.bak");
    my $skills_ok = 1;
    if (-l "$claude/skills") {
        # A link for the whole folder into this clone, from an older install: replace it with a
        # real folder. A link elsewhere holds skills of your own, so leave it to you.
        if (!points_into_repo("$claude/skills")) {
            die "$claude/skills is a link to " . readlink("$claude/skills") . ", which holds skills of your own.\n",
                "Link this clone's skills there by hand, or replace the link with a folder, then run this again.\n",
                "Nothing was changed.\n";
        }
        my $backup = free_name("$claude/skills.bak.$stamp");
        push @plan, ['backup', "$claude/skills -> $backup", sub { rename "$claude/skills", $backup or die "Cannot move $claude/skills to $backup: $!\n" }];
        $skills_ok = 0;
    }
    for my $skill (list_dir("$repo/skills")) {
        next unless -f "$repo/skills/$skill/SKILL.md";
        plan_link("$claude/skills/$skill", "$repo/skills/$skill", "$claude/skills.bak/$skill", $skills_ok);
    }
    # A link to a skill this clone no longer has, such as one that was renamed.
    for my $name ($skills_ok ? list_dir("$claude/skills") : ()) {
        my $link = "$claude/skills/$name";
        next unless -l $link && !-e $link && points_into_repo($link);
        push @plan, ['remove', "$link -> " . readlink($link) . " (the skill is gone)", sub { unlink $link or die "Cannot remove $link: $!\n" }];
    }
} else {
    my @skills = -l "$claude/skills" ? ("$claude/skills") : map { "$claude/skills/$_" } list_dir("$claude/skills");
    for my $link ("$claude/CLAUDE.md", "$claude/agents", @skills) {
        next unless -l $link && points_into_repo($link);
        push @plan, ['remove', "$link -> " . readlink($link), sub { unlink $link or die "Cannot remove $link: $!\n" }];
    }
}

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
my @done;
for my $step (@plan) {
    if (!eval { $step->[2]->(); 1 }) {
        print STDERR "\nStopped: $@";
        print STDERR @done ? "These steps were already done:\n" . join('', map { "  $_->[0]  $_->[1]\n" } @done)
                           : "Nothing was changed.\n";
        exit 1;
    }
    push @done, $step;
}
print "\nDone. Start a new Claude Code session, or run /hooks, to load the changes.\n";
exit 0;

# A link at $at to $to. One that already resolves to $to needs nothing. Anything else there,
# your own link included, is moved to a backup named from $backup first. $look is 0 when the
# folder above $at is about to be replaced, so what is there now does not count.
sub plan_link {
    my ($at, $to, $backup, $look) = @_;
    $look //= 1;
    if ($look && (-e $at || -l $at)) {
        return if -l $at && (abs_path($at) // '') eq abs_path($to);
        $backup = free_name("$backup.$stamp");
        push @plan, ['backup', "$at -> $backup" . (-l $at ? " (a link to " . readlink($at) . ")" : ''),
                     sub { make_path(dirname($backup)); rename $at, $backup or die "Cannot move $at to $backup: $!\n" }];
    }
    push @plan, ['link', "$at -> $to", sub { make_path(dirname($at)); symlink $to, $at or die "Cannot link $at to $to: $!\n" }];
}

# A backup name no file and no earlier step of this run uses.
sub free_name {
    my ($name) = @_;
    my ($try, $n) = ($name, 1);
    $try = "$name." . $n++ while -e $try || -l $try || $taken{$try};
    $taken{$try} = 1;
    return $try;
}

sub list_dir {
    my ($dir) = @_;
    opendir(my $dh, $dir) or return ();
    return sort grep { !/^\.\.?$/ } readdir $dh;
}

sub inside {
    my ($path, $dir) = @_;
    return $path eq $dir || index($path, "$dir/") == 0;
}

# True when a link resolves into this clone; a dangling link counts by where it points.
sub points_into_repo {
    my ($link) = @_;
    my $real = abs_path($link);
    if (!defined $real) {
        my $target = readlink($link) // return 0;
        $target = dirname($link) . "/$target" unless $target =~ m{^/};
        my $dir = abs_path(dirname($target)) // return 0;
        $real = "$dir/" . basename($target);
    }
    return inside($real, $repo);
}

# The script a hook command runs, resolved through links when it exists, when the command is a
# path to a script in a hooks folder, with or without arguments; else undef.
sub hook_script {
    my ($hook) = @_;
    return unless ref $hook eq 'HASH' && defined $hook->{command} && !ref $hook->{command};
    my ($path) = $hook->{command} =~ m{^(/\S*/hooks/[^/\s]+)(?:\s|$)} or return;
    return -e $path ? abs_path($path) // $path : $path;
}

# True for a hook of this clone, or one whose script is gone but has the name of one of this
# clone's hooks, such as a hook of a clone that was moved.
sub ours_or_gone {
    my ($script) = @_;
    return 0 unless defined $script;
    return 1 if inside($script, $hooks_dir);
    # Only a path that ends like this clone's, such as /old/place/CLAUDE/hooks/guard-main.pl.
    my $tail = basename($repo) . '/hooks/' . basename($script);
    return !-e $script && -e "$hooks_dir/" . basename($script) && $script =~ m{/\Q$tail\E$};
}

# False when a number in the data is infinite or not a number, which JSON cannot hold.
sub finite {
    my ($v) = @_;
    return !grep { !finite($_) } @$v if ref $v eq 'ARRAY';
    return !grep { !finite($_) } values %$v if ref $v eq 'HASH';
    return 1 if ref $v || !defined $v;
    my $flags = B::svref_2object(\$v)->FLAGS;
    return 1 unless $flags & (B::SVf_NOK() | B::SVf_IOK());
    return $v == $v && $v - $v == 0;
}

sub read_json {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Cannot read $path: $!\n";
    my $raw = do { local $/; <$fh> };
    my $data = eval { $JSON->decode($raw) };
    return ($data, $@);
}

sub plan_settings {
    my $path = "$claude/settings.json";
    # Write through a link, such as one into a dotfiles repo, so the link stays.
    $path = abs_path($path) // $path if -l $path;
    my $settings = {};
    if (-e $path) {
        (my $data, my $err) = read_json($path);
        if (ref $data ne 'HASH') {
            die "$path is not a JSON object" . ($err ? ": " . (split /\n/, $err)[0] : '') . ".\n",
                "Fix it, or move it away, then run this again. Nothing was changed.\n";
        }
        $settings = $data;
    }
    my $wanted = do {
        my $file = "$repo/scripts/install-settings.json";
        open my $fh, '<:raw', $file or die "Cannot read $file: $!\n";
        my $text = do { local $/; <$fh> };
        $text =~ s/\@HOOKS\@/$hooks_dir/g;
        $JSON->decode($text);
    };
    my $state_path = "$claude/$STATE";
    my $state = -e $state_path ? (read_json($state_path))[0] : undef;
    $state = { ask => [] } unless ref $state eq 'HASH' && ref $state->{ask} eq 'ARRAY';

    my $before = $JSON->encode($settings);
    my @changes = $mode eq 'install' ? install_settings($settings, $wanted, $state) : uninstall_settings($settings, $state);
    my $text = $JSON->encode($settings);
    my $state_text = $JSON->encode($state);
    my $state_changed = $state_text ne (-e $state_path ? $JSON->encode((read_json($state_path))[0] // {}) : $JSON->encode({ ask => [] }));
    return unless (@changes && $text ne $before) || $state_changed;

    # Check now, before any step runs, that the file will read back the same and can be written.
    my $back = eval { $JSON->decode($text) };
    if (!$back || $JSON->encode($back) ne $text || !finite($settings)) {
        die "$path holds a value that would not be written back the same, such as a number too big\n",
            "for JSON. Fix it, then run this again. Nothing was changed.\n";
    }
    my $dir = dirname($path);
    if (-e $dir && !-w $dir) {
        die "Cannot write $path: its folder, $dir, is read-only. Nothing was changed.\n";
    }
    if ($text ne $before) {
        if (-e $path) {
            my $backup = free_name("$claude/settings.json.bak.$stamp");
            push @plan, ['backup', "$path -> $backup", sub { write_file($backup, slurp($path), (stat $path)[2] & 0600) }];
        }
        push @plan, map { ['settings', $_, sub {}] } @changes;
        push @plan, ['write', $path, sub { write_file($path, $text) }];
    }
    if ($state_changed) {
        push @plan, @{ $state->{ask} } ? ['write', "$state_path (the ask rules install added)", sub { write_file($state_path, $state_text) }]
                                       : ['remove', $state_path, sub { unlink $state_path if -e $state_path }];
    }
}

sub install_settings {
    my ($settings, $wanted, $state) = @_;
    my @changes;
    my $hooks = $settings->{hooks} //= {};
    die "settings.json has a \"hooks\" value that is not an object. Fix it, then run this again.\n" unless ref $hooks eq 'HASH';
    for my $event (sort keys %$hooks) {
        filter_hooks($hooks, $event, sub {
            my $script = hook_script($_[0]);
            return 1 unless defined $script && !-e $script && ours_or_gone($script);
            push @changes, "remove hook $event $script (the script is gone)";
            return 0;
        });
    }
    for my $event (sort keys %{ $wanted->{hooks} }) {
        my $groups = $hooks->{$event} //= [];
        die "settings.json has hooks.$event that is not a list. Fix it, then run this again.\n" unless ref $groups eq 'ARRAY';
        # A hook already there under any matcher is not added again.
        my %have = map { (hook_script($_) // '') => 1 } map { @{ $_->{hooks} } }
                   grep { ref $_ eq 'HASH' && ref $_->{hooks} eq 'ARRAY' } @$groups;
        for my $want (@{ $wanted->{hooks}{$event} }) {
            my ($group) = grep { ref $_ eq 'HASH' && ($_->{matcher} // '') eq ($want->{matcher} // '') && ref $_->{hooks} eq 'ARRAY' } @$groups;
            if (!$group) {
                $group = { %$want, hooks => [] };
                push @$groups, $group;
            }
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
    # Remember what install added; a rule that is no longer in settings.json is forgotten.
    my %now = map { $_ => 1 } grep { !ref } @$ask;
    my %seen;
    $state->{ask} = [ grep { $now{$_} && !$seen{$_}++ } @{ $state->{ask} }, @new ];
    return @changes;
}

sub uninstall_settings {
    my ($settings, $state) = @_;
    my @changes;
    my $hooks = $settings->{hooks};
    if (ref $hooks eq 'HASH') {
        for my $event (sort keys %$hooks) {
            filter_hooks($hooks, $event, sub {
                my $script = hook_script($_[0]);
                return 1 unless defined $script && inside($script, $hooks_dir);
                push @changes, "remove hook $event " . basename($script);
                return 0;
            });
        }
        delete $settings->{hooks} unless %$hooks;
    }
    my $perms = $settings->{permissions};
    if (ref $perms eq 'HASH' && ref $perms->{ask} eq 'ARRAY') {
        my %added = map { $_ => 1 } @{ $state->{ask} };
        my @keep = grep { ref || !$added{$_} } @{ $perms->{ask} };
        my $gone = @{ $perms->{ask} } - @keep;
        push @changes, "remove $gone ask rule(s) that install added from permissions.ask" if $gone;
        $perms->{ask} = \@keep;
        delete $perms->{ask} unless @keep;
        delete $settings->{permissions} unless %$perms;
    }
    $state->{ask} = [];
    return @changes;
}

# Keeps the hooks of an event for which $keep returns true, then drops the groups left empty
# and the event when none is left.
sub filter_hooks {
    my ($hooks, $event, $keep) = @_;
    return unless ref $hooks->{$event} eq 'ARRAY';
    for my $group (@{ $hooks->{$event} }) {
        next unless ref $group eq 'HASH' && ref $group->{hooks} eq 'ARRAY';
        $group->{hooks} = [ grep { $keep->($_) } @{ $group->{hooks} } ];
    }
    $hooks->{$event} = [ grep { !(ref $_ eq 'HASH' && ref $_->{hooks} eq 'ARRAY' && !@{ $_->{hooks} }) } @{ $hooks->{$event} } ];
    delete $hooks->{$event} unless @{ $hooks->{$event} };
}

sub slurp {
    my ($path) = @_;
    open my $fh, '<:raw', $path or die "Cannot read $path: $!\n";
    local $/;
    return <$fh>;
}

# Writes beside the target with mode $mode (the target's own mode, or 0600), then renames it
# over the target, so a failure leaves the old file whole.
sub write_file {
    my ($path, $text, $mode) = @_;
    $mode //= -e $path ? (stat $path)[2] & 07777 : 0600;
    make_path(dirname($path));
    my $tmp = "$path.tmp.$$";
    unlink $tmp;
    sysopen(my $fh, $tmp, O_WRONLY | O_CREAT | O_EXCL, 0600) or die "Cannot write $tmp: $!\n";
    binmode $fh;
    print $fh $text or die "Cannot write $tmp: $!\n";
    close $fh or die "Cannot write $tmp: $!\n";
    chmod $mode, $tmp;
    rename $tmp, $path or do { unlink $tmp; die "Cannot replace $path: $!\n" };
}
