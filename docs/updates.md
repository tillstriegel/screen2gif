# Signed updates

The release build embeds the pinned official [Sparkle 2](https://sparkle-project.org/documentation/) framework; its standard updater checks the signed `appcast.xml` from the default branch and verifies the EdDSA signature before extracting a download. The existing ZIP delivery remains available. Automatic checks are opt-in and automatic installation is disabled. Normal test/debug builds do not load Sparkle.

## Maintainer release procedure

1. Keep the existing app bundle identifier and increase the numeric `CFBundleVersion` and three-part `CFBundleShortVersionString` in `Info.plist`. Keep the EdDSA signing key in Keychain under `tillstriegel.screen2gif`; never put the private key in source, a release, a log, or a GitHub secret. Confirm the public key matches the plist (`generate_keys --account tillstriegel.screen2gif -p`). Do not rotate or regenerate a lost key for existing installs. Securely back it up separately.
2. Build with `./scripts/build.sh` on Apple silicon. The default is ad hoc signing, not notarization; use a valid Developer ID signing identity (`SIGN_IDENTITY`) and Apple's notarization process for public notarized distribution, and verify actual Gatekeeper and update behavior. Use `SPARKLE_ARCHIVE` only to reuse an official archive; its pinned SHA-256 is still verified.
3. Run the packaged executable with `--check-updater` to verify its configuration and menu without accessing production data. `./scripts/test-updater.sh /absolute/path/to/screen2gif.app` also verifies synthetic signed feed/archive and rejection after tampering; GitHub CI runs this without production keys. Test a real upgrade between disposable builds via a staging feed, leaving the installed app and its data alone.
4. Run `./scripts/prepare-update.sh /absolute/path/to/screen2gif.app /absolute/new/output-directory`. It checks bundle ID, the configured key, architecture, monotonic build, code signing, final signed appcast and archive signature. Keep the generated appcast bytes unchanged. The script does not publish.
5. For an approved release, create the immutable `v<version>` GitHub Release, upload the exact ZIP and checksum, confirm they are downloadable using the URL in the generated appcast, and **only then** commit the signed appcast to `main`. Never edit it manually after signing. The first update-enabled release needs to be downloaded manually by existing users.

No feed substitutions or unsigned update fallback are supported. Signing and release generation are deliberately separate from compilation and CI.
