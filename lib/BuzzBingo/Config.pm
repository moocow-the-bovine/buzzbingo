package BuzzBingo::Config;
# Settings with sane defaults, each overridable via BUZZBINGO_<KEY> (R-DEPLOY-5, D-18).
use strict;
use warnings;
use utf8;

use Cwd ();
use File::Basename ();
use File::Spec;

# lib/BuzzBingo/Config.pm -> app root is two levels up from this file's directory
my $ROOT = Cwd::abs_path(
    File::Spec->catdir(File::Basename::dirname(__FILE__), File::Spec->updir, File::Spec->updir)
);

my %DEFAULTS = (
    data_dir       => File::Spec->catdir($ROOT, 'data'),
    db_file        => 'buzzbingo.sqlite',
    poll_ms        => 2000,
    debounce_s     => 5,
    size           => 3,       # default board size
    board_sizes    => '3,4,5', # comma-separated sizes the admin may choose (R-SIZE-1)
    max_targets    => 200,
    max_target_len => 100,
    max_name_len   => 40,
    max_title_len  => 100,
    default_title  => 'BuzzBingo',
    base_url       => undef,
    preset_dir     => File::Spec->catdir($ROOT, 'presets'),    # R-PRESET-1
);

sub app_root { return $ROOT }

sub all_keys { return sort keys %DEFAULTS }

# BuzzBingo::Config->get($key): %ENV is consulted on every call, so tests can change it.
sub get {
    my ($class, $key) = @_;
    die "BuzzBingo::Config: unknown key '$key'\n" unless exists $DEFAULTS{$key};
    my $env = 'BUZZBINGO_' . uc($key);
    return $ENV{$env} if defined $ENV{$env} && length $ENV{$env};
    return $DEFAULTS{$key};
}

sub db_path {
    my $class = shift;
    return File::Spec->catfile($class->get('data_dir'), $class->get('db_file'));
}

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Config - settings with defaults and environment overrides

=head1 SYNOPSIS

  use BuzzBingo::Config;
  my $poll_ms = BuzzBingo::Config->get('poll_ms');
  my $db      = BuzzBingo::Config->db_path;

=head1 DESCRIPTION

All settings have defaults here and can be overridden by an environment variable
C<BUZZBINGO_E<lt>KEYE<gt>> (key upper-cased, e.g. C<BUZZBINGO_POLL_MS>). Under Apache
these are C<SetEnv> lines; for C<plackup> and tests, plain environment variables.
C<%ENV> is consulted on every call, so tests can change settings with C<local $ENV{...}>.
An empty variable counts as unset.

Keys: C<data_dir>, C<db_file>, C<poll_ms>, C<debounce_s>, C<size> (default board
size), C<board_sizes> (comma-separated allowed sizes), C<max_targets>,
C<max_target_len>, C<max_name_len>, C<max_title_len>, C<default_title>, C<base_url>,
C<preset_dir>. F<README.md> has the table with defaults and meanings.

=head1 FUNCTIONS

=over 4

=item BuzzBingo::Config->get($key)

Returns the setting C<$key>: the environment override if set and non-empty, else the
default (which may be C<undef>, as for C<base_url>). Dies (an internal error, not a
L<BuzzBingo::Error>) for an unknown key.

=item BuzzBingo::Config->db_path

Returns the full path of the SQLite database: C<data_dir> joined with C<db_file>.

=item app_root()

Returns the absolute path of the app's checkout (two levels above this file).

=item all_keys()

Returns the sorted list of all setting keys.

=back

=cut
