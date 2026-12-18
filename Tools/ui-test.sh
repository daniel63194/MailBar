#!/bin/bash
# Runs the app's own interface test: MailBar opens with made-up mail (never your real mail),
# clicks and types by itself, and reports what worked. A second MailBar icon and its popover
# appear on screen for about half a minute. Run it with the screen on: locked or asleep,
# macOS doesn't finish window animations or deliver button shortcuts, and the checks that
# wait for those are skipped. While it runs the display is kept from going to sleep.
#
#   Tools/ui-test.sh           uses MailBar.app as it is (builds it first if missing)
#
# MAILBAR_SELFTEST_IGNORE_SCREEN=1 in front runs every check even with the screen locked, to
# find out what works then: the checks that need the screen may then fail for that reason.
#
# Exits with 0 when no check failed.
set -euo pipefail
cd "$(dirname "$0")/.."
[ -d MailBar.app ] || ./build.sh
OUT="$PWD/.build/ui-test"
rm -rf "$OUT"
status=0
caffeinate -di MailBar.app/Contents/MacOS/MailBar -MailBarSelfTest "$OUT" || status=$?
echo "The report and a picture of each screen are in .build/ui-test/"
exit "$status"
