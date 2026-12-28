package Load;    # tests only: Plugins::SignalPath::X comes from src/SignalPath/X.pm
use FindBin;
BEGIN {
	unshift @INC, sub {
		my (undef, $f) = @_;
		return unless $f =~ m{^Plugins/SignalPath/(\w+\.pm)\z};
		open my $fh, '<', "$FindBin::Bin/../../src/SignalPath/$1" or return;
		return $fh;
	};
}
1;
