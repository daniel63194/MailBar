-- Opens an empty compose window in Mail. Nothing is sent from here.
on run argv
	return my openComposer(argv)
end run

on openComposer(argv)
	tell application "Mail"
		make new outgoing message with properties {visible:true}
		activate
	end tell
	return "ok"
end openComposer
