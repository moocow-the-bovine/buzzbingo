package BuzzBingo::Board;
# Pure board logic: generation (R-BOARD-*), lines and BINGO detection (R-BINGO-1).
use strict;
use warnings;
use utf8;

use JSON::PP ();
use List::Util ();

use BuzzBingo::Util;

sub _check_size {
    my $size = shift;
    die "BuzzBingo::Board: invalid size '" . ($size // 'undef') . "'\n"
        unless defined $size && $size =~ /\A[1-9][0-9]*\z/;
    return $size;
}

# generate($size, \@targets, %opts) -> [ {text => $t, free => false} | {text => undef, free => true}, ... ]
# Uses a random subset if there are more TARGETS than cells, pads with FREE cells
# if there are fewer, and shuffles the result. @targets must already be distinct.
# With center_free => 1 (odd sizes only) the center cell is always FREE and the
# other cells are filled the same way (R-CFREE-2).
sub generate {
    my ($size, $targets, %opts) = @_;
    my $ncells = _check_size($size)**2;
    my $center;
    if ($opts{center_free}) {
        die "BuzzBingo::Board: center_free needs an odd size, got $size\n" unless $size % 2;
        $center = ($ncells - 1) / 2;
    }
    my $slots = defined $center ? $ncells - 1 : $ncells;
    BuzzBingo::Util::seed_rng();
    my @picked = List::Util::shuffle(@{ $targets || [] });
    splice(@picked, $slots) if @picked > $slots;
    my @cells = List::Util::shuffle(
        (map { { text => $_, free => JSON::PP::false } } @picked),
        (map { _free() } 1 .. ($slots - @picked)),
    );
    splice(@cells, $center, 0, _free()) if defined $center;
    return \@cells;
}

sub _free { return { text => undef, free => JSON::PP::true } }

# FREE cells start out called (R-BOARD-4).
sub initial_called {
    my $cells = shift;
    return [ map { $_->{free} ? JSON::PP::true : JSON::PP::false } @$cells ];
}

# lines($size) -> [ [idx, ...], ... ]: N rows, N columns, 2 diagonals.
my %LINES;
sub lines {
    my $n = _check_size(shift);
    return $LINES{$n} ||= do {
        my @lines;
        for my $i (0 .. $n - 1) {
            push @lines, [ map { $i * $n + $_ } 0 .. $n - 1 ];    # row i
            push @lines, [ map { $_ * $n + $i } 0 .. $n - 1 ];    # column i
        }
        push @lines, [ map { $_ * $n + $_ } 0 .. $n - 1 ];            # main diagonal
        push @lines, [ map { $_ * $n + ($n - 1 - $_) } 0 .. $n - 1 ]; # anti-diagonal
        \@lines;
    };
}

# complete_lines($size, \@called) -> number of fully called lines.
sub complete_lines {
    my ($size, $called) = @_;
    my $lines = lines($size);
    die "BuzzBingo::Board: called list has wrong length\n"
        unless @$called == $size * $size;
    return scalar grep { my $line = $_; !grep { !$called->[$_] } @$line } @$lines;
}

1;
