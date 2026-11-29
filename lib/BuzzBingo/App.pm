package BuzzBingo::App;
# Player JSON API (spec §8.1 + task 001 §8.1): session, login, cell, newboard, poll.
use strict;
use warnings;
use utf8;

use JSON::PP ();

use BuzzBingo;
use BuzzBingo::Board;
use BuzzBingo::Config;
use BuzzBingo::DB;
use BuzzBingo::Error;
use BuzzBingo::Util;
use BuzzBingo::Web;

# Timestamps are always taken *inside* a BEGIN IMMEDIATE transaction (D-33): writers and
# polls are serialized, so a poll at time T has seen every event with visible_at <= T that
# will ever exist (debounced CALLs get visible_at in the future), and the client's `since`
# cursor never skips anything.
#
# The cursor handed to clients is one millisecond *behind* the request's time (D-35):
# timestamps are ms-rounded (D-30), so a write serialized right after a poll can share the
# poll's millisecond. With `visible_at <= cursor` and cursor = now - 1 ms, such an event
# (visible_at >= now > cursor) is delivered by the next poll, exactly once.
# Un-call cancellation stays consistent: a poll at P returns a CALL only if
# visible_at <= P - 1 ms < U for any later un-call at U, so the cancel condition
# (visible_at > U) can never hit a CALL that some client has already seen.
sub _cursor { return BuzzBingo::Util::ms($_[0] - 0.001) }

my %ROUTES = (
    session  => { method => 'GET',  handler => \&_session },
    login    => { method => 'POST', handler => \&_login },
    cell     => { method => 'POST', handler => \&_cell },
    newboard => { method => 'POST', handler => \&_newboard },
    poll     => { method => 'GET',  handler => \&_poll },
);

sub to_app { return BuzzBingo::Web::dispatch(\%ROUTES) }

##----------------------------------------------------------------------
## Lookups

sub _session_row {
    my ($dbh, $id) = @_;
    my $row;
    $row = $dbh->selectrow_hashref(
        'SELECT id, title, size, targets, sound, center_free FROM sessions WHERE id = ?', undef, $id)
        if defined($id) && !ref($id) && $id =~ /\A[a-z0-9]{1,64}\z/;
    BuzzBingo::Error->throw(404, 'No such session. Ask your admin for a fresh link.') unless $row;
    return $row;
}

sub _player_row {
    my ($dbh, $session_id, $name_key) = @_;
    my $row = $dbh->selectrow_hashref(
        'SELECT name, cells, called FROM players WHERE session_id = ? AND name_key = ?',
        undef, $session_id, $name_key);
    BuzzBingo::Error->throw(404, 'Unknown player in this session. Please log in again.') unless $row;
    $row->{cells}  = BuzzBingo::DB::from_json($row->{cells});
    $row->{called} = BuzzBingo::DB::from_json($row->{called});
    return $row;
}

# Combined cell list for clients: [{text, free, called}, ...]
sub _client_cells {
    my $player = shift;
    my ($cells, $called) = @$player{qw(cells called)};
    return [
        map { {
            text   => $cells->[$_]{text},
            free   => $cells->[$_]{free}  ? JSON::PP::true : JSON::PP::false,
            called => $called->[$_]       ? JSON::PP::true : JSON::PP::false,
        } } 0 .. $#$cells
    ];
}

# A fresh random board for session row $s (R-BOARD-1/2, R-CFREE-2).
sub _new_cells {
    my $s = shift;
    return BuzzBingo::Board::generate($s->{size}, BuzzBingo::DB::from_json($s->{targets}),
                                      center_free => $s->{center_free});
}

sub _add_event {
    my ($dbh, %e) = @_;
    $dbh->do(
        'INSERT INTO events (session_id, type, name, cell, text, created, visible_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)', undef,
        @e{qw(session_id type name cell text created visible_at)});
    return;
}

##----------------------------------------------------------------------
## Handlers

sub _session {
    my $params = shift;
    my $s = _session_row(BuzzBingo::DB::dbh(), $params->{s});
    return {
        title   => $s->{title},
        size    => 0 + $s->{size},
        sound   => $s->{sound} ? JSON::PP::true : JSON::PP::false,
        poll_ms => 0 + BuzzBingo::Config->get('poll_ms'),
        version => $BuzzBingo::VERSION,
    };
}

sub _login {
    my $params = shift;
    my ($display, $key) = BuzzBingo::Util::normalize_name($params->{name});
    return BuzzBingo::DB::txn(sub {
        my $dbh = shift;
        my $now = BuzzBingo::Util::now();
        my $s   = _session_row($dbh, $params->{s});
        my $cells = _new_cells($s);
        my $inserted = $dbh->do(
            'INSERT OR IGNORE INTO players (session_id, name_key, name, cells, called, created)
             VALUES (?, ?, ?, ?, ?, ?)', undef,
            $s->{id}, $key, $display,
            BuzzBingo::DB::to_json($cells),
            BuzzBingo::DB::to_json(BuzzBingo::Board::initial_called($cells)),
            $now);
        _add_event($dbh, session_id => $s->{id}, type => 'join', name => $display,
                   created => $now, visible_at => $now)
            if $inserted > 0;
        my $player = _player_row($dbh, $s->{id}, $key);
        return {
            name  => $player->{name},
            board => { size => 0 + $s->{size}, cells => _client_cells($player) },
            now   => _cursor($now),    # the client's first `since` (R-NOTIF-7)
        };
    });
}

sub _cell {
    my $params = shift;
    my (undef, $key) = BuzzBingo::Util::normalize_name($params->{name});
    my $index  = BuzzBingo::Web::int_param($params, 'index');
    my $want   = BuzzBingo::Web::bool_param($params, 'called');
    return BuzzBingo::DB::txn(sub {
        my $dbh    = shift;
        my $now    = BuzzBingo::Util::now();
        my $s      = _session_row($dbh, $params->{s});
        my $player = _player_row($dbh, $s->{id}, $key);
        my ($cells, $called) = @$player{qw(cells called)};
        BuzzBingo::Error->throw(400, 'No such cell') if $index > $#$cells;
        BuzzBingo::Error->throw(400, 'FREE cells are always called. Bzzz.') if $cells->[$index]{free};

        my $before = BuzzBingo::Board::complete_lines($s->{size}, $called);
        if (($called->[$index] ? 1 : 0) != $want) {    # otherwise: idempotent no-op
            $called->[$index] = $want ? JSON::PP::true : JSON::PP::false;
            $dbh->do('UPDATE players SET called = ? WHERE session_id = ? AND name_key = ?',
                     undef, BuzzBingo::DB::to_json($called), $s->{id}, $key);
            if ($want) {
                _add_event($dbh, session_id => $s->{id}, type => 'call', name => $player->{name},
                           cell => $index, text => $cells->[$index]{text}, created => $now,
                           visible_at => BuzzBingo::Util::ms($now + BuzzBingo::Config->get('debounce_s')));
            }
            else {    # cancel a still-pending (debounced) CALL for this cell (R-NOTIF-4)
                $dbh->do(
                    q{UPDATE events SET cancelled = 1
                      WHERE session_id = ? AND name = ? AND type = 'call' AND cell = ?
                        AND cancelled = 0 AND visible_at > ?}, undef,
                    $s->{id}, $player->{name}, $index, $now);
            }
        }
        my $after = BuzzBingo::Board::complete_lines($s->{size}, $called);
        _add_event($dbh, session_id => $s->{id}, type => 'bingo', name => $player->{name},
                   created => $now, visible_at => $now)
            if $after > $before;    # R-BINGO-2
        return { cells => _client_cells($player), bingo_lines => $after };
    });
}

# Replace the player's board with a fresh one (R-NEWB-3/4): same name, marks reset.
# No events at all: no JOIN, and no BINGO even if the new board starts with a complete
# line (as at login, D-07). Pending CALLs of the old board are left alone (D-45).
sub _newboard {
    my $params = shift;
    my (undef, $key) = BuzzBingo::Util::normalize_name($params->{name});
    return BuzzBingo::DB::txn(sub {
        my $dbh    = shift;
        my $s      = _session_row($dbh, $params->{s});
        my $player = _player_row($dbh, $s->{id}, $key);
        $player->{cells}  = _new_cells($s);
        $player->{called} = BuzzBingo::Board::initial_called($player->{cells});
        $dbh->do('UPDATE players SET cells = ?, called = ? WHERE session_id = ? AND name_key = ?', undef,
                 BuzzBingo::DB::to_json($player->{cells}), BuzzBingo::DB::to_json($player->{called}),
                 $s->{id}, $key);
        return {
            board       => { size => 0 + $s->{size}, cells => _client_cells($player) },
            bingo_lines => BuzzBingo::Board::complete_lines($s->{size}, $player->{called}),
        };
    });
}

sub _poll {
    my $params = shift;
    my (undef, $key) = BuzzBingo::Util::normalize_name($params->{name});
    my $since = BuzzBingo::Web::num_param($params, 'since');
    return BuzzBingo::DB::txn(sub {    # IMMEDIATE on purpose, see D-33 note at the top
        my $dbh    = shift;
        my $cursor = _cursor(BuzzBingo::Util::now());
        my $s      = _session_row($dbh, $params->{s});
        my $player = _player_row($dbh, $s->{id}, $key);
        my $events = $dbh->selectall_arrayref(
            q{SELECT id, type, name, text, visible_at FROM events
              WHERE session_id = ? AND visible_at > ? AND visible_at <= ? AND cancelled = 0
              ORDER BY visible_at, id}, { Slice => {} },
            $s->{id}, $since, $cursor);
        my $players = $dbh->selectall_arrayref(
            'SELECT name, called FROM players WHERE session_id = ? ORDER BY created, name_key',
            { Slice => {} }, $s->{id});
        return {
            events => [ map { {
                id   => 0 + $_->{id},
                type => $_->{type},
                user => $_->{name},
                text => $_->{text},
                t    => 0 + $_->{visible_at},
            } } @$events ],
            players => [ map { {
                name  => $_->{name},
                bingo => BuzzBingo::Board::complete_lines($s->{size}, BuzzBingo::DB::from_json($_->{called}))
                    ? JSON::PP::true : JSON::PP::false,
            } } @$players ],
            cells => _client_cells($player),
            now   => $cursor,
        };
    });
}

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::App - the player JSON API

=head1 SYNOPSIS

  # www/api.cgi
  use BuzzBingo::App;
  Plack::Handler::CGI->new->run(BuzzBingo::App->to_app);

=head1 DESCRIPTION

The PSGI app behind F<www/api.cgi>, with the actions C<session>, C<login>, C<cell>,
C<newboard> and C<poll>. See F<docs/http-api/player.md> for parameters and responses.

Every action that reads or writes events takes its timestamp inside a
C<BEGIN IMMEDIATE> transaction, and the poll cursor handed to clients lags 1 ms behind
the request time, so each event is delivered exactly once (D-09, D-33, D-35).
CALL events become visible after the debounce delay and are cancelled by an un-call
within it (R-NOTIF-4); BINGO events are emitted whenever a click increases the number
of complete lines (R-BINGO-2).

=head1 FUNCTIONS

=over 4

=item BuzzBingo::App->to_app

Returns the PSGI app.

=back

=cut
