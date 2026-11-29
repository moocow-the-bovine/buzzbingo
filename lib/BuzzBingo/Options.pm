package BuzzBingo::Options;
# Session options (title, size, TARGETs, sound, center FREE): validation shared by the
# admin `create` action and by preset files (R-ADM-2/3, R-SIZE-1, R-CFREE-1, R-PRESET-3).
use strict;
use warnings;
use utf8;

use BuzzBingo::Config;
use BuzzBingo::Error;
use BuzzBingo::Util;
use BuzzBingo::Web;

# allowed_sizes() -> board sizes the admin may choose (config board_sizes).
# Dies (-> 500 + log) if the config has no valid size.
sub allowed_sizes {
    my @sizes = grep { /\A[1-9][0-9]*\z/ } map { s/\s+//gr } split /,/, BuzzBingo::Config->get('board_sizes');
    die "BuzzBingo: config board_sizes has no valid size\n" unless @sizes;
    return map { 0 + $_ } @sizes;
}

# normalize(\%params) -> {title, size, targets => [...], sound => 0|1, center_free => 0|1}
# Missing values get their defaults; bad ones throw a 400 BuzzBingo::Error.
# `targets` is newline-separated text (R-ADM-3).
sub normalize {
    my $params = shift;
    my $size = defined $params->{size} ? BuzzBingo::Web::int_param($params, 'size')
                                       : 0 + BuzzBingo::Config->get('size');
    BuzzBingo::Error->throw(400, "Unsupported board size $size") unless grep { $_ == $size } allowed_sizes();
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

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Options - validation of session options

=head1 SYNOPSIS

  use BuzzBingo::Options;
  my $opts = BuzzBingo::Options::normalize({ title => 'Sync', size => 5,
                                             targets => "a\nb", center_free => 1 });
  # { title => 'Sync', size => 5, targets => ['a', 'b'], sound => 0, center_free => 1 }

=head1 DESCRIPTION

The rules for a session's options, shared by the admin C<create> action and by preset
files (L<BuzzBingo::Preset>), so a preset can always create a valid session (D-53).

=head1 FUNCTIONS

=over 4

=item allowed_sizes()

Returns the board sizes the admin may choose (config C<board_sizes>, default
C<3,4,5>; R-SIZE-1). Dies with an internal error if the config contains no valid size.

=item normalize(\%params)

Validates and normalizes C<title>, C<size>, C<targets> (newline-separated text),
C<sound> and C<center_free> from C<%params> and returns
C<< { title, size, targets => [...], sound => 0|1, center_free => 0|1 } >>. Missing
values get their defaults (config C<default_title> and C<size>, no TARGETs, off, off).
Throws a 400 L<BuzzBingo::Error> for a size outside L</allowed_sizes()>, center FREE
with an even size (R-CFREE-1), non-boolean flags, and the text limits of
L<BuzzBingo::Util>.

=back

=cut
