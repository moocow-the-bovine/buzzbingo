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
