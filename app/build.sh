#!/bin/bash
# Builds app/build/HelpingHand.app. Signs with the "Helping Hand Dev" certificate
# if you have one, so macOS permissions survive rebuilds. SIGN_ID overrides it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/HelpingHand.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
BIN="$(swift build -c release --show-bin-path)"
cp "$BIN/HelpingHand" "$BIN/helping-hand-mcp" "$APP/Contents/MacOS/"

PLIST="$APP/Contents/Info.plist"
plutil -create xml1 "$PLIST"
add() { plutil -insert "$1" "$2" "$3" "$PLIST"; }
add CFBundleName -string "Helping Hand"
add CFBundleIdentifier -string "dev.helpinghand.app"
add CFBundleExecutable -string "HelpingHand"
add CFBundlePackageType -string "APPL"
add CFBundleShortVersionString -string "0.1"
add CFBundleVersion -string "1"
add LSMinimumSystemVersion -string "15.2"
add LSUIElement -bool true
add HHDumpDirectory -string "$(cd .. && pwd)/dump"

# The app icon in every size, and the menu bar icons without most of the margin.
# macOS recolors images whose name ends in "Template" to fit the menu bar.
RES="$APP/Contents/Resources"
ICONS="$(mktemp -d)"
trap 'rm -rf "$ICONS"' EXIT
mkdir -p "$RES" "$ICONS/AppIcon.iconset"
for size in 16 32 128 256; do
  sips -z $size $size ../helping_hand.png --out "$ICONS/AppIcon.iconset/icon_${size}x$size.png" >/dev/null
  sips -z $((size * 2)) $((size * 2)) ../helping_hand.png --out "$ICONS/AppIcon.iconset/icon_${size}x$size@2x.png" >/dev/null
done
iconutil -c icns "$ICONS/AppIcon.iconset" -o "$RES/AppIcon.icns"
add CFBundleIconFile -string "AppIcon"
menu_icon() {
  sips -c 400 400 "$1" --out "$ICONS/cropped.png" >/dev/null
  # The resolution makes both 18 points large.
  sips -z 18 18 -s dpiWidth 72 -s dpiHeight 72 "$ICONS/cropped.png" --out "$RES/$2.png" >/dev/null
  sips -z 36 36 -s dpiWidth 144 -s dpiHeight 144 "$ICONS/cropped.png" --out "$RES/$2@2x.png" >/dev/null
}
menu_icon ../helping_handTemplate.png MenuBarTemplate
menu_icon ../helping_hand.png MenuBarSharing

CERT="Helping Hand Dev"
if [ -z "${SIGN_ID:-}" ]; then
  if security find-identity -p codesigning | grep -q "\"$CERT\""; then
    SIGN_ID="$CERT"
  else
    SIGN_ID="-"
    echo "No \"$CERT\" certificate, so macOS permissions will reset on every build"
  fi
fi

xattr -cr "$APP"
codesign --force --sign "$SIGN_ID" "$APP/Contents/MacOS/helping-hand-mcp"
codesign --force --sign "$SIGN_ID" "$APP"
echo "Built $PWD/$APP"
