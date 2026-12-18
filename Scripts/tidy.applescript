-- Puts a reply that MailBar began and could not finish on the screen in Mail, so that it does
-- not stay behind where nobody sees it.
-- argv: the id Mail gave the reply; or "since" and the ids of the replies Mail held before
--       MailBar asked for one ("3,5", or "-" for none), when Mail never said whether it made it
-- Output: "shown" when Mail had such a reply, otherwise "none".
-- Showing is all this does. An id counts from one again each time Mail starts, so it may by
-- now name another reply; putting that one on the screen harms nothing, closing it would.
on run argv
	return my showReply(argv)
end run

on showReply(argv)
	if application "Mail" is not running then return "none"
	if (item 1 of argv) is "since" then return my showNewReplies(item 2 of argv)
	set wanted to (item 1 of argv) as integer
	tell application "Mail"
		if not (exists outgoing message id wanted) then return "none"
		set visible of outgoing message id wanted to true
	end tell
	return "shown"
end showReply

-- Mail may make the reply a while after it was asked. Looks for one a few times.
on showNewReplies(knownText)
	set known to {}
	if knownText is not "-" and knownText is not "" then set known to my splitIDs(knownText)
	set shown to 0
	repeat 6 times
		if application "Mail" is not running then exit repeat
		set held to {}
		try
			tell application "Mail" to set held to id of every outgoing message
		end try
		repeat with candidate in held
			set oneID to contents of candidate
			if known does not contain oneID then
				try
					tell application "Mail" to set visible of outgoing message id oneID to true
					set shown to shown + 1
				end try
			end if
		end repeat
		if shown > 0 then exit repeat
		delay 4
	end repeat
	if shown > 0 then return "shown"
	return "none"
end showNewReplies
