use strict;
use warnings;
use utf8;
use Test::More;
use File::Find ();
use Pod::Checker ();

# R-POD-1/3: every module has valid POD that mentions each public sub in an =head2/=item.
# Core modules only (no Test::Pod / Pod::Coverage needed).

my @files;
File::Find::find({ no_chdir => 1, wanted => sub { push @files, $_ if /\.pm\z/ } }, 'lib');
@files = sort @files;
ok(scalar @files >= 11, 'found the modules') or diag "@files";

for my $file (@files) {
    subtest $file => sub {
        my $log = '';
        open(my $out, '>', \$log) or die;
        my $checker = Pod::Checker->new(-warnings => 2);
        $checker->parse_from_file($file, $out);
        close $out;
        is($checker->num_errors, 0, 'no POD errors') or diag $log;
        is($checker->num_warnings, 0, 'no POD warnings') or diag $log;

        open(my $fh, '<:encoding(UTF-8)', $file) or die "$file: $!";
        my @lines = <$fh>;
        close $fh;
        my @subs    = map { /^sub\s+([A-Za-z]\w*)/ ? $1 : () } @lines;
        my @entries = grep { /^=(?:head2|item)\b/ } @lines;
        ok(grep({ /^=head1\s+NAME\b/ } @lines), 'has NAME');
        ok(grep({ /^=head1\s+DESCRIPTION\b/ } @lines), 'has DESCRIPTION');
        ok(grep({ /^=head1\s+(?:FUNCTIONS|METHODS)\b/ } @lines), 'has FUNCTIONS or METHODS') if @subs;
        for my $sub (@subs) {
            ok(grep({ /\b\Q$sub\E\b/ } @entries), "documents $sub()");
        }
    };
}

done_testing;
