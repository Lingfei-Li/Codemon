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
