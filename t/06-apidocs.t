use strict;
use warnings;
use utf8;
use Test::More;

# R-APIDOC-4: every action of both APIs has a "## <action>" heading in its docs file.
# The %ROUTES tables are file lexicals, so they're read from the source.

sub routes {
    my $file = shift;
    open(my $fh, '<:encoding(UTF-8)', $file) or die "$file: $!";
    my $src = do { local $/; <$fh> };
    my ($table) = $src =~ /^my %ROUTES = \((.*?)^\);/ms or die "no %ROUTES in $file";
    my @routes  = $table =~ /^\s*(\w+)\s*=>\s*\{/mg;
    my $handlers = () = $table =~ /\bhandler\s*=>/g;
    die "$file: route table parse mismatch (@routes vs. $handlers handlers)\n" unless @routes == $handlers;
    return sort @routes;
}

sub headings {
    my $file = shift;
    open(my $fh, '<:encoding(UTF-8)', $file) or die "$file: $!";
    return map { /^##\s+(\w+)\s*$/ ? $1 : () } <$fh>;
}

for ([ 'lib/BuzzBingo/App.pm', 'docs/http-api/player.md' ],
     [ 'lib/BuzzBingo/Admin.pm', 'docs/http-api/admin.md' ]) {
    my ($module, $doc) = @$_;
    my @routes = routes($module);
    cmp_ok(scalar @routes, '>=', 4, "$module: found the route table") or diag "@routes";
    my %documented = map { $_ => 1 } headings($doc);
    ok($documented{$_}, "$doc documents '$_'") for @routes;
    my %route = map { $_ => 1 } @routes;
    ok($route{$_}, "$doc: '## $_' is a real action") for sort keys %documented;
}

ok(-f 'docs/http-api/README.md', 'docs/http-api/README.md exists');

done_testing;
