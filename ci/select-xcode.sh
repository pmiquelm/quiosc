#!/bin/bash
# Pick the newest Xcode installed on the runner and print what we got.
set -euo pipefail
latest=$(ls -d /Applications/Xcode_*.app 2>/dev/null | grep -v -i beta | sort -V | tail -1)
if [ -n "$latest" ]; then sudo xcode-select -s "$latest/Contents/Developer"; fi
xcodebuild -version
xcodebuild -showsdks | grep -i ios
