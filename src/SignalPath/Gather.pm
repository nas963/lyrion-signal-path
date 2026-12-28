package Plugins::SignalPath::Gather;

# The facts about what a player plays now, for Path.pm: from Lyrion's song and player, SqueezeDSP's settings, the
# bridges' files and, for a squeezelite on this machine, the ALSA output it has open. Only reads, only small local files.
# Based on Chain.pm of WaveformTigo by Tigo (GPL-2.0).

use strict;
use warnings;

use Encode ();
use File::Spec ();

use Slim::Utils::Prefs;

use Plugins::SignalPath::Read;

use constant LOOK_AGAIN => 60;    # seconds before a player without a local squeezelite is looked for again

my @BRIDGES = (
	[ cast    => 'plugin.castbridge', 'castbridge.xml' ],
	[ upnp    => 'plugin.upnpbridge', 'upnpbridge.xml' ],
	[ airplay => 'plugin.raopbridge', 'raopbridge.xml' ],
);
my %LOCAL;    # player id -> { pid, card, dev } or { none => time }

sub reset { %LOCAL = (); return }

sub _slurp {
	my ($file) = @_;
	open my $fh, '<:raw', $file or return undef;
	local $/;
	my $t = <$fh>;
	close $fh;
	return $t;
}

sub _dir { return Slim::Utils::Prefs::dir() }

# Lyrion 9.1 has only _transcoded, unset when the file is sent as it is; undef when neither name exists
sub _transcoded {
	my ($song) = @_;
	for my $m (qw(_transcoded transcoded)) {
		return $song->$m ? 1 : 0 if $song->can($m);
	}
	return undef;
}

# the convert rule of the song (undef: not found), without the ones switched off under File Types, in the order of TranscodingHelper::getConvertCommand2
sub _rule {
	my ($client, $in, $out) = @_;
	my $table = \%Slim::Player::TranscodingHelper::commandTable;
	my ($model, $id) = ($client->model, $client->id);
	for my $k ("$model-$id", "*-$id", "$model-*", '*-*', 'transcode-*') {
		my $name = "$in-$out-$k";
		for (my ($p, $n) = ($name, 0); defined $table->{$p}; $p = "$name-" . ++$n) {
			next if $table->{$p} eq '-';    # sends the file as it is, so it is not the one that converts
			next if defined &Slim::Player::TranscodingHelper::enabledFormat && !Slim::Player::TranscodingHelper::enabledFormat($p);
			return $table->{$p};
		}
	}
	return undef;
}

sub _route {
	my ($rule) = @_;
	return undef unless defined $rule;
	return 'squeezedsp' if $rule =~ /\[SqueezeDSP\]/;
	return $rule =~ /\[(\w+)\]/ ? $1 : 'other';
}

sub _dsp {
	my ($client) = @_;
	no warnings 'once';
	my $dir = $Plugins::SqueezeDSP::Plugin::pluginSettingsDataDir || File::Spec->catdir(_dir(), 'SqueezeDSP', 'Settings');
	my $d = Plugins::SignalPath::Read::dsp(_slurp(File::Spec->catfile($dir, join('_', split /:/, $client->id) . '.settings.json'))) or return undef;
	my ($table, $id) = (\%Slim::Player::TranscodingHelper::commandTable, $client->id);
	$d->{rules} = (grep { /-\Q$id\E\z/i && ($table->{$_} // '') =~ /\[SqueezeDSP\]/ } keys %$table) ? 1 : 0;
	return $d;
}

sub _bridge {
	my ($client) = @_;
	for (@BRIDGES) {
		my ($type, $ns, $default) = @$_;
		my $name = preferences($ns)->get('configfile') || $default;
		my $file = File::Spec->file_name_is_absolute($name) ? $name : File::Spec->catfile(_dir(), $name);
		my $b = Plugins::SignalPath::Read::bridge(_slurp($file), $client->id) or next;
		my $device = $b->{friendly_name} || $b->{name};
		return { %$b, type => $type, name => defined $device ? Encode::decode('UTF-8', $device) : undef };
	}
	return undef;
}

# the arguments of a process: { mac, card, dev } when it is a squeezelite with a card
sub _squeezelite {
	my ($proc, $pid) = @_;
	my $args = _slurp("$proc/$pid/cmdline");
	return undef unless defined $args && $args =~ /squeezelite/;
	return Plugins::SignalPath::Read::squeezelite(split /\0/, $args);
}

# the ALSA output that the squeezelite of this player has open, or undef (another machine, or closed)
sub _out {
	my ($id, $proc) = @_;
	$id = lc $id;
	my $l = $LOCAL{$id};
	return undef if $l && $l->{none} && time - $l->{none} < LOOK_AGAIN;
	my $s = $l && $l->{pid} ? _squeezelite($proc, $l->{pid}) : undef;
	if (!$s || $s->{mac} ne $id) {
		$s = undef;
		opendir my $dh, $proc or return undef;
		for my $pid (grep { /^\d+\z/ } readdir $dh) {
			my $q = _squeezelite($proc, $pid) or next;
			next unless $q->{mac} eq $id;
			$s = $q;
			$LOCAL{$id} = { pid => $pid };
			last;
		}
		closedir $dh;
		if (!$s) {
			$LOCAL{$id} = { none => time };
			return undef;
		}
	}
	return Plugins::SignalPath::Read::hw_params(_slurp("$proc/asound/$s->{card}/pcm$s->{dev}p/sub0/hw_params"));
}

# facts($client, proc => '/proc') -> the facts as Path.pm wants them
sub facts {
	my ($client, %o) = @_;
	my $sp = preferences('server')->client($client);
	my $master = $client->master;    # Lyrion makes one stream for a sync group, by the rules and ReplayGain of its master
	my ($max) = sort { $a <=> $b } grep { $_ } map { $_->maxSupportedSamplerate } $client->syncGroupActiveMembers;
	my $volume = $sp->get('volume') // $client->volume // 0;    # the one that is set (below 0: muted); volume() follows a fade
	my %f = (
		playing => $client->isPlaying ? 1 : 0,
		elapsed => $client->songElapsedSeconds // 0,
		player  => {
			id => $client->id, name => $client->name, model_name => $client->modelName || $client->model, max_rate => $max,
			volume => $volume < 0 ? 0 : $volume, digital_volume => ($sp->get('digitalVolumeControl') // 1) ? 1 : 0, synced => $client->isSynced ? 1 : 0,
		},
		lms    => { rg_mode => preferences('server')->client($master)->get('replayGainMode') || 0, rg_gain => 0 },
		dsp    => _dsp($master),
		bridge => _bridge($client),
		out    => _out($client->id, $o{proc} // '/proc'),
	);
	my $song = $client->playingSong or return \%f;
	my $track = $song->currentTrack or return \%f;

	# not opened yet (stopped, or just starting): Lyrion has not chosen a rule, and an unset _transcoded means nothing
	return \%f if $song->can('_streamFormat') && !defined $song->_streamFormat;

	my $known = sub { my $v = shift; return $v && $v ne 'unk' ? $v : undef };
	my ($in, $sent) = map { $known->($_) } $track->content_type, $song->streamformat;
	my $converted = _transcoded($song);
	my $want = $song->can('wantFormat') ? $song->wantFormat : undef;    # what a stream holds, when Lyrion unpacks it
	$f{file} = {
		format  => $in,
		rate    => $track->samplerate || $song->samplerate || undef,
		bits    => $track->samplesize || $song->samplesize || undef,
		bitrate => $track->bitrate || undef,
		remote  => $track->remote ? 1 : 0,
	};
	my $rule = $converted ? _rule($master, $want || $in || '', $sent // '') : undef;
	$f{route} = $converted ? _route($rule) : 'native';
	$f{stream} = {
		format => $sent, transcoded => $converted,
		bits => ($f{route} // '') eq 'squeezedsp' && $rule =~ /--bitsout=(\d+)/ ? $1 + 0 : undef,
	};
	$f{lms}{rg_gain} = $song->replayGain || 0;
	return \%f;
}

1;
