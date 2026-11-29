use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp ();
use HTTP::Request::Common qw(GET POST);
use Plack::Test;
use URI;
use URI::Escape ();

use BuzzBingo;
use BuzzBingo::App;
use BuzzBingo::DB;
use BuzzBingo::Util;

binmode(Test::More->builder->$_, ':encoding(UTF-8)') for qw(output failure_output todo_output);

my $tmp = File::Temp->newdir;
$ENV{BUZZBINGO_DATA_DIR} = "$tmp";
$ENV{BUZZBINGO_DEBOUNCE_S} = 5;

# Fake clock (D-24): tests move $T explicitly, never sleep.
our $T = 1_800_000_000;
{ no warnings 'redefine'; *BuzzBingo::Util::now = sub { BuzzBingo::Util::ms($T) }; }

my $json = BuzzBingo::Util::json();
my $test = Plack::Test->create(BuzzBingo::App->to_app);

sub api_get {
    my %q   = @_;
    my $uri = URI->new('/api.cgi');
    $uri->query_form(map { $_ => $q{$_} } sort keys %q);    # URI encodes wide chars as UTF-8
    return _res($test->request(GET $uri));
}

sub api_post {
    my ($action, $body, %opt) = @_;
    my $content = exists $opt{raw} ? $opt{raw} : $json->encode($body);
    return _res($test->request(POST "/api.cgi?action=$action",
                               'Content-Type' => 'application/json', Content => $content));
}

sub _res {
    my $res  = shift;
    my $data = eval { $json->decode($res->content) };
    return ($res->code, $data, $res);
}

sub make_session {
    my ($id, $targets, %o) = @_;
    BuzzBingo::DB::dbh()->do(
        'INSERT INTO sessions (id, title, size, targets, sound, center_free, created) VALUES (?,?,?,?,?,?,?)', undef,
        $id, $o{title} // 'Test Bingo', $o{size} // 3, BuzzBingo::DB::to_json($targets), $o{sound} ? 1 : 0,
        $o{center_free} ? 1 : 0, $T);
}

sub login {
    my ($s, $name) = @_;
    my ($code, $data) = api_post(login => { s => $s, name => $name });
    is($code, 200, "login $name") or diag explain $data;
    return $data;
}

sub cell {
    my ($s, $name, $index, $called) = @_;
    return api_post(cell => { s => $s, name => $name, index => $index,
                              called => $called ? JSON::PP::true : JSON::PP::false });
}

sub poll {
    my ($s, $name, $since) = @_;
    my ($code, $data) = api_get(action => 'poll', s => $s, name => $name, since => $since);
    is($code, 200, "poll as $name") or diag explain $data;
    return $data;
}

sub events_of { my $p = shift; return [ map { "$_->{type}:$_->{user}" . (defined $_->{text} ? ":$_->{text}" : '') } @{ $p->{events} } ] }

my @NINE = map { "word$_" } 1 .. 9;
make_session('full9', \@NINE);
make_session('five5', [qw(alpha beta gamma delta epsilon)], title => 'Fünf 🐮', sound => 1);

##----------------------------------------------------------------------
subtest 'dispatch and errors' => sub {
    my ($code, $data) = api_get(action => 'nope');
    is($code, 400, 'unknown action');
    like($data->{error}, qr/Unknown action/, 'error message');
    ($code) = api_get();
    is($code, 400, 'missing action');
    ($code) = api_get(action => 'login', s => 'full9', name => 'x');
    is($code, 405, 'GET on a POST action');
    ($code) = api_post(session => { s => 'full9' });
    is($code, 405, 'POST on a GET action');
    ($code, $data) = api_post(login => undef, raw => '{"s": "full9", "name": ');
    is($code, 400, 'malformed JSON');
    ($code) = api_post(login => undef, raw => '["full9"]');
    is($code, 400, 'non-object JSON');
    ($code) = api_post(login => undef, raw => $json->encode({ s => 'full9', name => 'x' x (70 * 1024) }));
    is($code, 413, 'oversized body');
    ($code) = api_get(action => 'session', s => "../🐮");
    is($code, 404, 'garbage session id');
    my $res = $test->request(GET "/api.cgi?action=session&s=%FF%FE");
    is($res->code, 400, 'invalid UTF-8 in query');
    is($res->header('Content-Type'), 'application/json; charset=utf-8', 'JSON content type on errors');
    is($res->header('X-BuzzBingo-Version'), $BuzzBingo::VERSION, 'version header on errors (R-VER-3)');
    $res = $test->request(POST '/api.cgi?action=login', 'Content-Type' => 'application/json',
                          Content => 'x' x (70 * 1024));
    is($res->code, 413, 'oversized body (raw)');
    is($res->header('X-BuzzBingo-Version'), $BuzzBingo::VERSION, 'version header on 413');

    {   # internal errors -> generic 500, details to STDERR only
        no warnings 'redefine';
        local *BuzzBingo::Board::complete_lines = sub { die "secret detail\n" };
        open(my $olderr, '>&', \*STDERR) or die;
        my $log = '';
        close STDERR; open(STDERR, '>', \$log) or die;
        login('full9', 'Crash');    # (login does not call complete_lines)
        my ($c, $d, $r) = cell('full9', 'Crash', 0, 1);
        close STDERR; open(STDERR, '>&', $olderr) or die;
        is($c, 500, 'internal error -> 500');
        is($r->header('X-BuzzBingo-Version'), $BuzzBingo::VERSION, 'version header on 500 (R-VER-3)');
        unlike($d->{error}, qr/secret/, 'no details leak to the client');
        like($log, qr/secret detail/, 'details logged to STDERR');
    }
};

##----------------------------------------------------------------------
subtest 'session' => sub {
    my ($code, $data, $res) = api_get(action => 'session', s => 'five5');
    is($code, 200, 'ok');
    is_deeply($data, { title => 'Fünf 🐮', size => 3, sound => JSON::PP::true, poll_ms => 2000,
                       version => $BuzzBingo::VERSION }, 'payload (R-VER-4)');
    is($res->header('X-BuzzBingo-Version'), $BuzzBingo::VERSION, 'version header (R-VER-3)');
    ($code, $data) = api_get(action => 'session', s => 'nosuch');
    is($code, 404, 'unknown session');
    like($data->{error}, qr/No such session/, 'R-SESS-2 message');
};

##----------------------------------------------------------------------
subtest 'login' => sub {
    $T += 10;
    my $since = $T - 0.001;
    my $alice = login('five5', '  Alice  ');
    is($alice->{name}, 'Alice', 'normalized display name');
    is($alice->{now}, $T - 0.001, 'now = server time - 1 ms (D-35)');
    is($alice->{board}{size}, 3, 'size');
    my @cells = @{ $alice->{board}{cells} };
    is(scalar @cells, 9, '9 cells');
    is(scalar(grep { $_->{free} } @cells), 4, '4 FREE cells');
    ok(!grep({ $_->{free} xor $_->{called} } @cells), 'exactly the FREE cells are called');

    $T += 1;
    my $again = login('five5', 'ALICE');
    is($again->{name}, 'Alice', 'first spelling kept');
    is_deeply($again->{board}, $alice->{board}, 'same board restored (case-insensitive)');

    my $p = poll('five5', 'alice', $since);
    is_deeply(events_of($p), ['join:Alice'], 'exactly one JOIN event');

    for my $bad ('', '   ', 'x' x 41) {
        my ($code) = api_post(login => { s => 'five5', name => $bad });
        is($code, 400, "invalid name '" . substr($bad, 0, 5) . "' -> 400");
    }
    my ($code) = api_post(login => { s => 'five5', name => [] });
    is($code, 400, 'non-string name -> 400');
    ($code) = api_post(login => { s => 'nosuch', name => 'Bob' });
    is($code, 404, 'unknown session -> 404');

    my $j = login('five5', 'Jürgen 🐄');
    is($j->{name}, 'Jürgen 🐄', 'unicode name');
    my $pj = poll('five5', 'jürgen 🐄', $T - 1);    # GET with UTF-8 query
    is_deeply($pj->{cells}, $j->{board}{cells}, 'poll with unicode name');
};

##----------------------------------------------------------------------
# Index helpers on a full 9-target board (no FREE cells): positions by text.
sub pos_of { my ($cells) = @_; my %p; $p{ $cells->[$_]{text} } = $_ for 0 .. $#$cells; return \%p }

subtest 'cell toggling and validation' => sub {
    $T += 10;
    my $b = login('full9', 'Bob');
    ok(!grep({ $_->{free} } @{ $b->{board}{cells} }), 'no FREE cells with 9 targets');

    my ($code, $data) = cell('full9', 'Bob', 4, 1);
    is($code, 200, 'call cell 4');
    ok($data->{cells}[4]{called}, 'cell 4 called');
    is($data->{bingo_lines}, 0, 'no lines yet');
    ($code, $data) = cell('full9', 'Bob', 4, 1);
    is($code, 200, 'idempotent repeat ok');
    ($code, $data) = cell('full9', 'Bob', 4, 0);
    ok(!$data->{cells}[4]{called}, 'cell 4 un-called');
    ($code, $data) = cell('full9', 'Bob', 4, 0);
    is($code, 200, 'idempotent un-call ok');

    ($code) = cell('full9', 'Bob', 9, 1);
    is($code, 400, 'index out of range');
    ($code) = api_post(cell => { s => 'full9', name => 'Bob', index => -1, called => JSON::PP::true });
    is($code, 400, 'negative index');
    ($code) = api_post(cell => { s => 'full9', name => 'Bob', index => 'x', called => JSON::PP::true });
    is($code, 400, 'non-numeric index');
    ($code) = api_post(cell => { s => 'full9', name => 'Bob', index => 1, called => 'yes' });
    is($code, 400, 'bogus called flag');
    ($code) = api_post(cell => { s => 'full9', name => 'Bob', index => 1, called => 1 });
    is($code, 200, 'called => 1 accepted');
    ($code) = api_post(cell => { s => 'full9', name => 'Bob', index => 1, called => 0 });
    is($code, 200, 'called => 0 accepted');

    my $a = login('five5', 'Alice');
    my ($free) = grep { $a->{board}{cells}[$_]{free} } 0 .. 8;
    ($code, $data) = cell('five5', 'Alice', $free, 0);
    is($code, 400, 'FREE cell -> 400');

    ($code) = cell('full9', 'Nobody', 0, 1);
    is($code, 404, 'unknown player -> 404');
    ($code) = cell('nosuch', 'Bob', 0, 1);
    is($code, 404, 'unknown session -> 404');
};

##----------------------------------------------------------------------
subtest 'BINGO events' => sub {
    $T += 100;
    my $since = $T;
    my $c = login('full9', 'Carol');

    $T += 1;
    my ($code, $data) = cell('full9', 'Carol', 0, 1);
    ($code, $data) = cell('full9', 'Carol', 1, 1);
    ($code, $data) = cell('full9', 'Carol', 2, 1);
    is($data->{bingo_lines}, 1, 'row 0 complete');
    $T += 0.001;    # the cursor is 1 ms behind (D-35)
    my $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^bingo/ } @{ events_of($p) } ], ['bingo:Carol'], 'one BINGO');
    my ($carol) = grep { $_->{name} eq 'Carol' } @{ $p->{players} };
    ok($carol->{bingo}, 'Carol has bingo in player list');

    $T += 1; $since = $T - 0.0005;
    cell('full9', 'Carol', 2, 0);
    $T += 0.001;    # the cursor is 1 ms behind (D-35)
    $p = poll('full9', 'Bob', $since);
    ($carol) = grep { $_->{name} eq 'Carol' } @{ $p->{players} };
    ok(!$carol->{bingo}, 'player list reflects current state after un-call (R-BINGO-3)');
    is_deeply([ grep { /^bingo/ } @{ events_of($p) } ], [], 'un-call does not emit or retract');

    $T += 1; $since = $T - 0.0005;
    ($code, $data) = cell('full9', 'Carol', 2, 1);
    is($data->{bingo_lines}, 1, 'row 0 complete again');
    $T += 0.001;    # the cursor is 1 ms behind (D-35)
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^bingo/ } @{ events_of($p) } ], ['bingo:Carol'], 're-call -> another BINGO');

    $T += 1; $since = $T - 0.0005;
    cell('full9', 'Carol', 3, 1);
    ($code, $data) = cell('full9', 'Carol', 6, 1);
    is($data->{bingo_lines}, 2, 'column 0 complete too');
    $T += 0.001;    # the cursor is 1 ms behind (D-35)
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^bingo/ } @{ events_of($p) } ], ['bingo:Carol'], 'second line -> another BINGO');
};

##----------------------------------------------------------------------
subtest 'CALL debounce (R-NOTIF-4)' => sub {
    $T += 100;
    my $d = login('full9', 'Dave');
    my $text = sub { $d->{board}{cells}[ $_[0] ]{text} };
    my $since = $T;

    # call cell 0 at T0: visible at T0+5
    my $t0 = $T;
    cell('full9', 'Dave', 0, 1);
    $T = $t0 + 4.999;
    my $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [], 'not visible before visible_at');
    $since = $p->{now};
    $T = $t0 + 5;
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [], 'not yet at visible_at (cursor is 1 ms behind)');
    $since = $p->{now};
    $T = $t0 + 5.001;
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [ 'call:Dave:' . $text->(0) ], 'visible 1 ms after visible_at');
    is($p->{events}[0]{t}, $t0 + 5, 't = visible_at');
    $since = $p->{now};
    $T += 10;
    $p = poll('full9', 'Bob', $since);
    is_deeply(events_of($p), [], 'not returned twice');
    $since = $p->{now};

    # call + un-call inside the window: never visible
    my $t1 = $T;
    cell('full9', 'Dave', 1, 1);
    $T = $t1 + 2;
    cell('full9', 'Dave', 1, 0);
    $T = $t1 + 20;
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [], 'cancelled CALL never visible');
    $since = $p->{now};

    # call, then un-call after the window: stays visible
    my $t2 = $T;
    cell('full9', 'Dave', 2, 1);
    $T = $t2 + 5.001;
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [ 'call:Dave:' . $text->(2) ], 'CALL visible');
    $T = $t2 + 6;
    cell('full9', 'Dave', 2, 0);
    $p = poll('full9', 'Bob', $t2);    # re-read from before: still there
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [ 'call:Dave:' . $text->(2) ],
              'un-call after the window does not cancel');

    # call, un-call, re-call inside the window: only the second CALL survives
    $since = $T;
    my $t3 = $T;
    cell('full9', 'Dave', 3, 1);
    $T = $t3 + 1; cell('full9', 'Dave', 3, 0);
    $T = $t3 + 2; cell('full9', 'Dave', 3, 1);
    $T = $t3 + 10;
    $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ], [ 'call:Dave:' . $text->(3) ], 'one CALL after flip-flop');
    is($p->{events}[0]{t}, $t3 + 7, 'from the second call');
};

##----------------------------------------------------------------------
subtest 'poll payload and cursor' => sub {
    $T += 100;
    my $e = login('five5', 'Eve');
    $T += 0.001;
    my $p = poll('five5', 'Eve', $e->{now});    # login cursor = first since
    is($p->{now}, $T - 0.001, 'now = cursor (D-35)');
    is_deeply($p->{cells}, $e->{board}{cells}, 'own cells');
    is_deeply([ map { $_->{name} } @{ $p->{players} } ], [ 'Alice', 'Jürgen 🐄', 'Eve' ], 'players in join order');
    is_deeply(events_of($p), ['join:Eve'], 'own JOIN returned (client filters)');
    my $p2 = poll('five5', 'Eve', $p->{now});
    is_deeply(events_of($p2), [], 'cursor: nothing new');

    my ($code) = api_get(action => 'poll', s => 'five5', name => 'Eve');
    is($code, 400, 'missing since');
    ($code) = api_get(action => 'poll', s => 'five5', name => 'Eve', since => 'yesterday');
    is($code, 400, 'non-numeric since');
    ($code) = api_get(action => 'poll', s => 'five5', name => 'Nobody', since => 0);
    is($code, 404, 'unknown player');
    ($code) = api_get(action => 'poll', s => 'nosuch', name => 'Eve', since => 0);
    is($code, 404, 'unknown session');

    # JSON round trip of the cursor (D-30) with a non-integer clock
    $T += 0.123;
    $p = poll('five5', 'Eve', 0);
    my $res = $test->request(GET "/api.cgi?action=poll&s=five5&name=Eve&since=$p->{now}");
    is($res->code, 200, 'cursor as printed by JSON is accepted');
};

##----------------------------------------------------------------------
subtest 'write in the same millisecond as a poll (D-35)' => sub {
    $T += 100;
    my $a = login('five5', 'Alice');
    $T += 0.001;
    my $p = poll('five5', 'Alice', $a->{now});
    my $since = $p->{now};
    login('five5', 'Frank');                   # same $T as the poll, serialized after it
    $p = poll('five5', 'Alice', $since);       # still the same millisecond
    is_deeply(events_of($p), [], 'not yet visible within the same millisecond');
    $since = $p->{now};
    $T += 0.001;
    $p = poll('five5', 'Alice', $since);
    is_deeply(events_of($p), ['join:Frank'], 'delivered by the next poll');
    $since = $p->{now};
    $T += 0.001;
    $p = poll('five5', 'Alice', $since);
    is_deeply(events_of($p), [], 'exactly once');
};

subtest 'un-call only cancels the own pending CALL' => sub {
    $T += 100;
    my $since = $T;
    my $g = login('full9', 'Gina');
    my $h = login('full9', 'Hank');
    # same cell index for both; Hank un-calls his within the window
    cell('full9', 'Gina', 0, 1);
    cell('full9', 'Hank', 0, 1);
    $T += 1;
    cell('full9', 'Hank', 0, 0);
    $T += 10;
    my $p = poll('full9', 'Bob', $since);
    is_deeply([ grep { /^call/ } @{ events_of($p) } ],
              [ 'call:Gina:' . $g->{board}{cells}[0]{text} ], 'Gina\'s CALL survives Hank\'s un-call');
};

subtest 'sessions are isolated' => sub {
    $T += 100;
    my $since = $T;
    my $a = login('five5', 'Alice');
    login('full9', 'Ivy');
    my $b = login('full9', 'Bob');
    my ($i) = grep { !$b->{board}{cells}[$_]{called} } 0 .. 8;
    cell('full9', 'Bob', $i, 1);
    $T += 10;
    my $p = poll('five5', 'Alice', $since);
    is_deeply(events_of($p), [], 'no events from another session');
    ok(!grep({ $_->{name} eq 'Ivy' } @{ $p->{players} }), 'no players from another session');
    my ($code) = api_get(action => 'poll', s => 'five5', name => 'Ivy', since => 0);
    is($code, 404, 'player of another session is unknown here');
};

subtest 'poll with an invalid name' => sub {
    my ($code) = api_get(action => 'poll', s => 'five5', name => '   ', since => 0);
    is($code, 400, 'blank name -> 400');
    ($code) = api_get(action => 'poll', s => 'five5', since => 0);
    is($code, 400, 'missing name -> 400');
};

##----------------------------------------------------------------------
subtest 'center FREE on a 5x5 session (R-CFREE-2)' => sub {
    make_session('cf5', [ map { "t$_" } 1 .. 30 ], size => 5, center_free => 1);
    my $d = login('cf5', 'Zed');
    is($d->{board}{size}, 5, 'size 5');
    is(scalar @{ $d->{board}{cells} }, 25, '25 cells');
    ok($d->{board}{cells}[12]{free} && $d->{board}{cells}[12]{called}, 'center is FREE and called');
    is(scalar(grep { $_->{free} } @{ $d->{board}{cells} }), 1, 'only the center is FREE');
    my ($code, $data) = api_get(action => 'session', s => 'cf5');
    is($data->{size}, 5, 'session size');
};

##----------------------------------------------------------------------
subtest 'newboard (R-NEWB-3/4)' => sub {
    $T += 100;
    make_session('nb30', [ map { "w$_" } 1 .. 30 ]);
    my $d = login('nb30', 'Nora');
    login('nb30', 'Otto');
    my $since = $T;
    my ($code, $res) = cell('nb30', 'Nora', 0, 1);    # pending CALL (visible in 5 s)
    is($code, 200, 'marked a cell');
    my $old_text = $d->{board}{cells}[0]{text};
    my $n_events = sub { (BuzzBingo::DB::dbh()->selectrow_array(
        'SELECT COUNT(*) FROM events WHERE session_id = ?', undef, $_[0]))[0] };
    my $before = $n_events->('nb30');
    $T += 1;    # newboard strictly after $since, so a stray event would be polled

    my $boards = 0;
    my $nb;
    for (1 .. 5) {    # a new random 9-of-30 board differs from the old one (retry: chance)
        ($code, $nb) = api_post(newboard => { s => 'nb30', name => 'NORA' });    # name is case-insensitive
        is($code, 200, 'newboard ok') or diag explain $nb;
        my @old = map { $_->{text} } @{ $d->{board}{cells} };
        my @new = map { $_->{text} } @{ $nb->{board}{cells} };
        $boards++, last if "@old" ne "@new";
    }
    ok($boards, 'board changed');
    is($n_events->('nb30'), $before, 'newboard adds no events (R-NEWB-4)');
    is($nb->{board}{size}, 3, 'size');
    is(scalar @{ $nb->{board}{cells} }, 9, '9 cells');
    ok(!grep({ $_->{called} } @{ $nb->{board}{cells} }), 'all marks reset');
    is($nb->{bingo_lines}, 0, 'bingo_lines');

    my $again = login('nb30', 'nora');
    is($again->{name}, 'Nora', 'name kept');
    is_deeply($again->{board}{cells}, $nb->{board}{cells}, 'new board stored');

    $T += 6;    # the old CALL is not cancelled (D-45)
    my $p = poll('nb30', 'Otto', $since);
    is_deeply(events_of($p), [ "call:Nora:$old_text" ], 'pending CALL of the old board still shows; no other events');

    # all-FREE board: a complete line from the start, still no BINGO event (D-07)
    make_session('nbfree', []);
    login('nbfree', 'Pia');
    $since = $T;
    $T += 1;
    $before = $n_events->('nbfree');
    ($code, $nb) = api_post(newboard => { s => 'nbfree', name => 'Pia' });
    is($n_events->('nbfree'), $before, 'no events stored');
    is($code, 200, 'newboard on an all-FREE session');
    is($nb->{bingo_lines}, 8, 'all 8 lines complete');
    $T += 1;
    $p = poll('nbfree', 'Pia', $since);
    is_deeply(events_of($p), [], 'no JOIN/BINGO events');

    # center FREE is respected
    make_session('nbcf', [ map { "c$_" } 1 .. 30 ], size => 5, center_free => 1);
    login('nbcf', 'Quinn');
    (undef, $nb) = api_post(newboard => { s => 'nbcf', name => 'Quinn' });
    ok($nb->{board}{cells}[12]{free}, 'center FREE on the new board');
    is(scalar(grep { $_->{free} } @{ $nb->{board}{cells} }), 1, 'only the center');

    ($code, $res) = api_post(newboard => { s => 'nb30', name => 'Nobody' });
    is($code, 404, 'unknown player');
    ($code) = api_post(newboard => { s => 'nosuch', name => 'Nora' });
    is($code, 404, 'unknown session');
    ($code) = api_post(newboard => { s => 'nb30', name => '   ' });
    is($code, 400, 'bad name');
    ($code) = api_get(action => 'newboard', s => 'nb30', name => 'Nora');
    is($code, 405, 'GET');
};

BuzzBingo::DB::disconnect();
done_testing;
