#!/bin/sh
# Runs a test command (make test runs swift test) with a windfall home of its
# own: a new .windfall folder with the outcome log on, its marker made as
# `windfall outcomes on` makes it, an empty file with mode 0600. A test that
# reads or writes a windfall home makes a temporary one (TemporaryHome in
# Tests/WindfallCLITests), so the run must leave this home as it found it.
# When it does not, a test used the home the environment named, which is
# yours when you run swift test yourself, and the run fails. The folder is
# removed afterwards either way.
#
#   tools/with-test-home.sh swift test --filter LabRoutingTests

set -u
root=$(mktemp -d "${TMPDIR:-/tmp}/windfall-test-home.XXXXXX") || exit 1
trap 'rm -rf "$root"' EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
home="$root/.windfall"
mkdir -m 700 "$home" || exit 1
(umask 077 && : > "$home/outcomes-on") || exit 1

# A zsh line that starts with a space exports WINDFALL_OUTCOME_ID=private,
# and windfall then starts no record. Dropped here, so a test that writes to
# the log is caught whatever line started the run.
unset WINDFALL_OUTCOME_ID
WINDFALL_HOME="$home" "$@"
status=$?

left=$(ls -A "$home" | grep -vx 'outcomes-on' | tr '\n' ' ')
if [ ! -f "$home/outcomes-on" ] || [ -s "$home/outcomes-on" ]; then
    left="${left}outcomes-on "
fi
if [ -n "$left" ]; then
    # Starts with "Test run with", so the log filter in AGENTS.md keeps it.
    echo "Test run with its own windfall home failed: the tests changed ${left}there, so a test used the home the environment named. Give that test a TemporaryHome." >&2
    exit 1
fi
exit "$status"
