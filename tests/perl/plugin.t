use strict;
use warnings;
use Test::More;
use File::Temp qw(tempdir);
use Load;
use Slim::Utils::Prefs;
use Slim::Utils::Log;
use Slim::Control::Request;

BEGIN { *main::ISWINDOWS = sub () { 0 } }
use Plugins::SignalPath::Plugin;
my $P = 'Plugins::SignalPath::Plugin';

package FakeRequest;
sub new { my ($c, $client) = @_; return bless { client => $client, r => {}, s => '' }, $c }
sub client { return $_[0]{client} }
sub addResult { $_[0]{r}{ $_[1] } = $_[2] }
sub setStatusDone { $_[0]{s} = 'done' }
sub setStatusBadDispatch { $_[0]{s} = 'bad' }

package main;

my $dir = $Slim::Utils::Prefs::DIR = tempdir(CLEANUP => 1);
my $js = "$dir/material-skin/custom.js";
my $slurp = sub { open my $fh, '<', $js or return ''; local $/; return <$fh> };

$P->initPlugin;
is_deeply [ @{ $Slim::Control::Request::DISPATCH[0] }[0] ], [ [ 'signalpath', 'get' ] ], 'the query';
my $get = $Slim::Control::Request::DISPATCH[0][1][3];

$P->postinitPlugin;
ok !-e $js, 'no Material: nothing is written';

{ no warnings 'once'; *Plugins::MaterialSkin::Plugin::initPlugin = sub {} }
$P->postinitPlugin;
like $slurp->(), qr{// SignalPath start.*/plugins/SignalPath/material/signalpath\.js.*// SignalPath end}s, 'an older Material: the block';

my @js;
{ no warnings 'once'; *Plugins::MaterialSkin::Plugin::registerPluginJS = sub { push @js, @_ } }
$P->postinitPlugin;
is scalar @js, 1;
like $js[0], qr{\Aplugins/SignalPath/material/signalpath\.js\?v=\d+\z}, 'Material with registerPluginJS: registered (?v=0 here: the test loads modules from no real file)';
unlike $slurp->(), qr/SignalPath/, '... and the block of before is gone';

my $r = FakeRequest->new(undef);
$get->($r);
is $r->{s}, 'bad', 'no player';

{
	no warnings 'redefine';
	local *Plugins::SignalPath::Gather::facts = sub { die "broken\n" };
	$r = FakeRequest->new(bless {}, 'X');
	$get->($r);
	is_deeply $r->{r}{path}, { quality => 'unknown', label => 'PLUGIN_SIGNALPATH_Q_UNKNOWN', title => 'PLUGIN_SIGNALPATH_TITLE', close => 'PLUGIN_SIGNALPATH_CLOSE', settled => 1, steps => [] }, 'an error: unknown';
	is $r->{s}, 'done';
	is scalar(@Slim::Utils::Log::ERRORS), 1, '... one line in the log';
	local *Plugins::SignalPath::Gather::facts = sub { return { playing => 1, route => 'native', player => { name => 'P' }, file => { format => 'flc' }, stream => { format => 'flc', transcoded => 0 }, lms => {} } };
	$get->($r);
	is scalar(@{ $r->{r}{path}{steps} }), 3, 'a path';
}
done_testing;
