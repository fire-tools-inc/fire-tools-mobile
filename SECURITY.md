# Security Policy

Fire Tools for Android and iOS follows the security policy of the Fire Tools project:
[fire-tools-inc/app SECURITY.md](https://github.com/fire-tools-inc/app/blob/main/SECURITY.md).

## Reporting a vulnerability

Do not open a public issue for a vulnerability. Report it privately, either through the contact in the
policy linked above or with GitHub's
[private vulnerability reporting](https://github.com/fire-tools-inc/fire-tools-mobile/security/advisories/new)
for this repository, if it is enabled.

Useful details: the app version (Settings > Version), the Android or iOS version, how the device was paired
(Tailscale or Wi-Fi), and steps to reproduce. Never include your pairing code, device token or financial data.

## Scope

This repository covers the Android and iOS app: pairing, the token and the copy of the data stored on the phone, and
the traffic between the phone and the desktop, and the updates of the Android app from the releases of this repository. The desktop's device API lives in
[fire-tools-inc/app](https://github.com/fire-tools-inc/app). How the app stores and sends data is described
in [docs/architecture.md](docs/architecture.md#storage-and-security).
