# MailBar

Your macOS Mail inbox, one click away in the menu bar: read, reply, archive and delete
without opening Mail. Free, with its source code on GitHub.

<p align="center"><img src="Screenshots/00-menu-bar.jpg" alt="MailBar open from the menu bar, showing the message list"></p>

- **Version:** 1.3.1
- **Requires:** macOS 14 or later, Apple's Mail app with at least one account
- **Processors:** Apple silicon and Intel (universal build)
- **Languages:** English and Italian. More languages are coming in future updates (see
  *Languages*).
- **License:** free to use and modify, not for sale ([details](#license))
- **Website:** <https://daniel63194.github.io/MailBar/> · [Privacy Policy](https://daniel63194.github.io/MailBar/privacy.html) · [Terms of Service](https://daniel63194.github.io/MailBar/terms.html)

MailBar does not connect to your mail servers: it asks Mail for your messages, so Mail has to
be running (there is an option to open it in the background for you). That is why it works
with any account already set up in Mail, with no passwords to enter.

<table>
<tr>
<td><img src="Screenshots/02-formatted-message.png" width="260" alt="A formatted message"></td>
<td><img src="Screenshots/03-reply.png" width="260" alt="Replying inside MailBar"></td>
<td><img src="Screenshots/06-swipe-actions.png" width="260" alt="Swiping a row to archive it"></td>
</tr>
</table>

---

## Getting started

**Download it:** from the [Releases](https://github.com/daniel63194/MailBar/releases/latest)
page get `MailBar-1.3.1.dmg`, open it and drag MailBar to Applications. This build is not
signed with an Apple Developer ID, so macOS won't open it the first time: go to *System
Settings › Privacy & Security*, scroll to the bottom, choose **Open Anyway** and confirm. You
only need to do this once.

Prefer to build it yourself? See [CONTRIBUTING.md](CONTRIBUTING.md).

On first launch macOS asks for permission to control Mail: choose **Allow**. If you denied it
by mistake, turn it back on in *System Settings › Privacy & Security › Automation › MailBar*.

**Coming from 1.3.0 or earlier?** Quit the old MailBar and replace it with the new one. Your
settings, VIPs, muted senders, reminders and unsent replies come along by themselves on the
first launch; macOS asks once more for permission to control Mail and to show
notifications. From 1.3.1 on, MailBar tells you when a new version is out (*Settings › About
› Check for Updates*).

- **Click** the icon: opens the message list.
- **Right-click** (or Control-click): menu with accounts, refresh, pause notifications,
  settings, quit.
- **⌃⌥M** from any app: opens MailBar (change the shortcut in Settings › General).

## What it does

**The list**

- The most recent messages of every account (20 per account, adjustable), with sender,
  subject, preview and time.
- **All Inboxes** or a single account, from the title at the top or the right-click menu.
- Filters: All, Unread, VIP, Flagged, Snoozed and, when there are any, Drafts.
- **Pull the list down** to check for new mail; **swipe a row** sideways to archive it or mark
  it as read (see *Trackpad gestures*).
- Search across recent messages (sender, subject, preview).
- Quick actions when you hover over a row, and a full menu on right-click.
- **Mark All as Read**, with confirmation.

**The message**

- Read it inside MailBar **the way the sender laid it out** (HTML, with the images the message
  carries), or as plain text: choose in Settings › Messages and, for a single message, from
  the ⋯ menu.
- Images fetched from the internet stay **hidden** until you decide: loading them tells the
  sender you opened the message. Load them for one message, always for a sender, or always
  for everyone.
- A link that shows one address but opens another is flagged before it opens.
- **Reply** and **Reply All** are written inside MailBar, below the message (see *Replying
  from MailBar*). Forward and New Message open Mail's window.
- Clickable links, collapsible quoted text, a list of attachments, a button to unsubscribe
  from mailing lists.
- Archive, Move to Trash (with **Undo** for a few seconds), read/unread, flag, Open in Mail.

**What sets it apart**

- **Verification codes.** When a sign-in code arrives MailBar recognises it: copy it with one
  click from the list, the message or the notification; if you like, it goes to the clipboard
  as soon as it arrives.
- **Remind Me.** Hide a message for 1 hour, 3 hours, until this evening (18:00), tomorrow
  morning (9:00) or next Monday (9:00). When the time comes it returns to the top of the list
  with a notification. Nothing changes in Mail.
- **VIPs and muted senders.** By address (`name@example.com`) or by domain (`@example.com`).
  VIPs get a star and a filter; muted senders disappear from MailBar but stay in Mail.
- **Notifications your way.** Nothing, only VIPs and codes, or all new mail; quiet hours (at
  night only codes get through); a one-hour pause from the menu; actions right in the
  notification (Mark as Read, Remind Me in 1 Hour, Copy Code).
- **Badge next to the icon**, your choice: new since you last looked, all unread, or nothing.

## Replying from MailBar

Press **R** (or **A** to reply to all) in an open message: a reply area appears below the
message, with the recipients spelled out. **⌘↩** sends.

- **Mail does the sending**, from the account that received the message: MailBar hands it the
  text and checks that Mail took it. The reply ends up in Mail's Sent mailbox like any other.
- **Undo Send.** After «Send» MailBar waits 5 seconds (0, 10 or 30, your choice) before
  handing the reply over: during that time **Undo** or ⌘Z brings it back to the editor. If
  you turned on Mail's own «Undo Send», that delay adds up. If you archive or delete the
  message you replied to in the meantime, your undo time is untouched: the message leaves
  the list, but Mail only moves it after the reply has gone; if you undo the send, the message
  comes back.
- **Nothing goes out by accident.** The very first time, MailBar asks for confirmation. If you
  quit while a reply is waiting, MailBar asks what to do with it (send it now, keep it as a
  draft or don't quit; Esc means «Don't Quit») and sends nothing until you answer. If the Mac
  goes to sleep, you log out or shut down, or MailBar stops while a reply is waiting, the
  reply **is not sent**: it stays as a draft marked «Not sent» and MailBar tells you, even on
  the next launch. The same happens if the disk is full and MailBar cannot record the reply:
  it does not send it.
- **Drafts.** What you write stays saved on the Mac until it is sent or deleted. A message with
  a pending reply is labelled «Draft» («Not sent» if sending failed, «Unconfirmed» if Mail
  didn't say whether it sent it), and the Drafts filter collects them all. A message with an
  unsent reply can't be archived or deleted by mistake. A deleted reply can be brought back
  for a few seconds with **Undo**. A draft belongs to the message you wrote it under and no
  other: if your mail holds a second message with the same identifier (the same email
  delivered to two accounts, or a message imitating another), the draft does not show under
  it and can't be sent to its sender.
- **Three outcomes, never mixed up.** Sent; «Not sent», for certain, with the reason; or
  «Unconfirmed», when Mail didn't say whether it sent it: then MailBar asks you to check the
  Sent mailbox before trying again, and asks for confirmation before sending again. That mark
  stays until the reply has certainly gone or you delete it: even if you rewrite its text from
  scratch, and even if a second attempt fails (that says nothing about the first).
- **Continue in Mail** (⋯ menu) opens the same reply in Mail's window with the text already
  in place, to add attachments, formatting or a different sender.
- **Encrypted** messages are answered from Mail, so the reply stays encrypted. A message too
  large for MailBar to read in full (over 4 MB), or that MailBar couldn't read by itself, can
  be answered but not quoted: MailBar never quotes what it couldn't check.

Limits of this way of sending, worth knowing:

- The reply is **plain text**, with no attachments.
- Mail treats text it receives from another app as a *quotation*. Almost every mail program
  shows the reply normally; some show it indented, or with «>» in front of each line in the
  plain-text version. This is Mail's behaviour (known to Apple since 2022) and MailBar can't
  change it. If the look matters for a message, use **Continue in Mail**.
- Mail's default signature, if you have one, ends up at the bottom, after the quoted text.

## Trackpad gestures

| Gesture | Effect |
|---|---|
| Pull the list down | Checks for new mail |
| Swipe a row right | Mark as read / unread |
| Swipe a row left | Archive (with Undo) |
| Swipe right in a message | Back to the list |
| Pinch in a message | Zoom in or out (also ⌘+ / ⌘−, or from the ⋯ menu) |

Choose the two row actions in *Settings › Messages › Trackpad* (read, flag, archive, trash, or
nothing). Every gesture has a keyboard and menu equivalent. Swiping back to the list follows
the system setting «Swipe between pages». In a formatted message that you zoomed in, that is
too wide for the window, or that contains a part that scrolls sideways on its own (a wide
table), a sideways swipe moves the page: go back to the list with Esc or the «Inbox» button.
If that part becomes wider later, when images arrive or the window gets narrower, MailBar
notices. If you pull the list to refresh and then change your mind and push back up, the list
scrolls again without you having to lift your fingers.

## Keyboard shortcuts

| In the list | |
|---|---|
| ↓ / ↑ or J / K | Next / previous message |
| ↩ or → | Open the highlighted message |
| / or ⌘F | Search |
| Esc | Clear the search |
| ⌘R | Refresh |
| U | Read / unread |
| E | Archive |
| ⌫ | Move to Trash |

| In a message | |
|---|---|
| Esc or ← | Back to the list |
| ↓ / ↑ or J / K | Next / previous message |
| R (or ⌘R) | Reply, inside MailBar |
| A (or ⇧⌘R) | Reply All, inside MailBar |
| ⌘↩ | Send the reply |
| Esc (while writing) | Put the reply away: it stays as a draft |
| Esc (with a question open) | Closes the question without doing anything: send confirmation, suspicious link |
| ⌘+ / ⌘− / ⌘0 | Zoom in / zoom out / actual size |
| ⌘Z | Undo the pending send, or the archive or delete you just did |
| F (or ⇧⌘F) | Forward |
| U (or ⇧⌘U) | Read / unread |
| ⇧⌘L | Flag |
| E (or ⌃⌘A) | Archive |
| ⌫ | Move to Trash |

## Languages

MailBar is available in **English** and **Italian**, and follows the language you chose in
macOS. **More languages are coming in future updates.** If you'd like MailBar in your
language, [open an issue](https://github.com/daniel63194/MailBar/issues) to ask for it, or
[contribute a translation](CONTRIBUTING.md#adding-a-language).

## Privacy

- **No servers, no account, no analytics.** MailBar talks to the Mail app on your Mac. Your
  mail never reaches the developer.
- **Internet only when you ask.** The update check runs only when you press **Check for
  Updates** (it downloads a small file from GitHub), and remote images in a message load only
  if you allow them.
- **Everything stays on your Mac.** Recent messages, previews and unsent replies are saved in
  `~/Library/Application Support/io.github.daniel63194.mailbar/`, readable only by your user
  account. Erase them any time in *Settings › About*.
- **Formatted messages are isolated.** No script from a message runs, nothing loads without
  your consent, and links open in your browser only when you click them.
- **Deceptive links are flagged.** When a link's text shows one site but the link opens
  another, MailBar tells you before opening it. Hover over a link to see where it really goes.
- **You quote what you saw.** When you reply to a formatted message, text hidden from view
  (tiny, invisible, off the page) is left out of the quote, and you can check the quote with
  **Show** before sending.
- **Trusted senders are verified.** Images from a sender you trust load by themselves only
  when your mail provider confirms the message really comes from that sender.

All the details are in the [Privacy Policy](https://daniel63194.github.io/MailBar/privacy.html).

## Known limits

- It shows the **inbox** and **recent** messages; for other mailboxes and older mail there's
  Mail.
- **Attachments** are listed and opened from Mail. **Encrypted** messages are shown as text, as
  are very large ones (over 4 MB), which are also not quoted in replies.
- **Mail has to be running.** If Mail is closed, MailBar says so and offers to open it.
- Replies written in MailBar are plain text (see *Replying from MailBar*); forwards and new
  messages are written in Mail's window.
- MailBar doesn't verify digital signatures (S/MIME, PGP): it points them out and refers you to
  Mail.
- With very large mailboxes (tens of thousands of messages) checking for new mail can take a
  few seconds, and previews appear a few at a time.
- Archive works if the account has a recognisable Archive mailbox (Archive, Archivio, Gmail's
  «All Mail»…); otherwise MailBar tells you.

## Troubleshooting

- **«MailBar needs your permission to read Mail».** *System Settings › Privacy & Security › Automation*,
  turn on Mail under MailBar. To have the question asked again from scratch:

  ```bash
  tccutil reset AppleEvents io.github.daniel63194.mailbar
  ```

- **macOS asks for the Mail permission again after an update.** MailBar isn't signed with an
  Apple Developer ID yet, so macOS treats each new version as a new app. Choose **Allow**
  again.
- **The shortcut doesn't work.** Another app already uses it: MailBar says so in *Settings ›
  General*; pick a different one.
- **Notifications arrive twice.** Mail sends them too: turn its own off in *System Settings ›
  Notifications › Mail*.
- **To report a problem:** open an [issue](https://github.com/daniel63194/MailBar/issues) and
  attach the diagnostics (*Settings › About › Copy Diagnostics*): version, state and timings of
  the last refresh, nothing from your mail.

## Contributing

Bug reports, ideas and translations are welcome: open an
[issue](https://github.com/daniel63194/MailBar/issues). To build MailBar from source or
change its code, see [CONTRIBUTING.md](CONTRIBUTING.md).

## License

MailBar is © 2026 Daniel Eremeev. It is free, and its source code is public, under the
[MIT License with two conditions](LICENSE):

- **You can** use it anywhere, at home or at work, read and change the code, and share
  unmodified copies for free.
- **You can't sell it**, or charge for a product or service built mainly on it (Commons
  Clause).
- **You can't present it as your own.** The copyright notice must stay, and a modified
  version you share needs a different name and icon and must say it is based on MailBar by
  Daniel Eremeev, with a link to this repository.

Versions up to 1.3.1 were released under the plain MIT License and remain available under it.
