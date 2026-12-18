# Contributing to MailBar

Thanks for helping! This page is for people who want to build MailBar from source, run its
tests or change it. If you just want to use MailBar, see the [README](README.md).

By sending a contribution (a pull request, a patch or a translation) you agree that it is
licensed under the same terms as MailBar ([LICENSE](LICENSE)), so that it can be included in
MailBar and in its future versions.

## Building and testing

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

## Project layout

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

## Adding a language

Copy `Resources/it.lproj` (for example to `de.lproj`), translate the
right-hand side of every line and add the language to `CFBundleLocalizations` in
`Info.plist`. `./test.sh` checks that no string is missing. Then open a pull request: new
languages are very welcome.

## Logs

To see what the app is doing (only counts and timings go into the logs, never senders,
subjects or message text):

```bash
log show --last 10m --predicate 'subsystem == "io.github.daniel63194.mailbar"' --style compact
```

Maintainers: see [RELEASING.md](RELEASING.md) for how a version is published.
