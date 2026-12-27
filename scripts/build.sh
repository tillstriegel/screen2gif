#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/sparkle.sh
sparkle_prepare
sparkle_swiftpm -c release --product Studio
swift scripts/icon.swift
app="dist/screen2gif.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
# Remove debug symbols with local build paths before signing the bundle.
strip -S -o "$app/Contents/MacOS/screen2gif" .build/release/Studio
cp Info.plist "$app/Contents/"
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
sparkle_embed "$app"
