package BuzzBingo::Preset;
# Session presets: JSON files in the preset directory (R-PRESET-*, D-49).
# Read-only: presets are never written by the app. Validation is the same as `create`'s
# (BuzzBingo::Options::normalize), so a preset always creates a valid session.
use strict;
use warnings;
use utf8;
use feature qw(fc);

use Encode ();
use File::Spec;
use JSON::PP ();
use Scalar::Util ();

use BuzzBingo::Config;
use BuzzBingo::DB;
use BuzzBingo::Error;
use BuzzBingo::Options;

use constant MAX_FILE => 64 * 1024;

my $JSON = JSON::PP->new->utf8;

# load_all() -> [ {name, title, size, targets => [...], sound, center_free}, ... ]
# Sorted by name (case-insensitive). Unreadable or invalid files are skipped with a
# warning on STDERR; a missing directory means no presets.
sub load_all {
    my $dir = BuzzBingo::Config->get('preset_dir');
    return [] unless -d $dir;
    my $dh;
    unless (opendir($dh, $dir)) {
        warn "BuzzBingo: cannot read preset directory $dir: $!\n";
        return [];
    }
    my @files = grep { /\.json\z/ && !/\A\./ } readdir $dh;
    closedir $dh;

    my @presets;
    for my $file (@files) {
        my $path = File::Spec->catfile($dir, $file);
        next unless -f $path;    # no subdirectories etc.
        my $preset = eval { load_file($path) };
        unless ($preset) {
            my $err = $@;
            $err = $err->message if Scalar::Util::blessed($err) && $err->isa('BuzzBingo::Error');
            chomp $err;
            my $msg = "BuzzBingo: skipping preset $path: $err\n";
            utf8::encode($msg) if utf8::is_utf8($msg);
            warn $msg;
            next;
        }
        my $name = Encode::decode('UTF-8', $file =~ s/\.json\z//r);    # file names are bytes
        push @presets, { name => $name, %$preset };
    }
    return [ sort { fc($a->{name}) cmp fc($b->{name}) or $a->{name} cmp $b->{name} } @presets ];
}

# load_file($path) -> {title, size, targets => [...], sound, center_free}
# Dies with a reason (string or BuzzBingo::Error) if the file is unusable.
sub load_file {
    my $path = shift;
    my $bytes = -s $path;
    die "too large (max " . MAX_FILE . " bytes)\n" if defined $bytes && $bytes > MAX_FILE;
    open(my $fh, '<:raw', $path) or die "cannot read: $!\n";
    my $content = do { local $/; <$fh> };
    close $fh;
    $content =~ s/\A\xEF\xBB\xBF//;    # tolerate a UTF-8 BOM
    my $data;
    eval { $data = $JSON->decode($content); 1 } or die "not valid JSON\n";    # (no file contents in the log)
    die "not a JSON object\n" unless ref($data) eq 'HASH';
    return from_data($data);
}

# from_data(\%data) -> normalized preset (see load_file). Missing keys get the create
# form's defaults, unknown keys are ignored (R-PRESET-2/3).
sub from_data {
    my $data = shift;
    my %params;
    for my $key (qw(title size sound center_free)) {
        $params{$key} = $data->{$key} if defined $data->{$key};
    }
    my $targets = $data->{targets} // [];
    die "targets must be an array of strings\n"
        unless ref($targets) eq 'ARRAY' && !grep { !defined($_) || ref($_) } @$targets;
    $params{targets} = join "\n", @$targets;
    return _client(BuzzBingo::Options::normalize(\%params));
}

# from_session($row) -> the preset for a sessions row (R-PRESET-6).
sub from_session {
    my $row = shift;
    return _client({
        title       => $row->{title},
        size        => $row->{size},
        targets     => BuzzBingo::DB::from_json($row->{targets}),
        sound       => $row->{sound},
        center_free => $row->{center_free},
    });
}

sub _client {
    my $o = shift;
    return {
        title       => $o->{title},
        size        => 0 + $o->{size},
        targets     => [ @{ $o->{targets} } ],
        sound       => $o->{sound}       ? JSON::PP::true : JSON::PP::false,
        center_free => $o->{center_free} ? JSON::PP::true : JSON::PP::false,
    };
}

1;

__END__

=encoding utf8

=head1 NAME

BuzzBingo::Preset - session presets as JSON files

=head1 SYNOPSIS

  use BuzzBingo::Preset;
  my $presets = BuzzBingo::Preset::load_all();      # [{name, title, size, targets, ...}, ...]
  my $preset  = BuzzBingo::Preset::from_session($sessions_row);

=head1 DESCRIPTION

Presets are JSON files C<E<lt>nameE<gt>.json> in the preset directory (config
C<preset_dir>, default F<presets/> in the checkout; R-PRESET-1), each an object with
the optional keys C<title>, C<size>, C<targets> (array of strings), C<sound> and
C<center_free> (R-PRESET-2). They are validated like the admin C<create> action
(L<BuzzBingo::Options>). The app never writes presets; the admin page shows existing
sessions as preset JSON for copy & paste (R-PRESET-6).

Presets are returned as
C<< { title, size, targets => [...], sound, center_free } >> with JSON::PP booleans;
L</load_all()> adds the C<name>.

=head1 FUNCTIONS

=over 4

=item load_all()

Returns all valid presets, sorted by name (case-insensitive). Ignores files whose name
starts with C<.>, files not ending in C<.json> and anything that isn't a plain file.
Unreadable or invalid files are skipped with a warning on STDERR naming the file and
the reason (R-PRESET-3). A missing directory means no presets.

=item load_file($path)

Reads, decodes (UTF-8, a leading BOM is tolerated) and validates one preset file of at
most 64 KiB. Dies with the reason (a string or L<BuzzBingo::Error>) if it is unusable.

=item from_data(\%data)

Validates a decoded preset object and returns the normalized preset. Missing keys get
the create form's defaults, unknown keys are ignored. Dies like L</"load_file($path)">.

=item from_session(\%row)

Returns the preset for a row of the C<sessions> table (columns C<title>, C<size>,
C<targets>, C<sound>, C<center_free>): the export behind the admin page's "Preset"
button.

=back

=cut
