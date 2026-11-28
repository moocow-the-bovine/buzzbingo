#!/usr/bin/perl
# BuzzBingo admin API (spec §8.2), run as CGI by Apache behind Basic Auth (R-STACK-1a, R-ADM-1).
use strict;
use warnings;
use utf8;
use FindBin ();
use lib grep { -d } ("$FindBin::RealBin/../../lib", "$FindBin::RealBin/../../local/lib/perl5");
use Plack::Handler::CGI;
use BuzzBingo::Admin;

Plack::Handler::CGI->new->run(BuzzBingo::Admin->to_app);
