use strict;
use warnings;
use utf8;
use Test::More;
use File::Temp ();
use FindBin ();
use IPC::Open3 ();
use Symbol ();

use BuzzBingo::Util;

# Run the real CGI scripts as subprocesses (catches broken shebangs, `use lib`
# paths, missing exec bits and CGI handler wiring).

my $ROOT = "$FindBin::RealBin/..";
my $tmp  = File::Temp->newdir;
my $json = BuzzBingo::Util::json();

sub run_cgi {
    my ($script, %env) = @_;
    my $body = delete $env{BODY} // '';
    # A minimal environment like Apache's: deliberately no PERL5LIB, so this test needs
    # the modules where the shebang's perl finds them (Debian packages or local/lib/perl5).
    local %ENV = (
        PATH              => $ENV{PATH},
        BUZZBINGO_DATA_DIR => "$tmp",
        GATEWAY_INTERFACE => 'CGI/1.1',
        SERVER_PROTOCOL   => 'HTTP/1.1',
        SERVER_NAME       => 'bingo.example.org',
        SERVER_PORT       => 443,
        HTTPS             => 'on',
        REQUEST_METHOD    => 'GET',
        QUERY_STRING      => '',
        (length $body ? (CONTENT_LENGTH => length($body), CONTENT_TYPE => 'application/json') : ()),
        %env,
    );
    my $err = Symbol::gensym;
    my $pid = IPC::Open3::open3(my $in, my $out, $err, "$ROOT/$script");
    binmode $in;
    print $in $body;
    close $in;
    my $output = do { local $/; <$out> };
    my $stderr = do { local $/; <$err> };
    waitpid($pid, 0);
    my ($head, $content) = split /\r?\n\r?\n/, $output, 2;
    my ($status) = ($head // '') =~ /^Status: (\d+)/m;
    # no Status: header means broken CGI wiring: $status stays undef and the test fails
    return ($status, scalar(eval { $json->decode($content // '') }), $head, $stderr, $? >> 8);
}

for my $script (qw(www/api.cgi www/admin/api.cgi)) {
    ok(-x "$ROOT/$script", "$script is executable");
}

my ($status, $data, $head, $stderr, $exit) = run_cgi('www/admin/api.cgi',
    SCRIPT_NAME => '/buzzbingo/admin/api.cgi', REQUEST_METHOD => 'POST', QUERY_STRING => 'action=create',
    HTTP_X_REQUESTED_WITH => 'buzzbingo',
    BODY => $json->encode({ title => 'CGI 🐮', targets => "a\nb" }));
is($status, 200, 'admin create via CGI') or diag "$head\n$stderr";
is($exit, 0, 'clean exit');
like($head, qr{^Content-Type: application/json; charset=utf-8}m, 'JSON content type');
my $id = $data->{id};
is($data->{url}, "https://bingo.example.org/buzzbingo/?s=$id", 'https URL from HTTPS=on + SCRIPT_NAME');

($status, $data, $head, $stderr) = run_cgi('www/api.cgi',
    SCRIPT_NAME => '/buzzbingo/api.cgi', QUERY_STRING => "action=session&s=$id");
is($status, 200, 'player session via CGI') or diag "$head\n$stderr";
is($data->{title}, 'CGI 🐮', 'UTF-8 survives the CGI round trip');

($status, $data) = run_cgi('www/api.cgi', SCRIPT_NAME => '/buzzbingo/api.cgi',
                           QUERY_STRING => 'action=session&s=nosuch');
is($status, 404, 'unknown session via CGI');
like($data->{error}, qr/No such session/, 'error body');

SKIP: {
    skip 'running as root: permissions are not enforced', 3 if $> == 0;
    my $ro = File::Temp->newdir;
    chmod 0555, "$ro";
    ($status, $data, $head, $stderr) = run_cgi('www/api.cgi', SCRIPT_NAME => '/buzzbingo/api.cgi',
        BUZZBINGO_DATA_DIR => "$ro", QUERY_STRING => 'action=session&s=x');
    chmod 0755, "$ro";
    is($status, 500, 'unwritable data dir -> 500');
    like($data->{error}, qr/cows are confused/, 'generic message to the client');
    like($stderr, qr/not writable/, 'clear message in the (Apache error) log');
}

done_testing;
