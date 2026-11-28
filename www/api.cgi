#!/usr/bin/perl
# BuzzBingo player API (spec §8.1), run as CGI by Apache (R-STACK-1a).
use strict;
use warnings;
use utf8;
use FindBin ();
use lib grep { -d } ("$FindBin::RealBin/../lib", "$FindBin::RealBin/../local/lib/perl5");
use Plack::Handler::CGI;
use BuzzBingo::App;

Plack::Handler::CGI->new->run(BuzzBingo::App->to_app);
