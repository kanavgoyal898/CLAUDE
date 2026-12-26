#!/usr/bin/env perl
# Finds skills in the installed Anthropic plugins, switched on or off.
# Usage: find.pl <word>...   Every word must start a word in the plugin name, skill name or description.
use strict;
use warnings;
use FindBin qw($RealBin);
use lib "$RealBin/../../scripts/lib";
use AnthropicPlugins qw(known_catalogs own_plugins user_plugins);

if (!@ARGV) {
    print STDERR "Usage: find.pl <word>...   for example: find.pl nda\n";
    exit 2;
}
my $mine = eval { user_plugins() };
if (!$mine) {
    print STDERR $@;
    exit 3;
}
my %own;
for my $catalog (values %{ known_catalogs() }) {
    my $plugins_here = eval { own_plugins($catalog) };
    if ($plugins_here) { %own = (%own, %$plugins_here) } else { print STDERR "Skipped $catalog->{name}: $@" }
}
binmode STDOUT, ':utf8';

my $found = 0;
for my $id (sort keys %$mine) {
    my $plugin = $mine->{$id};
    my $entry = $own{$id};
    next unless $entry && $plugin->{path};
    my $name = $entry->{name};
    for my $file (skill_files($plugin->{path}, $entry)) {
        my ($skill, $about) = frontmatter($file) or next;
        my $text = "$name $skill $about";
        next if grep { $text !~ /\b\Q$_\E/i } @ARGV;
        $found++;
        printf "%s:%s (%s)\n  %s\n  %s\n", $name, $skill, ($plugin->{on} ? 'on' : 'off'), $about, $file;
    }
}
if (!$found) {
    print "No installed Anthropic skill matches: @ARGV. Try fewer or other words.\n";
    exit 1;
}

# The catalog can list a plugin's skills; one repo then holds several plugins' skills.
sub skill_files {
    my ($dir, $entry) = @_;
    my @listed = ref $entry->{skills} eq 'ARRAY' ? map { "$dir/$_/SKILL.md" } @{ $entry->{skills} } : ();
    return grep { -f } @listed ? @listed : list("$dir/skills");
}

sub list {
    my ($dir) = @_;
    opendir my $in, $dir or return;
    return map { "$dir/$_/SKILL.md" } sort grep { !/^\./ } readdir $in;
}

# (name, description) on one line each.
sub frontmatter {
    my ($file) = @_;
    open my $in, '<:encoding(UTF-8)', $file or return;
    my $text = do { local $/; <$in> };
    my ($head) = $text =~ /\A---\r?\n(.*?)\n---/s or return;
    my ($name) = $head =~ /^name:\s*["']?([^"'\r\n]+)/m or return;
    my ($about) = $head =~ /^description:\s*(.*?)(?=\n\S|\z)/ms;
    $about = '' unless defined $about;
    $about =~ s/^[>|][+-]?\s*//;
    s/[\s\x00-\x1f\x7f-\x9f]+/ /g for $name, $about;
    $about =~ s/^["']|["']\s*$//g;
    return ($name, $about);
}
