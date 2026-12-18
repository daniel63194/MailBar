# Releasing MailBar

Notes for the maintainer on publishing a new version. Users don't need any of this: see the
[README](README.md).

## Steps

1. Raise `VERSION` and `BUILD` in `Config/product.conf` and add the changes to
   `CHANGELOG.md`.
2. `./package.sh` creates `dist/MailBar-<version>.dmg`, `dist/MailBar-<version>.zip` and
   `dist/update.json`.
3. Create a release on GitHub with those three files, for example:

   ```bash
   gh release create v1.3.2 dist/MailBar-1.3.2.dmg dist/MailBar-1.3.2.zip dist/update.json --title "MailBar 1.3.2" --notes-file notes.md
   ```

   Always attach `update.json`: it is how copies already installed learn about the new version.

## Before distributing builds

1. **Test reading and sending on your accounts.** Reading can be checked safely with
   `Tools/read-check.sh` (see [CONTRIBUTING.md](CONTRIBUTING.md)), which only reads and reports numbers: run it
   on every kind of account you want to call supported (iCloud, Gmail, Exchange…) and check
   that all messages are read and how many senders the provider confirms. For sending,
   `Tools/live-reply-test.sh` sends two test emails to yourself and reports how the reply
   arrived. On 18 December 2026 it passed on a real account: reply sent through MailBar's
   path, confirmed in about 2 seconds, arrived with the right sender, recipient, «Re:»,
   thread and accents, and with the text marked as a quotation by Mail (see the README). Other kinds of account are still to be tested.
2. **Keep the identifier.** `BUNDLE_ID` in `Config/product.conf` is
   `io.github.daniel63194.mailbar` since 1.3.1: macOS ties the Mail permission and the
   settings to that name, so it must never change again. If you fork MailBar to distribute
   your own version, give it a name of your own (`io.github.yourname.mailbar`).
3. **Signing and notarization (optional).** Without them, whoever downloads the DMG has to
   unblock it once (see the README) and macOS asks for the Mail permission again with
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

**Mac App Store.** It isn't the easiest route for this app: the Store requires the sandbox,
and inside the sandbox reading Mail's messages needs an exception Apple rarely grants, besides
rewriting the way MailBar talks to Mail. The project is designed for direct distribution, with
a DMG.

## Update notices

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
