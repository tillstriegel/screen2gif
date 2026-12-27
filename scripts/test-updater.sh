#!/bin/bash
# Exercise the packaged menu and actual Sparkle signing/verification with an ephemeral key.
set -euo pipefail
cd "$(dirname "$0")/.."
[[ $# == 1 && "$1" == /* && -d "$1" ]] || { echo "Pass an absolute path to the packaged app" >&2; exit 2; }
app="$1"
source scripts/sparkle.sh
sparkle_prepare
fixture=$(mktemp -d "${TMPDIR:-/tmp}/updater-fixture.XXXXXX")
trap 'rm -rf "$fixture" "$SPARKLE_DIR"' EXIT
codesign --verify --deep --strict "$app"
"$app/Contents/MacOS/screen2gif" --check-updater
# Generate a disposable signing key without accessing any production Keychain item.
swift - "$fixture" <<'SWIFT'
import CryptoKit
import Foundation
let root = URL(fileURLWithPath: CommandLine.arguments[1])
let key = Curve25519.Signing.PrivateKey()
try key.rawRepresentation.base64EncodedString().write(to: root.appendingPathComponent("private.key"), atomically: true, encoding: .utf8)
try key.publicKey.rawRepresentation.base64EncodedString().write(to: root.appendingPathComponent("public.key"), atomically: true, encoding: .utf8)
SWIFT
chmod 600 "$fixture/private.key"
copy="$fixture/screen2gif.app"; ditto "$app" "$copy"
/usr/libexec/PlistBuddy -c "Set SUPublicEDKey $(cat "$fixture/public.key")" "$copy/Contents/Info.plist"
codesign --force --sign - "$copy"
mkdir "$fixture/output"
archive="$fixture/output/fixture.zip"
ditto -c -k --sequesterRsrc --keepParent "$copy" "$archive"
cat > "$fixture/output/appcast.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel><title>Fixture</title><link>https://example.invalid</link><sparkle:bundleIdentifier>com.tillstriegel.screen2gif</sparkle:bundleIdentifier></channel></rss>
XML
"$SPARKLE_DIR/bin/generate_appcast" --ed-key-file "$fixture/private.key" --download-url-prefix https://example.invalid/releases/v1/ --maximum-deltas 0 "$fixture/output"
feed="$fixture/output/appcast.xml"
sig=$(python3 - "$feed" "$archive" "$copy/Contents/Info.plist" <<'PYCODE'
import sys, os, plistlib, xml.etree.ElementTree as ET
ns = {'s': 'http://www.andymatuschak.org/xml-namespaces/sparkle'}
root=ET.parse(sys.argv[1]); info=plistlib.load(open(sys.argv[3],'rb'))
assert root.findtext('./channel/s:bundleIdentifier', namespaces=ns) == info['CFBundleIdentifier']
items=root.findall('./channel/item'); assert len(items)==1
item=items[0]; assert item.findtext('s:version', namespaces=ns)==info['CFBundleVersion']
assert item.findtext('s:shortVersionString', namespaces=ns)==info['CFBundleShortVersionString']
assert item.findtext('s:hardwareRequirements', namespaces=ns)=='arm64'
e=item.find('enclosure'); assert e.get('url')=='https://example.invalid/releases/v1/fixture.zip'
assert int(e.get('length'))==os.path.getsize(sys.argv[2])
print(e.attrib['{'+ns['s']+'}edSignature'])
PYCODE
)
verify() { "$SPARKLE_DIR/bin/sign_update" --ed-key-file "$fixture/private.key" --verify "$@"; }
verify "$feed"; verify "$archive" "$sig"
# Mutate bytes without modifying the trusted original. Neither result may verify.
cp "$archive" "$fixture/tampered.zip"; printf x >> "$fixture/tampered.zip"
if verify "$fixture/tampered.zip" "$sig"; then echo 'Tampered archive accepted' >&2; exit 1; fi
sed 's/Fixture/Changed/' "$feed" > "$fixture/tampered.xml"
if verify "$fixture/tampered.xml"; then echo 'Tampered feed accepted' >&2; exit 1; fi
printf 'Updater packaging, signed appcast/archive, and both tamper rejections verified.\n'
