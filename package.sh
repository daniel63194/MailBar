#!/bin/bash
# Makes what you publish: dist/MailBar-<version>.dmg and a .zip of the app, ready to attach to
# a GitHub release.
#
#   ./package.sh
#
# With SIGN_IDENTITY and NOTARY_PROFILE set in Config/product.conf the result is signed with
# your Developer ID and notarized by Apple, so it opens on any Mac without warnings. Without
# them you get an ad-hoc signed build, good for testing on your own Mac only.
set -euo pipefail
cd "$(dirname "$0")"
source Config/product.conf

if [ -n "${NOTARY_PROFILE:-}" ] && [ -z "${SIGN_IDENTITY:-}" ]; then
	echo "NOTARY_PROFILE is set but SIGN_IDENTITY is empty: Apple only notarizes Developer ID builds." >&2
	exit 1
fi

UNIVERSAL="${UNIVERSAL:-1}" ./build.sh

APP="MailBar.app"
DIST="dist"
NAME="MailBar-$VERSION"
STAGE=".build/dmg"
rm -rf "$STAGE" "$DIST/$NAME.dmg" "$DIST/$NAME.zip" "$DIST/update.json"
mkdir -p "$STAGE" "$DIST"

# --- Disk image: the app next to a shortcut to Applications ----------------------------------
ditto "$APP" "$STAGE/$APP"
ln -s /Applications "$STAGE/Applications"
hdiutil create -quiet -volname "MailBar" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DIST/$NAME.dmg"
rm -rf "$STAGE"

if [ -n "${SIGN_IDENTITY:-}" ]; then
	codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DIST/$NAME.dmg"
fi

# --- Notarization ----------------------------------------------------------------------------
if [ -n "${NOTARY_PROFILE:-}" ]; then
	echo "Sending the disk image to Apple for notarization (a few minutes)…"
	xcrun notarytool submit "$DIST/$NAME.dmg" --keychain-profile "$NOTARY_PROFILE" --wait
	xcrun stapler staple "$DIST/$NAME.dmg"
	# The ticket covers the app inside the image too; attach it so the zip below carries it.
	xcrun stapler staple "$APP"
	spctl --assess --type open --context context:primary-signature -v "$DIST/$NAME.dmg"
fi

# --- Zip of the app (handy for update downloads) ---------------------------------------------
ditto -c -k --keepParent "$APP" "$DIST/$NAME.zip"

# --- Update feed -----------------------------------------------------------------------------
if [ -n "${DOWNLOAD_URL:-}" ]; then
	printf '{\n  "version": "%s",\n  "url": "%s"\n}\n' "$VERSION" "$DOWNLOAD_URL" > "$DIST/update.json"
	echo "Wrote $DIST/update.json: upload it to the address in UPDATE_FEED_URL."
fi

echo
echo "Ready in $DIST/:"
( cd "$DIST" && shasum -a 256 "$NAME.dmg" "$NAME.zip" )
if [ -z "${SIGN_IDENTITY:-}" ]; then
	echo
	echo "This build is ad-hoc signed: on other Macs, macOS blocks it the first time"
	echo "(System Settings > Privacy & Security > Open Anyway). Set SIGN_IDENTITY and"
	echo "NOTARY_PROFILE in Config/product.conf to avoid that (see README)."
fi
