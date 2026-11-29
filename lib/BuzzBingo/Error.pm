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

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Error - user-facing errors with an HTTP status

=head1 SYNOPSIS

  use BuzzBingo::Error;
  BuzzBingo::Error->throw(404, 'No such session.');

  # in a handler wrapper:
  if (Scalar::Util::blessed($@) && $@->isa('BuzzBingo::Error')) {
      ... $@->status, $@->message ...
  }

=head1 DESCRIPTION

An exception object for errors whose message is safe to show to clients. The PSGI
apps (see L<BuzzBingo::Web>) turn it into a JSON error response with its status; any
other C<die> becomes a generic 500 with the details only on STDERR (D-29). The object
stringifies to its message.

=head1 METHODS

=over 4

=item BuzzBingo::Error->new($status, $message)

Constructor. C<$status> defaults to 400, C<$message> to C<'Bad request'>.

=item BuzzBingo::Error->throw($status, $message)

Creates the error and C<die>s with it.

=item $err->status

The HTTP status code.

=item $err->message

The message for the client.

=back

=cut
