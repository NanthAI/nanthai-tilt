#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
S=$(xcrun --sdk macosx --show-sdk-path)
swiftc -swift-version 5 -parse-as-library -target arm64-apple-ios27.1-macabi -sdk "$S" -Fsystem "$S"/System/iOSSupport/System/Library/Frameworks -I "$S"/System/iOSSupport/usr/include -L "$S"/System/iOSSupport/usr/lib Shared/*.swift Duo/*.swift -o .build/CatalystCheck
