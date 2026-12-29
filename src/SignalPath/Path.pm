package Plugins::SignalPath::Path;

# From the facts about a player (Gather.pm) to the steps of the signal path, their warnings and one verdict.
# Plain Perl, no Lyrion, no texts (Text.pm).
#
# The verdict is that of the worst step:
#   lossless   the samples pass unchanged (packing them again, as APE to FLAC, is no change)
#   processed  something changes them: DSP, ReplayGain, digital volume, a lower rate or fewer bits, DSD to PCM
#   unknown    it cannot be told
#   lossy      the source or a step is lossy

use strict;
use warnings;

use constant SETTLED => 5;    # seconds into a track before the DAC is compared with the stream
use constant { AIRPLAY_RATE => 44100, AIRPLAY_BITS => 16 };

my %LOSSY = map { $_ => 1 } qw(mp3 aac mp4 mp4x ogg ops wma wmap mpc spt hls);
my %DSD   = map { $_ => 1 } qw(dsf dff wvpx);
my %EXACT = map { $_ => 1 } qw(flc alc alcx ape wvp wav aif pcm wmal ogf);
my %PCM   = map { $_ => 1 } qw(pcm wav aif);
my %RANK  = (lossless => 0, processed => 1, unknown => 2, lossy => 3);

sub is_lossy { return $LOSSY{ $_[0] // '' } ? 1 : 0 }
sub is_dsd   { return $DSD{ $_[0] // '' } ? 1 : 0 }

# the verdict on a format by itself; one that is not on a list is unknown, never lossless
sub _format {
	my $f = $_[0] // '';
	return $LOSSY{$f} ? 'lossy' : $EXACT{$f} || $DSD{$f} ? 'lossless' : 'unknown';
}

# out_rate($rate, $max) -> the rate after Lyrion's limit, as CapabilitiesHelper::samplerateLimit: a limit of the
# 48 kHz family becomes the one of the 44.1 kHz family for a source of that family
sub out_rate {
	my ($rate, $max) = @_;
	return $rate unless $rate && $max && $max < $rate;
	return int($max * 11025 / 12000) if $max % 12000 == 0 && $rate % 11025 == 0;
	return $max;
}

sub _step {
	my ($key, %data) = @_;
	return { key => $key, quality => 'lossless', data => \%data, ops => [], warnings => [], notes => [] };
}

sub _worse {
	my ($s, $q) = @_;
	$s->{quality} = $q if $RANK{$q} > $RANK{ $s->{quality} };
	return;
}

sub _warn {
	my ($s, $code, $from, $to) = @_;
	push @{ $s->{warnings} }, { code => $code, args => { from => $from, to => $to } };
	return;
}

# the sound goes on as $to ({ format, rate, bits }) after step $s; $from is what came in
sub _pass {
	my ($s, $from, $to) = @_;
	if (is_lossy($to->{format}) && !is_lossy($from->{format})) {
		_worse($s, 'lossy');
		_warn($s, 'lossy_step', $from->{format}, $to->{format});
		return;
	}
	_worse($s, 'unknown') if _format($to->{format}) eq 'unknown';
	if (is_dsd($from->{format})) {
		return if is_dsd($to->{format});
		push @{ $s->{ops} }, 'dsd_pcm';
		_worse($s, 'processed');
		return;
	}
	if ($from->{rate} && $to->{rate} && $from->{rate} != $to->{rate}) {
		_worse($s, 'processed');
		_warn($s, $to->{rate} < $from->{rate} && $s->{key} ne 'dac' ? 'rate_down' : 'resampled', $from->{rate}, $to->{rate});
	}
	if ($from->{bits} && $to->{bits} && $to->{bits} < $from->{bits} && !is_lossy($from->{format})) {
		_worse($s, 'processed');
		_warn($s, 'bits_down', $from->{bits}, $to->{bits});
	}
	return;
}

# what Lyrion or SqueezeDSP makes of the file
sub _converted {
	my ($f, $cur) = @_;
	my $s = $f->{stream} || {};
	return {
		format => $s->{format},
		rate   => is_dsd($cur->{format}) ? undef : out_rate($cur->{rate}, $f->{player}{max_rate}),
		bits   => $s->{bits} // (is_dsd($cur->{format}) ? undef : $cur->{bits}),
	};
}

# what the bridge sends on, from its <mode>: "flc,r:-48000,s:24" (a minus: at most)
sub _bridged {
	my ($b, $cur) = @_;
	if ($b->{type} eq 'airplay') {
		return { format => ($b->{alac_encode} // '') eq '1' ? 'alc' : 'pcm', rate => AIRPLAY_RATE, bits => AIRPLAY_BITS };
	}
	my %o = %$cur;
	my ($codec, @opt) = split /,/, lc($b->{mode} // 'thru');
	($codec) = split /:/, $codec // '';
	$o{format} = $codec unless ($codec // '') =~ /^(?:|thru|auto)\z/;
	for (@opt) {
		if (/^r:(-?)(\d+)\z/) { $o{rate} = $2 + 0 unless $1 && $o{rate} && $o{rate} <= $2 }
		elsif (/^s:(\d+)\z/)  { $o{bits} = $1 + 0 }
	}
	if ($b->{type} eq 'upnp' && ($b->{L24_format} // '') eq '2' && $PCM{ $o{format} // '' } && ($o{bits} // 0) > 16) {
		$o{bits} = 16;
	}
	return \%o;
}

sub _dsp_ops {
	my ($d) = @_;
	my @ops = $d->{roomeq} ? 'roomeq' : defined $d->{fir} ? 'fir' : ();
	push @ops, grep { $d->{$_} } qw(peq loudness preamp balance width delay crossfeed);
	push @ops, 'replaygain' if $d->{rg};
	return @ops;
}

# 0 while the track is too young for the DAC to be compared
sub _settled { return !$_[0]{playing} || ($_[0]{elapsed} // 0) >= SETTLED ? 1 : 0 }

# the DAC as ALSA has it open, compared with the stream
sub _dac {
	my ($f, $cur) = @_;
	my $out = $f->{out};
	my $s = _step('dac', out => $out);
	return $s unless $f->{playing} && _settled($f);
	if ($out->{dsd}) {
		_worse($s, 'unknown') unless is_dsd($cur->{format});
		return $s;
	}
	# DSD over PCM: 16 bits of DSD in every sample
	return $s if is_dsd($cur->{format}) && $cur->{rate} && $out->{rate} * 16 == $cur->{rate};
	_pass($s, $cur, { format => 'pcm', %$out });
	return $s;
}

# build(\%facts) -> { quality, steps, upto, settled }; upto: the device the path ends at when the DAC cannot be seen;
# settled 0: ask again in a few seconds, the DAC could not be compared yet
sub build {
	my ($f) = @_;
	my $file = $f->{file} or return { quality => 'unknown', steps => [], upto => undef, settled => _settled($f) };
	my ($p, $lms, $st, $d, $b) = map { $_ || {} } @$f{qw(player lms stream dsp bridge)};
	my $through = ($f->{route} // '') eq 'squeezedsp';
	my $bridged = $b->{type} ? 1 : 0;
	my $cur = { map { $_ => $file->{$_} } qw(format rate bits) };
	my @steps;

	push @steps, my $s = _step('file', %$file);
	_worse($s, _format($file->{format}));

	push @steps, $s = _step('lms');
	if (!$through) {
		if (!defined $st->{transcoded} || !defined $f->{route}) { _worse($s, 'unknown') }
		elsif ($st->{transcoded}) {
			my $to = _converted($f, $cur);
			_pass($s, $cur, $to);
			$s->{data}{out} = $cur = $to;
		}
		# SqueezeDSP is on for this player, but Lyrion took another rule for this track. For DSD that is how Room EQ sets it up.
		if ($d->{on} && $d->{rules} && !$file->{remote}) {
			if (is_dsd($file->{format})) { push @{ $s->{notes} }, 'dsp_skipped' } else { _warn($s, 'dsp_skipped') }
		}
	}
	else {
		push @steps, $s = _step('dsp', on => $d->{on} ? 1 : 0);
		my $to = _converted($f, $cur);
		_pass($s, $cur, $to);
		$s->{data}{out} = $cur = $to;
		if ($d->{on}) {
			my @ops = _dsp_ops($d);
			push @{ $s->{ops} }, @ops;
			_worse($s, 'processed') if @ops;
			_warn($s, 'rg_double') if $d->{rg} && $lms->{rg_mode};
		}
		else { push @{ $s->{notes} }, 'dsp_bypass' }
	}

	# Lyrion only sends the ReplayGain and the volume; the player applies them to the decoded sound, after SqueezeDSP.
	# A bridge is the player for Lyrion.
	my %rg = (rg_mode => $lms->{rg_mode} // 0, rg_gain => $lms->{rg_gain} // 0);
	my $gain = $rg{rg_mode} && $rg{rg_gain};

	if ($bridged) {
		push @steps, $s = _step('bridge', type => $b->{type}, %rg);
		_worse($s, 'processed') if $gain;
		my $to = _bridged($b, $cur);
		_pass($s, $cur, $to);
		$s->{data}{out} = $cur = $to;
	}

	push @steps, $s = _step('player', name => $bridged ? $b->{name} // $p->{name} : $p->{name},
		model => $bridged ? undef : $p->{model_name}, $bridged ? () : %rg,
		volume => $p->{volume}, volume_by => $bridged ? 'device' : $p->{digital_volume} ? 'digital' : 'fixed');
	_worse($s, 'processed') if !$bridged && ($gain || $p->{digital_volume} && defined $p->{volume} && abs($p->{volume}) < 100);
	push @{ $s->{notes} }, 'synced' if $p->{synced};

	push @steps, _dac($f, $cur) if $f->{out} && !$bridged;

	my $total = _step('');
	_worse($total, $_->{quality}) for @steps;
	return { quality => $total->{quality}, steps => \@steps, upto => $steps[-1]{key} eq 'dac' ? undef : $s->{data}{name},
		settled => _settled($f) };
}

1;
