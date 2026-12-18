-- Shared handlers. build.sh puts this file in front of every other script, so each script in
-- the app is self-contained.
--
-- Two rules every script here follows:
--   * The scripts ship as text, not compiled. osascript writes a compiled script back to its
--     file after running it, which would change the app bundle and break its code signature.
--   * "on run" only passes its arguments on to another handler. Variables of the run handler
--     belong to the script's saved state; variables of any other handler don't.
--
-- Error numbers the app understands:
--   9001  the account has no archive mailbox MailBar recognises
--   9002  the account has no inbox

on inboxOf(acct)
	tell application "Mail"
		try
			return mailbox "INBOX" of acct
		end try
		set inboxNames to {"Inbox", "Posta in arrivo", "Posteingang", "Boîte de réception", "Bandeja de entrada", "Caixa de entrada"}
		repeat with mb in (mailboxes of acct)
			if inboxNames contains (name of mb) then return contents of mb
		end repeat
	end tell
	error "This account has no inbox." number 9002
end inboxOf

on archiveMailboxOf(acct)
	set candidates to {"Archive", "Archivio", "[Gmail]/All Mail", "[Gmail]/Tutti i messaggi", "[Google Mail]/All Mail", "[Gmail]/Alle Nachrichten", "[Gmail]/Tous les messages", "[Gmail]/Todos", "All Mail", "Tutti i messaggi", "Archives", "Archiv", "Archivo"}
	tell application "Mail"
		repeat with nm in candidates
			try
				return mailbox (contents of nm) of acct
			end try
		end repeat
	end tell
	error "No archive mailbox was found for this account." number 9001
end archiveMailboxOf

on splitIDs(csv)
	set AppleScript's text item delimiters to ","
	set parts to text items of csv
	set AppleScript's text item delimiters to ""
	set ids to {}
	repeat with p in parts
		set end of ids to ((contents of p) as integer)
	end repeat
	return ids
end splitIDs


-- The mail addresses of every account, the user's own. A reply to all leaves them out.
on ownAddresses()
	set found to {}
	tell application "Mail"
		repeat with acct in (every account)
			try
				set these to email addresses of (contents of acct)
				if these is not missing value then
					if class of these is list then
						repeat with anAddress in these
							set end of found to (contents of anAddress) as text
						end repeat
					else
						set end of found to these as text
					end if
				end if
			end try
		end repeat
	end tell
	return found
end ownAddresses

on splitText(t, delimiter)
	if t is "" then return {}
	set AppleScript's text item delimiters to delimiter
	set parts to text items of t
	set AppleScript's text item delimiters to ""
	return parts
end splitText

-- The text with every run of white space turned into one space, for comparing what was
-- written with what Mail holds: Mail may change line endings and spacing on its own, but it
-- never changes a word or the order of the words.
on squeezed(t)
	set out to t as text
	repeat with gap in {character id 13, character id 10, character id 8232, character id 8233, character id 133, character id 11, character id 12, character id 160, character id 9}
		set AppleScript's text item delimiters to (contents of gap)
		set parts to text items of out
		set AppleScript's text item delimiters to space
		set out to parts as text
	end repeat
	repeat while out contains "  "
		set AppleScript's text item delimiters to "  "
		set parts to text items of out
		set AppleScript's text item delimiters to space
		set out to parts as text
	end repeat
	set AppleScript's text item delimiters to ""
	if out begins with space then
		if (count of out) is 1 then return ""
		set out to text 2 thru -1 of out
	end if
	if out ends with space then
		if (count of out) is 1 then return ""
		set out to text 1 thru -2 of out
	end if
	return out
end squeezed

-- True when two texts say the same thing, white space aside. Every character is compared by
-- its number: AppleScript's own comparison lets a character that can't be seen, or a letter of
-- another width, pass for the same.
-- One difference is let through: a letter and its accent written as one character in one text
-- and as two in the other. That is the same letter, and a program that carries text around may
-- hand it back either way. It is only accepted in texts made of plain characters (isPlain),
-- where AppleScript's comparison takes nothing else for the same, three full stops for an
-- ellipsis aside.
on sameWords(a, b)
	set textA to my squeezed(a)
	set textB to my squeezed(b)
	if textA is "" or textB is "" then return (textA is "" and textB is "")
	if (id of textA) is (id of textB) then return true
	if not ((my isPlain(textA)) and (my isPlain(textB))) then return false
	considering case, diacriticals, hyphens, punctuation and white space
		return (textA = textB)
	end considering
end sameWords

-- True when the text holds nothing but spaces, the letters, digits and signs of Western
-- European writing, accents as characters of their own, and the common typographic signs.
-- Left out on purpose: everything that can't be seen (soft hyphen, joiners), and every sign
-- that AppleScript's comparison takes for other characters (superscripts, ordinal signs,
-- fractions, letters that stand for two).
on isPlain(t)
	script holder
		property codes : {}
	end script
	set found to id of (t as text)
	if class of found is not list then set found to {found}
	set holder's codes to found
	repeat with i from 1 to (count of holder's codes)
		set n to item i of holder's codes
		if n < 32 then return false
		if n > 126 then
			if n < 161 then
				return false
			else if n <= 255 then
				if n is in {168, 170, 173, 175, 178, 179, 180, 181, 184, 185, 186, 188, 189, 190} then return false
			else if n <= 383 then
				if n is in {306, 307, 319, 320, 329, 383} then return false
			else if n >= 768 and n <= 879 then
				-- Only the accents the letters above are written with. AppleScript's comparison
				-- takes many of the other marks for one another.
				if n is not in {768, 769, 770, 771, 772, 774, 775, 776, 778, 779, 780, 807, 808} then return false
			else
				if n is not in {8211, 8212, 8216, 8217, 8218, 8220, 8221, 8222, 8226, 8230, 8364} then return false
			end if
		end if
	end repeat
	return true
end isPlain

-- The numbers of a text's characters, with the letters A to Z counted as a to z. Two addresses
-- are the same when these are: a look-alike character is not taken for the one it resembles.
on foldedCodes(t)
	set t to t as text
	if t is "" then return {}
	set codes to id of t
	if class of codes is not list then set codes to {codes}
	set out to {}
	repeat with c in codes
		set n to contents of c
		if n >= 65 and n <= 90 then set n to n + 32
		set end of out to n
	end repeat
	return out
end foldedCodes

-- True when the list holds this very address, capitals aside.
on holdsAddress(addresses, wanted)
	set wantedCodes to my foldedCodes(wanted)
	if wantedCodes is {} then return false
	repeat with anAddress in addresses
		if (my foldedCodes(contents of anAddress)) is wantedCodes then return true
	end repeat
	return false
end holdsAddress

-- The text without the two characters that separate fields and records in what the scripts
-- answer. What a message says about itself (a subject, a name, a file name) is written by
-- its sender, and must not be able to pass for another field.
-- The two are found by their numbers. Looking for them as text misses one that is followed
-- by an accent written as a character of its own: AppleScript then sees one character made of
-- the two, while the app, which splits the answer, sees the separator.
on oneField(t)
	if t is missing value then return ""
	set out to t as text
	if out is "" then return ""
	script holder
		property codes : {}
	end script
	set found to id of out
	if class of found is not list then set found to {found}
	set holder's codes to found
	if (holder's codes does not contain 30) and (holder's codes does not contain 31) then return out
	repeat with i from 1 to (count of holder's codes)
		set n to item i of holder's codes
		if n is 30 or n is 31 then set item i of holder's codes to 32
	end repeat
	return string id (holder's codes)
end oneField

-- The process id of the Mail that is running, as text; "" when there is none or it can't be
-- told. Asking Mail itself would start it.
on mailProcess()
	try
		return do shell script "/usr/bin/pgrep -x -U \"$(/usr/bin/id -u)\" Mail || true"
	on error
		return ""
	end try
end mailProcess

-- Writes down how far a script has come, in a file MailBar reads if the script never answers.
-- Each stage is a line added at the end: what was written before is never taken away, so a
-- script stopped in the middle of writing leaves the stage before it readable.
-- Returns false when it could not be written.
on jot(folderPath, stage)
	try
		set f to open for access (POSIX file (folderPath & "/progress.txt")) with write permission
		write ((stage as text) & (character id 10)) to f starting at eof as «class utf8»
		close access f
		return true
	on error
		try
			close access (POSIX file (folderPath & "/progress.txt"))
		end try
		return false
	end try
end jot
