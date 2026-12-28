#!/bin/sh
# Runs the Perl tests (src/SignalPath exposed as Plugins::SignalPath) and the script's node tests.
cd "$(dirname "$0")/.." || exit 1
fail=0
for t in tests/perl/*.t; do
	echo "== $t"
	perl -Itests/perl/stubs -Itests/perl "$t" || fail=1
done
for t in tests/*.test.js; do
	[ -e "$t" ] || continue
	echo "== $t"
	node --test "$t" || fail=1
done
exit $fail
