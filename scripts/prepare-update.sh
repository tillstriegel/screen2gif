#!/bin/bash
# Prepare a signed, immutable GitHub release archive and the corresponding appcast.
# Intentionally never uploads, publishes or modifies the source feed.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# != 2 ]]; then echo "Usage: $0 /absolute/path/to/screen2gif.app /absolute/new/output-directory" >&2; exit 2; fi
app="$1"; output="$2"
[[ "$app" == /* && "$output" == /* && -d "$app" && ! -e "$output" ]] || { echo "Use an absolute app path and a new absolute output directory" >&2; exit 2; }
source scripts/sparkle.sh
sparkle_prepare
account='tillstriegel.screen2gif'
repo='tillstriegel/screen2gif'
plist="$app/Contents/Info.plist"
value() { /usr/libexec/PlistBuddy -c "Print $1" "$plist"; }
version=$(value CFBundleShortVersionString)
build=$(value CFBundleVersion)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
[[ "$(value CFBundleIdentifier)" == 'com.tillstriegel.screen2gif' && "$(value CFBundleExecutable)" == 'screen2gif' ]]
[[ "$(value SUFeedURL)" == "https://raw.githubusercontent.com/$repo/main/appcast.xml" ]]
[[ "$(value SUPublicEDKey)" == "$("$SPARKLE_DIR/bin/generate_keys" --account "$account" -p)" ]]
[[ "$(value SURequireSignedFeed)" == true && "$(value SUVerifyUpdateBeforeExtraction)" == true && "$(value SURequireFeedBundleIdentifier)" == true ]]
[[ "$(lipo -archs "$app/Contents/MacOS/screen2gif")" == arm64 ]]
codesign --verify --deep --strict "$app"
# Public update archives must already be Developer ID signed and notarized.
xcrun stapler validate "$app"
spctl --assess --type execute --verbose=2 "$app"
# Reject a stale or same-build release, even if the user supplies a valid old bundle.
python3 - "$build" <<'PYCODE'
import sys, xml.etree.ElementTree as ET
ns = {'s': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}
old = ET.parse('appcast.xml').findall('.//s:version', ns)
assert all(int(item.text) < int(sys.argv[1]) for item in old), 'Build number must increase'
PYCODE
mkdir "$output"
archive="$output/screen2gif-mac-arm64.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$archive"
unzip -tq "$archive"
cp appcast.xml "$output/appcast.xml"
"$SPARKLE_DIR/bin/generate_appcast" --account "$account" --download-url-prefix "https://github.com/$repo/releases/download/v$version/" --maximum-deltas 0 --embed-release-notes "$output"
# Verify actual final bytes against both signatures, and verify metadata exactly.
"$SPARKLE_DIR/bin/sign_update" --account "$account" --verify "$output/appcast.xml"
sig=$(python3 - "$output/appcast.xml" "$archive" "$version" "$build" "$repo" <<'PYCODE'
import sys, os, xml.etree.ElementTree as ET
feed, archive, version, build, repo = sys.argv[1:]
ns = {'s': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}
root = ET.parse(feed)
assert root.findtext('./channel/s:bundleIdentifier', namespaces=ns) == 'com.tillstriegel.screen2gif'
items = [i for i in root.findall('./channel/item') if i.findtext('s:version', namespaces=ns) == build]
assert len(items) == 1, 'Expected exactly one new update'
i = items[0]
assert i.findtext('s:shortVersionString', namespaces=ns) == version
assert i.findtext('s:minimumSystemVersion', namespaces=ns) == '15.0' or i.findtext('s:minimumSystemVersion', namespaces=ns) == '15.0.0'
assert i.findtext('s:hardwareRequirements', namespaces=ns) == 'arm64'
e = i.find('enclosure')
assert e is not None and e.get('url') == f'https://github.com/{repo}/releases/download/v{version}/{os.path.basename(archive)}'
assert int(e.get('length')) == os.path.getsize(archive)
print(e.attrib['{'+ns['s']+'}edSignature'])
PYCODE
)
"$SPARKLE_DIR/bin/sign_update" --account "$account" --verify "$archive" "$sig"
(cd "$output" && shasum -a 256 "$(basename "$archive")" > SHA256SUMS)
printf 'Prepared %s and signed appcast in %s. Publish the exact archive under tag v%s before publishing the feed.\n' "$(basename "$archive")" "$output" "$version"
