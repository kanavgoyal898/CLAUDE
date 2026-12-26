#!/usr/bin/env perl
# Finds skills in the installed Anthropic plugins, switched on or off.
# Usage: find.pl <word>...   Every word must start a word in the plugin name, skill name or description.
use strict;
use warnings;
use JSON::PP;

die_usage() unless @ARGV;
my $config = $ENV{CLAUDE_CONFIG_DIR} || "$ENV{HOME}/.claude";
my $known  = read_json("$config/plugins/known_marketplaces.json");
my $plugins = decode_json(scalar `claude plugin list --json </dev/null` || '[]');
binmode STDOUT, ':utf8';

my $found = 0;
for my $plugin (sort { $a->{id} cmp $b->{id} } @$plugins) {
    my ($name, $catalog) = split /\@/, $plugin->{id}, 2;
    next unless $plugin->{installPath} && ($known->{$catalog}{source}{repo} // '') =~ m{^anthropics/};
    for my $file (skill_files($plugin->{installPath}, $name, $known->{$catalog}{installLocation})) {
        my ($skill, $about) = frontmatter($file) or next;
        my $text = "$name $skill $about";
        next if grep { $text !~ /\b\Q$_\E/i } @ARGV;
        $found++;
        printf "%s:%s (%s)\n  %s\n  %s\n", $name, $skill, ($plugin->{enabled} ? 'on' : 'off'), $about, $file;
    }
}
if (!$found) {
    print "No installed Anthropic skill matches: @ARGV. Try fewer or other words.\n";
    exit 1;
}

# The catalog can list a plugin's skills; one repo then holds several plugins' skills.
sub skill_files {
    my ($dir, $name, $catalog_dir) = @_;
    my $catalog = read_json("$catalog_dir/.claude-plugin/marketplace.json");
    my ($entry) = grep { $_->{name} eq $name } @{ $catalog->{plugins} || [] };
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
    $about =~ s/[\s\x00-\x1f\x7f]+/ /g;
    $about =~ s/^["']|["']\s*$//g;
    return ($name, $about);
}

sub read_json {
    my ($file) = @_;
    open my $in, '<:raw', $file or return {};
    local $/;
    return eval { decode_json(<$in>) } || {};
}

sub die_usage {
    print STDERR "Usage: find.pl <word>...   for example: find.pl nda review\n";
    exit 2;
}
