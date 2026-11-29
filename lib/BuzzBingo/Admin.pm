package BuzzBingo::Admin;
# Admin JSON API (spec §8.2): create, list, delete.
# Authentication is Apache's job (Basic Auth on admin/, R-ADM-1, D-04): no auth code here.
use strict;
use warnings;
use utf8;

use JSON::PP ();

use BuzzBingo;
use BuzzBingo::Config;
use BuzzBingo::DB;
use BuzzBingo::Error;
use BuzzBingo::Util;
use BuzzBingo::Web;

use constant CSRF_HEADER => 'X-Requested-With';
use constant CSRF_VALUE  => 'buzzbingo';

my %ROUTES = (
    info   => { method => 'GET',  handler => \&_info },
    create => { method => 'POST', handler => \&_create },
    list   => { method => 'GET',  handler => \&_list },
    delete => { method => 'POST', handler => \&_delete },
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

sub _allowed_sizes {
    my @sizes = grep { /\A[1-9][0-9]*\z/ } map { s/\s+//gr } split /,/, BuzzBingo::Config->get('board_sizes');
    die "BuzzBingo: config board_sizes has no valid size\n" unless @sizes;    # config error -> 500 + log
    return map { 0 + $_ } @sizes;
}

# Version and form settings for the admin page (R-VER-4, R-SIZE-2).
sub _info {
    return {
        version     => $BuzzBingo::VERSION,
        board_sizes => [ _allowed_sizes() ],
        size        => 0 + BuzzBingo::Config->get('size'),
    };
}

# normalize_options(\%params) -> {title, size, targets => [...], sound => 0|1, center_free => 0|1}
# Validates and normalizes the session options of `create` (and of preset files):
# missing values get their defaults; bad ones throw a 400 BuzzBingo::Error.
# `targets` is newline-separated text (R-ADM-3).
sub normalize_options {
    my $params = shift;
    my $size = defined $params->{size} ? BuzzBingo::Web::int_param($params, 'size')
                                       : 0 + BuzzBingo::Config->get('size');
    BuzzBingo::Error->throw(400, "Unsupported board size $size") unless grep { $_ == $size } _allowed_sizes();
    my %opts = (
        size        => $size,
        title       => BuzzBingo::Util::normalize_title($params->{title}),
        targets     => BuzzBingo::Util::normalize_targets($params->{targets}),
        sound       => defined $params->{sound} ? BuzzBingo::Web::bool_param($params, 'sound') : 0,
        center_free => defined $params->{center_free} ? BuzzBingo::Web::bool_param($params, 'center_free') : 0,
    );
    BuzzBingo::Error->throw(400, 'Center FREE needs an odd board size. Bzzz.')    # R-CFREE-1
        if $opts{center_free} && !($size % 2);
    return \%opts;
}

sub _create {
    my ($params, $req) = @_;
    my $o = normalize_options($params);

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
