package Slim::Utils::Strings;    # tests only
sub import { no strict 'refs'; *{ caller() . '::cstring' } = \&cstring }
sub cstring { return $_[1] }
1;
