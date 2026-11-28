use strict;
use warnings;
use utf8;
use Test::More;

use BuzzBingo::Config;
use BuzzBingo::Util;

binmode(Test::More->builder->$_, ':encoding(UTF-8)') for qw(output failure_output todo_output);

# Run $code, expect a BuzzBingo::Error with the given status; returns the error.
sub user_error_ok {
    my ($code, $status, $name) = @_;
    my $ok  = eval { $code->(); 1 };
    my $err = $@;
    ok(!$ok && ref($err) && $err->isa('BuzzBingo::Error') && $err->status == $status, $name)
        or diag("got: " . ($ok ? 'no error' : "$err"));
    return $err;
}

subtest 'config' => sub {
    is(BuzzBingo::Config->get('size'), 3, 'default size');
    {
        local $ENV{BUZZBINGO_DEBOUNCE_S} = 1.5;
        is(BuzzBingo::Config->get('debounce_s'), 1.5, 'env override');
    }
    is(BuzzBingo::Config->get('debounce_s'), 5, 'override gone again');
    {
        local $ENV{BUZZBINGO_POLL_MS} = '';
        is(BuzzBingo::Config->get('poll_ms'), 2000, 'empty env var ignored');
    }
    ok(!eval { BuzzBingo::Config->get('no_such_key'); 1 }, 'unknown key dies');
    like(BuzzBingo::Config->db_path, qr{buzzbingo\.sqlite\z}, 'db_path');
    ok(-d BuzzBingo::Config->app_root . '/lib/BuzzBingo', 'app_root points at repo');
};

subtest 'normalize_ws' => sub {
    is(BuzzBingo::Util::normalize_ws("  synergy \t  leverage  "), 'synergy leverage', 'trim + collapse');
    is(BuzzBingo::Util::normalize_ws("a\x{00A0}\x{2003}b"), 'a b', 'unicode whitespace');
    is(BuzzBingo::Util::normalize_ws("a\x{0007}b"), 'a b', 'control chars');
    is(BuzzBingo::Util::normalize_ws(undef), '', 'undef');
    is(BuzzBingo::Util::normalize_ws('Käsekuchen 🐮'), 'Käsekuchen 🐮', 'non-ASCII kept');
    is(BuzzBingo::Util::normalize_ws("\x{FEFF}a\x{200B}b\x{202E}c\x{2066}"), 'abc', 'invisible chars dropped');
    is(BuzzBingo::Util::normalize_ws("\x{1F468}\x{200D}\x{1F469}"), "\x{1F468}\x{200D}\x{1F469}",
       'ZWJ emoji sequence kept');
    user_error_ok(sub { BuzzBingo::Util::normalize_ws([]) }, 400, 'arrayref rejected');
    user_error_ok(sub { BuzzBingo::Util::normalize_ws({}) }, 400, 'hashref rejected');
    user_error_ok(sub { BuzzBingo::Util::normalize_ws(JSON::PP::true) }, 400, 'JSON boolean rejected');
};

subtest 'normalize_targets' => sub {
    is_deeply(
        BuzzBingo::Util::normalize_targets("Synergy\n\n  leverage  \r\nSYNERGY\n paradigm   shift \n\n"),
        [ 'Synergy', 'leverage', 'paradigm shift' ],
        'trim, drop empty, case-insensitive dedup keeping first spelling',
    );
    is_deeply(BuzzBingo::Util::normalize_targets(''), [], 'empty text -> no targets');
    is_deeply(BuzzBingo::Util::normalize_targets(undef), [], 'undef -> no targets');
    is_deeply(BuzzBingo::Util::normalize_targets("Straße\nSTRASSE"), ['Straße'], 'fc-based dedup');

    my $long = 'x' x 101;
    user_error_ok(sub { BuzzBingo::Util::normalize_targets("ok\n$long") }, 400, 'too long target');
    is(scalar @{ BuzzBingo::Util::normalize_targets('x' x 100) }, 1, '100 chars ok');
    user_error_ok(sub { BuzzBingo::Util::normalize_targets(join "\n", 1 .. 201) }, 400, 'too many targets');
    is(scalar @{ BuzzBingo::Util::normalize_targets(join "\n", 1 .. 200) }, 200, '200 targets ok');
    is(scalar @{ BuzzBingo::Util::normalize_targets(join "\n", (1 .. 200), (1 .. 200)) }, 200,
       'duplicates do not count towards the limit');
    user_error_ok(sub { BuzzBingo::Util::normalize_targets(['a']) }, 400, 'non-text targets rejected');
};

subtest 'normalize_name' => sub {
    my ($display, $key) = BuzzBingo::Util::normalize_name('  Alice   Cooper ');
    is($display, 'Alice Cooper', 'display name');
    is($key, 'alice cooper', 'key');
    my (undef, $key2) = BuzzBingo::Util::normalize_name('ALICE COOPER');
    is($key2, $key, 'case-insensitive key');
    user_error_ok(sub { BuzzBingo::Util::normalize_name("  \t ") }, 400, 'blank name');
    user_error_ok(sub { BuzzBingo::Util::normalize_name('x' x 41) }, 400, 'too long name');
    user_error_ok(sub { BuzzBingo::Util::normalize_name("\x{200B}\x{200B}") }, 400, 'invisible-only name');
    user_error_ok(sub { BuzzBingo::Util::normalize_name(['Alice']) }, 400, 'non-text name');
    ok(eval { BuzzBingo::Util::normalize_name('x' x 40); 1 }, '40 chars ok');
};

subtest 'normalize_title' => sub {
    is(BuzzBingo::Util::normalize_title(''), 'BuzzBingo', 'default title');
    is(BuzzBingo::Util::normalize_title(undef), 'BuzzBingo', 'undef -> default');
    is(BuzzBingo::Util::normalize_title(' Weekly  Sync '), 'Weekly Sync', 'normalized');
    user_error_ok(sub { BuzzBingo::Util::normalize_title('x' x 101) }, 400, 'too long title');
};

subtest 'new_token' => sub {
    my %seen;
    for (1 .. 1000) {
        my $t = BuzzBingo::Util::new_token();
        like($t, qr/\A[a-z0-9]{12}\z/, 'token format') or last;
        $seen{$t}++;
    }
    is(scalar keys %seen, 1000, '1000 distinct tokens');
};

subtest 'json helpers' => sub {
    my $res = BuzzBingo::Util::json_response(200, { msg => 'Muh 🐮' });
    is($res->[0], 200, 'status');
    my %h = @{ $res->[1] };
    is($h{'Content-Type'}, 'application/json; charset=utf-8', 'content type');
    is($h{'Cache-Control'}, 'no-store', 'no-store');
    ok(!utf8::is_utf8($res->[2][0]), 'body is bytes');
    is_deeply(BuzzBingo::Util::json()->decode($res->[2][0]), { msg => 'Muh 🐮' }, 'roundtrip');

    my $err = BuzzBingo::Util::json_error(404, 'nope');
    is($err->[0], 404, 'error status');
    is_deeply(BuzzBingo::Util::json()->decode($err->[2][0]), { error => 'nope' }, 'error body');
};

subtest 'now is overridable' => sub {
    {
        no warnings 'redefine';
        local *BuzzBingo::Util::now = sub { 42 };
        is(BuzzBingo::Util::now(), 42, 'overridden');
    }
    cmp_ok(BuzzBingo::Util::now(), '>', 1_700_000_000, 'real clock again');
};

subtest 'timestamps survive JSON round trip (D-30)' => sub {
    my $json = BuzzBingo::Util::json();
    for (1 .. 200) {
        my $t = BuzzBingo::Util::now();
        my $back = $json->decode($json->encode([$t]))->[0];
        ok($back == $t, 'now() round-trips exactly') or do { diag("$t -> $back"); last };
    }
    my $t  = BuzzBingo::Util::ms(1795865000.356564);
    is($t, 1795865000.357, 'ms() rounds');
    my $vis = BuzzBingo::Util::ms($t + 1.5);
    ok($json->decode($json->encode([$vis]))->[0] == $vis, 'now + debounce round-trips');
};

done_testing;
