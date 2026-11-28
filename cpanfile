# BuzzBingo Perl dependencies.
# All of these are packaged in Debian 11 (bullseye):
#   apt install libplack-perl libdbi-perl libdbd-sqlite3-perl libhttp-message-perl
# Non-Debian modules (if ever needed): cpanm -L local --installdeps .

requires 'perl', '5.032';
requires 'Plack';                  # libplack-perl
requires 'DBI';                    # libdbi-perl
requires 'DBD::SQLite';            # libdbd-sqlite3-perl
requires 'JSON::PP';               # core
requires 'List::Util';             # core
requires 'Time::HiRes';            # core

on 'test' => sub {
    requires 'Test::More';             # core
    requires 'HTTP::Request::Common';  # libhttp-message-perl
    requires 'File::Temp';             # core
};
