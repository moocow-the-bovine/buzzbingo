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
