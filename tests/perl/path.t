use strict;
use warnings;
use Test::More;
use Load;
use Plugins::SignalPath::Path;

my $build = \&Plugins::SignalPath::Path::build;

# playing FLAC 16/44.1, native, volume 100; the changes are given per part
sub facts {
	my (%o) = @_;
	my %f = (playing => 1, elapsed => 60, route => 'native',
		player => { id => 'aa', name => 'Room', model_name => 'SqueezeLite', max_rate => 96000, volume => 100, digital_volume => 1, synced => 0 },
		file => { format => 'flc', rate => 44100, bits => 16, bitrate => 900000, remote => 0 },
		stream => { format => 'flc', transcoded => 0, bits => undef },
		lms => { rg_mode => 0, rg_gain => 0 });
	for my $k (keys %o) { $f{$k} = ref $o{$k} eq 'HASH' ? { %{ $f{$k} || {} }, %{ $o{$k} } } : $o{$k} }
	return \%f;
}

my %DSP   = (route => 'squeezedsp', stream => { transcoded => 1, bits => 24 });
my %ROOM  = (on => 1, rules => 1, roomeq => 1, fir => 'RoomEQ_x.wav');
my %HIRES = (rate => 192000, bits => 24);
my %DSF   = (format => 'dsf', rate => 2822400, bits => 1);
my %NODEV = (elapsed => 60);

# name, changes, verdict, "warnings / notes"
my @cases = (
	[ 'plain', {}, 'lossless', '' ],
	[ 'digital volume', { player => { volume => 82 } }, 'processed', '' ],
	[ 'fixed volume', { player => { volume => 82, digital_volume => 0 } }, 'lossless', '' ],
	[ 'volume of a Cast device', { player => { volume => 10 }, bridge => { type => 'cast', name => 'Speaker', mode => 'thru' } }, 'lossless', '' ],
	[ 'APE repacked', { file => { format => 'ape' }, stream => { transcoded => 1 }, route => 'mac' }, 'lossless', '' ],
	[ 'conversion not known', { stream => { transcoded => undef } }, 'unknown', '' ],
	[ 'ReplayGain', { lms => { rg_mode => 1, rg_gain => -6.2 } }, 'processed', '' ],
	[ 'ReplayGain on, no gain in the tags', { lms => { rg_mode => 1, rg_gain => 0 } }, 'lossless', '' ],
	[ 'Room EQ', { %DSP, dsp => {%ROOM} }, 'processed', '' ],
	[ 'ReplayGain twice', { %DSP, dsp => { %ROOM, rg => 1 }, lms => { rg_mode => 1 } }, 'processed', 'rg_double' ],
	[ 'DSP off', { %DSP, dsp => { on => 0, rules => 1 } }, 'lossless', '/dsp_bypass' ],
	[ 'DSP on with nothing to do', { %DSP, dsp => { on => 1, rules => 1 } }, 'lossless', '' ],
	[ 'past the DSP', { dsp => {%ROOM} }, 'lossless', 'dsp_skipped' ],
	[ 'DSD past the DSP is meant so', { file => {%DSF}, stream => { format => 'dsf' }, dsp => {%ROOM} }, 'lossless', '/dsp_skipped' ],
	[ 'DSP settings, no rules', { dsp => { %ROOM, rules => 0 } }, 'lossless', '' ],
	[ '192 to 96', { %DSP, file => {%HIRES}, dsp => {%ROOM} }, 'processed', 'rate_down' ],
	[ 'native DSD', { file => {%DSF}, stream => { format => 'dsf' } }, 'lossless', '' ],
	[ 'DSD to PCM', { %DSP, file => {%DSF}, dsp => {%ROOM} }, 'processed', '' ],
	[ 'MP3', { file => { format => 'mp3', bits => undef }, stream => { format => 'mp3' } }, 'lossy', '' ],
	[ 'FLAC to MP3', { stream => { format => 'mp3', transcoded => 1 }, route => 'flac' }, 'lossy', 'lossy_step' ],
	[ 'MP3 in the bridge', { bridge => { type => 'upnp', name => 'S', mode => 'mp3:320' } }, 'lossy', 'lossy_step' ],
	[ '24 bit cut by the bridge', { file => { bits => 24 }, bridge => { type => 'upnp', name => 'S', mode => 'pcm', L24_format => 2 } }, 'processed', 'bits_down' ],
	[ 'FLAC passed on is not cut', { file => { bits => 24 }, bridge => { type => 'upnp', name => 'S', mode => 'thru', L24_format => 2 } }, 'lossless', '' ],
	[ 'a bridge with a rate limit', { file => { rate => 96000 }, bridge => { type => 'upnp', name => 'S', mode => 'flc,r:-48000,s:24' } }, 'processed', 'rate_down' ],
	[ 'AirPlay, hi-res', { file => { rate => 96000, bits => 24 }, bridge => { type => 'airplay', name => 'S' } }, 'processed', 'rate_down bits_down' ],
	[ 'AirPlay, CD', { bridge => { type => 'airplay', name => 'S' } }, 'lossless', '' ],
	[ 'DAC as the file', { out => { bits => 32, rate => 44100 } }, 'lossless', '' ],
	[ 'DAC at another rate', { out => { bits => 32, rate => 48000 } }, 'processed', 'resampled' ],
	[ 'DAC not switched yet', { out => { bits => 32, rate => 48000 }, elapsed => 3 }, 'lossless', '' ],
	[ '16 bit DAC', { file => { bits => 24 }, out => { bits => 16, rate => 44100 } }, 'processed', 'bits_down' ],
	[ 'native DSD at the DAC', { file => {%DSF}, stream => { format => 'dsf' }, out => { dsd => 2822400 } }, 'lossless', '' ],
	[ 'DoP at the DAC', { file => {%DSF}, stream => { format => 'dsf' }, out => { bits => 32, rate => 176400 } }, 'lossless', '' ],
	[ 'the player makes PCM of DSD', { file => {%DSF}, stream => { format => 'dsf' }, out => { bits => 32, rate => 88200 } }, 'processed', '' ],
	[ 'radio', { file => { format => 'mp3', rate => undef, bits => undef, remote => 1 }, stream => { format => 'mp3' } }, 'lossy', '' ],
	(map { [ "$_ through a decoder", { file => { format => $_ }, stream => { transcoded => 1 }, route => 'x' }, 'lossy', '' ] } qw(spt mpc hls wmap)),
	(map { [ "$_ is lossless", { file => { format => $_ }, stream => { transcoded => 1 }, route => 'x' }, 'lossless', '' ] } qw(alc alcx ape wvp wav aif pcm wmal ogf)),
	[ 'a type nobody knows', { file => { format => 'zzz' }, stream => { transcoded => 1 }, route => 'x' }, 'unknown', '' ],
	[ 'sent as a type nobody knows', { stream => { format => 'zzz', transcoded => 1 }, route => 'x' }, 'unknown', '' ],
	[ 'converted, the rule not found', { stream => { transcoded => 1 }, route => undef }, 'unknown', '' ],
	[ 'a bridge codec nobody knows', { bridge => { type => 'upnp', name => 'S', mode => 'zzz' } }, 'unknown', '' ],
	[ 'a bridge that chooses', { bridge => { type => 'upnp', name => 'S', mode => 'auto' } }, 'lossless', '' ],
	[ 'unknown stream', { file => { format => undef, rate => undef, bits => undef, remote => 1 }, stream => { format => undef } }, 'unknown', '' ],
);
for (@cases) {
	my ($name, $o, $q, $w) = @$_;
	my $p = $build->(facts(%$o));
	is $p->{quality}, $q, "$name: verdict";
	my @w = map { $_->{code} } map { @{ $_->{warnings} } } @{ $p->{steps} };
	my @n = map { @{ $_->{notes} } } @{ $p->{steps} };
	is join(' ', @w) . (@n ? '/' . join ' ', @n : ''), $w, "$name: warnings";
}

is_deeply $build->({ playing => 0 }), { quality => 'unknown', steps => [], upto => undef, settled => 1 }, 'nothing playing';
is $build->({ playing => 1, elapsed => 0 })->{settled}, 0, 'starting, the song is not open yet: ask again';
is $build->(facts(elapsed => 3))->{settled}, 0, 'just started: ask again';
is $build->(facts(elapsed => 5))->{settled}, 1;
is $build->(facts(elapsed => 0, playing => 0))->{settled}, 1, 'paused';

my $keys = sub { join ' ', map { $_->{key} } @{ $build->(facts(@_))->{steps} } };
is $keys->(), 'file lms player';
is $keys->(%DSP, dsp => {%ROOM}, out => { bits => 32, rate => 44100 }), 'file lms dsp player dac';
is $keys->(bridge => { type => 'cast', name => 'S', mode => 'thru' }), 'file lms bridge player';

# the player (or the bridge, which is the player for Lyrion) applies ReplayGain and the digital volume, after the DSP
my $who = sub { join ' ', map { "$_->{key}=$_->{quality}" } @{ $build->(facts(@_))->{steps} } };
is $who->(lms => { rg_mode => 1, rg_gain => -6 }), 'file=lossless lms=lossless player=processed', 'ReplayGain is at the player';
is $who->(player => { volume => 50 }), 'file=lossless lms=lossless player=processed', 'the volume is at the player';
is $who->(%DSP, dsp => { on => 1, rules => 1 }, lms => { rg_mode => 1, rg_gain => -6 }), 'file=lossless lms=lossless dsp=lossless player=processed', 'after SqueezeDSP';
is $who->(%DSP, dsp => { on => 1, rules => 1, rg => 1 }), 'file=lossless lms=lossless dsp=processed player=lossless', 'the ReplayGain of SqueezeDSP stays there';
is $who->(lms => { rg_mode => 1, rg_gain => -6 }, bridge => { type => 'cast', name => 'S', mode => 'thru' }), 'file=lossless lms=lossless bridge=processed player=lossless', 'at the bridge';

is $build->(facts())->{upto}, 'Room', 'without a DAC step: up to the player';
is $build->(facts(bridge => { type => 'cast', name => 'Speaker', mode => 'thru' }))->{upto}, 'Speaker', '... or the device of the bridge';
is $build->(facts(out => { bits => 32, rate => 44100 }))->{upto}, undef, 'measured to the DAC';

my ($down) = map { @{ $_->{warnings} } } @{ $build->(facts(%DSP, file => {%HIRES}, dsp => {%ROOM}))->{steps} };
is_deeply $down->{args}, { from => 192000, to => 96000 }, 'the rates of the warning';
my ($dsp) = grep { $_->{key} eq 'dsp' } @{ $build->(facts(%DSP, file => {%HIRES}, dsp => {%ROOM}))->{steps} };
is_deeply $dsp->{data}{out}, { format => 'flc', rate => 96000, bits => 24 }, 'what the DSP sends';
($dsp) = grep { $_->{key} eq 'dsp' } @{ $build->(facts(%DSP, file => {%DSF}, dsp => {%ROOM}))->{steps} };
is $dsp->{data}{out}{rate}, undef, 'DSD to PCM: the rate is not known';
is_deeply $dsp->{ops}, [ 'dsd_pcm', 'roomeq' ], 'the operations in order';

my $or = \&Plugins::SignalPath::Path::out_rate;
is $or->(192000, 96000), 96000, 'same family';
is $or->(176400, 96000), 88200, '44.1 family';
is $or->(44100, 96000), 44100, 'not above the limit';
is $or->(96000, undef), 96000, 'no limit';
is $or->(undef, 96000), undef, 'unknown stays unknown';

done_testing;
