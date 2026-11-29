use strict;
use warnings;
use utf8;
use Test::More;

use BuzzBingo;

# R-VER-1/6: a three-part dotted version string.
like($BuzzBingo::VERSION, qr/\A\d+\.\d+\.\d+\z/, "version format ($BuzzBingo::VERSION)");
ok(eval { BuzzBingo->VERSION('0.0.1'); 1 }, 'usable with UNIVERSAL::VERSION') or diag $@;

done_testing;
