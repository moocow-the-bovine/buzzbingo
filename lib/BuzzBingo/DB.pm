package BuzzBingo::DB;
# SQLite connection, schema bootstrap (spec §9, R-DB-*, R-DEPLOY-2), JSON columns, transactions.
use strict;
use warnings;
use utf8;

use DBI;
use File::Basename ();
use File::Path ();
use JSON::PP ();

use BuzzBingo::Config;

use constant SCHEMA_VERSION => 2;

my @SCHEMA = (
    <<'SQL',
CREATE TABLE IF NOT EXISTS sessions (
  id       TEXT PRIMARY KEY,
  title    TEXT NOT NULL,
  size     INTEGER NOT NULL DEFAULT 3,
  targets  TEXT NOT NULL,
  sound    INTEGER NOT NULL DEFAULT 0,
  created  REAL NOT NULL,
  center_free INTEGER NOT NULL DEFAULT 0
)
SQL
    <<'SQL',
CREATE TABLE IF NOT EXISTS players (
  session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  name_key   TEXT NOT NULL,
  name       TEXT NOT NULL,
  cells      TEXT NOT NULL,
  called     TEXT NOT NULL,
  created    REAL NOT NULL,
  PRIMARY KEY (session_id, name_key)
)
SQL
    <<'SQL',
CREATE TABLE IF NOT EXISTS events (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  session_id TEXT NOT NULL REFERENCES sessions(id) ON DELETE CASCADE,
  type       TEXT NOT NULL,
  name       TEXT NOT NULL,
  cell       INTEGER,
  text       TEXT,
  created    REAL NOT NULL,
  visible_at REAL NOT NULL,
  cancelled  INTEGER NOT NULL DEFAULT 0
)
SQL
    'CREATE INDEX IF NOT EXISTS events_poll ON events(session_id, visible_at)',
);

# Upgrades from older schema versions: target version => [statements] (R-DB-4).
# A fresh DB gets @SCHEMA (always the latest) instead.
my %MIGRATIONS = (
    2 => [ 'ALTER TABLE sessions ADD COLUMN center_free INTEGER NOT NULL DEFAULT 0' ],
);

my ($DBH, $DBH_PATH);

# Cached handle; reconnects if the configured DB path changed (e.g. in tests).
sub dbh {
    my $path = BuzzBingo::Config->db_path;
    return $DBH if $DBH && $DBH_PATH eq $path;
    disconnect();

    my $dir = File::Basename::dirname($path);
    File::Path::make_path($dir, { error => \my $mkpath_errors }) unless -d $dir;
    die "BuzzBingo: data directory '$dir' is missing or not writable "
        . "(it must be writable by the web server user)\n"
        unless -d $dir && -w _;

    my $dbh = DBI->connect("dbi:SQLite:dbname=$path", '', '', {
        RaiseError                       => 1,
        PrintError                       => 0,
        AutoCommit                       => 1,
        sqlite_unicode                   => 1,  # still supported by DBD::SQLite 1.72; Debian 11 has 1.66
    });
    $dbh->do('PRAGMA busy_timeout = 3000');     # before anything that may need a lock
    $dbh->do('PRAGMA foreign_keys = ON');
    $dbh->do('PRAGMA journal_mode = WAL');
    _bootstrap($dbh);

    ($DBH, $DBH_PATH) = ($dbh, $path);
    return $DBH;
}

# Drop the cached handle (tests; also used internally on path change).
# (Not called "reset": that would clash with the CORE::reset builtin.)
sub disconnect {
    $DBH->disconnect if $DBH;
    ($DBH, $DBH_PATH) = ();
    return;
}

sub _bootstrap {
    my $dbh = shift;
    my ($version) = $dbh->selectrow_array('PRAGMA user_version');
    return if $version >= SCHEMA_VERSION;
    _in_txn($dbh, sub {
        # re-check under the write lock: a concurrent first request may have won the race
        my ($v) = $dbh->selectrow_array('PRAGMA user_version');
        return if $v >= SCHEMA_VERSION;
        if ($v == 0) { $dbh->do($_) for @SCHEMA }
        else         { $dbh->do($_) for map { @{ $MIGRATIONS{$_} } } $v + 1 .. SCHEMA_VERSION }
        $dbh->do('PRAGMA user_version = ' . SCHEMA_VERSION);
    });
    return;
}

# _in_txn($dbh, $code, $want): run $code->($dbh) inside an explicit BEGIN IMMEDIATE
# transaction, so the write lock is taken before anything else happens (an explicit
# statement is also easier to reason about than DBD::SQLite's lazily issued BEGIN).
# DBD::SQLite notices the BEGIN and turns AutoCommit off; commit/rollback restore it.
# The BEGIN itself is inside the eval: if it fails (e.g. busy timeout), the rollback
# still runs and resets AutoCommit, so a cached handle is never left half-open.
sub _in_txn {
    my ($dbh, $code, $want) = @_;
    my @result;
    eval {
        $dbh->do('BEGIN IMMEDIATE');
        @result = $want ? $code->($dbh) : scalar $code->($dbh);
        $dbh->commit;
        1;
    } or do {
        my $err = $@;
        eval { $dbh->rollback };
        die $err;
    };
    return $want ? @result : $result[0];
}

# txn(sub { ... }): run the code in a BEGIN IMMEDIATE transaction (R-DB-2).
# Commits on success, rolls back and re-throws on error; returns the code's result(s).
sub txn {
    my $code = shift;
    my $want = wantarray;    # capture here: inside eval{} wantarray is the eval's context
    return _in_txn(dbh(), $code, $want);
}

# JSON for TEXT columns: character strings, since the handle uses sqlite_unicode.
my $JSON_DB = JSON::PP->new->canonical;

sub to_json   { return $JSON_DB->encode($_[0]) }
sub from_json { return $JSON_DB->decode($_[0]) }

1;
