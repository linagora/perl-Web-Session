use strict;
use warnings;
use Test::More;

# Timeouts added to PostgreSQL DataSources, so that a request doesn't wait
# for the TCP timeout of the system when the server stops answering

no warnings 'once';
use_ok('Web::Session::_common');

{
    no warnings 'redefine';
    my $known = 1;
    local *Web::Session::_common::_tcpUserTimeout = sub { $known };
    my $dsn = sub { Web::Session::_common::_pgDataSource( $_[0] ) };

    is(
        $dsn->('dbi:Pg:dbname=sessions;host=db'),
        'dbi:Pg:dbname=sessions;host=db;connect_timeout=5;tcp_user_timeout=10000',
        'PostgreSQL: timeouts added'
    );
    is(
        $dsn->('dbi:Pg:dbname=sessions;'),
        'dbi:Pg:dbname=sessions;connect_timeout=5;tcp_user_timeout=10000',
        'Trailing semicolon'
    );
    is(
        $dsn->('DBI:Pg:dbname=s;Connect_Timeout=2'),
        'DBI:Pg:dbname=s;Connect_Timeout=2;tcp_user_timeout=10000',
        "Caller's value kept"
    );
    is(
        $dsn->('dbi:Pg:tcp_user_timeout=0;dbname=s'),
        'dbi:Pg:tcp_user_timeout=0;dbname=s;connect_timeout=5',
        "Caller's value kept, also first"
    );
    is( $dsn->('dbi:mysql:database=s'), 'dbi:mysql:database=s',
        'Other drivers: unchanged' );
    is( $dsn->(undef), undef, 'No DataSource: unchanged' );

    $known = 0;
    is(
        $dsn->('dbi:Pg:dbname=s'),
        'dbi:Pg:dbname=s;connect_timeout=5',
        'libpq < 12: no tcp_user_timeout'
    );

    local %Web::Session::_common::PG_TIMEOUTS = ();
    is( $dsn->('dbi:Pg:dbname=s'), 'dbi:Pg:dbname=s', 'Disabled' );
}

SKIP: {
    skip 'DBD::Pg is needed', 1 unless eval { require DBD::Pg; 1 };
    ok( defined Web::Session::_common::_tcpUserTimeout(),
        'Support of tcp_user_timeout checked without a server' );
}

SKIP: {
    skip 'PG_DSN is not set', 2 unless ( $ENV{PG_DSN} );
    require Web::Session::PgJSON;
    my $args = {
        DataSource => $ENV{PG_DSN},
        UserName   => $ENV{PG_USER},
        Password   => $ENV{PG_PASSWORD},
    };
    foreach my $pool ( 1, 0 ) {
        my %h;
        tie %h, 'Web::Session::PgJSON', undef,
          { %$args, ( $pool ? () : ( KeepConnections => 0 ) ) };
        like( tied(%h)->{object_store}->{dbh}->{Name},
            qr/connect_timeout=5/,
            ( $pool ? 'Pool' : 'Without pool' ) . ': timeouts used' );
        tied(%h)->delete;
        untie %h;
    }
}

done_testing();
