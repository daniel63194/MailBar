# Changelog

## Coming next

- **More languages.** MailBar speaks English and Italian today; more languages are coming in
  future updates. Want yours? Open an issue, or contribute a translation (see *Adding a
  language* in the README).

## Unreleased

- **New license.** MailBar is © 2026 Daniel Eremeev and stays free, with its source code on
  GitHub, under the MIT License with two conditions: it may not be sold (Commons Clause), and
  it may not be presented as someone else's work or shared in modified form under the MailBar
  name. Versions up to 1.3.1 remain available under the plain MIT License.
- README for people who use MailBar; building and contributing moved to `CONTRIBUTING.md`,
  publishing notes to `RELEASING.md`.

## 1.3.1

Ready to be shared: a permanent identity, update notices and an open-source license.

- **Update notices.** MailBar now checks this repository's GitHub releases: *Settings › About
  › Check for Updates* tells you when a new version is out and takes you to the download.
  (1.3.0 couldn't, so from 1.3.0 this update has to be downloaded by hand once.)
- **Permanent identifier** `io.github.daniel63194.mailbar`, replacing the provisional
  `local.mailbar.app`. On the first launch your settings, VIPs, muted senders, reminders,
  saved messages and unsent replies are copied over from the earlier version, once; the old
  copies are left untouched. macOS asks once more for permission to control Mail and to
  show notifications.
- **Open source under the MIT License.**
- The «Website» button in *Settings › About* opens the GitHub repository.
- A promotional picture of MailBar open from the menu bar, in light and dark
  (`Screenshots/00-menu-bar*.jpg`, drawn by `Tools/make-promo.swift`).

## 1.3.0

MailBar is free: no more trial and no more license keys.

- Removed the 14-day trial, the end-of-trial screen, the *License* tab in Settings and the
  Buy button. Nothing gets locked any more: every feature stays available.
- Removed from the project the tool that issued keys and the key pair that signed them: the
  repository contains no secrets.
- Updates can be published with GitHub releases: `UPDATE_FEED_URL` points to the
  `update.json` attached to the latest release (see the README).
- README and changelog in English: how to download MailBar from GitHub, how to open it the
  first time, how to release new versions, with screenshots at the top.
- Screenshots redrawn in English, without the trial. The mode that draws them uses the app's
  real icon and, with `MAILBAR_SNAPSHOT_SCALE=2`, draws them sharp even on a Mac without a
  Retina screen.

## 1.2.0

Read and reply without leaving the menu bar.

**New features**

- **Formatted messages.** HTML messages look the way the sender laid them out, with the images
  they carry. Images fetched from the internet stay hidden until you decide (for one message,
  for a sender, for everyone); links that show one address and open another are flagged.
  Plain text is still available, for all messages or for just one.
- **Reply inside MailBar.** Reply and Reply All are written below the message, with the
  recipients spelled out; ⌘↩ sends. Mail does the sending, from the account that received the
  message.
- **Undo after sending** (5 seconds; 0, 10 or 30 to choose from), and Undo for Archive and
  Move to Trash too.
- **Drafts.** What you write stays saved until it is sent or deleted; a Drafts filter; a clear
  warning, in the icon too, if a reply didn't go out.
- **Pull the list down to refresh.**
- **Trackpad gestures:** swipe a row to archive it or mark it as read (actions of your
  choice), swipe right to go back to the list, pinch to zoom.
- Window size of your choice: compact, medium or large.
- «Continue in Mail» to finish a reply in Mail's window, with the text already in place.
- Zoom In, Zoom Out and Actual Size without a trackpad too: ⌘+, ⌘−, ⌘0 and the message's
  ⋯ menu.

**Safety and robustness**

- No reply goes out without your «Send»: not when quitting the app (not even while MailBar is
  asking you what to do with it), not if the Mac goes to sleep, not by holding a key down. The
  first time, MailBar asks for confirmation.
- Your undo time is guaranteed: archiving or deleting the message you just replied to doesn't
  send the reply sooner; the move waits for the send.
- If MailBar is closed after «Send» and before handing the reply to Mail (logout, shutdown, a
  sudden stop), on the next launch the draft is marked «Not sent».
- Before sending, MailBar checks inside Mail that recipients and sender are the ones shown; if
  they aren't, it doesn't send and opens the reply in Mail.
- Three outcomes, always distinct: sent, not sent (with the reason), or «Mail didn't say»: in
  that case you're asked to check the Sent mailbox before trying again.
- A message with an unsent reply can't be archived or deleted by mistake.
- A draft belongs to a single message. A message's identifier (Message-ID) is chosen by
  whoever writes it, and anyone can send another one with the same: the draft doesn't show
  under that other message, doesn't open from there and isn't sent to its sender. The two
  copies of the same email delivered to two accounts are also handled one by one.
- A reply that «may already have gone» stays marked that way even if a second attempt
  certainly fails: before every new send MailBar keeps asking for confirmation.
- The two notes sending relies on («Send was pressed», «may have gone») are written all the
  way to disk, not just to the system's memory; and if drafts can't be saved when quitting
  (disk full), MailBar retries and then asks, instead of losing them silently.
- If another person on the same Mac has Mail open, MailBar no longer mistakes it for yours
  (and no longer restarts your Mail on every refresh).
- A draft that can't be read no longer hides the others; the copies set aside are reported in
  Settings and erased with «Delete Drafts».
- Images from a «trusted sender» load by themselves only if your mail provider confirms the
  sender, not the message itself. The provider's verdict is read even when it's written over
  several lines (iCloud) or reports only DKIM signatures.
- The notification about a reply that didn't go out shows no names or text.
- HTML content is shown in an isolated view: no scripts, no connections without consent, no
  cookies. Before the first message the view checks on itself that the protections are
  active, and otherwise shows nothing. Junk messages stay plain text.
- A specially crafted message can no longer freeze the app: the two questions MailBar asks
  about every message («would it download images?», «does it have its own colours?») now take
  time proportional to its length, whatever it contains (before, certain patterns of spaces or
  never-closed tags could hold it up for minutes).
- The warning about deceptive links can no longer be dodged by adding a word, an arrow or
  invisible text next to the address shown, and it says which site the link pretends to be.
  For long addresses you always see the end, the part that says whose they are.
- The link check can no longer be dodged with an oddly written address (with { } | or a
  lone %), with the address placed in an image's alternative text or in a form field, or with
  a site name using fake dots (․ ． 。 and the dots of other scripts, such as Syriac or Lisu)
  or wide letters. If MailBar can't read what a link shows, it says so and asks for
  confirmation before opening it.
- The link check reads words as they are drawn: an address broken up by spaces (even right
  after the dots) or drawn letter by letter, shown in a different order from the one it's
  written in, attached to Japanese or Chinese words without a space, or drawn by the message's
  style sheet (quotation marks, counters, list bullets, even in one of the message's own
  numbering styles) is recognised, and the warning names the site you see. A link that shows
  no words of its own is read from the words a reader sees drawn over it: text, list markers,
  form fields, text standing in for an image, drop shadows. A link whose writing direction is
  forcibly reversed, or too long to measure with direction-reversing characters, is flagged
  before it opens.
- Fewer false alarms: a file name used as link text (IMG_1234.HEIC, budget.numbers,
  slides.key, setup.dmg) is no longer mistaken for a site; an email address in the text is
  shown in full in the warning. An image's alternative text counts only when the image isn't
  shown (a newsletter's logo no longer triggers the warning); a link longer than 600 words is
  no longer flagged for its length alone; an address containing both characters like | { }
  and %XX codes (common in newsletter links) is no longer «unverifiable». Links with no words
  open right away too (a colour swatch, a banner over a background image, a product card
  covered by a link), as do links near a direction-reversing character that is closed before
  the link, sits in another paragraph or in a box of its own (the name of whoever «liked»
  something), or writes left to right, and links underlined with a gradient. The Japanese and
  Chinese full stop after a Latin word («詳しくはWeb。») is no longer taken for a site's dot,
  and a long address that wraps stays a single word. Chinese, Japanese, Korean or Thai words
  attached to an address and Hebrew prefixes with a hyphen («ב-») are no longer taken as part
  of the site; the spaced-out letters of a heading and «www.» at the end of a sentence no
  longer form a fake site; the narrow spaces of some fonts (Georgia, Times, condensed fonts,
  negative letter spacing in headings) and very narrow lines no longer make a link misread,
  while a space shrunk to a hairline, even with narrow fonts or special widths, no longer
  separates the parts of an address; a preview's hidden text no longer counts as written over
  a logo; an icon no longer becomes «unverifiable» because of a rotated label elsewhere on the
  page or a very long page.
- The quote of a formatted message contains what you could read on screen: text made
  invisible in the most common ways (zero or near-zero size, white on white even when written
  in other colour spaces, transparent even in layers, clipped, masked, blurred, beyond the edge
  of the box that holds it, off the page, painted with an invisible gradient or one that
  doesn't cover the words, lightened by a filter, or visible only in its shadow cast far away)
  doesn't end up in the reply, while light text on an almost black box does, and so do white
  words with an outline, a dark shadow or a glow, and words underlined or highlighted with a
  gradient.
- The link check measures spaces as they are drawn, with the real font: also when a negative
  margin, single-letter spacing, the message's scaling or zoom, a first-line style or a
  clipped box closes or opens them, when a double space is drawn as one and when the address
  wraps halfway. It reads the words drawn over an empty link also from a reflection, from a
  drop-down list's label, from the style sheet of the box holding the link or behind hundreds
  of empty elements, and numbering styles whose names are written with escape characters. A
  link with too much to read in reasonable time (tens of thousands of words or comments) or
  written in another direction inside it is shown before opening instead of passing. The
  Chinese full stop between a name and a lowercase domain («paypa1。com») counts as a dot.
- Fewer false alarms with tall fonts at large sizes (PingFang, Monaco, Avenir), spaced
  capitals, condensed fonts or proportional Japanese widths, even in a message shrunk to fit
  the panel, and with an address preceded without a space by Chinese, Japanese, Korean or Thai
  words («请访问example.cn。»).
- The quote also leaves out text moved beyond a box that clips it (even when positioned, or if
  the box contains its own drawing), masked by luminance, clipped to a hairline or by a shape
  outside the box, clipped, masked or filtered by an empty element of the message, or blended
  into white; it keeps instead the text visible in the padding of a zero-height box (the
  captions of embedded videos).
- A plain-text message made of thousands of «>» lines no longer freezes the app for seconds
  every time you open it.
- Confirming that a reply went out no longer depends only on Mail removing it from the
  messages being written (in a test on real mail, Mail kept listing a message it had already
  delivered): the «replied» mark Mail puts on the original message when the reply goes out
  counts too, and the wait covers Mail's «Undo Send». MailBar says Mail is holding a reply
  only if the reply really appears on screen in Mail; otherwise it marks it «Unconfirmed» and
  asks you to check the Sent mailbox before sending it again, instead of saying it didn't go.
- With a single account selected, the Drafts filter also shows another account's draft that
  prevents replying to a copy of the same message (before, the warning pointed to Drafts,
  which stayed empty).
- A message that arrived in the same second as another and identical to it in every way (a
  list copy, a fake) no longer inherits the draft written for the other when that one leaves
  the mailbox.
- Clicking the notification of a new message opens that message, even if another with the
  same identifier has a pending reply or if the message has already left the recent list; the
  same for «Mark as Read» and «Remind Me» (Mail is addressed by number and acts only if that
  message is still under that number). This applies to notifications delivered from this
  version on; if the message can't be found any more, a notice says so.
- A notification from the previous version about an email delivered to two of your accounts
  (an alias, a list) opens the copy in the selected account, or the most recent one, instead
  of nothing; a reminder from the previous version opens its own message and not an identical
  one.
- Opening from a reminder or a notification a message that has left the list marks it as read
  in Mail, like the others, if that option is on.
- If Mail renumbers a message right while MailBar refreshes the list, the reply written for
  that message no longer stays stuck under the old number.
- The bar at the top of the list names who really receives a reply that didn't go out (the
  address it was sent to, or how many people with Reply All), like the «To:» line; until the
  message has been read the «To:» line says «…» instead of a name that might not be the
  recipient. Every reply the bar counts can be found in the Drafts filter («Show» also clears
  a search in progress, which would hide some of them), and the number next to the filter is
  the same.
- If Mail can't list the mailbox (very large, or busy), MailBar still receives what you read
  or flagged in Mail, and doesn't take a message for deleted just because Mail isn't
  answering at that moment.
- After a quit in which drafts couldn't be saved, answering «Don't Quit» makes MailBar retry
  on its own as soon as the disk has space again.
- The «Load Pictures» button also appears for images written in less common ways (<image>,
  references with leading zeros, escape characters in the style, «https:» without slashes):
  before, they stayed hidden with no way to load them.
- In the reply's «To:» line a name that itself contains an address isn't shown: the real
  address stays. A name written «Last, First» appears in quotation marks, as a single name.
  The «Sending to … in 5 seconds» bar and the question on quitting name who really receives
  the reply, in the same way: the «Reply-To» address if the message gives one, how many
  people with Reply All.
- «Not sent» and «Unconfirmed» are never confused, not even in the bar at the top of the list
  when more than one reply is pending, nor for VoiceOver.
- Encrypted messages are answered from Mail, and their text is never quoted in a reply in the
  clear. The same applies to messages MailBar couldn't read by itself or in full: it shows
  them as Mail reads them, but doesn't quote them.
- Messages open faster: MailBar reads the original message instead of asking Mail for the
  already-processed text (which for some newsletters took up to ten seconds).

**For developers**

- In tests, demo mode and the self-test the connection to Mail is sealed: no test can send or
  touch real mail.
- The interface self-test now writes and «sends» a reply, opens a formatted message in the
  real view and uses simulated trackpad gestures: pulling the list (also taking the pull
  back), swiping a row, going back to the list from a message.
- Demo mode and the tests keep their settings in memory only: they no longer write anything
  in the Preferences folder.
- `Tools/live-reply-test.sh`: a live test of sending to yourself, to be run by hand. Run on a
  real account: the reply went out through the app's path, confirmed in about 2 seconds, and
  arrived with the right sender, recipient, «Re:», thread and accents. The tool no longer makes
  the test message visible when Mail is slow to remove it from the list (it decides whether it
  arrived), and with `--marker` it replies to the test message of an earlier run without
  sending another one.
- `Tools/read-check.sh`: a read-only check on real mail, which prints only numbers (messages
  read, timings, senders confirmed by the provider).
- A test prevents naming a script variable after an AppleScript or Mail term: such a script
  compiles and fails only when it runs.
- The self-test keeps the screen on while it runs, starts again from the top of the list
  before trying the refresh gesture and, if the screen turns off or is locked halfway, writes
  so in the report instead of giving errors that don't depend on the app; the same if someone
  uses the Mac while it runs (another app can take the keyboard, a click outside closes the
  panel).
- A test puts thousands of HTML messages, truncated at every point or randomly altered,
  through the questions MailBar asks about every message and through the link check: none
  must freeze it.
- Fixed two minor interface defects: moving from one message to the next without going back
  to the list, pinching no longer zoomed the text, and the view of a closed message stayed in
  memory after writing a reply.
- The background of an open message has the same colour as the list again (in a test version
  it was slightly darker in light mode and lighter in dark mode).
- Gestures: a pull to refresh taken back gives scrolling back to the list right away; a part
  of the message that starts scrolling sideways later (images arriving afterwards, a narrower
  window) is recognised, and a few pixels too many or a hidden box no longer take away the
  swipe back to the list.
- Keyboard: Esc closes the confirmation question before sending and the warning about
  suspicious links without leaving the message; in the question on quitting Esc means «Don't
  Quit».
- Italian wording revised: «Tutti gli account», «In arrivo», «ad Ada», no first-person verbs
  in questions, the drafts bar text wraps instead of being cut off.

## 1.1.0

A complete rewrite: from prototype to product.

**New features**

- Verification codes recognised and copied with one click, also straight from the
  notification or automatically on arrival.
- «Remind Me»: hide a message until later, this evening, tomorrow or next Monday.
- VIPs and muted senders, by address or by domain.
- Filters (All, Unread, VIP, Flagged, Snoozed) and search across recent messages.
- Notifications of your choice (nothing, VIPs and codes, everything), quiet hours, a one-hour
  pause, actions in the notification.
- A global shortcut to open MailBar (⌃⌥M, changeable) and full keyboard control.
- A text preview in every row, quick actions on hover, a right-click menu.
- In the message: clickable links, collapsible quoted messages, a list of attachments,
  unsubscribing from mailing lists, previous/next message.
- Archive, Mark All as Read, New Message.
- Welcome window, Settings window, open at login.
- English and Italian; light and dark appearance; an app icon.
- A 14-day trial and offline license keys (removed in 1.3.0).
- Update check on request.

**Fixes and robustness**

- The list opens instantly: recent messages stay saved on the Mac and are only refreshed,
  instead of being read again from scratch every time.
- No more Mail freezes with mailboxes of tens of thousands of messages.
- The app's signature no longer breaks after use (scripts are now text files).
- Clear states when Mail is closed, permission is missing or an account doesn't respond.
- Only one copy of MailBar at a time.

**For developers**

- Universal build (Apple silicon and Intel), hardened runtime, DMG package, notarization.
- 51 automated tests and an interface test with fake mail (24 checks).
- Demo mode for screenshots and videos.

## 1.0.0

- First version: Mail's messages in the menu bar, reading a single message, reply and
  forward, choosing the account.
