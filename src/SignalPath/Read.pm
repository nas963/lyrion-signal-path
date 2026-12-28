package Plugins::SignalPath::Read;

# Readers of what other programs write: SqueezeDSP's settings of a player, the bridges' XML, the arguments of a
# running squeezelite and ALSA's hw_params. Plain Perl, no Lyrion. Missing or broken input gives undef.
# Based on Chain.pm of WaveformTigo by Tigo (GPL-2.0).

use strict;
use warnings;

use JSON::PP ();

sub _num { my $v = shift; return defined $v && !ref $v && $v =~ /^\s*[-+]?(?:\d+\.?\d*|\.\d+)\s*\z/ ? $v + 0 : undef }
sub _on  { my $v = shift; return defined $v && ("$v" eq '1' || lc "$v" eq 'true') ? 1 : 0 }
sub _hash { return ref $_[0] eq 'HASH' ? $_[0] : {} }

# dsp($json_text) -> the settings of SqueezeDSP for one player that matter for the sound
sub dsp {
	my ($text) = @_;
	my $j = eval { JSON::PP->new->relaxed->decode($text // '') };
	return undef unless ref $j eq 'HASH' && ref $j->{Client} eq 'HASH';
	my $c = $j->{Client};
	my $fir = defined $c->{FIRWavFile} && !ref $c->{FIRWavFile} ? $c->{FIRWavFile} : '';
	$fir =~ s{.*[/\\]}{};
	$fir = undef if $fir eq '' || $fir eq '-' || lc $fir eq 'none';
	my $cross = defined $c->{Crossfeed} && !ref $c->{Crossfeed} ? lc $c->{Crossfeed} : '';
	return {
		on        => defined $c->{Bypass} && "$c->{Bypass}" eq '0' ? 1 : 0,    # on only when Bypass is exactly 0
		fir       => $fir,
		roomeq    => defined $fir && $fir =~ /^RoomEQ_/ ? 1 : 0,
		peq       => scalar(grep { (_num(_hash($_)->{Gain}) // 0) != 0 || (_hash($_)->{FilterType} // '') =~ /pass/i } ref $c->{Filters} eq 'ARRAY' ? @{ $c->{Filters} } : ()),
		loudness  => _on(_hash($c->{Loudness})->{enabled}),
		preamp    => _num($c->{Preamp}) // 0,
		balance   => _num($c->{Balance}) // 0,
		width     => _num($c->{Width}) // 0,
		delay     => _num(ref $c->{Delay} eq 'HASH' ? $c->{Delay}{delay} : $c->{Delay}) // 0,
		crossfeed => $cross eq '' || $cross eq 'off' ? undef : $cross,
		rg        => _on(_hash($c->{ReplayGain})->{enabled}),
	};
}

# the simple <name>value</name> elements of a piece of XML
sub _elements {
	my ($xml) = @_;
	my %h;
	while ($xml =~ m{<(\w+)>([^<]*)</\1>}g) {
		my ($k, $v) = ($1, $2);
		$v =~ s/&lt;/</g; $v =~ s/&gt;/>/g; $v =~ s/&quot;/"/g; $v =~ s/&apos;/'/g; $v =~ s/&amp;/&/g;
		$h{$k} = $v;
	}
	delete @h{qw(credentials password)};
	return \%h;
}

# bridge($xml, $mac) -> the settings of the device with this MAC: <common>, overlaid by the device's own
sub bridge {
	my ($xml, $mac) = @_;
	return undef unless defined $xml && defined $mac;
	my ($common) = $xml =~ m{<common>(.*?)</common>}s;
	while ($xml =~ m{<device>(.*?)</device>}gs) {
		my $d = _elements($1);
		return { %{ _elements($common // '') }, %$d } if lc($d->{mac} // '') eq lc $mac;
	}
	return undef;
}

# squeezelite(@argv) -> { mac, card, dev } of a squeezelite that opens an ALSA card directly. The card is a name or
# "cardN", as the folders in /proc/asound. Squeezelite writes NULs over the colons of -m in its own arguments, so
# in /proc the MAC is six arguments.
sub squeezelite {
	my @a = @_;
	return undef unless @a && $a[0] =~ m{(?:^|/)squeezelite[^/]*\z};
	my ($mac, $out);
	for my $i (1 .. $#a - 1) {
		if ($a[$i] eq '-m' && !defined $mac) {
			my @p = @a[ $i + 1 .. ($i + 6 > $#a ? $#a : $i + 6) ];
			$mac = lc(@p == 6 && !(grep { !/^[0-9A-Fa-f]{2}\z/ } @p) ? join ':', @p : $p[0]);
		}
		$out = $a[ $i + 1 ] if $a[$i] eq '-o' && !defined $out;
	}
	return undef unless defined $mac && defined $out;
	return undef unless $out =~ /^(?:plug)?hw:(?:CARD=)?(\w+)(?:,(?:DEV=)?(\d+))?/;
	my ($card, $dev) = ($1, $2 // 0);
	return { mac => $mac, card => $card =~ /^\d+\z/ ? "card$card" : $card, dev => $dev + 0 };
}

# hw_params($text) -> { bits, rate } of the open ALSA output; native DSD: { dsd => its bit rate }
sub hw_params {
	my ($text) = @_;
	my ($format) = ($text // '') =~ /^format:\s*(\w+)/m or return undef;
	my ($rate) = $text =~ /^rate:\s*(\d+)/m or return undef;
	return { dsd => $rate * $1 } if $format =~ /^DSD_U(\d+)/;
	return undef unless $format =~ /^[SU](\d+)/ || $format =~ /^FLOAT(\d*)/;
	return { bits => ($1 || 32) + 0, rate => $rate + 0 };
}

1;
