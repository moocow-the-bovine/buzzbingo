package BuzzBingo::Error;
# User-facing error: carries an HTTP status and a message safe to show to clients.
# Anything else that dies is treated as an internal error (500) by the apps.
use strict;
use warnings;
use utf8;

use overload '""' => sub { $_[0]->message }, fallback => 1;

sub new {
    my ($class, $status, $message) = @_;
    return bless { status => $status || 400, message => $message // 'Bad request' }, $class;
}

# BuzzBingo::Error->throw($status, $message)
sub throw {
    my $class = shift;
    die $class->new(@_);
}

sub status  { return $_[0]{status} }
sub message { return $_[0]{message} }

1;
