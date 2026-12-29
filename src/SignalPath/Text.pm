package Plugins::SignalPath::Text;

# The texts of a path (Path.pm), in the language of the $tr function: $tr->('PLUGIN_SIGNALPATH_...') gives the
# string, with sprintf places. Plain Perl, no Lyrion.

use strict;
use warnings;

use Plugins::SignalPath::Path;

my %NAMES = (flc => 'FLAC', alc => 'ALAC', alcx => 'ALAC', ape => 'APE', wvp => 'WavPack', wav => 'WAV', aif => 'AIFF',
	pcm => 'PCM', mp3 => 'MP3', aac => 'AAC', mp4 => 'AAC', mp4x => 'AAC', ogg => 'Ogg Vorbis', ops => 'Opus',
	ogf => 'Ogg FLAC', wma => 'WMA', wmal => 'WMA Lossless');
use constant DSD64 => 2822400;

sub _rate { my $r = $_[0] / 1000; return ($r == int $r ? $r : sprintf '%.1f', $r) . ' kHz' }

# fmt($format, $bits, $rate) -> "FLAC 24 bit / 96 kHz", "DSD64"; what is not known is left out
sub fmt {
	my ($format, $bits, $rate) = @_;
	if (Plugins::SignalPath::Path::is_dsd($format)) {
		return 'DSD' . ($rate && $rate >= DSD64 ? int($rate / DSD64 + 0.5) * 64 : '');
	}
	my $name = defined $format ? $NAMES{$format} // uc $format : undef;
	my $tech = join ' / ', ($bits && !Plugins::SignalPath::Path::is_lossy($format) ? "$bits bit" : ()), ($rate ? _rate($rate) : ());
	return join ' ', grep { defined && length } $name, $tech;
}

sub render {
	my ($path, $tr) = @_;
	my $t = sub {
		my ($key, @args) = @_;
		my $s = $tr->("PLUGIN_SIGNALPATH_$key");
		return @args ? sprintf($s, @args) : $s;
	};
	my $out = sub { my $o = shift || {}; return fmt(@$o{qw(format bits rate)}) };
	my $rg = sub {
		my $d = shift;
		return !$d->{rg_mode} ? $t->('RG_OFF') : $d->{rg_gain} ? $t->('RG_GAIN', sprintf '%.1f', $d->{rg_gain}) : $t->('RG_NONE');
	};
	my %text = (
		file => sub {
			my $s = $out->($_[0]{data});
			return length $s ? $s : $t->('UNKNOWN_FORMAT');
		},
		lms => sub {
			my $s = $_[0];
			return $s->{quality} eq 'unknown' ? '' : $t->('PASSED') unless $s->{data}{out};
			return join ' -> ', grep { length } join(', ', map { $t->("OP_\U$_") } @{ $s->{ops} }), $out->($s->{data}{out});
		},
		dsp => sub {
			return join ' -> ', grep { length } join(', ', map { $t->("OP_\U$_") } @{ $_[0]{ops} }), $out->($_[0]{data}{out});
		},
		bridge => sub {
			my $d = $_[0]{data};
			my $s = $out->($d->{out});
			return join ' -> ', ($d->{rg_mode} ? $rg->($d) : ()), length $s ? $s : $t->('PASSED');
		},
		player => sub {
			my $d = $_[0]{data};
			my $volume = $d->{volume_by} eq 'fixed' ? $t->('VOL_FIXED')
				: defined $d->{volume} ? $t->("VOL_\U$d->{volume_by}", int(abs($d->{volume}) + 0.5)) : undef;
			return join ', ', grep { defined && length } $d->{model}, (defined $d->{rg_mode} ? $rg->($d) : ()), $volume;
		},
		dac    => sub {
			my $o = $_[0]{data}{out};
			return $t->('MEASURED', $o->{dsd} ? fmt('dsf', undef, $o->{dsd}) : fmt(undef, @$o{qw(bits rate)}));
		},
	);
	my %title = (
		file   => sub { return $t->($_[0]{data}{remote} ? 'STREAM' : 'FILE') },
		lms    => sub { return 'Lyrion' },
		dsp    => sub { return 'SqueezeDSP' },
		bridge => sub { return $t->("BRIDGE_\U$_[0]{data}{type}") },
		player => sub { return $_[0]{data}{name} // '' },
		dac    => sub { return 'DAC' },
	);
	# the values of a warning, by its kind
	my $value = sub {
		my ($code, $v) = @_;
		return !defined $v ? $t->('UNKNOWN_FORMAT') : $code eq 'lossy_step' ? fmt($v) : $code eq 'bits_down' ? "$v bit" : _rate($v);
	};
	my @steps = map {
		my $s = $_;
		+{
			key => $s->{key}, title => $title{ $s->{key} }->($s), text => $text{ $s->{key} }->($s), quality => $s->{quality},
			warnings => [ map {
				my ($code, $a) = @$_{qw(code args)};
				$code =~ /^(?:rg_double|dsp_skipped)\z/ ? $t->("WARN_\U$code") : $t->("WARN_\U$code", map { $value->($code, $_) } @$a{qw(from to)});
			} @{ $s->{warnings} } ],
			notes => [ map { $t->("NOTE_\U$_") } @{ $s->{notes} } ],
		};
	} @{ $path->{steps} };
	return {
		quality => $path->{quality},
		label   => $path->{quality} eq 'lossless' && defined $path->{upto} ? $t->('UPTO', $path->{upto}) : $t->("Q_\U$path->{quality}"),
		settled => $path->{settled},
		steps   => \@steps,
	};
}

1;
