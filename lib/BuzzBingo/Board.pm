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

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Board - board generation, lines and BINGO detection

=head1 SYNOPSIS

  use BuzzBingo::Board;
  my $cells  = BuzzBingo::Board::generate(5, \@targets, center_free => 1);
  my $called = BuzzBingo::Board::initial_called($cells);
  my $n      = BuzzBingo::Board::complete_lines(5, $called);

=head1 DESCRIPTION

Pure board logic, without database or HTTP. A board of size N has N*N cells in row-major
order; each cell is C<{text =E<gt> $target, free =E<gt> false}> or
C<{text =E<gt> undef, free =E<gt> true}> (JSON::PP booleans). Invalid sizes (anything
but a positive integer) make every function that takes a C<$size> die with an internal
error.

=head1 FUNCTIONS

=over 4

=item generate($size, \@targets, %opts)

Returns a new random board (arrayref of cells) for the distinct TARGETs C<@targets>:
a random subset if there are more TARGETs than cells, all of them padded with FREE
cells if there are fewer, shuffled (R-BOARD-1/2). With C<center_free =E<gt> 1> the
center cell is always FREE and the other cells are filled the same way (R-CFREE-2);
this dies for an even C<$size>.

=item initial_called(\@cells)

Returns the initial CALLED state for C<@cells>: FREE cells are called, all others not
(R-BOARD-4).

=item lines($size)

Returns all LINEs of a board as arrayrefs of cell indexes: N rows, N columns and the two
diagonals (cached per size).

=item complete_lines($size, \@called)

Returns the number of LINEs whose cells are all called. Dies if C<@called> doesn't have
N*N entries.

=back

=cut
