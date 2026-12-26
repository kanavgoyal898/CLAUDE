#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool, opt-in. It backs up the rule "run the full
# check" before a PR opens: before `gh pr create` runs, it runs the repo's own check command
# and blocks the PR if the check fails. The command is set in each repo's git config:
#
#   git config claude.qualityGate 'scripts/check.sh'
#
# With none set, the hook does nothing. The command runs with sh -c in the repo root, with no
# stdin, and is stopped after $TIMEOUT seconds, which blocks too. Exit 2 blocks the command and
# shows stderr, the end of the check's output, to Claude.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use PrRange;
use POSIX qw(setsid WNOHANG);

# Claude Code stops a command hook after 600 seconds and then lets the command run, so the
# gate stops its check first. GATE_QUALITY_TIMEOUT can only shorten it; the tests use that.
my $TIMEOUT = 540;
$TIMEOUT = $1 if ($ENV{GATE_QUALITY_TIMEOUT} // '') =~ /^([1-9]\d*)$/ && $1 < $TIMEOUT;
my $TAIL_LINES = 40;                        # lines of the check's output shown to Claude
my $TAIL_BYTES = 8000;

my ($command, $cwd) = BashCommand::read_input() or exit 0;
my %done;
for my $cmd (BashCommand::commands($command, $cwd)) {
    next unless PrRange::is_create($cmd);
    next if grep { /^(?:-h|--help)$/ } PrRange::create_args($cmd);
    if (!defined $cmd->{dir}) {
        print STDERR "Blocked by gate-quality: cannot tell which repo \"gh pr create\" runs in, so its\n",
            "check cannot run. A path in the command depends on a value only the shell knows, or a\n",
            "subshell changed the folder. Run it as its own command, or cd to the repo's absolute path.\n";
        exit 2;
    }
    next unless -d $cmd->{dir};
    my $top = PrRange::line(['-C', $cmd->{dir}], 'rev-parse', '--show-toplevel');
    next unless length $top && !$done{$top}++;
    my $gate = BashCommand::git_out(['-C', $top], 'config', '--get', 'claude.qualityGate');
    $gate =~ s/\n\z//;
    next unless $gate =~ /\S/;
    gate($top, $gate);
}
exit 0;

sub gate {
    my ($top, $gate) = @_;
    my ($code, $out, $timed_out) = run($top, $gate);
    return if !$timed_out && $code == 0;
    (my $shown = $gate) =~ s/[\x00-\x1F\x7F]/ /g;
    my $why = $timed_out ? "timed out after $TIMEOUT seconds" : "failed with exit code $code";
    print STDERR "Blocked by gate-quality: this repo's check ($shown) $why, so the PR\n",
        "would open with a failing check. Fix what it reports, run it again, then open the PR.\n",
        "The check is set with git config claude.qualityGate in $top.\n";
    print STDERR "\nThe end of its output:\n", tail($out), "\n" if length $out;
    exit 2;
}

# Runs the gate in its own process group, so a timeout stops its children too. Returns the
# exit code, the output (stdout and stderr together) and whether it timed out.
sub run {
    my ($dir, $gate) = @_;
    pipe(my $reader, my $writer) or return (1, "cannot start the check: $!", 0);
    my $pid = fork;
    return (1, "cannot start the check: $!", 0) unless defined $pid;
    if (!$pid) {
        close $reader;
        setsid();
        open STDIN, '<', '/dev/null';
        open STDOUT, '>&', $writer;
        open STDERR, '>&', $writer;
        chdir $dir or exit 127;
        exec 'sh', '-c', $gate;
        exit 127;
    }
    close $writer;
    my $out = '';
    my $timed_out = 0;
    eval {
        local $SIG{ALRM} = sub { die "timeout\n" };
        alarm $TIMEOUT;
        while (sysread($reader, my $chunk, 65536)) {
            $out .= $chunk;
            $out = substr($out, -4 * $TAIL_BYTES) if length $out > 8 * $TAIL_BYTES;
        }
        waitpid($pid, 0);
        alarm 0;
    };
    if ($@) {
        $timed_out = 1;
        kill 'KILL', -$pid;
        waitpid($pid, 0);
    }
    close $reader;
    return ($? >> 8, $out, $timed_out);
}

# The last lines of the output, with escape codes and other control characters removed, so
# the check cannot draw on Claude's terminal.
sub tail {
    my ($out) = @_;
    $out =~ s/\e\[[0-9;?]*[ -\/]*[@-~]//g;
    $out =~ s/\r\n/\n/g;
    $out =~ s/[\x00-\x08\x0B-\x1F\x7F]/ /g;
    $out = substr($out, -$TAIL_BYTES) if length $out > $TAIL_BYTES;
    my @lines = split /\n/, $out;
    @lines = @lines[-$TAIL_LINES .. -1] if @lines > $TAIL_LINES;
    return join "\n", @lines;
}
