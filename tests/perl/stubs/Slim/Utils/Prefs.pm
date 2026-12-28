package Slim::Utils::Prefs;    # tests only: prefs in memory, per client too
our ($DIR, %NS);
sub import { no strict 'refs'; *{ caller() . '::preferences' } = \&preferences }
sub preferences { return $NS{ $_[0] } //= bless {}, __PACKAGE__ }
sub client { return $_[0]{ 'client ' . $_[1]->id } //= bless {}, __PACKAGE__ }
sub dir { return $DIR }
sub get { return $_[0]{ $_[1] } }
sub set { return $_[0]{ $_[1] } = $_[2] }
1;
