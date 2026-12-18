#!/bin/bash
# Checks on REAL mail how MailBar reads the messages in your inboxes, in numbers.
#
#   Tools/read-check.sh run [--messages 40]
#
# It only reads: nothing is sent, changed, marked as read or opened, and it prints numbers
# only, never a sender, a subject or a word of any message. Mail must be open; the first
# time, macOS may ask whether the terminal may control Mail.
#
# This tool is never part of MailBar.app. It is compiled here from the app's own code for
# talking to Mail and for reading messages, so that what it measures is what the app does.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK=".build/read-check"
mkdir -p "$WORK"

# The scripts exactly as the app ships them: each with the shared handlers in front. Only
# the two that read are taken along; the ones that send or move mail are not even there.
for name in fetch detail; do
	cat Scripts/_lib.applescript "Scripts/$name.applescript" > "$WORK/$name.applescript"
done

SOURCES=()
while IFS= read -r file; do
	# The store needs the app's made-up mail; nothing here uses it.
	[ "$(basename "$file")" = "MailStore.swift" ] && continue
	SOURCES+=("$file")
done < <(find Sources/Core -name '*.swift' | sort)

swiftc -parse-as-library -module-name MailBarReadCheck -target "$(uname -m)-apple-macos14.0" \
	"${SOURCES[@]}" Tools/ReadCheck/main.swift -o "$WORK/mailbar-read-check"

exec "$WORK/mailbar-read-check" "$@"
