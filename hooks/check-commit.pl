#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rule "conventional commits":
# a `git commit` message must start with a known type, keep its subject to 72 characters and
# carry a Co-Authored-By: Claude trailer. A `gh pr create` or `gh pr edit` title and a
# `gh pr merge` subject become the squash commit's subject, so they get the first two checks.
# Exit 2 blocks the command and shows stderr to Claude; exit 0 lets it run.
#
# It checks only messages it can read from the command: a message built by the shell, such
# as "$(cat msg.txt)", is let through. Repos with no remote are skipped, so throwaway test
# repos can commit freely; their commits are never published.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use Encode qw(decode);

my $TYPES = 'feat|fix|docs|refactor|test|ci|chore';     # the types in templates/.gitmessage
my $SUBJECT = qr/^(?:$TYPES)(?:\([^()\s]+\))?!?: \S/;
my $MAX_SUBJECT = 72;
my $TRAILER = qr/^Co-Authored-By: Claude\b.*<noreply\@anthropic\.com>\s*$/mi;

# git commit options whose value follows. Of these, -m and -F give the message; the rest
# take one that is not the message, and some mean git writes the message itself.
my %SHORT_VALUE = map { $_ => 1 } qw(m F C c t);
my %LONG_VALUE = map { $_ => 1 } qw(--message --file --reuse-message --reedit-message --template
    --author --date --fixup --squash --trailer --cleanup --pathspec-from-file);
my %GIT_WRITES_MESSAGE = map { $_ => 1 } qw(C c --reuse-message --reedit-message --fixup --squash);
# Short options whose value is optional and must be attached, so the rest of the group is it.
my %OPTIONAL_VALUE = map { $_ => 1 } qw(u S);

my ($command, $cwd) = BashCommand::read_input() or exit 0;
for my $cmd (BashCommand::commands($command, $cwd)) {
    my @w = @{ $cmd->{words} };
    block("cannot tell what \"$w[0]\" runs inside eval, sh -c or \$( )",
          "Its name comes from a value only the shell knows. Run git or gh by name, as its own command.")
        if BashCommand::hidden_command($cmd, qr/ (?:commit|pr (?:create|edit|merge)) /);
    if (BashCommand::is_git($cmd)) {
        my $git = BashCommand::git_parts($cmd);
        check_commit($cmd, $git) if ($git->{sub} // '') eq 'commit';
    } elsif ($w[0] =~ m{(?:^|/)gh$} && @w >= 3 && $w[1] eq 'pr' && $w[2] =~ /^(?:create|edit|merge)$/) {
        check_gh($cmd);
    }
}
exit 0;

sub check_commit {
    my ($cmd, $git) = @_;
    my @where = @{ $git->{where} };
    return unless @where;                                # not a repo: git itself will fail
    return unless length BashCommand::git_out(\@where, 'remote');

    # The words after the subcommand, each with its flag from BashCommand: does the shell
    # expand something in it?
    my @rest = @{ $git->{rest} };
    my @exp = @{ $cmd->{expands} }[-@rest .. -1];
    my $next = sub { (shift @rest, shift @exp) };
    my (@parts, @trailers);                              # the message, one -m paragraph each
    while (@rest) {
        my ($arg, $arg_exp) = $next->();
        last if $arg eq '--';
        my ($opt, $value, $value_exp) = (undef, undef, $arg_exp);
        if ($arg =~ /^(--[^=]+)=(.*)$/s) { ($opt, $value) = ($1, $2) }
        elsif ($arg =~ /^--/) { $opt = $arg; ($value, $value_exp) = $next->() if $LONG_VALUE{$arg} }
        elsif ($arg =~ /^-(.+)$/s) {                     # a group of short options, such as -am
            my @chars = split //, $1;
            while (@chars) {
                my $c = shift @chars;
                last if $OPTIONAL_VALUE{$c};             # -unormal, -S<keyid>: the rest is its value
                next unless $SHORT_VALUE{$c};
                $opt = $c;
                if (@chars) { $value = join '', @chars } else { ($value, $value_exp) = $next->() }
                last;
            }
        }
        next unless defined $opt;
        return if $GIT_WRITES_MESSAGE{$opt};
        if ($opt eq 'm' || $opt eq '--message') {
            my $text = literal($value, $value_exp);
            return unless defined $text;
            push @parts, $text;
        } elsif ($opt eq 'F' || $opt eq '--file') {
            my $text = message_file($value, $cmd, $git);
            return unless defined $text;
            push @parts, $text;
        } elsif ($opt eq '--trailer') {
            my $text = literal($value, $value_exp) // '';
            $text =~ s/^([^:=]+?)\s*[:=]\s*/$1: /;       # git accepts "key=value" too
            push @trailers, $text;
        }
    }
    return unless @parts;                                # no message: --no-edit or an editor
    my $message = join "\n\n", @parts;
    check_subject('the commit subject', $message);
    block('the commit message has no Co-Authored-By: Claude trailer',
          "End it with a blank line and the attribution line, for example:\n"
        . "  Co-Authored-By: Claude <model> <noreply\@anthropic.com>")
        unless join("\n", $message, @trailers) =~ $TRAILER;
}

sub check_gh {
    my ($cmd) = @_;
    my @w = @{ $cmd->{words} };
    my $flag = $w[2] eq 'merge' ? qr/^(?:--subject|-t)$/ : qr/^(?:--title|-t)$/;
    my $long = $w[2] eq 'merge' ? '--subject' : '--title';
    for (my $j = 3; $j < @w; $j++) {
        my ($value, $exp);
        if ($w[$j] =~ $flag)                  { ($value, $exp) = ($w[$j + 1], $cmd->{expands}[$j + 1]) }
        elsif ($w[$j] =~ /^\Q$long\E=(.*)$/s) { ($value, $exp) = ($1, $cmd->{expands}[$j]) }
        next unless defined $value;
        my $text = literal($value, $exp);
        check_subject("the PR $w[2] title", $text) if defined $text;
    }
}

# A message word as the shell will pass it, or undef when only the shell knows it. The usual
# "$(cat <<'EOF' ... EOF)" form gives the heredoc body.
sub literal {
    my ($value, $expands) = @_;
    return undef unless defined $value;
    return $3 if $value =~ /\A\$\(cat\s+<<-?\s*(['"]?)(\w+)\1[ \t]*\n(.*?)\n\t*\2[ \t]*\n?\s*\)\z/s;
    return undef if $expands;
    return $value;
}

# git -C changes folder before it reads the file, so resolve against the folder git uses.
sub message_file {
    my ($path, $cmd, $git) = @_;
    return undef unless defined $path;
    if ($path eq '-') { return length $cmd->{heredoc} ? $cmd->{heredoc} : undef }
    my $file = BashCommand::resolve($git->{dir}, $path, $git->{vars});
    return undef unless defined $file && -f $file;
    open(my $fh, '<:raw', $file) or return undef;
    my $raw = do { local $/; <$fh> } // '';
    close $fh;
    return decode('UTF-8', $raw);                       # count characters, not bytes
}

sub check_subject {
    my ($what, $text) = @_;
    my ($subject) = $text =~ /\A\s*([^\n]*)/;
    $subject =~ s/\s+$//;
    block("$what does not start with a conventional type",
          "Start it with one of $TYPES, then \": \" and a summary, for example\n"
        . "  feat: add a hook that checks commit messages\n"
        . "A scope and \"!\" for a breaking change are allowed: feat(hooks)!: ...")
        unless $subject =~ $SUBJECT;
    block("$what is " . length($subject) . " characters long",
          "Keep it to $MAX_SUBJECT characters or fewer, and put the detail in the body.")
        if length $subject > $MAX_SUBJECT;
}

sub block {
    my ($what, $advice) = @_;
    print STDERR "Blocked by check-commit: $what.\n",
        "Your rules say to use conventional commits. $advice\n";
    exit 2;
}
