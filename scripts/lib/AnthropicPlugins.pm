package AnthropicPlugins;
# Which Claude Code plugins count as Anthropic's. scripts/plugins.pl installs by this rule and
# skills/catalog/find.pl searches by it.
use strict;
use warnings;
use Exporter qw(import);
use JSON::PP;
our @EXPORT_OK = qw(catalog_repos config_dir known_catalogs own_plugins read_json);

# Anthropic's catalogs also list other companies' plugins, so each plugin is checked. The value
# says whether a plugin that names no author counts as Anthropic's: true only for the catalogs
# where Anthropic writes everything and names nobody.
my %CATALOGS = (
    'anthropics/claude-plugins-official' => 0,
    'anthropics/skills'                  => 1,
    'anthropics/knowledge-work-plugins'  => 0,
    'anthropics/life-sciences'           => 1,
    'anthropics/claude-for-legal'        => 0,
    'anthropics/financial-services'      => 0,
);
my $AUTHOR = qr/\AAnthropic(?: FSI)?\z/;    # FSI: its financial services team
my $NAME   = qr/\A[A-Za-z0-9][A-Za-z0-9._-]*\z/;

sub catalog_repos { return sort keys %CATALOGS }

sub config_dir { return $ENV{CLAUDE_CONFIG_DIR} || "$ENV{HOME}/.claude" }

# { repo => { repo, name, dir } } for those of the catalogs that Claude Code already has.
sub known_catalogs {
    my $file = config_dir() . '/plugins/known_marketplaces.json';
    my $all = -e $file ? read_json($file) : {};
    my %by_repo;
    for my $name (grep { $_ =~ $NAME } keys %$all) {
        my $repo = $all->{$name}{source}{repo} // next;
        $by_repo{$repo} = { repo => $repo, name => $name, dir => $all->{$name}{installLocation} }
            if exists $CATALOGS{$repo};
    }
    return \%by_repo;
}

# { id => catalog entry } for the plugins that Anthropic wrote and keeps in the catalog's repo.
sub own_plugins {
    my ($catalog) = @_;
    my %own;
    for my $plugin (@{ read_json("$catalog->{dir}/.claude-plugin/marketplace.json")->{plugins} || [] }) {
        my ($name, $source) = @$plugin{qw(name source)};
        next unless defined $name && $name =~ $NAME && defined $source && !ref $source;
        next unless $source =~ m{^\./} && $source !~ m{(?:^|/)\.\.(?:/|$)};
        my $manifest = "$catalog->{dir}/$source/.claude-plugin/plugin.json";
        # The catalog's label wins: a plugin's own file may name the employee who wrote it.
        my $author = author($plugin) // (-e $manifest ? author(read_json($manifest)) : undef);
        $own{"$name\@$catalog->{name}"} = $plugin
            if defined $author ? $author =~ $AUTHOR : $CATALOGS{ $catalog->{repo} };
    }
    return \%own;
}

sub author {
    my $author = $_[0]{author};
    return ref $author eq 'HASH' ? $author->{name} : $author;
}

sub read_json {
    my ($file) = @_;
    open my $in, '<:raw', $file or die "Cannot read $file: $!\n";
    my $data = eval { local $/; decode_json(<$in>) };
    die "$file is not valid JSON.\n" unless ref $data eq 'HASH';
    return $data;
}

1;
