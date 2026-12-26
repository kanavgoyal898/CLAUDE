#!/usr/bin/env perl
# Installs Anthropic's own Claude Code plugins and keeps them current.
#
#   scripts/plugins.pl                      dry run: list what is missing
#   scripts/plugins.pl --apply              add catalogs, install what is new, update the rest
#   scripts/plugins.pl --apply --notify     the same, with a macOS notification about new plugins
#   scripts/plugins.pl --schedule           run --apply --notify once a week (macOS)
#   scripts/plugins.pl --unschedule         stop that
#
# A new plugin is installed switched off: its hooks and servers would otherwise run before you
# have seen them. The catalog skill can still read its skills. After that its state is yours: a
# plugin you switch on stays on, and one you uninstall is not installed again.
use strict;
use warnings;
use File::Basename qw(dirname);
use File::Copy qw(copy);
use File::Path qw(make_path remove_tree);
use File::Temp;
use FindBin qw($RealBin);
use JSON::PP;
use POSIX qw(_exit);
use lib "$RealBin/lib";
use AnthropicPlugins qw(catalog_repos config_dir known_catalogs own_plugins read_json user_plugins);

my $LABEL  = 'com.claude-config.plugins';
my %WEEKLY = (Weekday => 1, Hour => 11, Minute => 17);   # a Mac asleep then runs it on waking
my @USER   = qw(--scope user);                           # never a project's own install
my $TIMEOUT = $ENV{CLAUDE_PLUGINS_TIMEOUT} || 300;           # seconds for one claude command

my %opt;
for (@ARGV) {
    die "Unknown option $_. See the top of scripts/plugins.pl.\n" unless /^--(apply|notify|schedule|unschedule)$/;
    $opt{$1} = 1;
}
die "HOME is not set.\n" unless length($ENV{HOME} // '');
my $state_file = config_dir() . '/claude-plugins-state.json';   # { id => "installing" or "done" }
# macOS keeps background jobs out of Desktop, Documents and Downloads, where a clone may be, so
# the weekly job runs its own copy of this script.
my $job_dir    = config_dir() . "/plugins-job";
my $plist      = "$ENV{HOME}/Library/LaunchAgents/$LABEL.plist";
my $log        = "$ENV{HOME}/Library/Logs/claude-plugins.log";
$| = 1;      # so the log shows how far a run got
# ~/.claude links into the clone, so claude needs access to the folder the clone is in.
my $ACCESS = "allow claude in System Settings > Privacy & Security > Files & Folders";
my (@failed, @new, @needed, @broken, @still_on);

if ($opt{schedule})   { schedule();   exit 0 }
if ($opt{unschedule}) { unschedule(); exit 0 }
eval { sync(); 1 } or failed('sync', $@);
notify() if $opt{apply} && $opt{notify} && (@new || @needed || @failed);
exit(@failed ? 1 : 0);

sub sync {
    print scalar(localtime), "\n" if $opt{apply};
    my $known = known_catalogs();
    my @missing = grep { !$known->{$_} } catalog_repos();
    if ($opt{apply}) {
        claude(qw(plugin marketplace add), $_) for @missing;
        $known = known_catalogs();
        claude(qw(plugin marketplace update), $_->{name}) for values %$known;
        $known = known_catalogs();
    } else {
        print "add      $_\n" for @missing;
    }

    my $state = -e $state_file ? read_json($state_file) : {};
    my $have = installed();
    my $updated = 0;
    for my $repo (grep { $known->{$_} } catalog_repos()) {
        my $own = eval { own_plugins($known->{$repo}) };
        if (!$own) { failed($repo, $@); next }
        for my $id (sort keys %$own) {
            my $was = $state->{$id} // '';
            if (!exists $have->{$id}) {
                next if $was eq 'done';                # you uninstalled it
                print "install  $id (switched off)\n";
                if ($opt{apply}) { $have = add_plugin($id, $state) } else { push @new, $id }
            } elsif ($opt{apply}) {
                # Still "installing": an earlier run stopped before the plugin was off.
                if ($was eq 'installing') {
                    my %others = %$have;
                    delete $others{$id};
                    $have = settle($id, $state, \%others, $have);
                }
                save($state, $id, 'done') if !$was;
                # Still "installing" now: it should be off but is on, so do not run newer code from it.
                next if !exists $have->{$id} || ($state->{$id} // '') eq 'installing';
                $have = update_plugin($id, $state, $have);
                $updated++;
            }
        }
    }

    if ($opt{apply}) {
        printf "%d installed, %d checked for updates, %d failed.\n", scalar @new, $updated, scalar @failed;
        print "Turn one on with: claude plugin enable <name>\n" if @new;
    } else {
        print @new || @missing ? "Dry run: nothing changed. Run again with --apply.\n" : "Nothing new.\n";
    }
}

# Installs a plugin and leaves it off. The state says "installing" until that is done, so the
# next run finishes one that stopped in between. Returns what is installed afterwards.
sub add_plugin {
    my ($id, $state) = @_;
    my $before = installed();
    save($state, $id, 'installing');
    my $hung = eval { claude(qw(plugin install), @USER, $id); 1 } ? undef : $@;
    # Look at what is there, whatever install said: it can fail or hang after turning the plugin
    # on, and it also turns on the plugins this one depends on.
    my $now = eval { settle($id, $state, $before, installed()) };
    if (!$now) {
        $hung //= $@;
        $now = installed();
        push @still_on, grep { $now->{$_} && !$before->{$_} } sort keys %$now;
    }
    return $now unless defined $hung;
    save($state, $id, 'installing') if !exists $now->{$id};    # it may still turn up
    die $hung;
}

# Switches off $id and everything else that came on since $before. Returns what is installed.
sub settle {
    my ($id, $state, $before, $after) = @_;
    my @woke = grep { $after->{$_} && !$before->{$_} } $id, grep { $_ ne $id } sort keys %$after;
    my ($now, @stuck) = ($after, @woke);
    my (%why, %kept);
    # claude refuses to switch off what another plugin that is on needs, so go round again for as
    # long as that helps.
    while (@stuck) {
        my $tried = @stuck;
        $why{$_} = (capture(1, 'claude', qw(plugin disable), @USER, $_))[1] for @stuck;
        $now = installed();
        @stuck = grep { $now->{$_} } @stuck;
        last if @stuck == $tried;
    }
    # One that a plugin you use needs stays on.
    my %stuck = map { s/@.*//r => 1 } @stuck;
    for my $one (@stuck) {
        my ($by) = $why{$one} =~ /still required by (.+?)\. Disable/ or next;
        my @yours = grep { !$stuck{$_} } split /, /, $by or next;
        keep_on($state, $one, join ', ', @yours);
        $kept{$one} = 1;
    }
    @stuck = grep { !$kept{$_} } @stuck;
    # One that will not switch off is removed, so it never runs unseen, unless you had it before.
    capture(1, 'claude', qw(plugin uninstall), @USER, $_) for grep { !exists $before->{$_} } @stuck;
    $now = installed() if @stuck;
    for my $one (@stuck) {
        push @still_on, $one if $now->{$one};
        failed($one, $now->{$one} ? "$one is STILL ON. Turn it off with: claude plugin disable $one"
                                  : 'it could not be switched off, so it was removed again');
    }
    push @new, grep { exists $now->{$_} && !$now->{$_} && !exists $before->{$_} } $id, grep { $_ ne $id } @woke;
    save($state, $id, !exists $now->{$id} ? undef : $now->{$id} ? 'installing' : 'done') unless $kept{$id};
    return $now;
}

# Updates a plugin. When it is on, that also installs and turns on what it newly depends on, unless
# you have that switched off. Returns what is installed.
sub update_plugin {
    my ($id, $state, $before) = @_;
    my ($ok, $text) = eval { capture(1, 'claude', qw(plugin update), @USER, $id) };
    my $hung = defined $ok ? undef : $@;
    my $now = installed();
    keep_on($state, $_, $id) for grep { $now->{$_} && !$before->{$_} } sort keys %$now;
    die $hung if defined $hung;
    failed("claude plugin update @USER $id", $text) if !$ok;
    if ($text =~ /still unresolved: (.+?)\.?\s*$/m) {
        my $missing = $1;
        push @broken, "$id needs $missing";
        failed($id, "it does not load without $missing. Turn on what it needs with: "
            . join(' && ', map { "claude plugin enable $_" } split /, /, $missing));
    }
    return $now;
}

# Leaves $one on, because $by would not load without it, and tells you.
sub keep_on {
    my ($state, $one, $by) = @_;
    print "now on   $one (needed by $by)\n";
    push @needed, "$one (needed by $by)";
    save($state, $one, 'done');
}

sub save {
    my ($state, $id, $value) = @_;
    return if ($state->{$id} // '') eq ($value // '');
    if (defined $value) { $state->{$id} = $value } else { delete $state->{$id} }
    write_file($state_file, JSON::PP->new->utf8->pretty->canonical->encode($state));
}

sub write_file {
    my ($file, $text) = @_;
    make_path(dirname($file));
    open my $out, '>', "$file.new" or die "Cannot write $file.new: $!\n";
    print $out $text;
    close $out or die "Cannot write $file.new: $!\n";
    rename "$file.new", $file or die "Cannot write $file: $!\n";
}

# { id => is it on }
sub installed {
    my $mine = user_plugins();
    return { map { $_ => $mine->{$_}{on} } keys %$mine };
}

sub claude {
    my @args = @_;
    my ($ok, $text) = capture(1, 'claude', @args);
    return 1 if $ok;
    return failed("claude @args", $text);
}

sub failed {
    my ($what, $why) = @_;
    $why =~ s/[^\x20-\x7e]+/ /g;
    push @failed, $what;
    print STDERR "FAILED   $what: $why\n";
    return 0;
}

# Runs a command without a shell. Returns (succeeded, its output), with errors when asked. One
# that hangs is stopped with everything it started, and ends the run: the next would hang too.
sub capture {
    my ($with_errors, @command) = @_;
    my $file = File::Temp->new;
    my $pid = fork // die "Cannot fork: $!\n";
    if (!$pid) {
        setpgrp;
        open STDIN, '<', '/dev/null';
        open STDOUT, '>&', $file;
        open STDERR, '>&', \*STDOUT if $with_errors;
        exec { $command[0] } @command or do { print STDERR "cannot run $command[0]: $!\n"; _exit(127) };
    }
    my $late = !eval { local $SIG{ALRM} = sub { die "late\n" }; alarm $TIMEOUT; waitpid $pid, 0; alarm 0; 1 };
    my $status = $?;
    if ($late) {
        kill 'KILL', -$pid;
        waitpid $pid, 0;
        die "@command: no answer after $TIMEOUT seconds. If your clone is in Desktop, Documents or Downloads, $ACCESS.\n";
    }
    open my $in, '<:raw', $file->filename or die "Cannot read the output of $command[0]: $!\n";
    my $text = do { local $/; <$in> } // '';
    return ($status == 0, $text);
}

sub notify {
    my $text = join '. ',
        (@still_on ? 'STILL ON: ' . join(', ', @still_on) : ()),
        (@broken ? 'BROKEN: ' . join(', ', @broken) : ()),
        (@needed ? 'Now on: ' . join(', ', @needed) : ()),
        (@new ? 'New, switched off: ' . join(', ', @new) : ()),
        (@failed ? scalar(@failed) . " failed, see $log" : ());
    capture(1, 'osascript', '-e', 'on run argv', '-e', 'display notification (item 1 of argv) with title "Claude plugins"', '-e', 'end run', $text);
}

sub schedule {
    die "--schedule needs macOS. On Linux, run scripts/plugins.pl --apply from cron.\n" unless $^O eq 'darwin';
    my ($claude) = grep { -x "$_/claude" } split /:/, $ENV{PATH};
    die "Cannot find claude in PATH.\n" unless $claude;
    my %env = (PATH => "$claude:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin");
    $env{CLAUDE_CONFIG_DIR} = $ENV{CLAUDE_CONFIG_DIR} if $ENV{CLAUDE_CONFIG_DIR};
    my $env  = join '', map { "<key>$_</key>" . string($env{$_}) } sort keys %env;
    my $when = join '', map { "<key>$_</key><integer>$WEEKLY{$_}</integer>" } sort keys %WEEKLY;
    for my $file (qw(plugins.pl lib/AnthropicPlugins.pm)) {
        make_path(dirname("$job_dir/$file"));
        next if "$RealBin/$file" eq "$job_dir/$file";
        copy("$RealBin/$file", "$job_dir/$file") or die "Cannot write $job_dir/$file: $!\n";
    }
    chmod 0755, "$job_dir/plugins.pl";
    my $args = join '', map { string($_) } '/usr/bin/perl', "$job_dir/plugins.pl", qw(--apply --notify);
    make_path(dirname($log));
    write_file($plist, <<"XML");
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key>@{[string($LABEL)]}
<key>ProgramArguments</key><array>$args</array>
<key>EnvironmentVariables</key><dict>$env</dict>
<key>StartCalendarInterval</key><dict>$when</dict>
<key>StandardOutPath</key>@{[string($log)]}
<key>StandardErrorPath</key>@{[string($log)]}
</dict></plist>
XML
    capture(1, 'launchctl', 'bootout', "gui/$</$LABEL");      # fails when it was not loaded
    my ($ok, $why) = capture(1, 'launchctl', 'bootstrap', "gui/$<", $plist);
    die "launchctl could not load $plist: $why\n" unless $ok;
    print "Scheduled every Monday at $WEEKLY{Hour}:$WEEKLY{Minute}. Log: $log\n";
    print "This clone is in a folder macOS protects. When macOS asks, $ACCESS. Until then the job stops with an error.\n"
        if $RealBin =~ m{^\Q$ENV{HOME}\E/(?:Desktop|Documents|Downloads)/};
}

sub string {
    my ($text) = @_;
    $text =~ s/&/&amp;/g;
    $text =~ s/</&lt;/g;
    return "<string>$text</string>";
}

sub unschedule {
    capture(1, 'launchctl', 'bootout', "gui/$</$LABEL");
    unlink $plist or die "Cannot remove $plist: $!\n" if -e $plist;
    remove_tree($job_dir);
    print "The weekly job is removed.\n";
}
