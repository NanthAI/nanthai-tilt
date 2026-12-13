#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
plutil -lint Tilt.xcodeproj/project.pbxproj Config/*.plist
python3 Scripts/verify-project.py
Scripts/test.sh
Scripts/check-duo.sh
echo "PASS · Catalyst compile and link (iOS device build still required)"
Scripts/build-mac.sh
