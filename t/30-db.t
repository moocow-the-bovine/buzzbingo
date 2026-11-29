use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp ();

use DBI;
use BuzzBingo::Config;
use BuzzBingo::DB;

my $tmp = File::Temp->newdir;
local $ENV{BUZZBINGO_DATA_DIR} = "$tmp/data";    # does not exist yet

my $dbh = BuzzBingo::DB::dbh();
ok($dbh, 'connected');
ok(-f "$tmp/data/buzzbingo.sqlite", 'data dir and DB file created');
is(BuzzBingo::DB::dbh(), $dbh, 'handle is cached');

subtest 'schema and pragmas' => sub {
    my %tables = map { $_ => 1 } @{ $dbh->selectcol_arrayref(
        q{SELECT name FROM sqlite_master WHERE type IN ('table','index')}) };
    ok($tables{$_}, "has $_") for qw(sessions players events events_poll);
    is(($dbh->selectrow_array('PRAGMA foreign_keys'))[0], 1, 'foreign_keys on');
    is(lc(($dbh->selectrow_array('PRAGMA journal_mode'))[0]), 'wal', 'WAL mode');
    is(($dbh->selectrow_array('PRAGMA busy_timeout'))[0], 3000, 'busy_timeout');
    is(($dbh->selectrow_array('PRAGMA user_version'))[0], 2, 'schema version (R-DB-3)');
    my %cols = map { $_->{name} => $_ } @{ $dbh->selectall_arrayref('PRAGMA table_info(sessions)', { Slice => {} }) };
    ok($cols{center_free}, 'sessions.center_free');
};

subtest 'reconnect keeps data, bootstrap is idempotent' => sub {
    $dbh->do(q{INSERT INTO sessions (id, title, size, targets, sound, created)
               VALUES ('persist', 'P', 3, '[]', 0, 1)});
    BuzzBingo::DB::disconnect();
    $dbh = BuzzBingo::DB::dbh();
    is(($dbh->selectrow_array(q{SELECT title FROM sessions WHERE id='persist'}))[0], 'P', 'data survives');
};

subtest 'unicode roundtrip' => sub {
    my $targets = BuzzBingo::DB::to_json([ 'Käse', '🐮 moo' ]);
    $dbh->do(q{INSERT INTO sessions (id, title, size, targets, sound, created) VALUES (?,?,?,?,?,?)},
             undef, 'uni', 'Grüße 🐮', 3, $targets, 1, 2);
    my ($title, $json) = $dbh->selectrow_array(q{SELECT title, targets FROM sessions WHERE id='uni'});
    is($title, 'Grüße 🐮', 'title roundtrip');
    is_deeply(BuzzBingo::DB::from_json($json), [ 'Käse', '🐮 moo' ], 'JSON column roundtrip');
};

subtest 'cascade delete' => sub {
    $dbh->do(q{INSERT INTO players (session_id, name_key, name, cells, called, created)
               VALUES ('uni', 'alice', 'Alice', '[]', '[]', 3)});
    $dbh->do(q{INSERT INTO events (session_id, type, name, created, visible_at)
               VALUES ('uni', 'join', 'Alice', 3, 3)});
    $dbh->do(q{DELETE FROM sessions WHERE id='uni'});
    is(($dbh->selectrow_array(q{SELECT COUNT(*) FROM players WHERE session_id='uni'}))[0], 0, 'players gone');
    is(($dbh->selectrow_array(q{SELECT COUNT(*) FROM events WHERE session_id='uni'}))[0], 0, 'events gone');
    ok(!eval { $dbh->do(q{INSERT INTO players (session_id, name_key, name, cells, called, created)
                          VALUES ('nosuch', 'x', 'X', '[]', '[]', 1)}); 1 },
       'foreign key enforced');
};

subtest 'txn' => sub {
    my $r = BuzzBingo::DB::txn(sub {
        $_[0]->do(q{INSERT INTO sessions (id, title, size, targets, sound, created)
                    VALUES ('t1', 'T', 3, '[]', 0, 1)});
        return 'done';
    });
    is($r, 'done', 'returns result');
    my @list = BuzzBingo::DB::txn(sub { (1, 2, 3) });
    is_deeply(\@list, [ 1, 2, 3 ], 'list context preserved');
    my $scalar = BuzzBingo::DB::txn(sub { (1, 2, 3) });
    is($scalar, 3, 'scalar context');
    ok($dbh->{AutoCommit}, 'AutoCommit restored');
    ok(!eval {
        BuzzBingo::DB::txn(sub {
            $_[0]->do(q{INSERT INTO sessions (id, title, size, targets, sound, created)
                        VALUES ('t2', 'T', 3, '[]', 0, 1)});
            die "boom\n";
        });
        1;
    }, 'error propagates');
    is($@, "boom\n", 'original error');
    is(($dbh->selectrow_array(q{SELECT COUNT(*) FROM sessions WHERE id='t2'}))[0], 0, 'rolled back');
    ok($dbh->{AutoCommit}, 'AutoCommit restored after rollback');
};

subtest 'txn takes the write lock up front (BEGIN IMMEDIATE)' => sub {
    my $other = DBI->connect('dbi:SQLite:dbname=' . BuzzBingo::Config->db_path, '', '',
                             { RaiseError => 1, PrintError => 0 });
    $other->do('PRAGMA busy_timeout = 0');
    BuzzBingo::DB::txn(sub {
        # no write has happened in this transaction yet
        my $ok = eval {
            $other->do(q{INSERT INTO sessions (id, title, size, targets, sound, created)
                         VALUES ('t3', 'T', 3, '[]', 0, 1)});
            1;
        };
        ok(!$ok && $@ =~ /locked|busy/i, 'concurrent writer is blocked before our first write')
            or diag($@ || 'insert succeeded');
    });
    ok(eval { $other->do(q{DELETE FROM sessions WHERE id='t3'}); 1 }, 'lock released after txn');

    # failed BEGIN IMMEDIATE (lock held elsewhere) must not leave the cached handle half-open
    $dbh->do('PRAGMA busy_timeout = 0');
    $other->do('BEGIN IMMEDIATE');
    ok(!eval { BuzzBingo::DB::txn(sub { 1 }); 1 } && $@ =~ /locked|busy/i, 'txn fails while locked');
    ok($dbh->{AutoCommit}, 'AutoCommit restored after failed BEGIN');
    $other->do('ROLLBACK');
    $dbh->do(q{INSERT INTO sessions (id, title, size, targets, sound, created)
               VALUES ('t4', 'T', 3, '[]', 0, 1)});
    is(($other->selectrow_array(q{SELECT COUNT(*) FROM sessions WHERE id='t4'}))[0], 1,
       'later plain write is committed and visible to other connections');
    $dbh->do('PRAGMA busy_timeout = 3000');
    $other->disconnect;
};

subtest 'path change reconnects' => sub {
    my $tmp2 = File::Temp->newdir;
    local $ENV{BUZZBINGO_DATA_DIR} = "$tmp2";
    my $dbh2 = BuzzBingo::DB::dbh();
    isnt($dbh2, $dbh, 'new handle');
    is(($dbh2->selectrow_array('SELECT COUNT(*) FROM sessions'))[0], 0, 'fresh DB');
    BuzzBingo::DB::disconnect();
};

subtest 'migration from schema version 1 (R-DB-4)' => sub {
    my $tmp3 = File::Temp->newdir;
    local $ENV{BUZZBINGO_DATA_DIR} = "$tmp3";
    BuzzBingo::DB::disconnect();
    {   # hand-built version-1 DB, as shipped by the initial build
        my $old = DBI->connect("dbi:SQLite:dbname=$tmp3/buzzbingo.sqlite", '', '', { RaiseError => 1 });
        $old->do(q{CREATE TABLE sessions (id TEXT PRIMARY KEY, title TEXT NOT NULL,
                   size INTEGER NOT NULL DEFAULT 3, targets TEXT NOT NULL,
                   sound INTEGER NOT NULL DEFAULT 0, created REAL NOT NULL)});
        $old->do(q{CREATE TABLE players (session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
                   name_key TEXT NOT NULL, name TEXT NOT NULL, cells TEXT NOT NULL, called TEXT NOT NULL,
                   created REAL NOT NULL, PRIMARY KEY (session_id, name_key))});
        $old->do(q{CREATE TABLE events (id INTEGER PRIMARY KEY AUTOINCREMENT,
                   session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE, type TEXT NOT NULL,
                   name TEXT NOT NULL, cell INTEGER, text TEXT, created REAL NOT NULL,
                   visible_at REAL NOT NULL, cancelled INTEGER NOT NULL DEFAULT 0)});
        $old->do(q{INSERT INTO sessions (id, title, size, targets, sound, created)
                   VALUES ('old1', 'Old', 3, '["a"]', 1, 5)});
        $old->do('PRAGMA user_version = 1');
        $old->disconnect;
    }
    my $dbh3 = BuzzBingo::DB::dbh();
    is(($dbh3->selectrow_array('PRAGMA user_version'))[0], 2, 'upgraded to version 2');
    my $row = $dbh3->selectrow_hashref(q{SELECT * FROM sessions WHERE id = 'old1'});
    is($row->{title}, 'Old', 'existing session kept');
    is($row->{center_free}, 0, 'existing session: center_free = 0');
    BuzzBingo::DB::disconnect();
    $dbh3 = BuzzBingo::DB::dbh();
    is(($dbh3->selectrow_array('PRAGMA user_version'))[0], 2, 'reconnect: still version 2 (idempotent)');
    BuzzBingo::DB::disconnect();
};

SKIP: {
    skip 'running as root: permissions are not enforced', 1 if $> == 0;
    my $ro = File::Temp->newdir;
    chmod 0555, "$ro";
    local $ENV{BUZZBINGO_DATA_DIR} = "$ro";
    BuzzBingo::DB::disconnect();
    ok(!eval { BuzzBingo::DB::dbh(); 1 } && $@ =~ /not writable/, 'unwritable data dir: clear error');
    chmod 0755, "$ro";
}

BuzzBingo::DB::disconnect();
done_testing;
