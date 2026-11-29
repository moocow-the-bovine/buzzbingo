use strict;
use warnings;
use utf8;
use Test::More;

for my $module (qw(
    BuzzBingo
    BuzzBingo::Config
    BuzzBingo::Error
    BuzzBingo::Util
    BuzzBingo::Board
    BuzzBingo::DB
    BuzzBingo::Web
    BuzzBingo::Options
    BuzzBingo::Preset
    BuzzBingo::App
    BuzzBingo::Admin
)) {
    use_ok($module) or BAIL_OUT("$module does not compile");
}

done_testing;
