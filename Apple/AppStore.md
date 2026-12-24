# Codemon 1.5 for iPhone

## Product page

Use the existing App Store Connect record for `com.lingfei-li.Codemon.Phone`. Keep the app name and primary language already registered if they differ from the proposals below.

| Field | Proposed value |
| --- | --- |
| Name | Codemon |
| Subtitle | Monitor Mac coding sessions |
| Primary category | Developer Tools |
| Support URL | https://codemon.io/support/ |
| Privacy policy URL | https://codemon.io/privacy/ |
| Marketing URL | https://codemon.io/ |
| Keywords | `coding,agents,mac,developer,sessions,usage,limits,alerts,activity,icloud,widget` |

### Description

Keep an eye on your Mac’s coding agents from your iPhone. Codemon shows which sessions are running, which have unread replies, and how your Mac is doing.

- See activity from Codex, Claude Code, and Antigravity on your Macs.
- Check usage limits, reset times, and context window warnings when available.
- Mark replies as read from your iPhone.
- Follow session activity with widgets and Live Activities.
- Use the Gaming theme in light or dark mode, based on your iPhone’s appearance.

Codemon for iPhone is a companion to the free Codemon Mac app. To see your dashboard, run Codemon for Mac and enable iCloud sync. Both devices need the same Apple Account with iCloud enabled. Sync uses your private iCloud database and requires no Codemon account.

### What’s New

Use if the existing App Store Connect record has a previously released public version.

The Gaming theme now follows your iPhone’s Light or Dark setting. See agent limits and context warnings synced from Codemon for Mac. The dashboard now counts each unread thread once, and iPhone alerts wait until the reporting Mac has been idle for five minutes.

## App Review notes

> Codemon for iPhone is a companion to Codemon for macOS 14 or later. Download the Mac app from https://github.com/Lingfei-Li/Codemon/releases/latest. Run it on a Mac signed into the same Apple Account as the iPhone and enable iCloud sync in Codemon’s Mac settings. Open Codemon on iPhone and pull to refresh after the Mac publishes a snapshot.
>
> Codemon has no separate login. The iPhone dashboard uses Apple’s private CloudKit database. A Mac with monitored coding sessions makes session status, usage limits, and unread actions available for review. Background alerts depend on iOS delivering the update and the reporting Mac being idle for at least five minutes.

Before submitting, confirm how App Review can exercise the synced experience. Provide a review video showing setup, a populated dashboard, and mark-read round trip. If a Mac setup is impractical for the reviewer, coordinate a usable review mode or other review arrangement. Simulator fixture mode is unavailable in the App Store build. Enter the responsible person's name, email address, and phone number in App Review Information. [App Review preparation](https://developer.apple.com/app-store/review/)

## Before submission

- **Product page assets.** Capture screenshots of the actual iPhone app using synthetic or approved data. Lead with a populated dashboard and include Dark Mode, limits or activity, and a Live Activity if available. Upload at least one image in the required iPhone size set. Check App Store Connect’s size labels and accepted dimensions at upload. [Apple screenshot specifications](https://developer.apple.com/help/app-store-connect/reference/app-information/screenshot-specifications)
- **Public URLs.** Publish the two website pages and verify the URLs return successfully over HTTPS. Confirm the Privacy Policy and Support links work from iPhone Settings in the release build. Monitor the support destination before submitting. [Privacy policy requirements](https://developer.apple.com/app-store/review/guidelines/#privacy)
- **Privacy and compliance.** Verify the archive’s privacy manifest and confirm App Privacy responses with the account owner. The reviewed iPhone code sends dashboard data and read acknowledgements to the user’s private CloudKit database and includes no developer-operated analytics or tracking SDK. Verify any data access or processing by the developer or partners against Apple’s definition before selecting a privacy label. Confirm age rating, content rights, regional availability, and export-compliance answers in App Store Connect. The iPhone Info.plist currently sets `ITSAppUsesNonExemptEncryption` to `false`; verify it matches the exported build and applicable requirements. [Privacy definitions](https://developer.apple.com/app-store/app-privacy-details/) · [Export compliance](https://developer.apple.com/help/app-store-connect/manage-app-information/overview-of-export-compliance/)
- **Production CloudKit.** Verify the production schema for `iCloud.com.lingfei-li.Codemon` in CloudKit Console, including record type `CodemonDashboard` and binary `payload`. A development-schema save does not establish production readiness. Using the signed Mac candidate and the production-signed iPhone build on an internal test track, verify first sync, switching Macs, mark-read round trip, background alerts, widgets, and Live Activities. [CloudKit production deployment](https://developer.apple.com/documentation/cloudkit/deploying-an-icloud-container-s-schema)
- **App Store Connect.** Confirm the app record, app version, and available build number. Upload the App Store distribution build and wait for processing. Choose the processed build, complete the version information and review contact, then submit when the Mac companion build and reviewer instructions are available. Use the release option agreed with the account owner.
