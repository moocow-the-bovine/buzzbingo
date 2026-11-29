package BuzzBingo::Web;
# Shared PSGI plumbing for the player and admin APIs: parameter parsing, action
# dispatch, error mapping (D-29), request size limit.
use strict;
use warnings;
use utf8;

use Encode ();
use JSON::PP ();
use Plack::Request;
use Scalar::Util ();

use BuzzBingo;
use BuzzBingo::Error;
use BuzzBingo::Util;

use constant MAX_BODY       => 64 * 1024;
use constant VERSION_HEADER => 'X-BuzzBingo-Version';

# dispatch(\%routes, %opts) -> PSGI app
#   %routes: action => { method => 'GET'|'POST', handler => sub (\%params, $req) { ... return \%data } }
#   %opts:   before => sub ($req, $route) { ... }   # e.g. CSRF check; may throw BuzzBingo::Error
sub dispatch {
    my ($routes, %opts) = @_;
    my $app = _dispatch($routes, %opts);
    return sub {    # every response, errors included, carries the app version (R-VER-3)
        my $res = $app->(@_);
        push @{ $res->[1] }, VERSION_HEADER, $BuzzBingo::VERSION;
        return $res;
    };
}

sub _dispatch {
    my ($routes, %opts) = @_;
    return sub {
        my $env = shift;
        my $req = Plack::Request->new($env);
        my $res = eval {
            my $params = _params($req);
            my $action = $params->{action};
            $action = '' if !defined($action) || ref($action);
            my $route = $routes->{$action}
                or BuzzBingo::Error->throw(400, "Unknown action '" . substr($action, 0, 40) . "'");
            BuzzBingo::Error->throw(405, "Action '$action' needs $route->{method}")
                unless $req->method eq $route->{method};
            $opts{before}->($req, $route) if $opts{before};
            BuzzBingo::Util::json_response(200, $route->{handler}->($params, $req));
        };
        return $res if $res;

        my $err = $@;
        if (Scalar::Util::blessed($err) && $err->isa('BuzzBingo::Error')) {
            return BuzzBingo::Util::json_error($err->status, $err->message);
        }
        chomp $err;
        my $msg = "BuzzBingo: internal error in " . ($env->{SCRIPT_NAME} // '') . ": $err\n";
        utf8::encode($msg) if utf8::is_utf8($msg);    # no "Wide character" warnings in the log
        print STDERR $msg;
        return BuzzBingo::Util::json_error(500, 'Internal error. The bees are confused.');
    };
}

# Query parameters (UTF-8 decoded), overlaid with the JSON object body for POST.
sub _params {
    my $req = shift;
    my %params;
    my $query = $req->query_parameters;
    for my $key (keys %$query) {
        $params{ _decode($key) } = _decode($query->{$key});    # last value wins
    }
    if ($req->method eq 'POST') {
        my $body = _body($req);
        @params{ keys %$body } = values %$body;
    }
    return \%params;
}

sub _decode {
    my $bytes = shift;
    my $copy  = $bytes;    # Encode with FB_CROAK may modify its input
    my $str   = eval { Encode::decode('UTF-8', $copy, Encode::FB_CROAK) };
    BuzzBingo::Error->throw(400, 'Invalid UTF-8 in request') unless defined $str;
    return $str;
}

sub _body {
    my $req = shift;
    my $too_big = 'Request too large. Fewer buzzwords, please.';
    BuzzBingo::Error->throw(413, $too_big)
        if ($req->content_length // 0) > MAX_BODY;
    my $content = $req->content;
    BuzzBingo::Error->throw(413, $too_big) if length($content) > MAX_BODY;
    return {} if $content !~ /\S/;
    my $data = eval { BuzzBingo::Util::json()->decode($content) };
    BuzzBingo::Error->throw(400, 'Malformed JSON in request body') unless defined $data;
    BuzzBingo::Error->throw(400, 'Request body must be a JSON object') unless ref($data) eq 'HASH';
    return $data;
}

# Parameter helpers for handlers -----------------------------------------------------

# Non-negative integer (index), or 400.
sub int_param {
    my ($params, $key) = @_;
    my $v = $params->{$key};
    BuzzBingo::Error->throw(400, "Parameter '$key' must be a non-negative integer")
        unless defined($v) && !ref($v) && $v =~ /\A[0-9]{1,9}\z/;
    return 0 + $v;
}

# Non-negative number (timestamp), or 400.
sub num_param {
    my ($params, $key) = @_;
    my $v = $params->{$key};
    BuzzBingo::Error->throw(400, "Parameter '$key' must be a number")
        unless defined($v) && !ref($v) && $v =~ /\A[0-9]{1,15}(?:\.[0-9]{1,6})?\z/;
    return 0 + $v;
}

# JSON boolean (or 0/1), or 400.
sub bool_param {
    my ($params, $key) = @_;
    my $v = $params->{$key};
    return $v ? 1 : 0 if JSON::PP::is_bool($v);
    return 0 + $v if defined($v) && !ref($v) && $v =~ /\A[01]\z/;
    BuzzBingo::Error->throw(400, "Parameter '$key' must be true or false");
}

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Web - shared PSGI plumbing for the JSON APIs

=head1 SYNOPSIS

  use BuzzBingo::Web;
  my %ROUTES = (
      poll => { method => 'GET',  handler => \&_poll },
      cell => { method => 'POST', handler => \&_cell },
  );
  sub to_app { return BuzzBingo::Web::dispatch(\%ROUTES) }

  sub _cell {
      my ($params, $req) = @_;
      my $index = BuzzBingo::Web::int_param($params, 'index');
      ...
      return { ... };    # sent as JSON with status 200
  }

=head1 DESCRIPTION

Both APIs take an C<action> query parameter and return JSON (D-34). This module parses
parameters (UTF-8 query string, overlaid for POST by a JSON object body of at most
64 KiB), dispatches to the action's handler, and maps errors:
L<BuzzBingo::Error> to its status, anything else to a generic 500 with the details on
STDERR. Every response, errors included, carries the header
C<X-BuzzBingo-Version> (R-VER-3).

=head1 FUNCTIONS

=over 4

=item dispatch(\%routes, %opts)

Returns a PSGI app. C<%routes> maps action names to
C<< { method => 'GET'|'POST', handler => sub ($params, $req) { ... } } >>; the handler
returns a data structure to send as JSON. Unknown actions give 400, the wrong HTTP
method 405, invalid UTF-8 or malformed JSON 400, too large bodies 413. Option
C<before =E<gt> sub ($req, $route) { ... }> runs before the handler and may throw a
L<BuzzBingo::Error> (used for the admin CSRF check).

=item int_param(\%params, $key)

Returns C<< $params->{$key} >> as a non-negative integer (at most 9 digits), or throws a
400 L<BuzzBingo::Error>.

=item num_param(\%params, $key)

Returns C<< $params->{$key} >> as a non-negative number (a timestamp, up to 6 decimals),
or throws a 400.

=item bool_param(\%params, $key)

Returns C<< $params->{$key} >> as 1 or 0: accepts JSON booleans and C<0>/C<1>, else
throws a 400.

=back

=cut
