# macOS installer

The installer is a drag-to-Applications disk image for macOS 14 and later. It packages an existing app without changing its signature.

For a local, ad-hoc signed build (without CloudKit):

```sh
./build.sh
./installer/create-dmg.sh
open .build/Codemon.dmg
```

Drag Codemon to Applications, eject the disk image, and open Codemon from Applications. Codemon runs in the menu bar. The local build is intended for testing, not distribution; it is not notarized.

For distribution, first build and export the `CodemonMac` scheme with a Developer ID Application identity and a distribution provisioning profile supporting its CloudKit and push entitlements. Package the exported app:

```sh
./installer/create-dmg.sh /path/to/export/Codemon.app /path/to/Codemon.dmg
codesign --verify --deep --strict --verbose=2 /path/to/export/Codemon.app
xcrun notarytool submit /path/to/Codemon.dmg --keychain-profile YOUR_PROFILE --wait
xcrun stapler staple /path/to/Codemon.dmg
xcrun stapler validate /path/to/Codemon.dmg
```

Set up the notarytool keychain profile separately with Apple credentials. Verify the exported app's signing identity, provisioning profile, entitlements, version and target architecture before release, and test the stapled image on another Mac. The script requires Finder automation permission for the terminal running it to save the window layout. It refuses to overwrite an existing output file.

## Automatic updates

The Xcode Mac target integrates Sparkle. Before distributing an updater-enabled build:

1. The public key is configured in `project.yml`; its private key is in the release Mac's login Keychain under Sparkle account `codemon`. Securely back up the private key and use this same key for future releases. Never commit the private key.
2. Archive and export a Developer ID signed app, with a monotonically increasing `CFBundleVersion`, then notarize it. Confirm the exported app's Info.plist contains the correct `SUPublicEDKey` and `SUFeedURL`; without a valid key the updater is disabled.
3. Create a ZIP of the notarized app with `ditto -c -k --keepParent Codemon.app Codemon.zip`. Use Sparkle's `generate_appcast --account codemon` on a directory containing the release ZIPs; it signs the archives with the private key in Keychain and creates `appcast.xml`. Review its URLs and signatures.
4. Publish the archives and appcast as assets on the latest GitHub release at `Lingfei-Li/Codemon`, and verify the feed and archive URLs over HTTPS. Install an older, signed updater-enabled build in Applications and test an upgrade, including automatic checks and installation.

The feed URL is `https://github.com/Lingfei-Li/Codemon/releases/latest/download/appcast.xml`; configure `generate_appcast` download URLs to point to the corresponding permanent release assets. Keep older appcast entries and assets available for older macOS versions. Existing installations without Sparkle need one manual installation before they can auto-update. The standalone `build.sh` build does not include Sparkle and is for local testing only.
