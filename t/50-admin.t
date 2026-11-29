use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp ();
use HTTP::Request::Common qw(GET POST);
use Plack::Builder;
use Plack::Test;

use BuzzBingo;
use BuzzBingo::Admin;
use BuzzBingo::Options;
use BuzzBingo::App;
use BuzzBingo::DB;
use BuzzBingo::Util;

binmode(Test::More->builder->$_, ':encoding(UTF-8)') for qw(output failure_output todo_output);

my $tmp = File::Temp->newdir;
$ENV{BUZZBINGO_DATA_DIR} = "$tmp";
delete $ENV{BUZZBINGO_BASE_URL};

our $T = 1_800_000_000;
{ no warnings 'redefine'; *BuzzBingo::Util::now = sub { BuzzBingo::Util::ms($T) }; }

my $json = BuzzBingo::Util::json();

# Mounted like production / plackup: <prefix>/admin/api.cgi and <prefix>/api.cgi
my $app = builder {
    mount '/buzzbingo/admin/api.cgi' => BuzzBingo::Admin->to_app;
    mount '/buzzbingo/api.cgi'       => BuzzBingo::App->to_app;
};
my $test = Plack::Test->create($app);
my $ADMIN = 'https://bingo.example.org/buzzbingo/admin/api.cgi';
my $PLAY  = 'https://bingo.example.org/buzzbingo/api.cgi';

sub _res {
    my $res = shift;
    return ($res->code, scalar eval { $json->decode($res->content) }, $res);
}

sub admin_post {
    my ($action, $body, %opt) = @_;
    my @csrf = exists $opt{csrf} ? (defined $opt{csrf} ? ('X-Requested-With' => $opt{csrf}) : ())
                                 : ('X-Requested-With' => 'buzzbingo');
    return _res($test->request(POST "$ADMIN?action=$action", @csrf,
                               'Content-Type' => 'application/json', Content => $json->encode($body)));
}

sub admin_get { my $action = shift; return _res($test->request(GET "$ADMIN?action=$action")) }

sub create {
    my ($code, $data) = admin_post(create => {@_});
    is($code, 200, 'create') or diag explain $data;
    return $data;
}

##----------------------------------------------------------------------
subtest 'info (R-VER-4, R-SIZE-2)' => sub {
    my ($code, $data, $res) = admin_get('info');
    is($code, 200, 'ok');
    is_deeply($data, { version => $BuzzBingo::VERSION, board_sizes => [ 3, 4, 5 ], size => 3 }, 'payload');
    is($res->header('X-BuzzBingo-Version'), $BuzzBingo::VERSION, 'version header');
    local $ENV{BUZZBINGO_BOARD_SIZES} = ' 5, 3 ,x';
    (undef, $data) = admin_get('info');
    is_deeply($data->{board_sizes}, [ 5, 3 ], 'sizes from config, invalid entries dropped');
    ($code, undef, $res) = admin_post(info => {});
    is($code, 405, 'POST on info');
    is($res->header('X-BuzzBingo-Version'), $BuzzBingo::VERSION, 'version header on errors');
};

##----------------------------------------------------------------------
subtest 'create' => sub {
    my $d = create(title => '  Weekly   Sync ', targets => "Synergy\n\n  leverage \r\nSYNERGY\n🐮 moo\n",
                   size => 3, sound => JSON::PP::true);
    like($d->{id}, qr/\A[a-z0-9]{12}\z/, 'token id');
    is($d->{url}, "https://bingo.example.org/buzzbingo/?s=$d->{id}", 'URL derived from the request');

    my $row = BuzzBingo::DB::dbh()->selectrow_hashref('SELECT * FROM sessions WHERE id = ?', undef, $d->{id});
    is($row->{title}, 'Weekly Sync', 'title normalized');
    is_deeply(BuzzBingo::DB::from_json($row->{targets}), [ 'Synergy', 'leverage', '🐮 moo' ], 'targets normalized');
    is($row->{size}, 3, 'size');
    is($row->{sound}, 1, 'sound on');
    is($row->{created}, $T, 'created = now');

    my $e = create(targets => '');
    my $row2 = BuzzBingo::DB::dbh()->selectrow_hashref('SELECT * FROM sessions WHERE id = ?', undef, $e->{id});
    is($row2->{title}, 'BuzzBingo', 'default title');
    is($row2->{size}, 3, 'default size');
    is($row2->{sound}, 0, 'sound off by default');
    is($row2->{targets}, '[]', 'zero targets allowed');
    isnt($e->{id}, $d->{id}, 'distinct ids');

    my ($code, $s) = _res($test->request(GET "$PLAY?action=session&s=$d->{id}"));
    is($code, 200, 'player API sees the new session');
    is($s->{title}, 'Weekly Sync', 'title via player API');

    {
        local $ENV{BUZZBINGO_BASE_URL} = 'https://proxy.example.org/fun/';
        my $f = create(targets => 'x');
        is($f->{url}, "https://proxy.example.org/fun/?s=$f->{id}", 'BUZZBINGO_BASE_URL override');
    }
};

subtest 'create: validation' => sub {
    my ($code, $data) = admin_post(create => { targets => 'x', size => 6 });
    is($code, 400, 'unsupported size');
    like($data->{error}, qr/size/, 'message');
    {
        local $ENV{BUZZBINGO_BOARD_SIZES} = ' 3 , 4';
        ($code) = admin_post(create => { targets => 'x', size => 4 });
        is($code, 200, 'size 4 when configured');
        ($code) = admin_post(create => { targets => 'x', size => 3 });
        is($code, 200, 'size 3 despite surrounding whitespace');
    }
    {
        local $ENV{BUZZBINGO_BOARD_SIZES} = 'three';
        open(my $olderr, '>&', \*STDERR) or die;
        my $log = '';
        close STDERR; open(STDERR, '>', \$log) or die;
        ($code) = admin_post(create => { targets => 'x' });
        close STDERR; open(STDERR, '>&', $olderr) or die;
        is($code, 500, 'broken board_sizes config -> 500');
        like($log, qr/board_sizes/, 'config error logged');
    }
    ($code) = admin_post(create => { targets => 'x', size => 'big' });
    is($code, 400, 'non-numeric size');
    ($code) = admin_post(create => { targets => ('y' x 101) });
    is($code, 400, 'target too long');
    ($code) = admin_post(create => { targets => join("\n", 1 .. 201) });
    is($code, 400, 'too many targets');
    ($code) = admin_post(create => { targets => [ 'a', 'b' ] });
    is($code, 400, 'targets must be text');
    ($code) = admin_post(create => { targets => 'x', title => 'z' x 101 });
    is($code, 400, 'title too long');
    ($code) = admin_post(create => { targets => 'x', sound => 'loud' });
    is($code, 400, 'bogus sound flag');
};

subtest 'create: sizes and center FREE (R-SIZE-1, R-CFREE-1)' => sub {
    for my $n (3, 4, 5) {
        my ($code, $data) = admin_post(create => { targets => 'x', size => $n });
        is($code, 200, "size $n");
    }
    my ($code, $data) = admin_post(create => { targets => 'x', size => 4, center_free => JSON::PP::true });
    is($code, 400, 'center FREE with an even size');
    like($data->{error}, qr/odd board size/, 'message');
    ($code) = admin_post(create => { targets => 'x', size => 4, center_free => JSON::PP::false });
    is($code, 200, 'center_free false with an even size is fine');
    ($code) = admin_post(create => { targets => 'x', size => 3, center_free => 'yes' });
    is($code, 400, 'center_free must be a boolean');
    my $d = create(targets => 'x', size => 5, center_free => JSON::PP::true);
    my ($cf) = BuzzBingo::DB::dbh()->selectrow_array('SELECT center_free FROM sessions WHERE id = ?', undef, $d->{id});
    is($cf, 1, 'stored');
    my (undef, $list) = admin_get('list');
    my ($item) = grep { $_->{id} eq $d->{id} } @$list;
    ok(JSON::PP::is_bool($item->{center_free}) && $item->{center_free}, 'list: center_free true');
    is($item->{size}, 5, 'list: size');
    $d = create(targets => 'x', size => 3);
    ($cf) = BuzzBingo::DB::dbh()->selectrow_array('SELECT center_free FROM sessions WHERE id = ?', undef, $d->{id});
    is($cf, 0, 'default off');
    my $opts = BuzzBingo::Options::normalize({ targets => "b\na\nB" });
    is_deeply($opts, { title => 'BuzzBingo', size => 3, targets => [qw(b a)], sound => 0, center_free => 0 },
              'Options::normalize defaults');
};

subtest 'CSRF guard (R-API-1)' => sub {
    my ($code, $data) = admin_post(create => { targets => 'x' }, csrf => undef);
    is($code, 403, 'missing header -> 403');
    ($code) = admin_post(create => { targets => 'x' }, csrf => 'evil');
    is($code, 403, 'wrong value -> 403');
    ($code) = admin_post(delete => { id => 'whatever' }, csrf => undef);
    is($code, 403, 'delete needs it too');
    ($code) = admin_get('list');
    is($code, 200, 'GET list needs no header');
    ($code) = admin_get('create');
    is($code, 405, 'GET on a POST action -> 405 (before the CSRF guard)');
    ($code) = admin_get('nope');
    is($code, 400, 'unknown action -> 400');
    ($code) = _res($test->request(GET $ADMIN));
    is($code, 400, 'missing action -> 400');
};

subtest 'list' => sub {
    BuzzBingo::DB::dbh()->do('DELETE FROM sessions');
    $T += 10; my $old = create(title => 'Old', targets => 'a');
    $T += 10; my $mid = create(title => 'Mid', targets => 'a');
    $T += 10; my $new = create(title => 'New', targets => 'a');
    for my $name (qw(Ann Ben)) {
        my ($code) = _res($test->request(POST "$PLAY?action=login", 'Content-Type' => 'application/json',
                                         Content => $json->encode({ s => $mid->{id}, name => $name })));
        is($code, 200, "login $name");
    }
    my ($code, $list) = admin_get('list');
    is($code, 200, 'ok');
    is(ref $list, 'ARRAY', 'bare array (spec §8.2)');
    is_deeply([ map { $_->{title} } @$list ], [qw(New Mid Old)], 'newest first');
    is_deeply([ map { $_->{players} } @$list ], [ 0, 2, 0 ], 'player counts');
    is($list->[1]{url}, "https://bingo.example.org/buzzbingo/?s=$mid->{id}", 'url');
    is($list->[0]{created}, $T, 'created');
    is($list->[0]{size}, 3, 'size');
    ok(JSON::PP::is_bool($list->[0]{sound}), 'sound is a boolean');
    ok(JSON::PP::is_bool($list->[0]{center_free}) && !$list->[0]{center_free}, 'center_free is a false boolean');
};

subtest 'delete' => sub {
    my $d = create(title => 'Doomed', targets => "a\nb");
    my $login = sub {
        _res($test->request(POST "$PLAY?action=login", 'Content-Type' => 'application/json',
                            Content => $json->encode({ s => $d->{id}, name => 'Zoe' })));
    };
    my ($code) = $login->();
    is($code, 200, 'player joined');
    my $dbh = BuzzBingo::DB::dbh();
    is(($dbh->selectrow_array('SELECT COUNT(*) FROM events WHERE session_id = ?', undef, $d->{id}))[0], 1, 'one event');

    my $data;
    ($code, $data) = admin_post(delete => { id => $d->{id} });
    is($code, 200, 'deleted');
    is_deeply($data, { ok => JSON::PP::true }, 'payload');
    is(($dbh->selectrow_array('SELECT COUNT(*) FROM players WHERE session_id = ?', undef, $d->{id}))[0], 0, 'players cascaded');
    is(($dbh->selectrow_array('SELECT COUNT(*) FROM events WHERE session_id = ?', undef, $d->{id}))[0], 0, 'events cascaded');

    ($code) = _res($test->request(GET "$PLAY?action=session&s=$d->{id}"));
    is($code, 404, 'player API: session gone');
    ($code) = $login->();
    is($code, 404, 'player API: login 404');

    ($code) = admin_post(delete => { id => $d->{id} });
    is($code, 404, 'second delete -> 404');
    ($code) = admin_post(delete => {});
    is($code, 404, 'missing id -> 404');
    ($code) = admin_post(delete => { id => [1] });
    is($code, 404, 'bogus id -> 404');
};

subtest 'base URL derivation' => sub {
    my $req = sub {
        my %env = (REQUEST_METHOD => 'GET', SERVER_NAME => 'h', SERVER_PORT => 443,
                   'psgi.url_scheme' => 'https', HTTP_HOST => 'h.example', PATH_INFO => '', @_);
        return Plack::Request->new(\%env);
    };
    is(BuzzBingo::Admin::base_url($req->(SCRIPT_NAME => '/buzzbingo/admin/api.cgi')),
       'https://h.example/buzzbingo', 'default prefix');
    is(BuzzBingo::Admin::base_url($req->(SCRIPT_NAME => '/games/bb/admin/api.cgi')),
       'https://h.example/games/bb', 'other prefix');
    is(BuzzBingo::Admin::base_url($req->(SCRIPT_NAME => '/admin/api.cgi')),
       'https://h.example', 'root prefix');
    is(BuzzBingo::Admin::base_url($req->(SCRIPT_NAME => '/admin/api.cgi', 'psgi.url_scheme' => 'http',
                                         HTTP_HOST => 'h.example:8080')),
       'http://h.example:8080', 'scheme and port kept');
    my $no_host = sub { my $r = $req->(@_); delete $r->env->{HTTP_HOST}; $r };
    is(BuzzBingo::Admin::base_url($no_host->(SCRIPT_NAME => '/buzzbingo/admin/api.cgi')),
       'https://h/buzzbingo', 'CGI without HTTP_HOST: SERVER_NAME, default port dropped');
    is(BuzzBingo::Admin::base_url($no_host->(SCRIPT_NAME => '/buzzbingo/admin/api.cgi', SERVER_PORT => 8443)),
       'https://h:8443/buzzbingo', 'CGI without HTTP_HOST: non-default port kept');
    is(BuzzBingo::Admin::base_url($req->(SCRIPT_NAME => '')),
       'https://h.example', 'root mount (SCRIPT_NAME empty)');
    local $ENV{BUZZBINGO_BASE_URL} = 'https://x.example/y///';
    is(BuzzBingo::Admin::base_url($req->(SCRIPT_NAME => '/whatever/admin/api.cgi')),
       'https://x.example/y', 'override, trailing slashes trimmed');
};

BuzzBingo::DB::disconnect();
done_testing;
