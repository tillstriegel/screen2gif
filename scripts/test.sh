#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# With standalone Command Line Tools, SwiftPM can miss the bundled Testing framework.
dev="$(xcode-select -p)"
frameworks="$dev/Library/Developer/Frameworks"
if [[ -d "$frameworks/Testing.framework" ]]; then
    swift test --disable-xctest \
        -Xswiftc "-F$frameworks" -Xswiftc -plugin-path -Xswiftc "$dev/usr/lib/swift/host/plugins/testing" \
        -Xlinker "-F$frameworks" -Xlinker -rpath -Xlinker "$frameworks" \
        -Xlinker -rpath -Xlinker "$dev/Library/Developer/usr/lib" "$@"
else
    swift test "$@"
fi
