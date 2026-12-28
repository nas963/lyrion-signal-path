use strict;
use warnings;
use Test::More;
use Load;
use Plugins::SignalPath::Read;

BEGIN { no strict 'refs'; *$_ = \&{"Plugins::SignalPath::Read::$_"} for qw(dsp bridge squeezelite hw_params) }

is dsp('{"Client":{"Bypass":"1"}}')->{on}, 0, 'Bypass "1" is off';
my $d = dsp('{"Client":{"Bypass":0,"Filters":[{"Gain":0},{"Gain":-3}],"FIRWavFile":"/x/RoomEQ_02_1.wav"}}');
is_deeply [@$d{qw(on roomeq peq rg)}], [1, 1, 1, 0], 'real settings, one active PEQ band';
is dsp('{"Client":{"FIRWavFile":"-"}}')->{fir}, undef, '"-" is no filter';
is dsp($_), undef, 'broken file' for '', '{"Client":', '[]', undef;
$d = dsp('{"Client":{"Bypass":"0","Balance":"3","Delay":{"delay":1.5},"Loudness":{"enabled":"1"},"Crossfeed":"off","ReplayGain":{"enabled":true}}}');
is_deeply [@$d{qw(on balance delay loudness crossfeed rg)}], [1, 3, 1.5, 1, undef, 1], 'strings, true, nested values';

is dsp('{"Client":{"Bypass":0,"Filters":[{"FilterType":"highpass","Gain":0},{"FilterType":"LowPass"},{"FilterType":"peak","Gain":0}]}}')->{peq}, 2,
	'high-pass and low-pass filters work without a gain';

my $xml = '<c><common><mode>thru</mode></common><device><name>A &amp; B</name><mac>CC:CC:1</mac><password>x</password></device></c>';
is_deeply bridge($xml, 'cc:cc:1'), { mode => 'thru', name => 'A & B', mac => 'CC:CC:1' }, 'common, entities, no password';
is bridge($xml, 'cc:cc:2'), undef, 'another player';
is bridge('<c><device><mac>cc:cc:1</mac>', 'cc:cc:1'), undef, 'half-written file';
is bridge(undef, 'cc:cc:1'), undef, 'no file';

is_deeply squeezelite(split / /, '/usr/bin/squeezelite -n X -m 02:00:00:aa:bb:01 -o hw:CARD=DAC,DEV=0'),
	{ mac => '02:00:00:aa:bb:01', card => 'DAC', dev => 0 }, 'card by name';
is squeezelite(split / /, 'squeezelite -m 02 00 00 AA bb 01 -s 127.0.0.1 -o hw:CARD=DAC,DEV=0')->{mac}, '02:00:00:aa:bb:01', 'as in /proc';
is_deeply squeezelite(qw(squeezelite -m 02:aa -o), 'plughw:1,3'), { mac => '02:aa', card => 'card1', dev => 3 }, 'card by number';
is_deeply squeezelite(qw(squeezelite -m 02:aa -o hw:DAC)), { mac => '02:aa', card => 'DAC', dev => 0 }, 'device 0 when not given';
is squeezelite(qw(squeezelite -m 02:aa -o default)), undef, 'default: the card is not known';
is squeezelite(qw(squeezelite -m 02:aa -o hw:../../etc)), undef, 'no path in a card name';
is squeezelite(qw(vim squeezelite -m 02:aa -o hw:0)), undef, 'another program';
is squeezelite(), undef, 'a kernel thread has no arguments';

is_deeply hw_params("access: MMAP_INTERLEAVED\nformat: S32_LE\nchannels: 2\nrate: 44100 (44100/1)\n"), { bits => 32, rate => 44100 }, 'open';
is hw_params("format: S24_3LE\nrate: 96000 (96000/1)\n")->{bits}, 24, '24 bit in 3 bytes';
is hw_params("format: DSD_U32_BE\nrate: 88200 (88200/1)\n")->{dsd}, 2822400, 'native DSD64';
is hw_params($_), undef, 'closed or missing' for "closed\n", '', undef;

done_testing;
