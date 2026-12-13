#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
APP="$PWD/Build/Tilt Mac.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp -R Resources/*.lproj "$APP/Contents/Resources/"
cp Config/Mac.plist "$APP/Contents/Info.plist"
P="$APP/Contents/Info.plist"
plutil -replace CFBundleExecutable -string "Tilt Mac" "$P"
plutil -replace CFBundleName -string "Tilt Mac" "$P"
plutil -replace CFBundleIdentifier -string tech.nanthai.tilt.mac "$P"
xcrun --sdk macosx swiftc -parse-as-library -swift-version 5 -O -target "$(uname -m)-apple-macosx15.0" Shared/*.swift Mac/*.swift Duo/{Client,Sound}.swift -o "$APP/Contents/MacOS/Tilt Mac"
# Ad-hoc verification only. The private data-protection Keychain requires team signing.
echo "Compile check only. Run the signed Tilt Mac scheme for pairing."
codesign --force --sign - --options runtime --timestamp=none "$APP"
codesign --verify --strict --verbose=2 "$APP"
echo "$APP"
