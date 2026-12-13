#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
xcrun --sdk macosx swiftc -parse-as-library Shared/*.swift Mac/PairingViews.swift Duo/{Client,DeckPanel,Keyboard}.swift Design/Snapshots.swift -o .build/Snapshots
.build/Snapshots
