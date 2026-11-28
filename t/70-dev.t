use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp ();
use FindBin ();
use HTTP::Request::Common qw(GET POST);
use Plack::Test;
use Plack::Util;

use BuzzBingo::Util;

# bin/dev.psgi: mounts, redirects, static files, banner (R-STACK-1b, D-25).

my $tmp = File::Temp->newdir;
$ENV{BUZZBINGO_DATA_DIR} = "$tmp";
my $json = BuzzBingo::Util::json();

sub load_dev {
    my $log = '';
    open(my $olderr, '>&', \*STDERR) or die;
    close STDERR; open(STDERR, '>', \$log) or die;
    my $app = eval { Plack::Util::load_psgi("$FindBin::RealBin/../bin/dev.psgi") };
    my $e   = $@;
    close STDERR; open(STDERR, '>&', $olderr) or die;
    die "loading dev.psgi failed: $e\n(captured STDERR: $log)" if $e;
    return ($app, $log);
}

subtest 'default prefix' => sub {
    local $ENV{BUZZBINGO_PREFIX};
    delete $ENV{BUZZBINGO_PREFIX};
    my ($app, $log) = load_dev();
    like($log, qr/UNAUTHENTICATED/, 'loud banner on STDERR');
    unlike($log, qr/Wide character/, 'no encoding warning');
    my $t = Plack::Test->create($app);

    my $res = $t->request(GET '/');
    is($res->code, 302, '/ redirects');
    is($res->header('Location'), '/buzzbingo/', '... to the prefix');
    $res = $t->request(GET '/buzzbingo');
    is($res->code, 301, 'prefix without slash redirects');
    is($res->header('Location'), '/buzzbingo/', '... to prefix/');
    $res = $t->request(GET '/buzzbingo/admin');
    is($res->header('Location'), '/buzzbingo/admin/', 'directory without slash redirects');

    $res = $t->request(POST '/buzzbingo/admin/api.cgi?action=create', 'X-Requested-With' => 'buzzbingo',
                       'Content-Type' => 'application/json', Content => $json->encode({ targets => "a\nb" }));
    is($res->code, 200, 'admin API mounted (no auth in dev)');
    my $id = $json->decode($res->content)->{id};
    like($json->decode($res->content)->{url}, qr{^http://localhost/buzzbingo/\?s=$id\z}, 'session URL');
    $res = $t->request(GET "/buzzbingo/api.cgi?action=session&s=$id");
    is($res->code, 200, 'player API mounted');

    $res = $t->request(GET '/buzzbingo/../lib/BuzzBingo/DB.pm');
    is($res->code, 403, 'no path traversal out of www/');
    $res = $t->request(GET '/buzzbingo/../bin');
    is($res->code, 403, 'no directory probing outside www/');
    $res = $t->request(GET '/buzzbingo/nonexistent.html');
    is($res->code, 404, 'missing static file -> 404');

    SKIP: {
        skip 'www/index.html not written yet (plan §6)', 2 unless -f "$FindBin::RealBin/../www/index.html";
        $res = $t->request(GET '/buzzbingo/');
        is($res->code, 200, 'index.html for prefix/');
        like($res->header('Content-Type'), qr{text/html}, 'as HTML');
    }
};

subtest 'custom and root prefix' => sub {
    local $ENV{BUZZBINGO_PREFIX} = 'games/bb/';
    my ($app) = load_dev();
    my $t = Plack::Test->create($app);
    is($t->request(GET '/')->header('Location'), '/games/bb/', 'normalized custom prefix');
    is($t->request(GET '/games/bb/api.cgi?action=session&s=nosuch')->code, 404, 'API under custom prefix');

    local $ENV{BUZZBINGO_PREFIX} = '/';
    ($app) = load_dev();
    $t = Plack::Test->create($app);
    is($t->request(GET '/api.cgi?action=session&s=nosuch')->code, 404, 'API at the root');
    isnt($t->request(GET '/')->code, 302, 'no redirect loop at the root');
};

done_testing;
