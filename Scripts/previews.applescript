-- Reads the beginning of the text of several inbox messages, for the list previews.
-- argv: maxChars, then pairs of (accountID, "id,id,id")
-- Output: records separated by character 30, fields by character 31.
--   P  accountID  id  text
--   X  accountID  id          (the text couldn't be read)
on run argv
	return my readPreviews(argv)
end run

on readPreviews(argv)
	set maxChars to (item 1 of argv) as integer
	set US to character id 31
	set RS to character id 30
	set rows to {}
	set i to 2
	repeat while i < (count of argv)
		set aid to item i of argv
		set ids to my splitIDs(item (i + 1) of argv)
		set mb to missing value
		try
			tell application "Mail" to set mb to my inboxOf(account id aid)
		end try
		repeat with oneID in ids
			set theID to contents of oneID
			try
				if mb is missing value then error "no inbox"
				tell application "Mail" to set t to content of («class mssg» id theID of mb)
				if t is missing value then set t to ""
				set t to t as text
				if (count of t) > maxChars then set t to text 1 thru maxChars of t
				-- A message's text is its sender's: it must not be able to begin a new record.
				set end of rows to "P" & US & aid & US & theID & US & (my oneField(t))
			on error
				set end of rows to "X" & US & aid & US & theID
			end try
		end repeat
		set i to i + 2
	end repeat
	set AppleScript's text item delimiters to RS
	set out to rows as text
	set AppleScript's text item delimiters to ""
	return out
end readPreviews
