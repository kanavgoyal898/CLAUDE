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
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use FindBin qw($RealBin);
use JSON::PP;
use lib "$RealBin/lib";
use AnthropicPlugins qw(catalog_repos config_dir known_catalogs own_plugins read_json);

my $LABEL  = 'com.claude-config.plugins';
my %WEEKLY = (Weekday => 1, Hour => 11, Minute => 17);   # a Mac asleep then runs it on waking
my @USER   = qw(--scope user);                           # never a project's own install

my %opt;
for (@ARGV) {
    die "Unknown option $_. See the top of scripts/plugins.pl.\n" unless /^--(apply|notify|schedule|unschedule)$/;
    $opt{$1} = 1;
}
die "HOME is not set.\n" unless length($ENV{HOME} // '');
my $state_file = config_dir() . '/claude-plugins-state.json';   # { id => "installing" or "done" }
my $plist      = "$ENV{HOME}/Library/LaunchAgents/$LABEL.plist";
my $log        = "$ENV{HOME}/Library/Logs/claude-plugins.log";
my (@failed, @new, @still_on);

if ($opt{schedule})   { schedule();   exit 0 }
if ($opt{unschedule}) { unschedule(); exit 0 }
eval { sync(); 1 } or failed('sync', $@);
notify() if $opt{apply} && $opt{notify} && (@new || @failed);
exit(@failed ? 1 : 0);

sub sync {
    print scalar(localtime), "\n" if $opt{apply};
    my $known = known_catalogs();
    my @missing = grep { !$known->{$_} } catalog_repos();
    if ($opt{apply}) {
        claude(qw(plugin marketplace add), $_) for @missing;
        claude(qw(plugin marketplace update));
        $known = known_catalogs();
    } else {
        print "add      $_\n" for @missing;
    }

    my $state = -e $state_file ? read_json($state_file) : {};
    my %installed = map { $_->{id} => 1 } grep { ($_->{scope} // '') eq 'user' } @{ installed() };
    my $updated = 0;
    for my $repo (grep { $known->{$_} } catalog_repos()) {
        my $own = eval { own_plugins($known->{$repo}) };
        if (!$own) { failed($repo, $@); next }
        for my $id (sort keys %$own) {
            my $was = $state->{$id} // '';
            if (!$installed{$id}) {
                next if $was eq 'done';                # you uninstalled it
                print "install  $id (switched off)\n";
                if ($opt{apply}) { add_plugin($id, $state) } else { push @new, $id }
            } elsif ($opt{apply}) {
                # Still "installing": an earlier run stopped before it was switched off.
                if ($was eq 'installing') { switch_off($id, $state) } else { save($state, $id, 'done') }
                $updated++ if claude(qw(plugin update), @USER, $id);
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

# The state says "installing" until the plugin is off, so a run that stops in between is
# finished by the next one.
sub add_plugin {
    my ($id, $state) = @_;
    save($state, $id, 'installing');
    if (!claude(qw(plugin install), @USER, $id)) { save($state, $id, undef); return }
    push @new, $id if switch_off($id, $state);
}

# Switches a new plugin off, or removes it when that fails, so it never runs unseen.
sub switch_off {
    my ($id, $state) = @_;
    if (claude(qw(plugin disable), @USER, $id)) { save($state, $id, 'done'); return 1 }
    if (claude(qw(plugin uninstall), @USER, $id)) { save($state, $id, undef); return 0 }
    push @still_on, $id;
    print STDERR "$id is STILL ON. Turn it off with: claude plugin disable $id\n";
    return 0;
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

sub installed {
    my ($ok, $text) = capture(0, 'claude', qw(plugin list --json));
    die "`claude plugin list --json` failed. Check that claude is in PATH and runs.\n" unless $ok;
    my $list = eval { decode_json($text) };
    die "`claude plugin list --json` did not print a JSON list.\n" unless ref $list eq 'ARRAY';
    return $list;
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

# Runs a command without a shell. Returns (succeeded, its output), with errors when asked.
sub capture {
    my ($with_errors, @command) = @_;
    my $pid = open(my $out, '-|') // die "Cannot fork: $!\n";
    if (!$pid) {
        open STDIN, '<', '/dev/null';
        open STDERR, '>&', \*STDOUT if $with_errors;
        exec { $command[0] } @command or do { print "cannot run $command[0]: $!"; exit 127 };
    }
    my $text = do { local $/; <$out> } // '';
    return (close($out), $text);
}

sub notify {
    my $text = join '. ',
        (@still_on ? 'STILL ON: ' . join(', ', @still_on) : ()),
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
    my $args = join '', map { string($_) } '/usr/bin/perl', abs_path($0), qw(--apply --notify);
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
    print "The weekly job is removed.\n";
}
