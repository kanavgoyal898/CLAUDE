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
# have seen them. The catalog skill can still read its skills. A plugin that is already
# installed keeps the state you gave it.
use strict;
use warnings;
use Cwd qw(abs_path);
use File::Basename qw(dirname);
use File::Path qw(make_path);
use JSON::PP;

# Anthropic's catalogs also list other companies' plugins, so each plugin is checked. The value
# says whether a plugin that names no author counts as Anthropic's: true only for the catalogs
# where Anthropic writes everything and names nobody.
my %CATALOGS = (
    'anthropics/claude-plugins-official'    => 0,
    'anthropics/skills'                     => 1,
    'anthropics/knowledge-work-plugins'     => 0,
    'anthropics/life-sciences'              => 1,
    'anthropics/claude-for-legal'           => 0,
    'anthropics/financial-services-plugins' => 0,
);
my $AUTHOR = qr/^Anthropic(?: FSI)?$/;      # FSI: its financial services team
my $NAME   = qr/^[A-Za-z0-9][A-Za-z0-9._-]*$/;
my $LABEL  = 'com.claude-config.plugins';
my %WEEKLY = (Weekday => 1, Hour => 11, Minute => 17);   # a Mac asleep then runs it on waking

my %opt;
for (@ARGV) {
    die "Unknown option $_. See the top of scripts/plugins.pl.\n" unless /^--(apply|notify|schedule|unschedule)$/;
    $opt{$1} = 1;
}
die "HOME is not set.\n" unless length($ENV{HOME} // '');
my $config = $ENV{CLAUDE_CONFIG_DIR} || "$ENV{HOME}/.claude";
my $plist  = "$ENV{HOME}/Library/LaunchAgents/$LABEL.plist";
my $log    = "$ENV{HOME}/Library/Logs/claude-plugins.log";
my @failed;

if ($opt{schedule})   { schedule();   exit 0 }
if ($opt{unschedule}) { unschedule(); exit 0 }
sync();
exit(@failed ? 1 : 0);

sub sync {
    my $known = known();
    my @missing = grep { !$known->{$_} } sort keys %CATALOGS;
    if ($opt{apply}) {
        claude(qw(plugin marketplace add), $_) for @missing;
        claude(qw(plugin marketplace update));
        $known = known();
    } else {
        print "add      $_\n" for @missing;
    }

    my %installed = map { $_->{id} => 1 } @{ installed() };
    my (@new, $updated);
    for my $repo (grep { $known->{$_} } sort keys %CATALOGS) {
        for my $id (eligible($known->{$repo}, $CATALOGS{$repo})) {
            if (!$installed{$id}) {
                print "install  $id (switched off)\n";
                push @new, $id if !$opt{apply} || add_plugin($id);
            } elsif ($opt{apply}) {
                $updated++ if claude(qw(plugin update), $id);
            }
        }
    }

    if (!$opt{apply}) {
        print @new || @missing ? "Dry run: nothing changed. Run again with --apply.\n" : "Nothing new.\n";
        return;
    }
    printf "%d installed, %d checked for updates, %d failed.\n", scalar @new, $updated // 0, scalar @failed;
    print "Turn one on with: claude plugin enable <name>\n" if @new;
    notify(\@new) if $opt{notify} && (@new || @failed);
}

# Install, then switch off. Returns true when it is installed.
sub add_plugin {
    my ($id) = @_;
    claude(qw(plugin install), $id) or return 0;
    claude(qw(plugin disable), $id)
        or print STDERR "$id is still on. Turn it off with: claude plugin disable $id\n";
    return 1;
}

# { repo => { name, dir } } for the catalogs Claude Code already has.
sub known {
    my $file = "$config/plugins/known_marketplaces.json";
    my $all = -e $file ? read_json($file) : {};
    my %by_repo;
    for my $name (grep { /$NAME/ } keys %$all) {
        my $repo = $all->{$name}{source}{repo} // next;
        $by_repo{$repo} = { name => $name, dir => $all->{$name}{installLocation} };
    }
    return \%by_repo;
}

sub installed {
    my ($ok, $text) = capture('claude', qw(plugin list --json));
    my $list = $ok ? eval { decode_json($text) } : undef;
    die "Cannot read the installed plugins: `claude plugin list --json` failed.\n" unless ref $list eq 'ARRAY';
    return $list;
}

# The ids of a catalog's plugins that Anthropic wrote and keeps in the catalog's own repo.
sub eligible {
    my ($catalog, $unnamed_ok) = @_;
    my $list = read_json("$catalog->{dir}/.claude-plugin/marketplace.json")->{plugins};
    my @ids;
    for my $plugin (@$list) {
        my ($name, $source) = @$plugin{qw(name source)};
        next unless $name =~ $NAME && defined $source && !ref $source;
        next unless $source =~ m{^\./} && $source !~ m{(?:^|/)\.\.(?:/|$)};
        my $manifest = "$catalog->{dir}/$source/.claude-plugin/plugin.json";
        # The catalog's label wins: a plugin's own file may name the employee who wrote it.
        my $author = author($plugin) // (-e $manifest ? author(read_json($manifest)) : undef);
        push @ids, "$name\@$catalog->{name}" if defined $author ? $author =~ $AUTHOR : $unnamed_ok;
    }
    return @ids;
}

sub author {
    my $author = $_[0]{author};
    return ref $author ? $author->{name} : $author;
}

sub claude {
    my @args = @_;
    my ($ok, $text) = capture('claude', @args);
    return 1 if $ok;
    $text =~ s/[^\x20-\x7e]+/ /g;
    push @failed, "@args";
    print STDERR "FAILED   claude @args: $text\n";
    return 0;
}

# Runs a command without a shell. Returns (succeeded, its output with errors).
sub capture {
    my @command = @_;
    my $pid = open(my $out, '-|') // die "Cannot fork: $!\n";
    if (!$pid) {
        open STDIN, '<', '/dev/null';
        open STDERR, '>&', \*STDOUT;
        exec { $command[0] } @command or do { print "cannot run $command[0]: $!"; exit 127 };
    }
    my $text = do { local $/; <$out> } // '';
    return (close($out), $text);
}

sub read_json {
    my ($file) = @_;
    open my $in, '<:raw', $file or die "Cannot read $file: $!\n";
    my $data = eval { local $/; decode_json(<$in>) };
    die "$file is not valid JSON.\n" unless ref $data eq 'HASH';
    return $data;
}

sub notify {
    my ($new) = @_;
    my $text = join '. ', (@$new ? 'New, switched off: ' . join(', ', @$new) : ()),
        (@failed ? scalar(@failed) . " failed, see $log" : ());
    capture('osascript', '-e', 'on run argv', '-e', 'display notification (item 1 of argv) with title "Claude plugins"', '-e', 'end run', $text);
}

sub schedule {
    die "--schedule needs macOS. On Linux, run scripts/plugins.pl --apply from cron.\n" unless $^O eq 'darwin';
    my ($claude) = grep { -x "$_/claude" } split /:/, $ENV{PATH};
    die "Cannot find claude in PATH.\n" unless $claude;
    my %text = map { $_ => $_ } $LABEL, $log, abs_path($0);
    s/&/&amp;/g, s/</&lt;/g for values %text, (my $path = "$claude:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin");
    my $when = join '', map { "<key>$_</key><integer>$WEEKLY{$_}</integer>" } sort keys %WEEKLY;
    make_path(dirname($plist), dirname($log));
    open my $out, '>', "$plist.new" or die "Cannot write $plist.new: $!\n";
    print $out <<"XML";
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Label</key><string>$text{$LABEL}</string>
<key>ProgramArguments</key><array><string>/usr/bin/perl</string><string>$text{abs_path($0)}</string><string>--apply</string><string>--notify</string></array>
<key>EnvironmentVariables</key><dict><key>PATH</key><string>$path</string></dict>
<key>StartCalendarInterval</key><dict>$when</dict>
<key>StandardOutPath</key><string>$text{$log}</string>
<key>StandardErrorPath</key><string>$text{$log}</string>
</dict></plist>
XML
    close $out or die "Cannot write $plist.new: $!\n";
    rename "$plist.new", $plist or die "Cannot write $plist: $!\n";
    capture('launchctl', 'bootout', "gui/$</$LABEL");      # fails when it was not loaded
    my ($ok, $why) = capture('launchctl', 'bootstrap', "gui/$<", $plist);
    die "launchctl could not load $plist: $why\n" unless $ok;
    print "Scheduled every Monday at $WEEKLY{Hour}:$WEEKLY{Minute}. Log: $log\n";
}

sub unschedule {
    capture('launchctl', 'bootout', "gui/$</$LABEL");
    unlink $plist or die "Cannot remove $plist: $!\n" if -e $plist;
    print "The weekly job is removed.\n";
}
