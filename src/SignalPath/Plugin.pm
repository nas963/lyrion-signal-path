package Plugins::SignalPath::Plugin;

# Signal Path: what happens to the sound of a player from the file to the DAC, for Material Skin (as in Roon).
# Read-only: it changes no setting and no sound.
#
# CLI (JSON-RPC), with a player:
#   signalpath get  -> path: { quality, label, title, close, settled, steps => [ { key, title, text, quality, warnings, notes } ] }

use strict;
use warnings;

use base qw(Slim::Plugin::Base);

use File::Spec ();

use Slim::Utils::Log;
use Slim::Utils::Prefs;
use Slim::Utils::Strings qw(cstring);

use Plugins::SignalPath::Gather;
use Plugins::SignalPath::MaterialBridge;
use Plugins::SignalPath::Path;
use Plugins::SignalPath::Text;

my $log = Slim::Utils::Log->addLogCategory({
	category     => 'plugin.signalpath',
	defaultLevel => 'ERROR',
	description  => 'PLUGIN_SIGNALPATH',
});

sub getDisplayName { return 'PLUGIN_SIGNALPATH' }

sub initPlugin {
	my $class = shift;
	$class->SUPER::initPlugin(@_);
	Slim::Control::Request::addDispatch([ 'signalpath', 'get' ], [ 1, 1, 0, \&_cli_get ]);
	return;
}

sub postinitPlugin {
	my $dir = File::Spec->catdir(Slim::Utils::Prefs::dir(), 'material-skin');
	eval { Plugins::SignalPath::MaterialBridge::load($dir); 1 } or $log->error("Material Skin: $@");
	return;
}

sub _cli_get {
	my ($request) = @_;
	my $client = $request->client;
	if (!$client) {
		$request->setStatusBadDispatch;
		return;
	}
	my $tr = sub { return cstring($client, $_[0]) };
	my $path = eval { Plugins::SignalPath::Text::render(Plugins::SignalPath::Path::build(Plugins::SignalPath::Gather::facts($client)), $tr) };
	if (!$path) {
		$log->error("signal path: $@");
		$path = Plugins::SignalPath::Text::render({ quality => 'unknown', steps => [], settled => 1 }, $tr);
	}
	$path->{title} = $tr->('PLUGIN_SIGNALPATH_TITLE');
	$path->{close} = $tr->('PLUGIN_SIGNALPATH_CLOSE');
	$request->addResult(path => $path);
	$request->setStatusDone;
	return;
}

1;
