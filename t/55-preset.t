use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp ();
use HTTP::Request::Common qw(GET POST);
use Plack::Test;

use BuzzBingo::Admin;
use BuzzBingo::DB;
use BuzzBingo::Preset;
use BuzzBingo::Util;

binmode(Test::More->builder->$_, ':encoding(UTF-8)') for qw(output failure_output todo_output);

my $tmp = File::Temp->newdir;
$ENV{BUZZBINGO_DATA_DIR} = "$tmp/data";
my $pdir = "$tmp/presets";
$ENV{BUZZBINGO_PRESET_DIR} = $pdir;

our $T = 1_800_000_000;
{ no warnings 'redefine'; *BuzzBingo::Util::now = sub { BuzzBingo::Util::ms($T) }; }

my $json = JSON::PP->new->utf8->canonical;
my $test = Plack::Test->create(BuzzBingo::Admin->to_app);

sub write_file {    # write_file($name, $bytes)
    my ($name, $bytes) = @_;
    open(my $fh, '>:raw', "$pdir/$name") or die "$pdir/$name: $!";
    print $fh $bytes;
    close $fh;
}
sub write_json { my ($name, $data) = @_; write_file($name, $json->encode($data)) }

# load_all() with STDERR warnings captured: (presets, [warnings])
sub load {
    my @warn;
    local $SIG{__WARN__} = sub { push @warn, $_[0] };
    my $p = BuzzBingo::Preset::load_all();
    return ($p, \@warn);
}

sub admin_get {
    my $res = $test->request(GET "/api.cgi?$_[0]");
    return ($res->code, scalar eval { $json->decode($res->content) });
}

##----------------------------------------------------------------------
subtest 'missing or empty directory' => sub {
    my ($p, $w) = load();
    is_deeply($p, [], 'missing dir: no presets');
    is_deeply($w, [], 'no warnings');
    mkdir $pdir or die;
    ($p, $w) = load();
    is_deeply($p, [], 'empty dir: no presets');
};

subtest 'valid files, defaults, sort order (R-PRESET-1/2)' => sub {
    write_json('weekly.json', { title => '  Weekly   Sync ', size => 5, targets => [ 'Synergy', 'synergy', ' leverage ', '🐮 moo' ],
                                sound => JSON::PP::true, center_free => JSON::PP::true, colour => 'yellow' });
    write_json('Alpha.json', {});
    write_file('bom.json', "\xEF\xBB\xBF" . $json->encode({ title => 'Käse', targets => ['x'], sound => 1 }));
    write_json('beta.JSON', { title => 'wrong extension' });
    write_json('.hidden.json', { title => 'dotfile' });
    mkdir "$pdir/sub.json";
    my ($p, $w) = load();
    is_deeply($w, [], 'no warnings') or diag explain $w;
    is_deeply([ map { $_->{name} } @$p ], [qw(Alpha bom weekly)], 'names, sorted case-insensitively; dotfiles, dirs, other extensions ignored');
    is_deeply($p->[2], { name => 'weekly', title => 'Weekly Sync', size => 5, targets => [ 'Synergy', 'leverage', '🐮 moo' ],
                         sound => JSON::PP::true, center_free => JSON::PP::true }, 'normalized like create; unknown keys ignored');
    is_deeply($p->[0], { name => 'Alpha', title => 'BuzzBingo', size => 3, targets => [],
                         sound => JSON::PP::false, center_free => JSON::PP::false }, 'missing keys -> defaults');
    is($p->[1]{title}, 'Käse', 'BOM tolerated, UTF-8 decoded');
    ok(JSON::PP::is_bool($p->[1]{sound}) && $p->[1]{sound}, 'sound 1 -> true');
};

subtest 'invalid files are skipped with a warning (R-PRESET-3)' => sub {
    my %bad = (
        'broken.json'  => '{"title": ',
        'array.json'   => '["a", "b"]',
        'size.json'    => $json->encode({ size => 7 }),
        'even.json'    => $json->encode({ size => 4, center_free => JSON::PP::true }),
        'nostr.json'   => $json->encode({ targets => [ 'a', { b => 1 } ] }),
        'tgtstr.json'  => $json->encode({ targets => "a\nb" }),
        'sound.json'   => $json->encode({ sound => 'yes' }),
        'title.json'   => $json->encode({ title => 'x' x 101 }),
        'huge.json'    => $json->encode({ targets => [ ('y' x 99) x 700 ] }),
    );
    write_file($_, $bad{$_}) for keys %bad;
    my ($p, $w) = load();
    is_deeply([ map { $_->{name} } @$p ], [qw(Alpha bom weekly)], 'only the valid presets are listed');
    is(scalar @$w, scalar keys %bad, 'one warning per bad file');
    for my $file (sort keys %bad) {
        ok(grep({ index($_, $file) >= 0 } @$w), "warning names $file");
    }
    like(join('', @$w), qr/odd board size/, 'reason from validation');
    like(join('', @$w), qr/too large/, 'size limit');
    unlink "$pdir/$_" for keys %bad;

    write_file('null.json', 'null');
    ($p, $w) = load();
    like(join('', @$w), qr/null\.json: not a JSON object/, 'null: valid JSON, but not an object');
    unlink "$pdir/null.json";
    SKIP: {
        skip 'running as root: permissions are not enforced', 2 if $> == 0;
        write_json('secret.json', { title => 'hidden' });
        chmod 0000, "$pdir/secret.json";
        ($p, $w) = load();
        ok(!grep({ $_->{name} eq 'secret' } @$p), 'unreadable file skipped');
        like(join('', @$w), qr/secret\.json: cannot read/, 'with a warning');
        chmod 0644, "$pdir/secret.json";
        unlink "$pdir/secret.json";
    }
};

subtest 'admin actions: presets and preset export (R-PRESET-6)' => sub {
    my ($code, $data) = admin_get('action=presets');
    is($code, 200, 'presets ok');
    is_deeply([ map { $_->{name} } @$data ], [qw(Alpha bom weekly)], 'presets payload');

    # a session created by the admin API, exported, saved as a file, loaded again
    my $res = $test->request(POST '/api.cgi?action=create', 'X-Requested-With' => 'buzzbingo',
        'Content-Type' => 'application/json',
        Content => $json->encode({ title => 'Round Trip 🐝', size => 5, targets => "b\na\nc", center_free => JSON::PP::true,
                                   sound => JSON::PP::true }));
    is($res->code, 200, 'create');
    my $id = $json->decode($res->content)->{id};
    ($code, $data) = admin_get("action=preset&id=$id");
    is($code, 200, 'preset ok');
    is_deeply($data, { title => 'Round Trip 🐝', size => 5, targets => [qw(b a c)], sound => JSON::PP::true,
                       center_free => JSON::PP::true }, 'export payload');
    write_json('roundtrip.json', $data);
    my ($p) = load();
    my ($rt) = grep { $_->{name} eq 'roundtrip' } @$p;
    is_deeply({ %$rt, name => undef }, { %$data, name => undef }, 'exported JSON loads as the same preset');

    ($code) = admin_get('action=preset&id=nosuch');
    is($code, 404, 'unknown id');
    ($code) = admin_get('action=preset');
    is($code, 404, 'missing id');
    $res = $test->request(POST '/api.cgi?action=presets', 'X-Requested-With' => 'buzzbingo');
    is($res->code, 405, 'POST on presets');
};

BuzzBingo::DB::disconnect();
done_testing;
