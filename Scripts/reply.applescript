-- Has Mail send a reply that was written in MailBar.
-- argv: accountID, messageNumericID, "one" or "all", the path of a private folder,
--       "send", "check" or "window"
-- The folder holds two UTF-8 files written by MailBar: text.txt, the reply's text, and
-- request.txt, whose first line is the Message-ID of the message being answered and whose
-- other lines are the addresses MailBar showed as recipients. None of this is passed on the
-- command line, where every process on the Mac could read it. The script writes progress.txt
-- into the same folder as it goes, so that MailBar knows how far it got if it never answers:
-- "start"; "creating", the ids of the replies Mail already holds and a full stop, just before
-- Mail is asked for the reply ("uncreated" if it then says no); "created" and the reply's id;
-- "sending"; and at the end "sent", "held" or "notsent".
--
-- Output, fields separated by character 31:
--   "sent"                         Mail took the reply into its outgoing mail
--   "review", reason, detail       Reasons after which nothing was sent: "original" (the
--                                  message is not the one MailBar meant; no reply was made),
--                                  "text", "recipients" (detail: the addresses Mail's reply
--                                  goes to, one per line), "sender" (detail: who Mail would
--                                  send it from; empty when that could not be checked),
--                                  "fill-error".
--                                  "held": Mail was asked to send, had not sent the reply 45
--                                  seconds later, and the reply shows when it is put on the
--                                  screen: most likely Mail is asking something about it.
--                                  "send-error": Mail failed, quit or started again while
--                                  sending, or had not said in 45 seconds that the reply went
--                                  out while what it still holds of it does not show
--                                  ("unconfirmed"): only Mail knows how far it got.
--                                  Except for "original", the reply is put on the screen in
--                                  Mail, without bringing Mail to the front.
--   "checked"                      ("check" mode) everything matched; the reply was not sent
--                                  and is in front in Mail to be looked at
--   "window", "filled", "empty"    ("window" mode) the reply is in front in Mail: with the
--     or "plain"                   text in it, without it (it could not be put there), or as
--                                  Mail made it because there was no text to put
--
-- Mail creates the reply itself, so it has the right account, subject and thread. Before it
-- is sent, this script checks that Mail took the text as it was written, that the reply goes
-- to the people MailBar showed (the user's own addresses aside) and that it leaves from one
-- of the user's own addresses. If anything differs, the reply is put on the screen in Mail
-- instead of being sent.
--
-- How Mail behaves here (macOS 27), which the order of the steps depends on:
--   * "reply" answers only when the new reply has finished loading. Nothing to wait for.
--   * "content" of a reply is not what its window shows. It holds only what a script put
--     there, and while Mail remembers having handed it out, writing it has no effect: Mail
--     writes the old copy back. So it is written first, read once, and never written again.
--   * Writing "content" replaces the whole body, Mail's own quoted original included. That is
--     why MailBar supplies the quoted original as part of the text.
--   * "send" answers true at once, whatever happens next: Mail's own checks run afterwards,
--     and a question they raise appears on the reply's window, which nobody sees. Mail's own
--     Undo Send delay (up to 30 seconds) comes before anything goes out.
--   * Once the reply has gone out, Mail marks the message it answers as replied to. A reply
--     it has sent may still be listed among its outgoing messages (seen with a real send on
--     macOS 27), and putting that one on the screen shows nothing. So the mark is waited for,
--     or the reply leaving the outgoing messages; a message that was marked already leaves
--     only the second.
on run argv
	return my sendReply(argv)
end run

on sendReply(argv)
	set aid to item 1 of argv
	set theID to (item 2 of argv) as integer
	set toAll to ((item 3 of argv) is "all")
	set folderPath to item 4 of argv
	set mode to item 5 of argv
	set US to character id 31
	set LF to character id 10

	set written to my readUTF8(folderPath & "/text.txt")
	set request to paragraphs of (my readUTF8(folderPath & "/request.txt"))
	set wantedID to ""
	set expected to {}
	repeat with i from 1 to (count of request)
		set entry to (item i of request) as text
		if i is 1 then
			set wantedID to entry
		else if entry is not "" then
			set end of expected to entry
		end if
	end repeat

	-- Writing no text would still take away what Mail itself put into the reply.
	set hasText to ((my squeezed(written)) is not "")
	if (not hasText) and mode is not "window" then error "There is no text to send." number 9006

	if not (my jot(folderPath, "start")) then error "MailBar's folder can't be written." number 9005
	set own to my ownAddresses()
	tell application "Mail"
		set mb to my inboxOf(account id aid)
		set m to «class mssg» id theID of mb
		-- The number is all MailBar has to find the message again. Before anything is made
		-- for it, make sure it still names the message the user was looking at.
		set foundID to message id of m
	end tell
	if foundID is missing value then set foundID to ""
	if wantedID is not "" then
		set sameMessage to false
		considering case
			if (foundID as text) is wantedID then set sameMessage to true
		end considering
		if not sameMessage then
			my jot(folderPath, "notsent")
			return "review" & US & "original" & US & ""
		end if
	end if

	if mode is "window" and not hasText then
		-- Nothing to carry over: Mail's own reply window, exactly as Mail makes it.
		tell application "Mail"
			if toAll then
				reply m with opening window and reply to all
			else
				reply m with opening window
			end if
			activate
		end tell
		my jot(folderPath, "notsent")
		return "window" & US & "plain"
	end if

	-- Up to here an error means that nothing was created. From here on there is a reply inside
	-- Mail that nobody can see, so every way out either sends it or puts it on the screen.
	set stage to "create"
	set r to missing value
	-- If Mail does not answer in time it may still make the reply later, where nobody sees
	-- it. The replies it holds now are written down, so that a new one can be told from them.
	set known to {}
	try
		tell application "Mail" to set known to id of every outgoing message
	end try
	set AppleScript's text item delimiters to ","
	set knownText to known as text
	set AppleScript's text item delimiters to ""
	if knownText is "" then set knownText to "-"
	my jot(folderPath, "creating " & knownText & " .")
	try
		try
			with timeout of 60 seconds
				tell application "Mail"
					if toAll then
						set r to reply m with reply to all without opening window
					else
						set r to reply m without opening window
					end if
				end tell
			end timeout
			if r is missing value then error "Mail did not create the reply." number 9003
		on error problem number code
			-- Mail said no: nothing was made. Only when it said nothing at all in time
			-- (-1712) may a reply still come into being.
			if code is not -1712 then my jot(folderPath, "uncreated")
			error problem number code
		end try
		set stage to "fill"
		set replyID to 0
		try
			tell application "Mail" to set replyID to id of r
		end try
		my jot(folderPath, "created " & replyID)

		if mode is "window" then
			-- The text goes in while nobody can type into the reply, and only then is it
			-- shown. If it can't be put there, Mail's reply is shown as Mail made it.
			set filled to "empty"
			try
				with timeout of 60 seconds
					tell application "Mail" to set content of r to written
				end timeout
				with timeout of 60 seconds
					tell application "Mail" to set held to (content of r) as text
				end timeout
				if my sameWords(held, written) then set filled to "filled"
			end try
			my jot(folderPath, "notsent")
			my reveal(r, true)
			return "window" & US & filled
		end if

		-- Written first, read once (see the note at the top).
		with timeout of 60 seconds
			tell application "Mail" to set content of r to written
		end timeout
		with timeout of 60 seconds
			tell application "Mail" to set held to (content of r) as text
		end timeout
		if not (my sameWords(held, written)) then
			my jot(folderPath, "notsent")
			my reveal(r, false)
			return "review" & US & "text" & US & ((count of written) as text) & "/" & ((count of held) as text)
		end if

		set actual to {}
		set fromLine to ""
		tell application "Mail"
			try
				set actual to actual & (address of every to recipient of r)
			end try
			try
				set actual to actual & (address of every cc recipient of r)
			end try
			try
				set actual to actual & (address of every bcc recipient of r)
			end try
			try
				set fromLine to (sender of r) as text
			end try
		end tell

		set strangers to 0
		set absent to 0
		repeat with a in actual
			set addr to (contents of a) as text
			if not (my holdsAddress(own, addr)) then
				if not (my holdsAddress(expected, addr)) then set strangers to strangers + 1
			end if
		end repeat
		repeat with e in expected
			set addr to (contents of e) as text
			if not (my holdsAddress(own, addr)) then
				if not (my holdsAddress(actual, addr)) then set absent to absent + 1
			end if
		end repeat
		-- A reply to nobody is also what Mail would stop and ask about, where nobody sees it.
		if (count of actual) is 0 or strangers > 0 or absent > 0 then
			my jot(folderPath, "notsent")
			my reveal(r, false)
			set AppleScript's text item delimiters to LF
			set listed to actual as text
			set AppleScript's text item delimiters to ""
			return "review" & US & "recipients" & US & listed
		end if

		-- Mail picks the address the reply leaves from. It must be one of the user's own,
		-- the whole address: "joann@example.com" is not "ann@example.com". A reply whose
		-- sender can't be checked (Mail names none, or no account gave its addresses) is
		-- not sent either.
		set fromAddress to fromLine
		if fromLine is not "" then
			try
				tell application "Mail" to set fromAddress to (extract address from fromLine)
			end try
		end if
		if (count of own) is 0 or not (my holdsAddress(own, fromAddress)) then
			my jot(folderPath, "notsent")
			my reveal(r, false)
			-- With no address to compare with, nothing is said against the one Mail chose.
			if (count of own) is 0 then return "review" & US & "sender" & US & ""
			return "review" & US & "sender" & US & fromLine
		end if

		if mode is "check" then
			my jot(folderPath, "notsent")
			my reveal(r, true)
			return "checked"
		end if

		-- Not known to be needed: a moment for the reply's editor to take the text.
		delay 0.5
		-- Once "sending" is written down, only Mail can say what happened. If it can't be
		-- written down, MailBar could not tell afterwards whether the reply went out, so it
		-- is not sent.
		-- Which Mail is asked: if it quits and another one starts while this script waits,
		-- the new one knows nothing of the reply, and its "no such reply" says nothing.
		set askedMail to my mailProcess()
		set markedBefore to true
		try
			tell application "Mail" to set markedBefore to (was replied to of m)
		end try
		if not (my jot(folderPath, "sending")) then error "MailBar's folder can't be written." number 9005
		set stage to "send"
		with timeout of 120 seconds
			tell application "Mail" to send r
		end timeout

		-- Mail said yes, as it always does. Wait until it has really sent the reply (see the
		-- notes at the top), past its own Undo Send delay.
		set taken to false
		repeat 90 times
			delay 0.5
			if application "Mail" is not running then
				return "review" & US & "send-error" & US & "quit"
			end if
			set stillThere to true
			try
				tell application "Mail" to set stillThere to (exists r)
			on error number code
				-- "Can't get that object" says the same as "it does not exist".
				if code is -1728 then set stillThere to false
			end try
			set nowMarked to false
			if not markedBefore then
				try
					tell application "Mail" to set nowMarked to (was replied to of m)
				end try
			end if
			if nowMarked or not stillThere then
				if askedMail is not "" then
					if (my mailProcess()) is not askedMail then
						return "review" & US & "send-error" & US & "restarted"
					end if
				end if
				set taken to true
				exit repeat
			end if
		end repeat
		if not taken then
			-- Put the reply on the screen. If it shows, Mail is most likely asking something
			-- about it there, where it can now be answered. If it does not, what Mail still
			-- lists is what is left of a reply it may well have sent: only Mail knows.
			my reveal(r, false)
			set onScreen to false
			try
				tell application "Mail" to set onScreen to (visible of r)
			end try
			if not onScreen then return "review" & US & "send-error" & US & "unconfirmed"
			my jot(folderPath, "held")
			return "review" & US & "held" & US & ""
		end if
		my jot(folderPath, "sent")
	on error problem number code
		if stage is "create" then error problem number code
		if stage is "fill" then my jot(folderPath, "notsent")
		my reveal(r, (mode is not "send"))
		return "review" & US & (stage & "-error") & US & (code as text)
	end try
	return "sent"
end sendReply

-- Puts the reply on the screen in Mail. Mail comes to the front only when the user asked to
-- see the reply there; otherwise a window would take the keyboard away from whatever they are
-- typing by now.
on reveal(r, toFront)
	-- Telling a Mail that has quit anything would start it again.
	if r is missing value then return
	if application "Mail" is not running then return
	try
		tell application "Mail"
			set visible of r to true
			if toFront then activate
		end tell
	end try
end reveal

-- A file's text. An empty file reads as no text.
on readUTF8(filePath)
	try
		return read (POSIX file filePath) as «class utf8»
	on error problem number code
		if code is -39 then return ""
		error problem number code
	end try
end readUTF8
