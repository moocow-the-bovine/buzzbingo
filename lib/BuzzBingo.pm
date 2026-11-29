package BuzzBingo;
# App version (R-VER-1, D-44): the single source of truth. Bump once per feature branch.
use strict;
use warnings;
use utf8;

our $VERSION = '0.0.1';

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo - multi-player buzzword bingo for meetings (app version)

=head1 SYNOPSIS

  use BuzzBingo;
  print "BuzzBingo v$BuzzBingo::VERSION\n";

=head1 DESCRIPTION

This module only holds the app version, C<$BuzzBingo::VERSION> (a three-part dotted
string such as C<0.0.1>). It is the single source of the version: the APIs send it in
the C<X-BuzzBingo-Version> header and in the player C<session> and admin C<info>
responses, and both pages show it in their footer. Every feature branch bumps it once
before it is merged to C<main> (see F<README.md>, "Versioning").

=head2 Modules

=over 4

=item L<BuzzBingo::Config>

Settings with defaults, each overridable by a C<BUZZBINGO_*> environment variable.

=item L<BuzzBingo::Error>

User-facing errors that carry an HTTP status.

=item L<BuzzBingo::Util>

Input normalization, tokens, randomness, the clock, JSON responses.

=item L<BuzzBingo::Board>

Board generation, lines and BINGO detection.

=item L<BuzzBingo::DB>

SQLite connection, schema bootstrap and migrations, transactions, JSON columns.

=item L<BuzzBingo::Web>

Shared PSGI plumbing: action dispatch, parameters, error mapping, version header.

=item L<BuzzBingo::Options>

Validation of session options (title, size, TARGETs, sound, center FREE).

=item L<BuzzBingo::Preset>

Session presets: JSON files in the preset directory, and session export.

=item L<BuzzBingo::App>

The player JSON API (F<www/api.cgi>).

=item L<BuzzBingo::Admin>

The admin JSON API (F<www/admin/api.cgi>).

=back

=head1 SEE ALSO

F<README.md> (installation, configuration, development),
F<docs/http-api/> (HTTP API reference),
F<tasks/initial-build/spec.md> and F<tasks/*/spec.md> (specifications),
F<tasks/*/context.md> (decision log).

=cut
