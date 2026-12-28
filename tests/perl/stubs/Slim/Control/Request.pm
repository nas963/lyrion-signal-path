package Slim::Control::Request;    # tests only
our @DISPATCH;
sub addDispatch { push @DISPATCH, [@_] }
1;
