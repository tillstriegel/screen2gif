#!/bin/bash
# Shared release-build helpers; no updater dependency is needed for ordinary unit tests.
set -euo pipefail

sparkle_prepare() {
    local version=2.11.1 checksum=d1ab0b72bb04127d1bc3c530a65521a69399149c772d18937e4b5a18a73ade98
    local archive="${SPARKLE_ARCHIVE:-$PWD/.build/Sparkle-$version.tar.xz}"
    mkdir -p .build
    if [[ ! -f "$archive" ]]; then
        [[ -z "${SPARKLE_ARCHIVE:-}" ]] || { echo "Missing SPARKLE_ARCHIVE" >&2; return 1; }
        local download
        download=$(mktemp "$PWD/.build/sparkle-download.XXXXXX")
        if ! curl --fail --location --silent --show-error --retry 2 -o "$download" "https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz" ||
            ! printf '%s  %s\n' "$checksum" "$download" | shasum -a 256 -c >&2; then
            rm -f "$download"; return 1
        fi
        mv "$download" "$archive"
    fi
    printf '%s  %s\n' "$checksum" "$archive" | shasum -a 256 -c >&2
    SPARKLE_DIR=$(mktemp -d "$PWD/.build/sparkle-$version.XXXXXX")
    trap 'rm -rf "$SPARKLE_DIR"' EXIT
    tar -xJf "$archive" -C "$SPARKLE_DIR" ./Sparkle.framework ./bin ./LICENSE
    codesign --verify --deep --strict "$SPARKLE_DIR/Sparkle.framework"
}

sparkle_embed() {
    local app="$1" identity="${SIGN_IDENTITY:--}"
    local framework="$app/Contents/Frameworks/Sparkle.framework"
    mkdir -p "$app/Contents/Frameworks"
    # Replace only the dependency in our newly assembled output, preserving framework symlinks.
    rm -rf "$framework"
    ditto "$SPARKLE_DIR/Sparkle.framework" "$framework"
    cp "$SPARKLE_DIR/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"
    if [[ "$identity" != '-' ]]; then
        local helper
        for helper in "$framework/Versions/B/XPCServices/"*.xpc "$framework/Versions/B/Updater.app" "$framework/Versions/B/Autoupdate"; do
            [[ -e "$helper" ]] || continue
            codesign --force --sign "$identity" --options runtime --timestamp --preserve-metadata=entitlements "$helper"
        done
        codesign --force --sign "$identity" --timestamp "$framework"
    fi
    codesign --verify --deep --strict "$framework"
    if [[ "$identity" == '-' ]]; then
        # Local ad-hoc signing cannot satisfy hardened-runtime library validation for Sparkle.
        codesign --force --sign - --timestamp=none "$app"
    else
        codesign --force --sign "$identity" --options runtime --timestamp "$app"
    fi
    codesign --verify --deep --strict "$app"
    /usr/bin/otool -L "$app/Contents/MacOS/$(/usr/libexec/PlistBuddy -c 'Print CFBundleExecutable' "$app/Contents/Info.plist")" | grep -F '@rpath/Sparkle.framework/' >/dev/null
}

sparkle_swiftpm() {
    swift build "$@" -Xswiftc -D -Xswiftc APP_UPDATES -Xswiftc -F -Xswiftc "$SPARKLE_DIR" \
        -Xlinker -F -Xlinker "$SPARKLE_DIR" -Xlinker -rpath -Xlinker '@loader_path/../Frameworks'
}
