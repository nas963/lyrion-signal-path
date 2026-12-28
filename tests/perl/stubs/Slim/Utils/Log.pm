package Slim::Utils::Log;    # tests only: keeps the error lines
our @ERRORS;
sub import { no strict 'refs'; *{ caller() . '::logger' } = \&logger }
sub logger { return bless {}, __PACKAGE__ }
sub addLogCategory { return logger() }
sub info {}
sub debug {}
sub warn {}
sub error { push @ERRORS, $_[1] }
1;
