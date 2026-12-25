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
