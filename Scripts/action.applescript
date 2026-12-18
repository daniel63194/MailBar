-- Acts on one inbox message. argv: accountID, messageNumericID, verb[, Message-ID]
-- verbs: read, unread, flag, unflag, trash, archive, reply, replyall, forward
-- reply / replyall / forward open Mail's own compose window; nothing is sent from here.
-- With a Message-ID, nothing is done unless the message under that number still carries it:
-- a message that has left MailBar's list is known to it by its number alone.
on run argv
	return my act(argv)
end run

on act(argv)
	set aid to item 1 of argv
	set theID to (item 2 of argv) as integer
	set verb to item 3 of argv
	set wantedID to ""
	if (count of argv) > 3 then set wantedID to item 4 of argv
	set foundID to ""
	tell application "Mail"
		set acct to account id aid
		set mb to my inboxOf(acct)
		set m to «class mssg» id theID of mb
		if wantedID is not "" then set foundID to message id of m
	end tell
	if wantedID is not "" then
		if foundID is missing value then set foundID to ""
		set sameMessage to false
		considering case
			if (foundID as text) is wantedID then set sameMessage to true
		end considering
		if not sameMessage then error "This message is no longer in the inbox." number -1728
	end if
	tell application "Mail"
		if verb is "read" then
			set read status of m to true
		else if verb is "unread" then
			set read status of m to false
		else if verb is "flag" then
			set flagged status of m to true
		else if verb is "unflag" then
			set flagged status of m to false
		else if verb is "trash" then
			delete m
		else if verb is "archive" then
			set target to my archiveMailboxOf(acct)
			move m to target
		else if verb is "reply" then
			reply m with opening window
			activate
		else if verb is "replyall" then
			reply m with opening window and reply to all
			activate
		else if verb is "forward" then
			forward m with opening window
			activate
		else
			error "Unknown action: " & verb
		end if
	end tell
	return "ok"
end act
