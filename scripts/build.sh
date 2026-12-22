#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
app="dist/screen2gif.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp .build/release/Studio "$app/Contents/MacOS/screen2gif"
cp Info.plist "$app/Contents/"
if [[ -f AppIcon.icns ]]; then cp AppIcon.icns "$app/Contents/Resources/"; fi
codesign --force --sign - --identifier com.tillstriegel.screen2gif "$app"
codesign --verify --strict "$app"
