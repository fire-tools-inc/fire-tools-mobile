# Development

## Toolchain

| Tool | Version | Notes |
| --- | --- | --- |
| Flutter | 3.50 (stable) | Material widgets come from the `material_ui` package, not `package:flutter/material.dart`. |
| JDK | 17 | What CI uses. Gradle 9.5 does not run on JDK 27 ("Unsupported class file major version 71"). |
| Android SDK | platform 36, build-tools, NDK | Installed by Gradle on the first build once the licenses are accepted. |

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

CI runs exactly these on every pull request.

## Tests

| Folder | What it covers |
| --- | --- |
| `test/pairing` | Address and pairing link rules, saved pairing. |
| `test/api` | Requests and error mapping of the HTTP client, with a fake transport. |
| `test/sync` | Changesets, the local copy, the sync engine against an in-memory desktop. |
| `test/model` | Net worth, cashflow, allocation, depreciation, categories. |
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

`android/app/build.gradle.kts` signs release builds with the debug key so `flutter build apk --release`
works out of the box. Before any public distribution, the project needs its own release key (kept outside
the repository) and a signing config that reads it from the environment. That has not been set up.

## Conventions

- `dart format` with a page width of 120, `flutter analyze` with strict casts and strict raw types.
- Log through `lib/src/log.dart`. Never log tokens, pairing codes, amounts or descriptions.
- New behavior comes with a test. Financial calculations follow the desktop's; cite the desktop function you
  mirror in the test name or a comment when the logic is not obvious.
