#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun --sdk macosx swiftc -parse-as-library -swift-version 5 Shared/*.swift Mac/{Encoder,Capture,Host,MacInput,PairCode,ViewerInput}.swift Duo/{Client,Keyboard,Trackpad}.swift Tests/*.swift -o .build/tests
.build/tests
