# Architecture

## Overview

```
lib/
  main.dart                 production wiring
  src/
    app.dart                MaterialApp, which screen to show
    log.dart                logging (never tokens, codes or amounts)
    pairing/                desktop address rules, pairing, token storage
    api/                    HTTP client for the desktop's device API
    sync/                   domains, changesets, local copy, sync engine
    model/                  read models computed from the synced documents
    state/                  app controller (Riverpod)
    update/                 the app's own updates, as reported by the Kotlin side
    ui/                     screens
android/app/src/main/kotlin/.../update/   finds, checks and installs updates (Android only)
  l10n/                     translations (ARB); Dart code is generated
```

State management is Riverpod (`Notifier`). HTTP is `dio`. The token lives in `flutter_secure_storage`
(Android Keystore, iOS Keychain). The copy of the data is one JSON file in app-private storage.

## The desktop API

The desktop serves a device API on its private-network listener, described by the OpenAPI document in
[fire-tools-inc/app](https://github.com/fire-tools-inc/app/blob/main/docs/api/openapi.yaml). The app uses:

| Call | Purpose |
| --- | --- |
| `POST /api/v1/device-pairings/claim` | Trade a one-time code for a device token and the desktop's addresses. |
| `POST /api/v1/device-proofs` | Ask an address to prove it is the paired desktop. No token. |
| `GET /api/v1/device` | The desktop's current addresses. |
| `GET /api/v1/sync/status` | Database id and one revision per domain. |
| `GET /api/v1/state/{domain}` | The whole document of a domain. |
| `PATCH /api/v1/state/{domain}` | Merge a changeset (add or delete an expense). The answer carries the revision after the write and the one just before it. |
| `PUT /api/v1/state/{domain}` | Replace a domain ("this device first"). |
| `POST /api/v1/device/backups` | Ask the desktop to back up its database. |
| `DELETE /api/v1/device` | Remove this device's pairing. |

### Following the desktop between networks

A desktop set to **Connection: Both** has a Tailscale address and addresses on the local network. The
pairing keeps all of them (`Pairing.addresses`) next to the one in use (`Pairing.desktop`).
`DesktopRoute` in `lib/src/api/desktop_route.dart` picks the address:

1. No address is used before it proved, in this run of the app, that the paired desktop is behind it. The
   app sends its device id and a random nonce to `POST /device-proofs`, without the token, and compares the
   answer with `HMAC-SHA256(key: SHA-256(token), "fire-tools-desktop-proof-v1\n<deviceId>\n<nonce>")`. Only
   the desktop, which stores the SHA-256 of the token, can compute it. This matters because private
   addresses are reused: `192.168.1.20` is another computer on another network, and `100.64.0.0/10` is also
   what mobile carriers use when Tailscale is off.
2. Every known address is asked at the same time and the first one that proves itself is used.
3. When a request cannot connect, the address is dropped, the addresses are asked again and the request is
   sent once more on the new one. A request that was sent and got no answer is not repeated.
4. After a new address is chosen, and every ten minutes, `GET /device` refreshes the list.
5. `404 device_unknown` from a desktop means it removed this device: the app shows the same screen as for a
   refused token.
6. When a request is refused with `401 unauthorized`, the address has to prove itself again before the app
   believes it. Another app can take over an address, for example a port that Tailscale Serve still forwards
   to, and its refusal says nothing about the pairing: the app is then offline.

A desktop from before identity proofs answers `401` to the question. The app then keeps using the address
the user paired with, and only that one, until the desktop has proved itself once; after that an address
that cannot prove it is never used.

The proof tells the right desktop from another host. It does not make plain HTTP on Wi-Fi private: someone
on the same network can still read the traffic. Only HTTPS and tailnet addresses are encrypted.

The client is written by hand in `lib/src/api/desktop_api.dart`. Generating it from the OpenAPI document is
a possible next step once the device API is released.

## Sync model

The desktop is the source of truth. A domain is one of `settings`, `calculator`, `assetAllocation`,
`expenseTracker`, `netWorth`.

One sync run (`SyncEngine.sync`):

1. Read the status. If the database id differs from the one the copy came from and the device holds data or
   queued edits, stop and ask the user (see below). If the device holds nothing, adopt the new id.
2. Send queued edits in order as `PATCH`, but only for a domain the desktop did not change since this device
   last read or wrote it (see below). An edit the desktop refuses (400, 409, 413) is dropped and reported. A
   network or server failure keeps the queue and ends the run.
3. Read every domain whose revision differs from the saved one and save the copy. A domain whose edits are
   held is not read, so the edits stay on screen.

Edits are applied to the local copy at once and stored in a persisted queue, so they survive a restart.
Entity ids are generated on the device (`mob-` plus 16 hex digits), which makes a resent edit harmless: an
upsert with the same id writes the same row.

Sync runs while the app is in the foreground, every five seconds, and on demand. There is no background
sync: edits made offline go up the next time the app is open and the desktop answers.

### Edits made offline

Queued edits are sent by themselves only when nothing changed on the desktop while they waited. The check
is per domain, on revisions:

- `DomainCache.baseRevision` is the last desktop revision this device read (`GET /state`) or wrote (the
  `revision` in the answer to its own `PATCH`). Queued edits build on it.
- Before each `PATCH` the engine compares it with the revision in `GET /sync/status`. Equal: the edit is
  sent. Different: every queued edit of that domain is held, and the run ends in the `held` phase after the
  other domains were read.
- The desktop has no conditional write, so a write can still land between the status and the `PATCH`. The
  answer's `previousRevision` shows it: when it is not the base, the edits still queued for that domain are
  held instead of following.

`SyncEngine.resolveHeld` settles it:

- **Send**: the base becomes the revision the desktop holds now and the queue is sent as `PATCH`. A
  changeset is a merge by id, so the desktop keeps its own changes. If the desktop changes again before the
  queue is through, the app asks again.
- **Discard**: the held edits are dropped and the domain is read again.

New edits can be made while the question is open; they join the held queue. A base revision that is not
known (nothing was read yet) holds nothing back.

An edit whose answer was lost on the way (sent, applied, no reply) looks like a change on the desktop at the
next run and is held. Both choices are safe: sending writes the same row again, discarding reads it back.

### A different database

The copy and the desktop are never merged. `SyncEngine.resolveConflict`:

- **Desktop first**: forget the copy and the queue, read everything again.
- **This device first**: `POST /device/backups` must answer `201`. Then each domain the device has a copy of
  is sent with `PUT` as a full changeset (`initialize: true`). If the backup fails, nothing is sent.

### Failure states

| State | Cause | What happens |
| --- | --- | --- |
| offline | No route, timeout | Saved copy shown, edits allowed and queued, next poll retries. |
| held | The desktop changed a domain that has queued edits | Those edits wait for the user; everything else keeps syncing. |
| revoked | `401 unauthorized`, checked again | The pairing is kept and the next poll retries, so a mistaken refusal ends by itself. The user can also try again, pair again (keeping the copy) or erase. |
| conflict | Database id changed | Sync stops until the user picks a copy. |
| failed | Anything else | Reported in the banner, next poll retries. |

The phase is how the last run ended and stays while the next one is in progress (`SyncState.busy`), so the
banner does not flicker on every retry.

## Storage and security

- **Token**: Android Keystore or iOS Keychain through `flutter_secure_storage`. Never logged, never written to
  the JSON file. On iOS the item stays on the device (`first_unlock_this_device`: not in backups, not in iCloud
  Keychain). iOS keeps Keychain items when an app is deleted, so `SecurePairingStore` also writes a marker file
  that is deleted with the app: a token without it is from an earlier installation and is erased.
- **Copy of the data**: `fire-tools-state.json` in the app's private files directory, written through a
  temporary file and a rename. It is not encrypted by the app; it relies on the system's app sandbox and device
  encryption. Android backups and device-to-device transfer are disabled for the app
  (`allowBackup="false"` and data extraction rules), so the copy and the token do not leave the phone. On
  iOS, `AppDelegate` excludes the Application Support folder, which holds the copy, from iCloud and computer
  backups.
- **Transport**: HTTPS with system certificate authorities only. Plain HTTP is allowed by the network
  security config because Wi-Fi pairing needs it, and `DesktopAddress.parse` restricts it in code to
  literal private addresses (loopback, RFC 1918, link-local, CGNAT `100.64.0.0/10`, IPv6 ULA and
  link-local): the same ranges the desktop accepts connections from. Redirects are not followed.
  `DesktopAddress.connection` tells the three cases apart for the user: HTTPS, plain HTTP to a tailnet
  address (`100.64.0.0/10` or `fd7a:115c:a1e0::/48`, encrypted by Tailscale's tunnel when both devices are on
  the tailnet), and plain HTTP on the local network (not encrypted, with a warning before pairing).
  On iOS, App Transport Security does not cover Dart's sockets, so there is no exception to declare and
  `DesktopAddress.parse` is the only guard.
- **Other connections**: only the update check on Android, described under [Updates of the app](#updates-of-the-app).
- **Permissions**: on Android `INTERNET`, and `CAMERA` for the QR scan only (optional). For updates,
  `ACCESS_NETWORK_STATE` (is this network metered), `POST_NOTIFICATIONS` (asked once, after pairing) and
  `REQUEST_INSTALL_PACKAGES`; WorkManager adds `WAKE_LOCK`, `RECEIVE_BOOT_COMPLETED` and `FOREGROUND_SERVICE`. On iOS the camera, for
  the same scan, and Local Network, which iOS asks for at the first connection over Wi-Fi. iOS fails that
  connection while it asks, so the pairing screen says to allow it and try again.
- **Logs**: section, event and error code. No tokens, pairing codes, amounts or descriptions.

## Open on Mac

When the desktop does not answer, the app looks for the [Open on Mac](https://github.com/synctune-io/open-on-mac)
helper on port 8445 of the computer's Tailscale name. The name is the first `https://...ts.net` address the desktop
reported. When the desktop reported only a Tailscale IP, the phone asks its DNS for the name of that IP, which works
with MagicDNS, and accepts the answer only if it ends in `.ts.net`. Without a name there is no button. The helper
never gets the device token.

## Updates of the app

Android only, in Kotlin behind the method channel `dev.mbconsulting.firetools/updates`, because the background check
runs without the Flutter engine.

1. `AppUpdates.start` checks once per start of the app. `UpdateWorker` (WorkManager) checks every 12 hours on an
   unmetered network when the battery is not low. Both only with **Automatic updates** on.
2. `ReleaseFeed` reads `releases/latest` of this repository without a login, over HTTPS only. File names and
   addresses are built from the parsed version, never taken from the answer.
3. A higher version is downloaded to the app's cache on an unmetered network, or on any network when the user asked.
   The size must match, and the SHA-256 must match `SHA256SUMS` and GitHub's digest of the asset, whichever exist.
4. The APK must have this app's package name, a higher version code and the signing certificate of the installed app,
   or a key that proves it replaces it. Android checks the signature again at install. A file that fails is deleted.
5. The update is offered in a banner and, when the app is not on screen, once per version in a notification on the
   "App updates" channel. `PackageInstaller` installs it after Android's own question.

An update that is ready stays ready when a later check fails. Debug builds and builds signed with another key than
`scripts/release-certificate.sha256` never check. There are no other notifications: nothing else runs in the
background.

## Read models

`lib/src/model/views.dart` computes what the screens show from the synced documents, following the desktop:

- Net worth: holdings (shares times price), vehicles at their depreciated value, real estate at value minus
  the mortgage balance (never below zero), cash, pensions when the user includes them, minus debts and
  unpaid taxes.
- Cashflow: totals by month. Amounts in another currency are converted with the fallback rates saved in the
  desktop settings. Entries without a rate are left out of the totals and counted.
- Allocation: holdings whose target mode is not `OFF`, grouped by asset class.

## Limits of this version

- iOS is an alpha: no signed or notarized build and no store release. It was checked in the simulator, which does
  not enforce the Local Network permission and has no camera, so both still need a real device.
- Only expenses can be added or deleted. Everything else is read-only.
- The FIRE calculator is synced but not shown: its result depends on formulas that live in the desktop app,
  and a second implementation that drifts would show wrong numbers.
- No charts.
- Amounts are not converted with live rates.
- Category names of built-in categories are in English, as stored by the desktop.
- No store listing.
- Not yet run on a physical device as part of the project's checks. Tests cover the logic, the screens with
  an in-memory desktop, and the client against the real desktop server.
