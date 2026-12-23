# Release checklist

## Local checks

Run `python3 scripts/release-guard.py` and `./scripts/package.sh --local` on an Apple Silicon Mac with Xcode, Python 3 and the macOS 26 SDK. The script copies only the files in `scripts/public-files.txt`, tests and builds a separate copy, and produces a read-only DMG, SHA-256 checksum and clean source folder under `dist/`. The DMG is ad-hoc signed for local testing only. Never distribute it or the development app in `build/`.

Review every change to the file list. Keep private references, planning notes, recordings, local configuration, signing files, credentials and build outputs outside Git. The pattern checks are a safety net. Manually review source, binary resources, author identity and release notes before sharing.

## Git privacy

For a new public repository, start from the reviewed source snapshot with fresh history. Use a GitHub no-reply address for author, committer and tagger. Inspect staged content with `git diff --cached` and run `python3 scripts/release-guard.py --staged`. The pre-push check accepts branches and tags and inspects reachable history. Never mirror internal refs. Enable GitHub secret scanning and push protection when creating the repository. Decide on source visibility and licensing before making code public. A public download can also be hosted on a separate releases-only repository.

## Community release

Run `./scripts/package.sh --community` from the reviewed commit. The app uses an ad-hoc signature. It has no verified developer identity or Apple notarization. The script does not publish anything.

- Check that the snapshot matches the tag. Review each image for personal data before adding its SHA-256 digest to the guard. Keep earlier approved digests available when replacing an image so the history check still works.
- Run `shasum -a 256 -c SHA256SUMS` in the new COMMUNITY folder. Attach only the DMG and SHA256SUMS to the matching GitHub release. Include the [first launch instructions](../README.md#install-on-your-mac) and the limits of your testing.
- Download the public file while signed out. Verify the checksum again. Test launch, permissions, recording and export on a second Mac.

## Optional Developer ID release

1. Confirm the permanent product identifier and the public name on the signing certificate. This build reserves `com.autoframestudio.mac` locally. Changing from the development identifier gives the app separate permissions and preferences.
2. Use a Developer ID Application signing identity in the login keychain. After approval for Apple's timestamp service, set `AFS_DEVELOPER_ID` to its full public identity name and run `./scripts/package.sh --candidate`. The script requires the specified identity, enables hardened runtime and signs the app and DMG. Keep credentials in Keychain.
3. With separate approval for Apple submission, use `xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait`. Continue only on Accepted. Staple the ticket with `xcrun stapler staple "$DMG"`, then run `xcrun stapler validate "$DMG"`, `codesign --verify --strict "$DMG"` and `spctl --assess --type open --context context:primary-signature --verbose "$DMG"`.
4. Rename the accepted image to `Auto-Frame-Studio-VERSION-arm64.dmg` with the actual version and regenerate SHA-256 after stapling. Download and test it on a clean supported Mac. Verify installation, first launch, permissions, recording, playback, export and reopening a take. Keep the release private until checks pass.
5. After publishing approval, attach only the final DMG and fresh checksum to a versioned GitHub Release. Include macOS 15+, Apple Silicon, installation steps, transcription requirements and known limitations. Check the download while signed out.
