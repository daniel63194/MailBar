-- Reads one inbox message the way Mail itself shows it, as plain text. This is the slow way
-- (Mail converts the message for us, which can take seconds); detail.applescript is tried
-- first, and this one only when the message's source holds nothing MailBar can show.
-- argv: accountID, messageNumericID
-- Output fields, separated by character 31:
--   to, cc, attachment names (one per line), all headers, plain-text content
on run argv
	return my readMessage(argv)
end run

on readMessage(argv)
	set aid to item 1 of argv
	set theID to (item 2 of argv) as integer
	set US to character id 31
	set toList to {}
	set ccList to {}
	set attNames to {}
	set hdrs to ""
	tell application "Mail"
		set mb to my inboxOf(account id aid)
		set m to «class mssg» id theID of mb
		try
			set toList to address of every to recipient of m
		end try
		try
			set ccList to address of every cc recipient of m
		end try
		try
			set attNames to name of every mail attachment of m
		end try
		try
			set hdrs to all headers of m
		end try
		set bodyText to content of m
	end tell
	if bodyText is missing value then set bodyText to ""
	if hdrs is missing value then set hdrs to ""
	set AppleScript's text item delimiters to ", "
	set toText to toList as text
	set ccText to ccList as text
	set AppleScript's text item delimiters to (character id 10)
	set attText to attNames as text
	set AppleScript's text item delimiters to ""
	-- Every field but the last is cleared of the separator: a file name or a header is
	-- written by the sender, and must not be able to pass for the field after it.
	return (my oneField(toText)) & US & (my oneField(ccText)) & US & (my oneField(attText)) & US & (my oneField(hdrs)) & US & (bodyText as text)
end readMessage
