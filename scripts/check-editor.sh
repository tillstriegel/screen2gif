#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build --product Studio
studio="$(swift build --show-bin-path)/Studio"
home="$(mktemp -d)"
trap 'rm -rf "$home"' EXIT
CFFIXED_USER_HOME="$home" "$studio" --check-export -preferBuiltIn YES -globalKeys NO
