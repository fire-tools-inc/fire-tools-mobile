# Fire Tools for Android and iOS

[![CI](https://github.com/fire-tools-inc/fire-tools-mobile/actions/workflows/ci.yml/badge.svg)](https://github.com/fire-tools-inc/fire-tools-mobile/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

<p>
  <img src="docs/screenshots/pair.png" alt="Pairing screen with QR scan, desktop address and pairing code" width="230" />
  <img src="docs/screenshots/overview.png" alt="Overview with net worth, monthly spending and portfolio" width="230" />
  <img src="docs/screenshots/cashflow.png" alt="Cashflow for a month with expenses and income" width="230" />
</p>

The phone companion of [Fire Tools](https://github.com/fire-tools-inc/app), the local-first FIRE and
personal finance app. It pairs with the desktop app over your Wi-Fi or your Tailscale network, keeps a copy
of your data on the phone, and syncs through the desktop. There is no cloud account and no server of ours:
the desktop database stays the source of truth.

> **Status: early (0.1).** The app is built and tested against the desktop's device API. APKs are on
> [GitHub Releases](https://github.com/fire-tools-inc/fire-tools-mobile/releases); there is no store release
> yet and it has not been tried on a wide range of phones. It needs a desktop build with
> **Settings > Mobile devices**, which is added by [fire-tools-inc/app#388](https://github.com/fire-tools-inc/app/pull/388).

> **iOS is an alpha, work in progress.** It is not on the App Store or TestFlight, and it is neither signed nor
> notarized. You build it yourself with Xcode, or sign the `.ipa` of a release that has one with your own Apple ID.
> It has run in the simulator, not yet on a real iPhone or iPad.

## Contents

- [Quick start](#quick-start)
- [Why](#why)
- [How it works](#how-it-works)
- [Features](#features)
- [Updates](#updates)
- [Connection options](#connection-options)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [Security](#security)
- [License](#license)

## Quick start

To just use the app, download the APK from the
[latest release](https://github.com/fire-tools-inc/fire-tools-mobile/releases/latest) and open it on your
phone (Android 7.0 or newer). From then on the app [updates itself](#updates); version 0.1.0 cannot yet, so install a
newer APK over it once. To build it yourself, you need Flutter 3.50 or newer, JDK 17 and the Android SDK (see [docs/development.md](docs/development.md)). For an iPhone or iPad, see [iOS (alpha)](#ios-alpha).

```bash
flutter pub get
```

```bash
flutter run
```

Then, on the desktop, open **Settings > Mobile devices**, turn it on and create a pairing code. In the app,
scan the QR code, or type the address and the code. The code works once and expires after ten minutes.

To install a build on a phone without a cable session:

```bash
flutter build apk --release
```

The APK is written to `build/app/outputs/flutter-apk/app-release.apk`. The APKs in
the releases here are signed, and Android only installs an update signed with the same key. Your own builds use
the debug key. To sign them, or a fork, with a key of your own, create it first:

```bash
scripts/create-signing-key.sh
```

The key goes to `~/.signing`, where the build finds it. Uninstall the app from the releases here before you
install your own build. More in [Release builds](docs/development.md#release-builds).

### iOS (alpha)

#### Install an `.ipa`

iOS does not open unsigned apps, so you cannot just download the file and tap it as on Android. If a
[release](https://github.com/fire-tools-inc/fire-tools-mobile/releases) has a file ending in `-unsigned.ipa`, a
sideloading tool such as [Sideloadly](https://sideloadly.io/) or [AltStore](https://altstore.io/) signs it with
your Apple ID and installs it from a Mac or a Windows PC. These tools are not ours, and they ask for your Apple ID.
We have not tried this `.ipa` with them yet.

You need iOS 15 or newer, and from iOS 16 on **Settings > Privacy & Security > Developer Mode** turned on. With a
free Apple ID the app stops opening after 7 days unless the tool signs it again, and you can have three such apps
at a time.

#### Build it yourself

You need a Mac with Flutter 3.50 or newer and Xcode 26 or newer, and an iPhone or iPad with iOS 15 or newer.
CocoaPods is not needed. In a simulator:

```bash
flutter run
```

To install it on your own device, open the project in Xcode:

```bash
open ios/Runner.xcworkspace
```

Pick your team under **Runner > Signing & Capabilities** and change the bundle identifier if Xcode says it is
taken. A free Apple ID works; its builds stop opening after 7 days. Then connect the device and install a release
build, because iOS does not open debug builds from the Home Screen:

```bash
flutter run --release
```

More in [docs/development.md](docs/development.md#ios).

## Why

The desktop app keeps everything in an encrypted database on your computer. That is the point of it, and it
is also why you cannot check a number or log a coffee when you are away from the desk. This app gives the
phone a copy that follows the desktop, without moving your data to somebody else's computer.

## How it works

1. The desktop opens a listener for devices on your private network (port 47821), through Tailscale, or
   both at once (**Connection: Both** in the desktop settings).
2. You pair once with a one-time code. The phone gets its own token, stored in the Android Keystore or the iOS Keychain. You can
   remove a device from the desktop at any time.
3. The phone copies the five data areas (settings, FIRE calculator, asset allocation, cashflow, net worth)
   and asks the desktop for changes every few seconds while the app is open.
4. Without the desktop, the app shows the saved copy and you keep working. Edits wait in a queue and are
   sent when the desktop is reachable again, as long as its data did not change in the meantime. If it did,
   nothing is sent until you choose: send your edits on top of the desktop's changes, or discard them.
5. If the desktop database is a different one than the copy came from, nothing is merged. You choose:
   desktop first (the copy on the phone is replaced) or this device first (the desktop backs up its database,
   then takes the phone's data).

Details: [docs/architecture.md](docs/architecture.md).

## Features

| | |
| --- | --- |
| **Pairing** | QR scan or typed address and code, over Wi-Fi or Tailscale. Full access or view only, decided on the desktop. |
| **Overview** | Net worth of the latest month, spending and income of the current month, portfolio value. |
| **Cashflow** | Expenses and income by month, with your categories and renames from the desktop. Add or delete an expense with full access. |
| **Net worth** | Assets, cash, pensions, debts and unpaid taxes by month, computed as on the desktop. |
| **Allocation** | Portfolio total, split by asset class, holdings. |
| **Offline** | Reads the saved copy. Queues edits, marks them as waiting and sends them in order later. Asks first when the desktop's data changed while they waited. |
| **Privacy** | Follows the desktop's privacy mode and number format. No analytics, no third-party services. On Android the app asks GitHub for its own new versions, which you can turn off. |
| **Languages** | English, Italian, French, German, Spanish. |

Not there yet: editing anything other than expenses, charts, the FIRE calculator view, a signed iOS release. See
[docs/architecture.md](docs/architecture.md#limits-of-this-version).

## Updates

On Android the app looks for a new version in the
[releases of this repository](https://github.com/fire-tools-inc/fire-tools-mobile/releases) when you open it and
about twice a day. It downloads a new version on networks without a data limit, checks that it is complete and
signed with the same key, and offers it in the app and with a notification. Android asks you before it installs.

This is the only connection the app makes to anything but your own computers. It sends no data about you or your
finances; GitHub sees your IP address, as with any download. Turn it off with **Settings > Automatic updates**.
**Check now** then still works when you want it. iOS has none of this.

## Connection options

| Address | Encrypted | When to use |
| --- | --- | --- |
| `https://<device>.<tailnet>.ts.net` (Tailscale Serve) | Yes, HTTPS | Recommended. Works from anywhere your tailnet reaches. |
| `http://<tailnet IP>:47821` (Tailscale, no Serve) | Yes, by Tailscale | Same reach, no Serve setup. The desktop offers it with **Connection: Both**. |
| `http://<private IP>:47821` (Wi-Fi) | No | Only on a network you trust. The app warns before pairing. |

The desktop can offer Wi-Fi and Tailscale at the same time (**Connection: Both**). Pair once, with any of
its addresses: the app learns the others and switches by itself, Wi-Fi at home and Tailscale away. Tailscale
must be connected on the phone for the Tailscale address to work.

Private addresses are reused on other networks, so before the app sends its token to an address it asks the
computer there to prove it is the paired desktop. A computer that cannot is never used.

The app refuses plain HTTP to anything that is not a private or tailnet address, and it trusts only the
system certificate authorities for HTTPS.

## Documentation

- [User guide](docs/user-guide.md): pairing, syncing, access levels, unpairing, troubleshooting.
- [Architecture](docs/architecture.md): sync model, storage, security decisions, limits.
- [Development](docs/development.md): toolchain, tests, contract test against the desktop, screenshots.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Agents working in this repository start from [AGENTS.md](AGENTS.md).

## Security

Please report vulnerabilities privately, as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
