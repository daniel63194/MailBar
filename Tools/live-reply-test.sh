#!/bin/bash
# Checks on REAL mail that a reply written in MailBar goes out through Mail as it should.
#
#   Tools/live-reply-test.sh accounts
#   Tools/live-reply-test.sh run --account 1 --yes-send-two-emails-to-myself
#
# "run" sends two emails, both only to the account's own address: a test message, and the
# reply to it, sent through the same code the app uses. Then it reads the reply back and
# reports how it arrived. Nothing is sent without the long flag. Mail must be open; the first
# time, macOS may ask whether the terminal may control Mail.
#
# This tool is never part of MailBar.app. It is compiled here from the app's own code for
# talking to Mail, so that what it tests is what the app does.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=".build/live-test"
mkdir -p "$WORK"

# The scripts exactly as the app ships them: each with the shared handlers in front.
for script in Scripts/*.applescript; do
	name="$(basename "$script" .applescript)"
	[ "$name" = "_lib" ] && continue
	cat Scripts/_lib.applescript "$script" > "$WORK/$name.applescript"
done

SOURCES=()
while IFS= read -r file; do
	# The store needs the app's made-up mail; nothing here uses it.
	[ "$(basename "$file")" = "MailStore.swift" ] && continue
	SOURCES+=("$file")
done < <(find Sources/Core -name '*.swift' | sort)

swiftc -parse-as-library -module-name MailBarLiveTest -target "$(uname -m)-apple-macos14.0" \
	"${SOURCES[@]}" Tools/LiveReplyTest/main.swift -o "$WORK/mailbar-live-test"

exec "$WORK/mailbar-live-test" "$@"
