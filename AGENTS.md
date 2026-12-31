# AGENTS.md

Guidance for coding agents working in this repository.

## What this is

Flutter app (Android, and iOS as an alpha) that pairs with the Fire Tools desktop app and syncs through its device
API. Read [docs/architecture.md](docs/architecture.md) before changing sync, storage or networking.

## Commands

```bash
flutter pub get        # also generates lib/l10n/app_localizations*.dart (not committed)
dart format --output=none --set-exit-if-changed .
flutter analyze
flutter test
flutter build apk --debug   # needs JDK 17; Gradle 9.5 fails on JDK 27
android/gradlew -p android :app:testDebugUnitTest   # after a build, which creates gradlew
scripts/release-version.test.sh
scripts/build-unsigned-ipa.sh   # macOS with Xcode selected in xcode-select
```

All of these must pass before a change is done. See [docs/development.md](docs/development.md) for the
contract test against the real desktop server and for regenerating screenshots.

## Things that are easy to get wrong

- Import Material widgets from `package:material_ui/material_ui.dart`. `package:flutter/material.dart` is
  not used in this project.
- Do not edit `lib/l10n/app_localizations*.dart`; edit the ARB files (all five languages) and regenerate.
- Financial calculations mirror the desktop app. Do not invent or "simplify" a formula: port it from
  `fire-tools-inc/app` and test it with the same cases.
- `test/support/fake_desktop.dart` documents must stay valid for the real server. If you change them, run
  the contract test.
- The device token goes only into `SecurePairingStore`. Never log it, never put it in the JSON copy.
- iOS keeps Keychain items when the app is deleted. `SecurePairingStore` erases a token whose installation is
  gone; keep `installDirectory` set on iOS.
- Everything saved goes in Application Support: `AppDelegate` keeps that folder out of iOS backups.
- The iOS permission reasons are in `ios/Runner/*.lproj/InfoPlist.strings`, in all five languages.
- `DesktopAddress.parse` is the single place that decides which addresses are allowed. Plain HTTP must stay
  limited to literal private addresses.
- "This device first" must call the desktop backup and get `201` before any `PUT`.
- Queued edits are sent without asking only while the desktop's revision of the domain equals
  `DomainCache.baseRevision`. Do not send past that check or reset the base without the user's choice
  (`SyncEngine.resolveHeld`).

- The app's own updates are in Kotlin (`android/app/src/main/kotlin/.../update`): `ReleaseFeed` and `Updater` have
  no Android calls beyond logging and are unit tested, `AppUpdates` talks to Android. Never weaken a check there
  (size, SHA-256, package, version code, signer).
- `versionCodeOf` in `ReleaseFeed.kt` and `scripts/release-version.sh` must agree. Do not rename
  `.github/workflows/release.yml`: its run numbers are the versions, and a new file starts again at 1.

## Rules

- Mock data only in tests and screenshots. No real people, accounts, hostnames or tailnet names.
- No user-facing text outside the ARB files, the iOS `InfoPlist.strings` and Android's `res/values*/strings.xml`
  (update notifications, which can show while the app is closed). All of them in all five languages.
- Keep `README.md` and `docs/` in step with behavior.
- Do not add analytics, crash reporting or any third-party network call. The single exception is the Android
  update check, which reads the GitHub releases of this repository and nothing else, sends nothing about the user,
  and is turned off with **Settings > Automatic updates**. Do not add a second one.
