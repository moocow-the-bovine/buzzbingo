use strict;
use warnings;
use utf8;
use Test::More;

use BuzzBingo::Board;

my @POOL = map { "target $_" } 1 .. 50;

for my $n (0, 5, 9, 50) {
    subtest "generate with $n targets" => sub {
        my @targets = @POOL[ 0 .. $n - 1 ];
        my $cells   = BuzzBingo::Board::generate(3, \@targets);
        is(scalar @$cells, 9, '9 cells');

        my @free  = grep { $_->{free} } @$cells;
        my @texts = map { $_->{text} } grep { !$_->{free} } @$cells;
        my $expect_free = $n >= 9 ? 0 : 9 - $n;
        is(scalar @free, $expect_free, "$expect_free FREE cells");
        ok(!grep({ defined $_->{text} } @free), 'FREE cells have no text');

        my %count;
        $count{$_}++ for @texts;
        ok(!grep({ $_ > 1 } values %count), 'no repeated target');
        my %pool = map { $_ => 1 } @targets;
        ok(!grep({ !$pool{$_} } @texts), 'all texts come from the targets');
        is(scalar @texts, ($n >= 9 ? 9 : $n), 'all targets used if they fit');

        my $called = BuzzBingo::Board::initial_called($cells);
        is_deeply([ map { $called->[$_] ? 1 : 0 } 0 .. 8 ],
                  [ map { $cells->[$_]{free} ? 1 : 0 } 0 .. 8 ],
                  'initial_called matches FREE positions');
    };
}

subtest 'randomness sanity' => sub {
    my (%free_patterns, %subsets);
    for (1 .. 50) {
        my $cells = BuzzBingo::Board::generate(3, [ @POOL[ 0 .. 4 ] ]);
        $free_patterns{ join '', map { $_->{free} ? 1 : 0 } @$cells }++;
        my $big = BuzzBingo::Board::generate(3, \@POOL);
        $subsets{ join ',', sort map { $_->{text} } @$big }++;
    }
    cmp_ok(scalar keys %free_patterns, '>', 1, 'FREE positions vary');
    cmp_ok(scalar keys %subsets, '>', 1, 'target subsets vary');
};

subtest 'lines' => sub {
    my $lines = BuzzBingo::Board::lines(3);
    is(scalar @$lines, 8, '3x3 has 8 lines');
    my %got = map { join(',', @$_) => 1 } @$lines;
    for my $expect (split ' ', '0,1,2 3,4,5 6,7,8 0,3,6 1,4,7 2,5,8 0,4,8 2,4,6') {
        ok($got{$expect}, "line $expect");
    }
    is(scalar @{ BuzzBingo::Board::lines(4) }, 10, '4x4 has 10 lines');
    ok(!eval { BuzzBingo::Board::lines(0); 1 }, 'size 0 dies');
    ok(!eval { BuzzBingo::Board::generate('3x', []); 1 }, 'bogus size dies');
};

subtest 'complete_lines' => sub {
    my $board = sub { my %on = map { $_ => 1 } @_; [ map { $on{$_} ? 1 : 0 } 0 .. 8 ] };
    is(BuzzBingo::Board::complete_lines(3, $board->()), 0, 'empty');
    is(BuzzBingo::Board::complete_lines(3, $board->(0, 1)), 0, 'partial row');
    is(BuzzBingo::Board::complete_lines(3, $board->(3, 4, 5)), 1, 'row');
    is(BuzzBingo::Board::complete_lines(3, $board->(2, 5, 8)), 1, 'column');
    is(BuzzBingo::Board::complete_lines(3, $board->(2, 4, 6)), 1, 'anti-diagonal');
    is(BuzzBingo::Board::complete_lines(3, $board->(0, 1, 2, 4, 8)), 2, 'row + diagonal');
    is(BuzzBingo::Board::complete_lines(3, $board->(0 .. 8)), 8, 'full board');
    ok(!eval { BuzzBingo::Board::complete_lines(3, [1, 1]); 1 }, 'wrong length dies');
};

done_testing;
