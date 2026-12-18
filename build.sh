#!/bin/bash
# Builds MailBar.app next to this script.
#
#   ./build.sh               for this Mac's processor (quick, for everyday work)
#   UNIVERSAL=1 ./build.sh   for Apple silicon and Intel together (what package.sh ships)
#
# Version, bundle id, links and the signing identity come from Config/product.conf.
set -euo pipefail
cd "$(dirname "$0")"
source Config/product.conf

APP="MailBar.app"
WORK=".build/app"
RESOURCES="$APP/Contents/Resources"
PLIST="$APP/Contents/Info.plist"

if [ "${UNIVERSAL:-0}" = "1" ]; then
	ARCHS=(arm64 x86_64)
else
	ARCHS=("$(uname -m)")
fi

rm -rf "$APP" "$WORK"
mkdir -p "$APP/Contents/MacOS" "$RESOURCES" "$WORK"

# --- The program ---------------------------------------------------------------------------
SOURCES=()
while IFS= read -r file; do SOURCES+=("$file"); done < <(find Sources -name '*.swift' | sort)

BINARIES=()
for arch in "${ARCHS[@]}"; do
	echo "Compiling for $arch…"
	swiftc -O -whole-module-optimization -parse-as-library -module-name MailBar \
		-target "${arch}-apple-macos14.0" \
		"${SOURCES[@]}" \
		-o "$WORK/MailBar-$arch"
	BINARIES+=("$WORK/MailBar-$arch")
done
if [ "${#BINARIES[@]}" -gt 1 ]; then
	lipo -create -output "$APP/Contents/MacOS/MailBar" "${BINARIES[@]}"
else
	cp "${BINARIES[0]}" "$APP/Contents/MacOS/MailBar"
fi

# --- The Mail scripts ----------------------------------------------------------------------
# Shipped as text, each with the shared handlers in front (see Scripts/_lib.applescript for
# why they must not be compiled). Compiling them here is only a syntax check.
for script in Scripts/*.applescript; do
	name="$(basename "$script" .applescript)"
	[ "$name" = "_lib" ] && continue
	cat Scripts/_lib.applescript "$script" > "$RESOURCES/$name.applescript"
	osacompile -o "$WORK/syntax-check.scpt" "$RESOURCES/$name.applescript"
done

# --- Icon and translations -----------------------------------------------------------------
if [ ! -f Resources/AppIcon.icns ]; then
	echo "Drawing the icon…"
	swiftc -O Tools/make-icon.swift -o "$WORK/make-icon"
	"$WORK/make-icon" "$WORK/AppIcon.iconset"
	iconutil -c icns "$WORK/AppIcon.iconset" -o Resources/AppIcon.icns
fi
cp Resources/AppIcon.icns "$RESOURCES/AppIcon.icns"
for folder in Resources/*.lproj; do
	cp -R "$folder" "$RESOURCES/"
done

# --- Info.plist ----------------------------------------------------------------------------
cp Info.plist "$PLIST"
set_plist() { plutil -replace "$1" -string "$2" "$PLIST"; }
set_plist CFBundleShortVersionString "$VERSION"
set_plist CFBundleVersion "$BUILD"
set_plist CFBundleIdentifier "$BUNDLE_ID"
set_plist NSHumanReadableCopyright "$COPYRIGHT"
set_plist MBWebsiteURL "$WEBSITE_URL"
set_plist MBSupportEmail "$SUPPORT_EMAIL"
set_plist MBUpdateFeedURL "$UPDATE_FEED_URL"
plutil -lint -s "$PLIST"

# --- Signature -----------------------------------------------------------------------------
# The hardened runtime is on in every build, so what runs on your Mac behaves like what
# others download. With it, the entitlement is what lets MailBar talk to Mail.
if [ -n "${SIGN_IDENTITY:-}" ]; then
	codesign --force --options runtime --timestamp --entitlements MailBar.entitlements \
		--sign "$SIGN_IDENTITY" "$APP"
else
	codesign --force --options runtime --entitlements MailBar.entitlements --sign - "$APP"
fi
codesign --verify --strict "$APP"

echo "Built $(pwd)/$APP  (version $VERSION, build $BUILD, ${ARCHS[*]})"
