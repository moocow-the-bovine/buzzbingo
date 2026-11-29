package BuzzBingo::Util;
# Input normalization, tokens, randomness, JSON responses, clock.
use strict;
use warnings;
use utf8;
use feature qw(fc);

use JSON::PP ();
use Time::HiRes ();

use BuzzBingo::Config;
use BuzzBingo::Error;

# NB: nothing is exported on purpose. In particular now() must always be called
# fully qualified as BuzzBingo::Util::now() so tests can override it (D-24).

##----------------------------------------------------------------------
## Clock

# Rounded to milliseconds (D-30): JSON::PP prints floats with ~15 significant digits, so
# full Time::HiRes precision would not survive the client round trip of the poll cursor.
sub now { return ms(Time::HiRes::time()) }

# Round a timestamp (or now + debounce) to milliseconds.
sub ms { return 0 + sprintf('%.3f', $_[0]) }

##----------------------------------------------------------------------
## Text normalization

# Invisible troublemakers: zero-width space, word joiner, BOM, bidi embeddings/overrides/isolates.
# (Other format chars such as U+200D ZWJ are kept: emoji sequences need them.)
my $INVISIBLE = qr/[\x{200B}\x{2060}\x{FEFF}\x{202A}-\x{202E}\x{2066}-\x{2069}]/;

# Trim, map control characters to spaces, drop invisible chars, collapse (Unicode) whitespace.
# Non-string input (e.g. a JSON array/object/boolean from a request body) is a 400.
sub normalize_ws {
    my $s = shift;
    $s = '' unless defined $s;
    BuzzBingo::Error->throw(400, 'Expected a text value') if ref $s;
    $s =~ s/\p{Cc}/ /g;
    $s =~ s/$INVISIBLE//g;
    $s =~ s/\s+/ /gu;
    $s =~ s/^ //;
    $s =~ s/ $//;
    return $s;
}

# Newline-separated TARGET text -> arrayref of distinct TARGETs (R-ADM-3).
# Dies with a 400 BuzzBingo::Error on limit violations.
sub normalize_targets {
    my $text = shift;
    $text = '' unless defined $text;
    BuzzBingo::Error->throw(400, 'Expected targets as text') if ref $text;
    my $max_len   = BuzzBingo::Config->get('max_target_len');
    my $max_count = BuzzBingo::Config->get('max_targets');
    my (@targets, %seen);
    for my $line (split /\R/, $text) {
        my $t = normalize_ws($line);
        next if $t eq '' || $seen{ fc $t }++;
        BuzzBingo::Error->throw(400, "Target too long (max $max_len characters): "
                                     . substr($t, 0, 30) . '…')
            if length($t) > $max_len;
        push @targets, $t;
        # bail out early: don't normalize megabytes of input just to reject it
        BuzzBingo::Error->throw(400, "Too many targets (max $max_count)")
            if @targets > $max_count;
    }
    return \@targets;
}

# Player name -> ($display, $key) (R-LOGIN-2). Dies with a 400 on invalid names.
sub normalize_name {
    my $display = normalize_ws(shift);
    my $max     = BuzzBingo::Config->get('max_name_len');
    BuzzBingo::Error->throw(400, 'Please enter a name. Even bees have names.')
        if $display eq '';
    BuzzBingo::Error->throw(400, "Name too long (max $max characters)")
        if length($display) > $max;
    return ($display, fc $display);
}

# Optional session title -> normalized title or the default.
sub normalize_title {
    my $title = normalize_ws(shift);
    my $max   = BuzzBingo::Config->get('max_title_len');
    return BuzzBingo::Config->get('default_title') if $title eq '';
    BuzzBingo::Error->throw(400, "Title too long (max $max characters)")
        if length($title) > $max;
    return $title;
}

##----------------------------------------------------------------------
## Randomness

sub random_bytes {
    my $n = shift;
    open(my $fh, '<:raw', '/dev/urandom') or die "cannot open /dev/urandom: $!";
    my $buf = '';
    while (length($buf) < $n) {
        my $got = read($fh, $buf, $n - length($buf), length($buf));
        die "cannot read /dev/urandom: $!" unless $got;
    }
    close $fh;
    return $buf;
}

my @TOKEN_CHARS = ('a' .. 'z', '0' .. '9');    # 36 chars

# 12 random chars from [a-z0-9] (R-SESS-1); rejection sampling avoids modulo bias.
sub new_token {
    my $len   = shift || 12;
    my $limit = 256 - (256 % @TOKEN_CHARS);    # 252
    my $token = '';
    while (length($token) < $len) {
        for my $byte (unpack 'C*', random_bytes(2 * $len)) {
            next if $byte >= $limit;
            $token .= $TOKEN_CHARS[ $byte % @TOKEN_CHARS ];
            last if length($token) == $len;
        }
    }
    return $token;
}

# Seed perl's RNG (used by List::Util::shuffle) from /dev/urandom, once per process (R-BOARD-2).
my $SEEDED;
sub seed_rng {
    return if $SEEDED && !$_[0];
    srand(unpack 'L', random_bytes(4));
    $SEEDED = 1;
    return;
}

##----------------------------------------------------------------------
## JSON

my $JSON = JSON::PP->new->utf8->canonical;    # bytes <-> data (HTTP bodies)

sub json { return $JSON }

my @JSON_HEADERS = (
    'Content-Type'  => 'application/json; charset=utf-8',
    'Cache-Control' => 'no-store',
);

# PSGI response triple with a JSON body.
sub json_response {
    my ($status, $data) = @_;
    return [ $status, [@JSON_HEADERS], [ $JSON->encode($data) ] ];
}

sub json_error {
    my ($status, $message) = @_;
    return json_response($status, { error => $message });
}

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Util - input normalization, tokens, randomness, clock, JSON responses

=head1 SYNOPSIS

  use BuzzBingo::Util;
  my $t = BuzzBingo::Util::now();                       # always fully qualified!
  my ($display, $key) = BuzzBingo::Util::normalize_name("  Straße ");
  my $targets = BuzzBingo::Util::normalize_targets("a\nb\nA\n");   # ['a', 'b']
  return BuzzBingo::Util::json_response(200, { ok => JSON::PP::true });

=head1 DESCRIPTION

Small helpers shared by the apps. Nothing is exported; in particular
C<BuzzBingo::Util::now()> must always be called fully qualified, so tests can replace
it with a fake clock (D-24).

=head1 FUNCTIONS

=head2 Clock

=over 4

=item now()

The current time in epoch seconds, rounded to milliseconds (D-30).

=item ms($t)

Rounds the timestamp C<$t> to milliseconds and returns it as a number.

=back

=head2 Text normalization

All of these throw a 400 L<BuzzBingo::Error> for non-string input (e.g. a JSON array,
object or boolean from a request body).

=over 4

=item normalize_ws($text)

Trims, maps control characters to spaces, removes invisible characters (zero-width
space, word joiner, BOM, bidi controls; D-32) and collapses whitespace. C<undef>
becomes C<''>.

=item normalize_targets($text)

Splits newline-separated TARGET text into an arrayref of distinct, normalized TARGETs
(case-insensitive duplicates dropped, first spelling wins; empty lines dropped;
R-ADM-3). Throws a 400 for a TARGET longer than C<max_target_len> or more than
C<max_targets> TARGETs.

=item normalize_name($name)

Returns C<($display, $key)>: the normalized display name and its case-folded key
(R-LOGIN-2). Throws a 400 for an empty or too long (C<max_name_len>) name.

=item normalize_title($title)

Returns the normalized title, or the C<default_title> if it is empty. Throws a 400 if
longer than C<max_title_len>.

=back

=head2 Randomness

=over 4

=item random_bytes($n)

Returns C<$n> bytes from F</dev/urandom>. Dies (internal error) if that fails.

=item new_token($length)

Returns a random token of C<$length> (default 12) characters from C<[a-z0-9]>,
without modulo bias (R-SESS-1).

=item seed_rng($force)

Seeds Perl's RNG (used by C<List::Util::shuffle>) from F</dev/urandom>, once per
process unless C<$force> is true (R-BOARD-2).

=back

=head2 JSON

=over 4

=item json()

The shared L<JSON::PP> object for HTTP bodies (UTF-8 bytes, canonical key order).

=item json_response($status, $data)

Returns a PSGI response triple with C<$data> as JSON body and the headers
C<Content-Type: application/json; charset=utf-8> and C<Cache-Control: no-store>.

=item json_error($status, $message)

Returns a JSON error response C<{"error": $message}> with C<$status>.

=back

=cut
