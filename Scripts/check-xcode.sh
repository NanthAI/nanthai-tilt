#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ -z "${DEVELOPER_DIR:-}" && -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --sdk iphoneos --show-sdk-version; then
    echo "Install Xcode with iOS 27.1 or later and complete its first launch. No settings were changed." >&2
    exit 1
fi
xcodebuild -version
xcodebuild -project Tilt.xcodeproj -list
build_target() {
    xcodebuild -project Tilt.xcodeproj -scheme "$1" -configuration Debug -destination "$2" \
      -derivedDataPath "$PWD/.build/DerivedData" CODE_SIGNING_ALLOWED=NO build
}
build_target Tilt "generic/platform=iOS"
build_target "Tilt Mac" "platform=macOS"
build_target Tilt "generic/platform=iOS Simulator"
