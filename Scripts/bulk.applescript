-- Changes the read status of several inbox messages at once.
-- argv: verb (read | unread), then pairs of (accountID, "id,id,id")
-- Output: the number of messages changed.
on run argv
	return my changeAll(argv)
end run

on changeAll(argv)
	set verb to item 1 of argv
	set makeRead to (verb is "read")
	set changed to 0
	set i to 2
	repeat while i < (count of argv)
		set aid to item i of argv
		set ids to my splitIDs(item (i + 1) of argv)
		tell application "Mail"
			set mb to my inboxOf(account id aid)
			repeat with oneID in ids
				try
					set read status of («class mssg» id (contents of oneID) of mb) to makeRead
					set changed to changed + 1
				end try
			end repeat
		end tell
		set i to i + 2
	end repeat
	return changed
end changeAll
