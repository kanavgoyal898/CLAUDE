#!/usr/bin/env perl
# Claude Code PreToolUse hook for the Bash tool. It backs up the rules "never commit secrets"
# and "never embed API keys": before `git commit` it blocks files that usually hold secrets
# and added lines that look like a key or token, and before `gh pr` or `gh issue` create,
# edit, comment, review or merge, `gh release` create, edit or upload, `gh gist` create or
# edit, and `gh api` it checks the text and the files they publish. Exit 2 blocks the command and shows
# stderr to Claude; exit 0 lets it run.
#
# It never prints what it found, only where and what kind, so the secret does not reach the
# transcript. In a test file, a line that holds "block-secrets: allow" is skipped, for fake
# keys. The marker works nowhere else, so it cannot wave through a message or a config file.
use strict;
use warnings;
use FindBin;
use lib "$FindBin::RealBin/lib";
use BashCommand;
use ChangeScan;
use File::Basename qw(basename);

# The second marker is the hook's old name, so test files marked before the rename still pass.
my @ALLOW_MARKERS = ('block-secrets: allow', 'no-secrets: allow');

# Token formats with a fixed prefix, so a match is rarely an accident. Order matters where
# one prefix extends another: sk-ant- before sk-.
my @TOKENS = (
    [ 'private key'            => qr/-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----/ ],
    [ 'AWS access key'         => qr/\b(?:AKIA|ASIA)[0-9A-Z]{16}\b/ ],
    # The secret key has no prefix, so it counts only right after a name for it, in the forms
    # AWS tools and config files write: aws_secret_access_key = x, AWS_SECRET_ACCESS_KEY=x,
    # "SecretAccessKey": "x", aws-secret-access-key: x, aws configure set ... x, aws_secret_key
    # and :secret_access_key => x. A plain secret_key needs the aws prefix, or it is too common.
    [ 'AWS secret access key'  => qr/(?:aws[_-]?secret[_-]?(?:access[_-]?)?key|secret[_-]?access[_-]?key)["']?\]?(?:\s*(?:=>|[:=])\s*|\s+)["']?[A-Za-z0-9\/+]{40}(?![A-Za-z0-9\/+])/i ],
    [ 'GitHub token'           => qr/\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{22,})/ ],
    [ 'Anthropic API key'      => qr/\bsk-ant-[A-Za-z0-9_-]{20,}/ ],
    [ 'OpenAI API key'         => qr/\bsk-(?:proj-|svcacct-)?[A-Za-z0-9_-]{20,}/ ],
    [ 'Slack token'            => qr/\bxox[abposr]-[A-Za-z0-9-]{10,}/ ],
    [ 'Google API key'         => qr/\bAIza[0-9A-Za-z_-]{35}/ ],
    [ 'Stripe live key'        => qr/\b[rs]k_live_[0-9A-Za-z]{20,}/ ],
    [ 'npm token'              => qr/\bnpm_[A-Za-z0-9]{36}\b/ ],
);

# File names that usually hold secrets, in any letter case. Public keys, examples and
# templates of them are fine.
my $SECRET_FILE = qr/^(?:.*\.env(?:\..+)?|\.envrc|id_(?:rsa|dsa|ecdsa|ed25519)(?:_.+)?
                     |.+\.(?:pem|key|p12|pfx|ppk|jks|keystore)|\.netrc|\.pgpass|\.pypirc|credentials\.json)$/xi;
my $EXAMPLE_FILE = qr/\.(?:pub|example|sample|template|dist)$/i;

# Where the allow marker counts: test folders and test files.
my $TEST_PATH = qr{(?:^|/)(?:tests?|spec|__tests__|fixtures|testdata)/|(?:^|/)test_[^/]*$|[._-](?:test|spec)\.[^/]+$}i;

my ($command, $cwd) = BashCommand::read_input() or exit 0;
ChangeScan::scan($command, $cwd, {
    text => sub {
        my ($what, $text) = @_;
        my $n = 0;
        for my $line (split /\n/, $text) {
            $n++;
            check_line($what, $n, $line, 0);
        }
    },
    line => sub {
        my ($file, $n, $line) = @_;
        check_line($file, $n, $line, $file =~ $TEST_PATH);
    },
    file => sub {
        my ($file) = @_;
        my $name = basename($file);
        return if $name =~ $EXAMPLE_FILE || $name !~ $SECRET_FILE;
        block("$file is a kind of file that usually holds secrets",
              "Keep it out of git: add it to .gitignore and commit a .example copy with placeholder\n"
            . "values instead. If it holds no secret, ask the user to commit it themselves.");
    },
});
exit 0;

sub check_line {
    my ($where, $n, $line, $is_test) = @_;
    return if $is_test && grep { index($line, $_) >= 0 } @ALLOW_MARKERS;
    for my $token (@TOKENS) {
        my ($kind, $re) = @$token;
        next unless $line =~ $re;
        block("$where line $n looks like it holds a $kind",
              "Read it from an environment variable or secret storage instead. If you think it\n"
            . "is a fake key, ask the user before you mark it or commit it.");
    }
}

sub block {
    my ($what, $advice) = @_;
    print STDERR "Blocked by block-secrets: $what.\n",
        "Your rules say never to commit secrets or embed API keys. $advice\n";
    exit 2;
}
