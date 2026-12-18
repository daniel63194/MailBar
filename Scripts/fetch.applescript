-- Brings the app up to date with the inboxes of every enabled Mail account.
--
-- argv: maxPerAccount, then zero or more triples of
--   accountID, "id,id,id" (messages the app already has, or "-" for none), "1" or "0"
--
-- For the messages the app already has, only their read and flag status is asked for, by id,
-- which Mail answers in a few milliseconds each. When the last value of the triple is "1",
-- or the app has nothing yet for the account, the script also lists the ids of the inbox
-- (one request, newest first) and reads the newest ones the app doesn't have.
--
-- Asking Mail for messages by position ("messages 1 thru 20") or with a "whose" filter is
-- avoided on purpose: on mailboxes with tens of thousands of messages those take seconds
-- to minutes and freeze Mail while they run. Listing the ids is the one request whose cost
-- grows with the size of the inbox (up to a few seconds for tens of thousands of messages),
-- which is why the app only asks for it when it has reason to.
--
-- Output: records separated by character 30, fields by character 31.
--   U  unreadTotal
--   A  accountID  accountName  unreadInInbox
--   N  accountID  id  y-m-d-secondsOfDay  read(1/0)  flagged(1/0)  messageID  sender  subject
--   S  accountID  id  read(1/0)  flagged(1/0)   (known message, current status)
--   D  accountID  id                            (known message no longer in the inbox)
--   T  accountID  count                         (the top of this inbox was checked; it holds count messages)
--   E  accountID  errorNumber  errorText

on flagText(b)
	if b then return "1"
	return "0"
end flagText

on msgRow(mb, theID, aid, US)
	tell application "Mail"
		set d to date received of («class mssg» id theID of mb)
		set wasRead to read status of («class mssg» id theID of mb)
		set wasFlagged to flagged status of («class mssg» id theID of mb)
		set mid to message id of («class mssg» id theID of mb)
		set snd to sender of («class mssg» id theID of mb)
		set subj to subject of («class mssg» id theID of mb)
	end tell
	if mid is missing value then set mid to ""
	if snd is missing value then set snd to ""
	if subj is missing value then set subj to ""
	set ds to ((year of d) as text) & "-" & ((month of d) as integer) & "-" & (day of d) & "-" & (time of d)
	-- The Message-ID, the sender and the subject are whatever the message's sender wrote.
	return "N" & US & aid & US & theID & US & ds & US & my flagText(wasRead) & US & my flagText(wasFlagged) & US & (my oneField(mid)) & US & (my oneField(snd)) & US & (my oneField(subj))
end msgRow

-- The work happens in a handler of its own so that nothing it reads (such as the list of
-- every id in a large inbox) is left behind in the script's saved state.
on run argv
	return my sync(argv)
end run

on sync(argv)
	set n to (item 1 of argv) as integer
	set US to character id 31
	set RS to character id 30
	set knownAccts to {}
	set knownLists to {}
	set topFlags to {}
	set i to 2
	repeat while (i + 1) < (count of argv)
		set end of knownAccts to item i of argv
		set end of knownLists to item (i + 1) of argv
		set end of topFlags to item (i + 2) of argv
		set i to i + 3
	end repeat

	set rows to {}
	tell application "Mail"
		set end of rows to "U" & US & (unread count of inbox)
		repeat with acct in accounts
			if enabled of acct then
				set aid to id of acct
				set acctUnread to 0
				set mb to missing value
				set inboxError to ""
				set inboxErrorNumber to 0
				try
					set mb to my inboxOf(acct)
					set acctUnread to unread count of mb
				on error errText number errNum
					set inboxError to errText
					set inboxErrorNumber to errNum
				end try
				set end of rows to "A" & US & aid & US & (my oneField(name of acct)) & US & acctUnread
				if mb is missing value then
					set end of rows to "E" & US & aid & US & inboxErrorNumber & US & (my oneField(inboxError))
				else
					try
						set known to {}
						set checkTop to true
						repeat with j from 1 to (count of knownAccts)
							if (item j of knownAccts) is equal to aid then
								if (item j of knownLists) is not "-" then set known to my splitIDs(item j of knownLists)
								set checkTop to ((item j of topFlags) is "1")
							end if
						end repeat
						if (count of known) is 0 then set checkTop to true

						-- The inbox is listed BEFORE the known messages are looked up. A message
						-- that Mail renumbers while this runs is then never reported under both
						-- numbers in one answer: MailBar would take the two for two messages
						-- (and a reply begun under the old number for a reply to another one).
						-- When the inbox cannot be listed (Mail busy, a very large inbox that takes
						-- too long), the known messages are still looked up, so that what was read
						-- or flagged in Mail still reaches MailBar. A lookup that fails then proves
						-- nothing (Mail may just not be answering): no message is reported deleted
						-- for it until the inbox can be listed again. The error comes last.
						set topIDs to {}
						set total to 0
						set listFailed to false
						set listProblem to ""
						set listProblemNumber to 0
						if checkTop then
							try
								set allIDs to id of every message of mb
								set total to count of allIDs
								set k to total
								if k > n then set k to n
								-- Keep only the newest few; indexing into the whole list is slow.
								if k > 0 then set topIDs to items 1 thru k of allIDs
								set allIDs to missing value
							on error listText number listNum
								set allIDs to missing value
								set listFailed to true
								set listProblem to listText
								set listProblemNumber to listNum
								set checkTop to false
								set topIDs to {}
								set total to 0
							end try
						end if

						repeat with kid in known
							set kidNum to contents of kid
							try
								set wasRead to read status of («class mssg» id kidNum of mb)
								set wasFlagged to flagged status of («class mssg» id kidNum of mb)
								set end of rows to "S" & US & aid & US & kidNum & US & my flagText(wasRead) & US & my flagText(wasFlagged)
							on error
								if not listFailed then set end of rows to "D" & US & aid & US & kidNum
							end try
						end repeat

						if checkTop then
							repeat with oneID in topIDs
								set idNum to contents of oneID
								if known does not contain idNum then
									try
										set end of rows to my msgRow(mb, idNum, aid, US)
									end try
								end if
							end repeat
							set end of rows to "T" & US & aid & US & total
						end if
						if listFailed then set end of rows to "E" & US & aid & US & listProblemNumber & US & (my oneField(listProblem))
					on error errText number errNum
						set AppleScript's text item delimiters to ""
						set end of rows to "E" & US & aid & US & errNum & US & (my oneField(errText))
					end try
				end if
			end if
		end repeat
	end tell

	set AppleScript's text item delimiters to RS
	set body to rows as text
	set AppleScript's text item delimiters to ""
	return body
end sync
