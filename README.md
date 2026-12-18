# MailBar

Your macOS Mail inbox, one click away in the menu bar: read, reply, archive and delete
without opening Mail. Free, with no trial and no license key.

<p align="center"><img src="Screenshots/00-menu-bar.jpg" alt="MailBar open from the menu bar, showing the message list"></p>

- **Version:** 1.3.1
- **Requires:** macOS 14 or later, Apple's Mail app with at least one account
- **Processors:** Apple silicon and Intel (universal build)
- **Languages:** English and Italian. More languages are coming in future updates (see
  *Languages*).
- **License:** [MIT](LICENSE), free and open source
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

**Or build it:** with Xcode installed, `./build.sh` creates `MailBar.app` in the project
folder (see *For developers*).

On first launch macOS asks for permission to control Mail: choose **Allow**. If you denied it
by mistake, turn it back on in *System Settings › Privacy & Security › Automation › MailBar*.

**Coming from 1.3.0 or earlier?** Quit the old MailBar and replace it with the new one. Your
settings, VIPs, muted senders, reminders and unsent replies come along by themselves on the
first launch; macOS asks once more for permission to control Mail and to show
notifications. MailBar tells you when a
new version is out (*Settings › About › Check for Updates*).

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
language, open an issue to ask for it, or contribute a translation (see *Adding a language*
under *For developers*).

## Privacy

MailBar has no servers and no accounts, and collects no statistics. The only internet
connection it can make is the update check, only when you press **Check for Updates** and only
if an update address has been configured (see *Updates*).

On your Mac it saves, in `~/Library/Application Support/<app identifier>/`:

- `messages.json`: sender, subject and state of recent messages, so the list opens instantly;
- `previews.json`: the previews of those messages;
- `drafts.json`: replies you started and haven't sent yet (and possibly
  `drafts-unreadable-….json`: copies of a drafts file MailBar couldn't read, kept aside so
  nothing is lost; Settings tells you about them).

`~/Library/Caches/<app identifier>/MessageView` holds the compiled blocking rules of the
formatted-message view: they contain nothing from your mail.

Files containing mail are readable only by your user. Messages and previews are erased from
*Settings › About › Clear Stored Messages and Previews*, drafts (unreadable copies included)
from *Delete Drafts…* next to it. Preferences, VIPs and reminders live in the app's
preferences.

**Formatted messages.** The content of an HTML message is written by strangers, so MailBar
shows it in an isolated view: no script from the message runs, no internet connection starts
without your consent, links open in the browser only when you click them. With remote images
on, only images are downloaded, only over https, without cookies and without saying which
message they're for. Before showing the first message the view checks on itself that these
protections are really active: if they aren't, it shows nothing and the message is read as
plain text. Messages Mail considers junk are always shown as plain text.

**Links and quotes.** When you hover over a link, MailBar shows where it really goes. If a
link's text names one site and the link opens another (even when the address sits among other
words, in the text that stands in for an image that wasn't loaded, in words the message's
style sheet draws as quotation marks, counters or list bullets, when it's broken up by spaces
or drawn letter by letter, appears on screen in a different order from the one it's written
in, or uses dots and letters that look like others), MailBar tells you before opening it and
asks for confirmation; it does the same when it can't read what the link shows, for example
when the writing direction is forcibly reversed. A link that shows no words of its own (a
colour swatch, a banner) is read from the words a reader sees drawn over it, if any: text,
list markers, form fields, the text standing in for an image, drop shadows, reflections. Words
attached to an address without a space, as written in Chinese, Japanese, Korean and Thai, and
Hebrew prefixes with a hyphen («ב-») are not taken as part of the site. A file name
(IMG_1234.HEIC, budget.numbers) does not count as a site. The check can't read an address shown
as an image, nor words that another part of the message draws over a link that already has
words of its own, or next to it.
When you reply to a formatted message, the quote contains what you could read on screen: text
hidden in the most common ways (zero or near-zero size, the same colour as the background even
through a filter or a gradient, transparent even if its shadow falls far away, clipped,
masked, beyond the edge of the box that holds it, moved off the page) is left out. There is no
way to recognise them all (a box painted over the words, for example, is not detected): before
sending you can read the quote with **Show**, next to «Include the original message».

**Trusted senders.** Automatic image loading for a trusted sender applies only if your mail
provider confirms that the message really comes from that sender. MailBar doesn't believe what
the message says about itself: it only reads the verdict your provider writes at the top of
the message when it receives it (DMARC; where the provider only reports signatures, a valid
DKIM signature from the sender's domain), and trusts it only if it sits where it usually does
for that account (it learns this from the messages you open: it needs at least eight). On real
mail this has been tested with iCloud, which writes the verdict over several lines, and with a
provider that reports only signatures; with others (Gmail, Outlook, Yahoo…) the mechanism is
the same, but it should be tested on your accounts (see *Before distributing builds*). When
the confirmation is missing, images load with one click. It's a help, not a guarantee: a
provider that writes no verdict at all on some messages, and doesn't remove one written by the
sender, can't be told apart from the sender.

**Replies.** The text of a reply reaches Mail through a private temporary folder that is
deleted right after. Only counts and timings go into the logs. The notification about a reply
that didn't go out names nobody and doesn't include the text.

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

---

## For developers

You need Xcode (or the Command Line Tools) and nothing else: no external dependencies.

```bash
./build.sh
```

Builds `MailBar.app` for this Mac. `UNIVERSAL=1 ./build.sh` builds it for Apple silicon and
Intel together.

```bash
./test.sh
```

Runs the automated tests: reading Mail's data, parsing messages (MIME), the HTML view and its
protections, replies and drafts, gestures, verification codes, reminders, complete
translations, script rules. They use only fake mail and never talk to Mail: in tests the
connection to Mail is sealed.

```bash
Tools/ui-test.sh
```

Exercises the real interface: the app opens with fake mail, clicks, presses keys, writes and
«sends» a reply (which goes nowhere), opens a formatted message in the real view, pulls the
list (also changing its mind halfway), swipes a row and goes back to the list from a message
with simulated trackpad gestures, and reports almost fifty checks. For about half a minute a
second MailBar icon and its windows appear. The report and a picture of every screen stay in
`.build/ui-test/`. Run it with the screen on and without using the Mac while it runs: with the
screen locked macOS doesn't complete animations and scrolling and doesn't deliver button
shortcuts, and the checks that wait for them are skipped (and reported); if meanwhile another
app takes the keyboard or a click closes the panel, the key and gesture checks fail. While the
test runs the Mac keeps the screen on; if the screen gets locked halfway, or someone uses the
Mac, the report says so.

```bash
Tools/read-check.sh run --messages 40
```

A **read-only** check on real mail: it asks Mail for the latest messages of every account,
reads them with the same code as the app and prints **only numbers**: how many it read, how
many have HTML, images or attachments, how long it takes, how many senders the provider
confirms. It never prints senders, subjects or text, and never sends, moves, marks or opens
anything. It is not part of the app.

```bash
Tools/live-reply-test.sh accounts
```

A **live** test of sending, on real mail: not part of the app and never runs by itself.
`accounts` only lists Mail's accounts (numbers only). With
`run --account N --yes-send-two-emails-to-myself` it sends a test message from the chosen
account to itself, replies to it through MailBar's own sending path and reports how the reply
arrived (recipients, subject, quote, accents: the structure, not the content). **It sends two
real emails**, so run it only when you decide to. With `--marker mbtest-…` (the marker is in
the report) it replies to the test message of an earlier run and sends only the reply.

```bash
open -n MailBar.app --args -MailBarDemo list
```

Demo mode: the whole app with fake mail, handy for screenshots and videos without showing
your mail. Instead of `list`: `detail`, `search`, `snoozed`, `empty`, `permission`,
`notrunning`, `onboarding`, `html`, `compose`, `confirm`, `sending`, `notsent`, `drafts`,
`undo`, `pull`, `swipe`, `settings-general`, `settings-messages`, `settings-notifications`,
`settings-people`, `settings-about`.

### Project layout

| Folder | Contents |
|---|---|
| `Sources/App` | Launch, menu bar icon, app model, replies and undo, gestures, notifications, shortcut, demo data, self-test |
| `Sources/Core` | Talking to Mail, parsing messages (MIME, HTML), message store, drafts, previews, reminders, VIPs, preferences, update check |
| `Sources/UI` | The screens (SwiftUI) |
| `Scripts` | The AppleScript files MailBar uses to talk to Mail |
| `Resources` | Icon and translations (`en.lproj`, `it.lproj`) |
| `Tests` | The automated tests |
| `Tools` | Icon generator, promotional picture, interface test, read-only check on real mail, live send test |
| `docs` | The website (GitHub Pages): home page, Privacy Policy, Terms of Service |
| `Screenshots` | Screenshots of the app in English, with fake mail; `00-menu-bar*.jpg` are the promotional pictures |
| `Config/product.conf` | Version, identifier, links, signing: everything that changes when you release a version |

Five rules the code follows and that are worth not breaking (the tests check them):

1. Scripts stay **text files** run by `osascript`. Compiled ones (`.scpt`) are rewritten by
   the system on every run and break the app's signature.
2. Mail is never asked for messages «by position» or with `whose` filters: on large mailboxes
   they freeze Mail for minutes. Messages are requested by identifier.
3. The sending script (`Scripts/reply.applescript`) follows a precise order, explained in its
   opening comment: it records every step in a log before doing it, checks recipients and
   sender inside Mail before sending, and considers a reply sent only when Mail removes it
   from the outgoing messages or marks the original message as «replied».
   It never closes, deletes or hides anything in Mail.
4. Tests, self-test and demo mode touch neither Mail (the connection is sealed) nor the real
   settings: they keep them in memory (`MemoryDefaults`), so they leave no files in the
   Preferences folder of whoever runs them.
5. In scripts no variable is named after an AppleScript or Mail term (`kind`, `junk`,
   `source`, `sender`…): such a script compiles without errors and fails only when it really
   runs.

**Adding a language:** copy `Resources/it.lproj` (for example to `de.lproj`), translate the
right-hand side of every line and add the language to `CFBundleLocalizations` in
`Info.plist`. `./test.sh` checks that no string is missing.

To see what the app is doing (only counts and timings go into the logs, never senders,
subjects or message text):

```bash
log show --last 10m --predicate 'subsystem == "io.github.daniel63194.mailbar"' --style compact
```

---

## Releasing a new version

1. Raise `VERSION` and `BUILD` in `Config/product.conf` and add the changes to
   `CHANGELOG.md`.
2. `./package.sh` creates `dist/MailBar-<version>.dmg`, `dist/MailBar-<version>.zip` and
   `dist/update.json`.
3. Create a release on GitHub with those three files, for example:

   ```bash
   gh release create v1.3.2 dist/MailBar-1.3.2.dmg dist/MailBar-1.3.2.zip dist/update.json --title "MailBar 1.3.2" --notes-file notes.md
   ```

   Always attach `update.json`: it is how copies already installed learn about the new version.

### Before distributing builds

1. **Test reading and sending on your accounts.** Reading can be checked safely with
   `Tools/read-check.sh` (see *For developers*), which only reads and reports numbers: run it
   on every kind of account you want to call supported (iCloud, Gmail, Exchange…) and check
   that all messages are read and how many senders the provider confirms. For sending,
   `Tools/live-reply-test.sh` sends two test emails to yourself and reports how the reply
   arrived. On 18 December 2026 it passed on a real account: reply sent through MailBar's
   path, confirmed in about 2 seconds, arrived with the right sender, recipient, «Re:»,
   thread and accents, and with the text marked as a quotation by Mail (see *Replying from
   MailBar*). Other kinds of account are still to be tested.
2. **Keep the identifier.** `BUNDLE_ID` in `Config/product.conf` is
   `io.github.daniel63194.mailbar` since 1.3.1: macOS ties the Mail permission and the
   settings to that name, so it must never change again. If you fork MailBar to distribute
   your own version, give it a name of your own (`io.github.yourname.mailbar`).
3. **Signing and notarization (optional).** Without them, whoever downloads the DMG has to
   unblock it once (see *Getting started*) and macOS asks for the Mail permission again with
   every version. To avoid that you need the Apple Developer Program (paid, yearly) with a
   *Developer ID Application* certificate: put its name in `SIGN_IDENTITY`, create the
   notarization profile once and put it in `NOTARY_PROFILE`:

   ```bash
   xcrun notarytool store-credentials mailbar-notary --apple-id YOUR_APPLE_ID --team-id YOUR_TEAM_ID
   ```

   From then on `./package.sh` produces a signed and notarized DMG that opens on any Mac
   without warnings.
4. **Website and support.** `WEBSITE_URL` points to this repository, so the app shows a
   «Website» button. If you like, put a support address in `SUPPORT_EMAIL` to show «Contact
   Support» as well; left empty, it stays hidden.
5. **The name.** Another Mac app called «MailBar», with the same idea, exists or has existed
   (the public news about it dates from 2014–2015). For a free project it matters less; if you
   want a name of your own, replace «MailBar» in the texts, in `Info.plist`, in the build
   scripts and in the translations.

**Mac App Store.** It isn't the easiest route for this app: the Store requires the sandbox,
and inside the sandbox reading Mail's messages needs an exception Apple rarely grants, besides
rewriting the way MailBar talks to Mail. The project is designed for direct distribution, with
a DMG.

### Updates

MailBar doesn't update itself: it tells you a new version exists and takes you to the
download. Since 1.3.1 it uses GitHub releases, set up in `Config/product.conf`:

```bash
UPDATE_FEED_URL="https://github.com/daniel63194/MailBar/releases/latest/download/update.json"
DOWNLOAD_URL="https://github.com/daniel63194/MailBar/releases/latest"
```

`./package.sh` writes `dist/update.json` from these: attach it to every release, together with
the DMG. The `releases/latest/download/…` address always leads to the file of the latest
release, so every copy from 1.3.1 on finds new versions by itself, in *Settings › About ›
Check for Updates*. Version 1.3.0 doesn't know this address: its users have to download 1.3.1
by hand once.

---

## Troubleshooting

- **«MailBar needs your permission to read Mail».** *System Settings › Privacy & Security › Automation*,
  turn on Mail under MailBar. To have the question asked again from scratch:

  ```bash
  tccutil reset AppleEvents io.github.daniel63194.mailbar
  ```

- **The permission is asked again after every build.** This happens with builds not signed
  with a Developer ID: to macOS every build is a different app. With real signing the
  permission sticks.
- **The shortcut doesn't work.** Another app already uses it: MailBar says so in *Settings ›
  General*; pick a different one.
- **Notifications arrive twice.** Mail sends them too: turn its own off in *System Settings ›
  Notifications › Mail*.
- **To report a problem:** open an [issue](https://github.com/daniel63194/MailBar/issues) and
  attach the diagnostics (*Settings › About › Copy Diagnostics*): version, state and timings of
  the last refresh, nothing from your mail.

## License

MailBar is released under the [MIT License](LICENSE): you can use, copy, modify and
redistribute it freely, as long as the license notice stays with it.
