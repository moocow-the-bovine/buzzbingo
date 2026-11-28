# BuzzBingo local development server (R-STACK-1b, D-25):
#
#   plackup --host 127.0.0.1 bin/dev.psgi                       # http://127.0.0.1:5000/buzzbingo/
#   BUZZBINGO_PREFIX=/bb plackup --host 127.0.0.1 bin/dev.psgi
#
# Serves www/ statically and mounts both APIs at the same paths as production.
# NO ADMIN AUTHENTICATION: never expose this server beyond localhost.
use strict;
use warnings;
use utf8;

# NB: not FindBin, which points at plackup's own directory when loaded via plackup.
use Cwd ();
use File::Basename ();
my $ROOT;
BEGIN { $ROOT = Cwd::abs_path(File::Basename::dirname(__FILE__) . '/..') }
use lib grep { -d } ("$ROOT/lib", "$ROOT/local/lib/perl5");

use Plack::App::File;
use Plack::Builder;

use BuzzBingo::Admin;
use BuzzBingo::App;

my $prefix = $ENV{BUZZBINGO_PREFIX} // '/buzzbingo';
$prefix = "/$prefix" unless $prefix =~ m{\A/};
$prefix =~ s{/+\z}{};

use Encode ();
print STDERR Encode::encode('UTF-8', <<"BANNER");    # bytes: no "Wide character" warning
************************************************************************
*** BuzzBingo DEV SERVER: admin pages are UNAUTHENTICATED!           ***
*** Do not expose this beyond localhost.  🐝                          ***
***   player: <server>$prefix/?s=<token>
***   admin:  <server>$prefix/admin/
************************************************************************
BANNER

# Static files from www/; a directory request (trailing slash) serves its index.html.
# Paths without a trailing slash that name a directory are redirected, so that the
# pages' relative URLs (api.cgi, ../style.css) resolve as they do under Apache.
my $files = Plack::App::File->new(root => "$ROOT/www")->to_app;
my $static = sub {
    my $env  = shift;
    my $path = $env->{PATH_INFO} // '';
    return $files->($env) if $path =~ m{(?:\A|/)\.\.(?:/|\z)};    # let Plack::App::File 403 it
    if ($path eq '' || ($path !~ m{/\z} && -d "$ROOT/www$path")) {
        my $to = ($env->{SCRIPT_NAME} // '') . "$path/";
        return [ 301, [ Location => $to, 'Content-Type' => 'text/plain' ], ["Moved to $to\n"] ];
    }
    local $env->{PATH_INFO} = "${path}index.html" if $path =~ m{/\z};
    return $files->($env);
};

builder {
    mount "$prefix/api.cgi"       => BuzzBingo::App->to_app;
    mount "$prefix/admin/api.cgi" => BuzzBingo::Admin->to_app;
    if ($prefix eq '') {    # BUZZBINGO_PREFIX=/ : app at the root
        mount '/' => $static;
    }
    else {
        mount $prefix => $static;
        mount '/' => sub { [ 302, [ Location => "$prefix/", 'Content-Type' => 'text/plain' ], ["Bzzz? Try $prefix/\n"] ] };
    }
};
