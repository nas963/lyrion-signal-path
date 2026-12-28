use strict;
use warnings;
use Test::More;
use File::Path qw(make_path);
use File::Temp qw(tempdir);
use Load;
use Slim::Utils::Prefs;
use Plugins::SignalPath::Gather;

package FakeTrack;
sub new { my $c = shift; return bless {@_}, $c }
sub content_type { return $_[0]{type} }
sub samplerate { return $_[0]{rate} }
sub samplesize { return $_[0]{bits} }
sub bitrate { return $_[0]{bitrate} }
sub remote { return $_[0]{remote} }

package Song0;    # neither accessor
sub new { my $c = shift; return bless {@_}, $c }
sub currentTrack { return $_[0]{track} }
sub streamformat { return $_[0]{out} }
sub _streamFormat { return $_[0]{unopened} ? undef : $_[0]{out} }
sub samplerate { return $_[0]{rate} }
sub samplesize { return $_[0]{bits} }
sub replayGain { return $_[0]{rg} }
sub wantFormat { return $_[0]{want} }

package Song91;    # Lyrion 9.1
our @ISA = 'Song0';
sub _transcoded { return $_[0]{converted} }

package Song92;    # a Lyrion with the public name only
our @ISA = 'Song0';
sub transcoded { return $_[0]{converted} }

package FakeClient;
sub new { my $c = shift; return bless { max => 96000, name => 'Living room', @_ }, $c }
sub id { return $_[0]{id} }
sub name { return $_[0]{name} }
sub model { return 'squeezelite' }
sub modelName { return 'SqueezeLite' }
sub maxSupportedSamplerate { return $_[0]{max} }
sub volume { return $_[0]{volume} // 100 }
sub isSynced { return $_[0]{group} ? 1 : 0 }
sub syncGroupActiveMembers { return @{ $_[0]{group} || [ $_[0] ] } }
sub master { return $_[0]{master} || $_[0] }
sub isPlaying { return 1 }
sub songElapsedSeconds { return 42 }
sub playingSong { return $_[0]{song} }

package main;

my $prefs = $Slim::Utils::Prefs::DIR = tempdir(CLEANUP => 1);
my $proc = tempdir(CLEANUP => 1);
my $id = '02:00:00:aa:bb:01';

sub put {
	my ($file, $text) = @_;
	(my $dir = $file) =~ s{/[^/]*\z}{};
	make_path($dir);
	open my $fh, '>:raw', $file or die "$file: $!";
	print $fh $text;
	close $fh;
	return;
}
sub track { return FakeTrack->new(type => 'flc', rate => 44100, bits => 16, @_) }
sub facts {
	my ($song, %c) = @_;
	return Plugins::SignalPath::Gather::facts(FakeClient->new(id => $id, song => $song, %c), proc => $proc);
}

my $ct = \%Slim::Player::TranscodingHelper::commandTable;
%$ct = ('flc-flc-*-*' => '-', 'ape-flc-*-*' => '[mac] $FILE$ - -d | [flac] -cs -', 'flc-pcm-*-*' => '[flac] -dcs $FILE$');

is facts(Song91->new(track => track(), out => 'flc'))->{stream}{transcoded}, 0, '9.1: not set is not converted';
is facts(Song91->new(track => track(), out => 'pcm', converted => 1))->{stream}{transcoded}, 1, '9.1: converted';
is facts(Song92->new(track => track(), out => 'pcm', converted => 1))->{stream}{transcoded}, 1, 'the public name';
is facts(Song0->new(track => track(), out => 'flc'))->{stream}{transcoded}, undef, 'neither: not known';

is facts(Song91->new(track => track(), out => 'flc'))->{route}, 'native';
is facts(Song91->new(track => track(type => 'ape'), out => 'flc', converted => 1))->{route}, 'mac', 'the first program';
is facts(Song91->new(track => track(type => 'zzz'), out => 'flc', converted => 1))->{route}, undef, 'no rule found';

my $rule = '[flac] -dcs $FILE$ | [SqueezeDSP] --Clientid="x" --bitsout=24 --formatout=FLC';
$ct->{"flc-flc-*-$id"} = $rule;
my $f = facts(Song91->new(track => track(), out => 'flc', converted => 1));
is $f->{route}, 'squeezedsp', 'the rule of the player before the general one';
is $f->{stream}{bits}, 24, 'the bits of its rule';
is facts(Song91->new(track => track(), out => 'flc'))->{route}, 'native', 'not converted: native, also with a rule';
$ct->{"flc-flc-squeezelite-$id"} = '[sox] x';
is facts(Song91->new(track => track(), out => 'flc', converted => 1))->{route}, 'sox', 'model and player come first';
delete $ct->{"flc-flc-squeezelite-$id"};

my $slave = sub {
	my $master = FakeClient->new(id => $id, model => 'squeezelite');
	return Plugins::SignalPath::Gather::facts(FakeClient->new(id => '02:00:00:00:00:09', master => $master, group => [$master], @_,
		song => Song91->new(track => track(), out => 'flc', converted => 1)), proc => $proc);
};
is $slave->()->{route}, 'squeezedsp', 'a synced player gets the stream of its master';
{
	no warnings 'once';
	local *Slim::Player::TranscodingHelper::enabledFormat = sub { return $_[0] ne "flc-flc-*-$id" };
	is facts(Song91->new(track => track(), out => 'flc', converted => 1))->{route}, undef, 'a disabled rule is passed over';
}

is $f->{dsp}, undef, 'no settings of SqueezeDSP';
put("$prefs/SqueezeDSP/Settings/02_00_00_aa_bb_01.settings.json", '{"Client":{"Bypass":0,"FIRWavFile":"/x/RoomEQ_1.wav"}}');
is_deeply [ @{ facts(Song91->new(track => track()))->{dsp} }{qw(on roomeq rules)} ], [ 1, 1, 1 ], 'settings and rules';
is_deeply [ @{ $slave->()->{dsp} }{qw(roomeq rules)} ], [ 1, 1 ], 'the DSP of the master too';
delete $ct->{"flc-flc-*-$id"};
is facts(Song91->new(track => track()))->{dsp}{rules}, 0, 'settings without rules';
put("$prefs/SqueezeDSP/Settings/02_00_00_aa_bb_01.settings.json", '{"Client":{"Byp');
is facts(Song91->new(track => track()))->{dsp}, undef, 'half-written settings: no step';

is $f->{bridge}, undef, 'no bridge';
put("$prefs/castbridge.xml", "<x><common><mode>thru</mode></common><device><friendly_name>Djor\xc4\x91e</friendly_name><name>n</name><mac>CC:CC:1</mac></device></x>");
my $b = Plugins::SignalPath::Gather::facts(FakeClient->new(id => 'cc:cc:1', song => undef), proc => $proc)->{bridge};
is_deeply [ @$b{qw(type mode name)} ], [ 'cast', 'thru', "Djor\x{111}e" ], 'Cast, the name in UTF-8';
Slim::Utils::Prefs::preferences('plugin.upnpbridge')->set(configfile => 'my-upnp.xml');
put("$prefs/my-upnp.xml", '<x><device><name>SR11</name><mode>pcm</mode><mac>bb:bb:1</mac></device></x>');
$b = Plugins::SignalPath::Gather::facts(FakeClient->new(id => 'bb:bb:1', song => undef), proc => $proc)->{bridge};
is_deeply [ @$b{qw(type mode name)} ], [ 'upnp', 'pcm', 'SR11' ], 'UPnP, the file name from its settings';

is facts(Song91->new(track => track()))->{out}, undef, 'no squeezelite here';
put("$proc/77/cmdline", join "\0", '/usr/bin/squeezelite', '-m', (split /:/, $id), '-o', 'hw:CARD=DAC,DEV=0', '');
put("$proc/78/cmdline", '');
put("$proc/asound/DAC/pcm0p/sub0/hw_params", "format: S32_LE\nrate: 44100 (44100/1)\n");
Plugins::SignalPath::Gather::reset();
is_deeply facts(Song91->new(track => track()))->{out}, { bits => 32, rate => 44100 }, 'the open output of this player';
is Plugins::SignalPath::Gather::facts(FakeClient->new(id => '02:00:00:00:00:01', song => undef), proc => $proc)->{out}, undef, 'not for another player';
put("$proc/asound/DAC/pcm0p/sub0/hw_params", "closed\n");
is facts(Song91->new(track => track()))->{out}, undef, 'closed';
put("$proc/77/cmdline", "vim\0");
put("$proc/90/cmdline", join "\0", 'squeezelite', '-m', $id, '-o', 'hw:1', '');
put("$proc/asound/card1/pcm0p/sub0/hw_params", "format: S16_LE\nrate: 48000 (48000/1)\n");
is_deeply facts(Song91->new(track => track()))->{out}, { bits => 16, rate => 48000 }, 'restarted with another card';

my $low = FakeClient->new(id => 'x', max => 48000);
is facts(undef, group => [ FakeClient->new(id => $id), $low ])->{player}{max_rate}, 48000, 'the lowest limit of the sync group';
my $none = facts(undef);
is $none->{file}, undef, 'nothing playing: no file';
Slim::Utils::Prefs::preferences('server')->client(FakeClient->new(id => $id))->set(digitalVolumeControl => 0);
is facts(undef)->{player}{digital_volume}, 0, 'fixed output';
is_deeply facts(Song91->new(track => track(type => 'unk', rate => 0, bits => 0, remote => 1), out => 'unk'))->{file},
	{ format => undef, rate => undef, bits => undef, bitrate => undef, remote => 1 }, 'unknown stream: no zeros';
is facts(Song91->new(track => track(rate => undef, bits => undef, remote => 1), out => 'flc', rate => 96000, bits => 24))->{file}{rate}, 96000,
	'a stream: the rate the song knows';

Slim::Utils::Prefs::preferences('server')->client(FakeClient->new(id => $id))->set(replayGainMode => 2);
is $slave->()->{lms}{rg_mode}, 2, 'ReplayGain is the one of the master';
is facts(Song91->new(track => track(type => 'zzz'), want => 'ape', out => 'flc', converted => 1))->{route}, 'mac', 'a stream unpacked by Lyrion: the rule of what is inside';

{
	my $sp = Slim::Utils::Prefs::preferences('server')->client(FakeClient->new(id => $id));
	$sp->set(volume => 77);
	is facts(undef)->{player}{volume}, 77, 'the volume that is set, not the one of a fade';
	$sp->set(volume => -77);
	is facts(undef)->{player}{volume}, 0, 'muted';
	$sp->set(volume => undef);
}
{
	my %was = %$ct;
	%$ct = ('flc-flc-*-*' => '-', 'flc-flc-transcode-*' => '[flac] | [sox] rate');
	my $route = sub { return facts(Song91->new(track => track(), out => 'flc', converted => 1))->{route} };
	is $route->(), 'flac', "Lyrion's rule for a lower rate; the native one converts nothing";
	%$ct = ("flc-flc-*-$id" => '-', "flc-flc-*-$id-1" => '[sox] rate');
	is $route->(), 'sox', 'a second rule of the player';
	%$ct = %was;
}
{
	my $f = facts(Song91->new(track => track(), out => 'flc', unopened => 1));
	is $f->{file}, undef, 'a song Lyrion has not opened (stopped, or just starting): its way is not known yet';
	is $f->{route}, undef;
}

done_testing;
