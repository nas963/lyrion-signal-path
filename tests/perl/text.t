use strict;
use warnings;
use utf8;
use Test::More;
use FindBin;
use Load;
use Plugins::SignalPath::Path;
use Plugins::SignalPath::Text;

my (%S, $key);
open my $fh, '<:encoding(UTF-8)', "$FindBin::Bin/../../src/SignalPath/strings.txt" or die $!;
while (<$fh>) {
	s/\r?\n\z//;
	if (/^(\S+)\z/) { $key = $1 } elsif (/^\t(EN|SR)\t(.+)\z/) { $S{$key}{$1} = $2 }
	elsif (/\S/) { fail "bad line: $_" }
}
my %asked;
my $tr = sub { my $lang = shift; return sub { $asked{ $_[0] } = 1; $S{ $_[0] }{$lang} // "MISSING $_[0]" } };

*fmt = \&Plugins::SignalPath::Text::fmt;
is fmt('flc', 24, 192000), 'FLAC 24 bit / 192 kHz';
is fmt('flc', 16, 44100), 'FLAC 16 bit / 44.1 kHz';
is fmt('flc', 24, 176400), 'FLAC 24 bit / 176.4 kHz';
is fmt('mp3', 16, 44100), 'MP3 44.1 kHz', 'no bits for lossy';
is fmt('dsf', 1, 2822400), 'DSD64';
is fmt('dff', 1, 5644800), 'DSD128';
is fmt('dsf', undef, undef), 'DSD';
is fmt('mp3', undef, undef), 'MP3', 'nothing empty';
is fmt(undef, 32, 96000), '32 bit / 96 kHz';
is fmt('xyz', undef, undef), 'XYZ', 'an unknown type as it is';

my %aya = (playing => 1, elapsed => 60, route => 'squeezedsp',
	player => { name => 'Living room', model_name => 'SqueezeLite', max_rate => 96000, volume => 82, digital_volume => 1 },
	file => { format => 'flc', rate => 192000, bits => 24 }, stream => { format => 'flc', transcoded => 1, bits => 24 },
	lms => { rg_mode => 0 }, dsp => { on => 1, rules => 1, roomeq => 1, fir => 'RoomEQ_x.wav' }, out => { bits => 32, rate => 96000 });
my $r = Plugins::SignalPath::Text::render(Plugins::SignalPath::Path::build(\%aya), $tr->('EN'));
is_deeply [ map { "$_->{title}: $_->{text}" } @{ $r->{steps} } ], [
	'File: FLAC 24 bit / 192 kHz',
	'Lyrion: passed on unchanged',
	'SqueezeDSP: Room EQ -> FLAC 24 bit / 96 kHz',
	'Living room: SqueezeLite, ReplayGain off, volume 82% (digital)',
	'DAC: 32 bit / 96 kHz (measured)',
], 'the example of the design';
is_deeply $r->{steps}[2]{warnings}, ['The sample rate goes down: 192 kHz becomes 96 kHz.'];
is_deeply [ @$r{qw(quality label)} ], [ 'processed', 'Processed' ];

my $render = sub { my ($lang, %o) = @_; return Plugins::SignalPath::Text::render(Plugins::SignalPath::Path::build({ %aya, %o }), $tr->($lang)) };
is $render->('SR', route => 'native', out => undef, dsp => undef, stream => { format => 'flc', transcoded => 0 },
	player => { name => 'Soba', volume => 100, digital_volume => 1 })->{label}, 'Bez gubitaka do uređaja Soba', 'up to the device';
is $render->('EN', bridge => { type => 'cast', name => 'Speaker', mode => 'thru' }, out => undef)->{steps}[3]{title}, 'Cast bridge';
like $render->('EN', bridge => { type => 'cast', name => 'Speaker', mode => 'thru' }, out => undef)->{steps}[4]{text}, qr/^volume 82% \(on the device\)\z/;
is $render->('EN', bridge => { type => 'cast', name => 'Speaker', mode => 'thru' }, out => undef, lms => { rg_mode => 1, rg_gain => -6.28 })->{steps}[3]{text}, 'ReplayGain -6.3 dB -> FLAC 24 bit / 96 kHz', 'the bridge applies it';
is $render->('EN', lms => { rg_mode => 1, rg_gain => -6.28 })->{steps}[3]{text}, 'SqueezeLite, ReplayGain -6.3 dB, volume 82% (digital)';
is $render->('EN', route => 'flac', out => undef)->{steps}[1]{text}, 'FLAC 24 bit / 96 kHz', 'what Lyrion makes';
is $render->('EN', route => undef, stream => {}, out => undef)->{steps}[1]{text}, '', 'not known: nothing is claimed';
unlike join('', map { $_->{text} } @{ $render->('EN', player => { name => 'X' }, file => { format => 'mp3' }, out => undef)->{steps} }), qr/0 kHz|\(\)|undef/, 'nothing empty';
is_deeply Plugins::SignalPath::Text::render({ quality => 'unknown', steps => [], settled => 1 }, $tr->('EN')), { quality => 'unknown', label => 'Unknown', settled => 1, steps => [] };

# every code Path.pm can give has a text
open my $src, '<', "$FindBin::Bin/../../src/SignalPath/Path.pm" or die $!;
my $code = do { local $/; <$src> };
my @w = grep { $_ ne 'dac' } map { /'(\w+)'/g } grep { /^\s.*_warn\(\$s, / } split /\n/, $code;
my @n = $code =~ /\{notes\} \}, '(\w+)'/g;
my @o = ($code =~ /\{ops\} \}, '(\w+)'/g, qw(roomeq fir peq loudness preamp balance width delay crossfeed));
is_deeply [ sort keys %{ { map { $_ => 1 } @w } } ], [qw(bits_down dsp_skipped lossy_step rate_down resampled rg_double)], 'codes found';
my @k = map({ "WARN_\U$_" } @w), map({ "NOTE_\U$_" } @n), map({ "OP_\U$_" } @o);
for my $k (keys(%asked), map { "PLUGIN_SIGNALPATH_$_" } @k) {
	ok defined $S{$k}{$_}, "$k $_" for qw(EN SR);
}
ok !(grep { /[\x{2013}\x{2014}]/ } map { values %$_ } values %S), 'no long dashes';

done_testing;
