# Development

## Toolchain

| Tool | Version | Notes |
| --- | --- | --- |
| Flutter | 3.50 (stable) | Material widgets come from the `material_ui` package, not `package:flutter/material.dart`. |
| JDK | 17 | What CI uses. Gradle 9.5 does not run on JDK 27 ("Unsupported class file major version 71"). |
| Android SDK | platform 36, build-tools, NDK | Installed by Gradle on the first build once the licenses are accepted. |
| Xcode | 26 or newer | iOS only, on a Mac. Plugins come through Swift Package Manager; CocoaPods is not used. |

If your default JDK is newer than Gradle supports, point the build at JDK 17:

```bash
export JAVA_HOME=/path/to/jdk-17
```

or persistently with `flutter config --jdk-dir /path/to/jdk-17`.

## Commands

```bash
flutter pub get
```

`pub get` also generates the localization code in `lib/l10n/` (not committed).

```bash
dart format --output=none --set-exit-if-changed .
```

```bash
flutter analyze
```

```bash
flutter test
```

```bash
flutter build apk --debug
```

```bash
scripts/build-unsigned-ipa.sh
```

The last one needs a Mac. The Kotlin code of the updates has its own tests; `gradlew` exists after the first build:

```bash
android/gradlew -p android :app:testDebugUnitTest
```

```bash
scripts/release-version.test.sh
```

CI runs all of these on every pull request that changes more than Markdown, and a release build as well.

## iOS

The project is `ios/Runner.xcworkspace`, bundle identifier `dev.mbconsulting.firetools`, iOS 15 or newer. It is an
alpha: nothing is signed or notarized, and the project has no Apple team set.

Xcode must be the selected developer directory. With only the Command Line Tools selected the build stops with
`Building native assets failed` and `Bad state: No element`, also when `DEVELOPER_DIR` is set, because Flutter
does not pass that variable to build hooks:

```bash
sudo xcode-select -s /Applications/Xcode.app
```

Simulators share the Mac's network, so the app can pair with a desktop at `http://127.0.0.1:<port>`, such as the one
from the [contract test script](#contract-test-against-the-desktop).

The Swift tests in `ios/RunnerTests` check the backup exclusion and the translated permission reasons. They are
not part of CI because they need a booted simulator:

```bash
flutter build ios --config-only --simulator --debug
```

```bash
xcodebuild test -workspace ios/Runner.xcworkspace -scheme Runner -destination 'platform=iOS Simulator,name=iPhone 17'
```

To run on your own device, pick your team in Xcode under **Runner > Signing & Capabilities**, and do not commit it.

## Tests

| Folder | What it covers |
| --- | --- |
| `test/pairing` | Address and pairing link rules, saved pairing. |
| `test/api` | Requests and error mapping of the HTTP client, with a fake transport. |
| `test/sync` | Changesets, the local copy, the sync engine against an in-memory desktop. |
| `test/model` | Net worth, cashflow, allocation, depreciation, categories. |
| `test/update` | What the Dart side reads from the Kotlin side of the updates. |
| `android/app/src/test` | Finding, downloading and checking updates, against an in-memory GitHub. |
| `test/ui` | The whole app with an in-memory desktop: pairing, screens, edits, offline, held edits, conflict, revoked, languages. |
| `test/contract` | The client and the engine against the real desktop server. Skipped unless a desktop is running. |
| `test/screenshots` | Renders the README screenshots. Skipped unless asked for. |

`test/support/fake_desktop.dart` is the in-memory desktop and the mock documents. Tests use mock data only.

### Contract test against the desktop

This is the check that the hand-written client matches the server. It needs a built checkout of
[fire-tools-inc/app](https://github.com/fire-tools-inc/app) (`npm ci && npm run build` in `server/`).

```bash
node scripts/contract-desktop.mjs ../app
```

It starts the real server and device listener on a throwaway database and prints an `origin` and a
`control` address. In another terminal:

```bash
FIRE_TOOLS_CONTRACT_ORIGIN=<origin> FIRE_TOOLS_CONTRACT_CONTROL=<control> flutter test test/contract
```

The listener binds loopback. To check another path, such as this computer's Wi-Fi or tailnet address, start
the script with `FIRE_TOOLS_CONTRACT_HOST=0.0.0.0` and put that address in `FIRE_TOOLS_CONTRACT_ORIGIN`.
`FIRE_TOOLS_CONTRACT_ADDRESSES` (comma separated origins) adds to the addresses the desktop tells devices.

Stop the script with Ctrl+C; it deletes its database. Run this when the client, the changesets or the
desktop's device API change. It is not part of CI yet because it needs the other repository.

### Screenshots

```bash
FIRE_TOOLS_SCREENSHOTS=1 flutter test --update-goldens test/screenshots
```

Writes `docs/screenshots/*.png` from mock data, with the fonts bundled in the Flutter SDK.

## Translations

Strings live in `lib/l10n/app_<language>.arb`; `app_en.arb` is the template. Add a key to all five files,
then run `flutter pub get` or `flutter gen-l10n`. No user-facing text is hard-coded in widgets.

## Release builds

Every push to `main` that changes more than Markdown publishes a signed APK as a GitHub release
(`.github/workflows/release.yml`), after CI passed. Installed apps then offer it as an
[update](architecture.md#updates-of-the-app).

- **Version**: major and minor from `version` in `pubspec.yaml`, and the number of the workflow run as the last
  number. The version code is the run number plus one. `scripts/release-version.sh` refuses a version that is not
  higher than every released one, so start a new run instead of repeating an old one. To go to 0.2, change
  `pubspec.yaml`; the last number keeps counting.
- **Files**: `fire-tools-mobile-vX.Y.Z.apk` and `SHA256SUMS`. The app depends on both names.
- **Certificate**: the APK must be signed with the certificate whose SHA-256 is in
  `scripts/release-certificate.sha256`, or nothing is published.

### Signing key in CI

The workflow needs two repository secrets and stops with a message when one is missing. A maintainer with the key in
`~/.signing/fire-tools-mobile` sets them once. The files are piped, so no value shows on screen:

```bash
base64 < ~/.signing/fire-tools-mobile/release.jks | gh secret set ANDROID_KEYSTORE_BASE64 --repo fire-tools-inc/fire-tools-mobile
```

```bash
gh secret set ANDROID_KEYSTORE_PASSWORD --repo fire-tools-inc/fire-tools-mobile < ~/.signing/fire-tools-mobile/release.password
```

If the first release ran before that, start it again:

```bash
gh workflow run release.yml --repo fire-tools-inc/fire-tools-mobile --ref main
```

The key is on the runner only while the APK is built.

### Signing on your computer

`flutter build apk --release` signs with the release key when it is in `~/.signing/fire-tools-mobile`
(`release.jks` and `release.password`), as on a maintainer's computer. Back up that folder outside this computer.
`SIGNING_DIR` names another folder than `~/.signing`. Without the key, release builds are signed with the debug key.
Android only installs an update signed with the same key, so never publish a debug-signed APK.

To sign a fork or your own builds, create your own key in the same place with
`scripts/create-signing-key.sh`. It never replaces a key that is already there. A fork that publishes releases also
puts its certificate in `scripts/release-certificate.sha256` and its name in `REPOSITORY` in `ReleaseFeed.kt`.

To see the certificate of an APK, with `BUILD_TOOLS` pointing at an Android SDK build-tools folder:

```bash
"$BUILD_TOOLS/apksigner" verify --print-certs fire-tools-mobile-vX.Y.Z.apk
```

### iOS

The `.ipa` is not part of the workflow. On a Mac, from the commit of the release:

```bash
scripts/build-unsigned-ipa.sh
```

It writes `fire-tools-mobile-vX.Y.Z-unsigned.ipa` and its SHA-256 file to `build/ios/ipa`. Attach both to the same
GitHub release. The file has no signature and no provisioning profile: whoever installs it signs it with their own
Apple ID ([how](../README.md#install-an-ipa)). Say in the release notes that iOS is an alpha.

## Conventions

- `dart format` with a page width of 120, `flutter analyze` with strict casts and strict raw types.
- Log through `lib/src/log.dart`. Never log tokens, pairing codes, amounts or descriptions.
- New behavior comes with a test. Financial calculations follow the desktop's; cite the desktop function you
  mirror in the test name or a comment when the logic is not obvious.
