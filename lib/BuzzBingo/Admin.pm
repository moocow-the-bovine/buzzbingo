package BuzzBingo::Admin;
# Admin JSON API (spec §8.2 + task 001 §8.2): info, create, list, delete, presets, preset.
# Authentication is Apache's job (Basic Auth on admin/, R-ADM-1, D-04): no auth code here.
use strict;
use warnings;
use utf8;

use JSON::PP ();

use BuzzBingo;
use BuzzBingo::Config;
use BuzzBingo::DB;
use BuzzBingo::Error;
use BuzzBingo::Options;
use BuzzBingo::Preset;
use BuzzBingo::Util;
use BuzzBingo::Web;

use constant CSRF_HEADER => 'X-Requested-With';
use constant CSRF_VALUE  => 'buzzbingo';

my %ROUTES = (
    info    => { method => 'GET',  handler => \&_info },
    create  => { method => 'POST', handler => \&_create },
    list    => { method => 'GET',  handler => \&_list },
    delete  => { method => 'POST', handler => \&_delete },
    presets => { method => 'GET',  handler => \&_presets },
    preset  => { method => 'GET',  handler => \&_preset },
);

sub to_app { return BuzzBingo::Web::dispatch(\%ROUTES, before => \&_csrf_guard) }

# R-API-1: browsers won't add a custom header cross-origin without a CORS preflight.
sub _csrf_guard {
    my ($req, $route) = @_;
    return if $route->{method} ne 'POST';
    my $got = $req->header(CSRF_HEADER) // '';
    BuzzBingo::Error->throw(403, 'Missing or wrong ' . CSRF_HEADER . ' header') unless $got eq CSRF_VALUE;
    return;
}

##----------------------------------------------------------------------
## Session URLs (R-DEPLOY-1, D-18)

# Public base URL of the app, without trailing slash, e.g. "https://host/buzzbingo".
sub base_url {
    my $req = shift;
    my $base = BuzzBingo::Config->get('base_url');
    if (!defined $base) {
        # $req->base is scheme://host + SCRIPT_NAME, i.e. ".../<prefix>/admin/api.cgi"
        # under CGI and the mount path under plackup.
        # Only the path is edited, so scheme://host[:port] survives even a root mount.
        my $uri  = $req->base;
        my $path = $uri->path;
        $path =~ s{/+\z}{};
        $path =~ s{/admin/[^/]*\z}{} or $path =~ s{/[^/]*\z}{};
        $uri->path($path);
        $base = $uri->as_string;
    }
    $base =~ s{/+\z}{};
    return $base;
}

sub session_url {
    my ($base, $id) = @_;
    return "$base/?s=$id";
}

##----------------------------------------------------------------------
## Handlers

# Version and form settings for the admin page (R-VER-4, R-SIZE-2).
sub _info {
    return {
        version     => $BuzzBingo::VERSION,
        board_sizes => [ BuzzBingo::Options::allowed_sizes() ],
        size        => 0 + BuzzBingo::Config->get('size'),
    };
}

sub _create {
    my ($params, $req) = @_;
    my $o = BuzzBingo::Options::normalize($params);

    my $id = BuzzBingo::DB::txn(sub {
        my $dbh = shift;
        my $now = BuzzBingo::Util::now();
        for (1 .. 5) {    # a token collision is astronomically unlikely; retry anyway
            my $id = BuzzBingo::Util::new_token();
            my $n  = $dbh->do(
                'INSERT OR IGNORE INTO sessions (id, title, size, targets, sound, center_free, created)
                 VALUES (?, ?, ?, ?, ?, ?, ?)', undef,
                $id, $o->{title}, $o->{size}, BuzzBingo::DB::to_json($o->{targets}),
                $o->{sound}, $o->{center_free}, $now);
            return $id if $n > 0;
        }
        die "could not allocate a unique session id\n";
    });
    return { id => $id, url => session_url(base_url($req), $id) };
}

sub _list {
    my ($params, $req) = @_;
    my $rows = BuzzBingo::DB::dbh()->selectall_arrayref(
        q{SELECT s.id, s.title, s.size, s.sound, s.center_free, s.created, COUNT(p.name_key) AS players
          FROM sessions s LEFT JOIN players p ON p.session_id = s.id
          GROUP BY s.id
          ORDER BY s.created DESC, s.id}, { Slice => {} });
    my $base = base_url($req);
    return [ map { {    # spec §8.2: a bare array
        id      => $_->{id},
        title   => $_->{title},
        size    => 0 + $_->{size},
        sound   => $_->{sound} ? JSON::PP::true : JSON::PP::false,
        center_free => $_->{center_free} ? JSON::PP::true : JSON::PP::false,
        created => 0 + $_->{created},
        players => 0 + $_->{players},
        url     => session_url($base, $_->{id}),
    } } @$rows ];
}

# R-PRESET-4: all preset files (invalid ones are skipped and logged).
sub _presets { return BuzzBingo::Preset::load_all() }

# R-PRESET-6: an existing session's options as a preset (export).
sub _preset {
    my ($params) = @_;
    my $id = $params->{id};
    my $row;
    $row = BuzzBingo::DB::dbh()->selectrow_hashref(
        'SELECT title, size, targets, sound, center_free FROM sessions WHERE id = ?', undef, $id)
        if defined($id) && !ref($id) && $id =~ /\A[a-z0-9]{1,64}\z/;
    BuzzBingo::Error->throw(404, 'No such session') unless $row;
    return BuzzBingo::Preset::from_session($row);
}

sub _delete {
    my ($params) = @_;
    my $id = $params->{id};
    my $n = 0;
    $n = BuzzBingo::DB::dbh()->do('DELETE FROM sessions WHERE id = ?', undef, $id)
        if defined($id) && !ref($id) && $id =~ /\A[a-z0-9]{1,64}\z/;
    BuzzBingo::Error->throw(404, 'No such session') unless $n > 0;
    return { ok => JSON::PP::true };
}

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Admin - the admin JSON API

=head1 SYNOPSIS

  # www/admin/api.cgi (behind Apache Basic Auth)
  use BuzzBingo::Admin;
  Plack::Handler::CGI->new->run(BuzzBingo::Admin->to_app);

=head1 DESCRIPTION

The PSGI app behind F<www/admin/api.cgi>, with the actions C<info>, C<create>, C<list>,
C<delete>, C<presets> and C<preset>. See F<docs/http-api/admin.md> for parameters and
responses.

Authentication is Apache's job (Basic Auth on F<admin/>, R-ADM-1, D-04); this module has
no auth code. As a cheap CSRF guard, POST requests must carry the header
C<X-Requested-With: buzzbingo> (R-API-1), else 403.

=head1 FUNCTIONS

=over 4

=item BuzzBingo::Admin->to_app

Returns the PSGI app.

=item base_url($req)

Returns the app's public base URL without a trailing slash, e.g.
C<https://host/buzzbingo>: config C<base_url> if set, else derived from the request
(scheme, host and C<SCRIPT_NAME> minus the trailing F</admin/E<lt>scriptE<gt>>; D-18,
D-36).

=item session_url($base, $id)

Returns the shareable session URL C<E<lt>baseE<gt>/?s=E<lt>idE<gt>>.

=back

=cut
