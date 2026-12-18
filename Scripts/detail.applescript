-- Reads one inbox message as it was sent. argv: accountID, messageNumericID, largestSourceInBytes
-- Output fields, separated by character 31:
--   size in bytes, two flags ("1" or "0" each: the message was replied to, Mail holds it
--   for junk), the addresses of the user's own accounts (one per line), "source" or "none",
--   and then the message's raw source.
--
-- Asking Mail for the source takes a fraction of a second whatever the message looks like;
-- asking it for the text ("content") can take ten seconds for one newsletter. MailBar reads
-- the source itself. The source is left out ("none") when the message is larger than the
-- limit, because it would carry every attachment along.
on run argv
	return my readSource(argv)
end run

on readSource(argv)
	set aid to item 1 of argv
	set theID to (item 2 of argv) as integer
	set limit to (item 3 of argv) as integer
	set US to character id 31
	set own to {}
	set replied to "0"
	set junkFlag to "0"
	-- ("kind" would do as a name, were it not a word of AppleScript's own: setting it fails.)
	set srcState to "none"
	set src to ""
	tell application "Mail"
		set mb to my inboxOf(account id aid)
		set m to «class mssg» id theID of mb
		set sz to message size of m
		try
			if was replied to of m then set replied to "1"
		end try
		try
			if junk mail status of m then set junkFlag to "1"
		end try
		if not (sz > limit) then
			try
				set src to source of m
				if src is missing value then set src to ""
				if src is not "" then set srcState to "source"
			end try
		end if
	end tell
	set own to my ownAddresses()
	set AppleScript's text item delimiters to (character id 10)
	set ownText to own as text
	set AppleScript's text item delimiters to ""
	return (sz as text) & US & replied & junkFlag & US & ownText & US & srcState & US & (src as text)
end readSource
