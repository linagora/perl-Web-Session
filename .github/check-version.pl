#!/usr/bin/perl
# Usage: check-version.pl [<tag>]
# Checks that the versions declared in Build.PL, in lib/Web/Session.pm, in the
# first entry of Changes and in the RPM spec file are the same, and match the
# release tag (vX.Y.Z) when one is given.
# Every other module has an X.Y.Z version not greater than that one, and
# exactly that one if it is new or changed since the previous release tag.
# Without a tag argument, this last rule applies only while the tag of the
# version doesn't exist, and is skipped if git or a previous tag is missing.
# To be run from the top directory of the repository.

use strict;
use warnings;
use File::Find;

sub slurp {
    my ($file) = @_;
    open my $fh, '<', $file or die "Can't read $file: $!\n";
    local $/;
    return <$fh>;
}

my ($buildVersion) = slurp('Build.PL') =~ /dist_version\s*=>\s*(['"])(.+?)\1/
  ? ($2)
  : ();
die "No dist_version found in Build.PL\n" unless defined $buildVersion;

my $tag = shift;
my $version;
if ( defined $tag ) {
    ($version) = $tag =~ /^v(\d+\.\d+\.\d+)\z/
      or die "Tag '$tag' is not of the form vX.Y.Z\n";
}
else {
    $version = $buildVersion;
}

sub parseVersion {
    my ($string) = @_;
    return ( $string // '' ) =~ /^(\d+)\.(\d+)\.(\d+)\z/ ? [ $1, $2, $3 ] : undef;
}

sub compareVersions {
    my ( $x, $y ) = @_;
    return $x->[0] <=> $y->[0] || $x->[1] <=> $y->[1] || $x->[2] <=> $y->[2];
}

# Returns the NUL-separated output of a git command, undef if it fails
sub git {
    my (@args) = @_;
    open my $fh, '-|', 'git', @args or return undef;
    local $/;
    my $output = <$fh> // '';
    close $fh or return undef;
    return [ split /[\0\n]/, $output ];
}

# Returns a function telling whether a file is new or changed since the
# previous release, or undef if this rule doesn't apply
sub changedSinceRelease {
    my ( $version, $tagGiven ) = @_;
    my $skip = sub {
        my ($reason) = @_;
        die "Can't find the modules changed since the previous release: "
          . "$reason\n"
          if $tagGiven;
        print "Notice: $reason, changed modules not checked\n";
        return undef;
    };
    my $target = parseVersion($version)
      or return $skip->("version '$version' is not of the form X.Y.Z");
    my $tags = git( 'tag', '--list', 'v*' )
      or return $skip->('git is not available');
    return undef
      if !$tagGiven and grep { $_ eq "v$version" } @$tags;

    my ($previous) =
      sort { compareVersions( $b->[1], $a->[1] ) }
      grep { $_->[1] and compareVersions( $_->[1], $target ) < 0 }
      map  { [ $_, parseVersion( substr $_, 1 ) ] } @$tags;
    return $skip->('no previous release tag') unless $previous;
    my $ref = "refs/tags/$previous->[0]";

    my $released = git( 'ls-tree', '-r', '-z', '--name-only', $ref, '--', 'lib' );
    my $modified =
      git( 'diff', '--no-renames', '-z', '--name-only', $ref, '--', 'lib' );
    return $skip->("git can't compare with $previous->[0]")
      unless $released and $modified;
    my %released = map { $_ => 1 } @$released;
    my %modified = map { $_ => 1 } @$modified;
    return sub {
        my ($file) = @_;
        return !$released{$file} || $modified{$file};
    };
}

my @errors;
my $check = sub {
    my ( $where, $found ) = @_;
    push @errors, "$where: " . ( $found // 'no version found' )
      unless ( defined $found and $found eq $version );
};

$check->( 'Build.PL dist_version', $buildVersion );

my $changed = changedSinceRelease( $version, defined $tag );
my $target  = parseVersion($version);

find(
    {
        no_chdir => 1,
        wanted   => sub {
            return unless /\.pm\z/;
            my $found =
              slurp($_) =~ /^\s*(?:our\s+)?\$VERSION\s*=\s*(['"])(.+?)\1/m
              ? $2
              : undef;
            return $check->( $_, $found )
              if $_ eq 'lib/Web/Session.pm'
              or ( $changed and $changed->($_) );
            my $parsed = parseVersion($found);
            push @errors, "$_: " . ( $found // 'no version found' )
              unless $parsed
              and $target
              and compareVersions( $parsed, $target ) <= 0;
        },
    },
    'lib'
);

$check->(
    'Changes (first entry)',
    slurp('Changes') =~ /^(\d+\.\d+(?:\.\d+)?)\b/m ? $1 : undef
);

my @specs = glob 'rpm/*.spec';
push @errors, 'rpm/: no spec file found' unless @specs;
foreach my $spec (@specs) {
    $check->( $spec,
        slurp($spec) =~ /^%define\s+real_version\s+(\S+)/m ? $1 : undef );
}

if (@errors) {
    print STDERR ( defined $tag ? "Tag $tag" : 'Build.PL' ),
      " (version $version) doesn't match:\n";
    print STDERR "  $_\n" foreach (@errors);
    exit 1;
}
print "Version $version is consistent\n";
