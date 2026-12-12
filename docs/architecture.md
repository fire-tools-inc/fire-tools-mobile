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
    ui/                     screens
  l10n/                     translations (ARB); Dart code is generated
```

State management is Riverpod (`Notifier`). HTTP is `dio`. The token lives in `flutter_secure_storage`
(Android Keystore). The copy of the data is one JSON file in app-private storage.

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
| `PATCH /api/v1/state/{domain}` | Merge a changeset (add or delete an expense). |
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
2. Send queued edits in order as `PATCH`. An edit the desktop refuses (400, 409, 413) is dropped and
   reported. A network or server failure keeps the queue and ends the run.
3. Read every domain whose revision differs from the saved one and save the copy.

Edits are applied to the local copy at once and stored in a persisted queue, so they survive a restart.
Entity ids are generated on the device (`mob-` plus 16 hex digits), which makes a resent edit harmless: an
upsert with the same id writes the same row.

Sync runs while the app is in the foreground, every five seconds, and on demand. There is no background
sync.

### A different database

The copy and the desktop are never merged. `SyncEngine.resolveConflict`:

- **Desktop first**: forget the copy and the queue, read everything again.
- **This device first**: `POST /device/backups` must answer `201`. Then each domain the device has a copy of
  is sent with `PUT` as a full changeset (`initialize: true`). If the backup fails, nothing is sent.

### Failure states

| State | Cause | What happens |
| --- | --- | --- |
| offline | No route, timeout | Saved copy shown, queue kept, next poll retries. |
| revoked | `401 unauthorized` | Sync stops. The user pairs again (keeping the copy) or erases. |
| conflict | Database id changed | Sync stops until the user picks a copy. |
| failed | Anything else | Reported in the banner, next poll retries. |

## Storage and security

- **Token**: Android Keystore through `flutter_secure_storage`. Never logged, never written to the JSON file.
- **Copy of the data**: `fire-tools-state.json` in the app's private files directory, written through a
  temporary file and a rename. It is not encrypted by the app; it relies on Android's app sandbox and device
  encryption. Android backups and device-to-device transfer are disabled for the app
  (`allowBackup="false"` and data extraction rules), so the copy and the token do not leave the phone.
- **Transport**: HTTPS with system certificate authorities only. Plain HTTP is allowed by the network
  security config because Wi-Fi pairing needs it, and `DesktopAddress.parse` restricts it in code to
  literal private addresses (loopback, RFC 1918, link-local, CGNAT `100.64.0.0/10`, IPv6 ULA and
  link-local): the same ranges the desktop accepts connections from. Redirects are not followed.
  `DesktopAddress.connection` tells the three cases apart for the user: HTTPS, plain HTTP to a tailnet
  address (`100.64.0.0/10` or `fd7a:115c:a1e0::/48`, encrypted by Tailscale's tunnel when both devices are on
  the tailnet), and plain HTTP on the local network (not encrypted, with a warning before pairing).
- **Permissions**: `INTERNET`, and `CAMERA` for the QR scan only (optional).
- **Logs**: section, event and error code. No tokens, pairing codes, amounts or descriptions.

## Read models

`lib/src/model/views.dart` computes what the screens show from the synced documents, following the desktop:

- Net worth: holdings (shares times price), vehicles at their depreciated value, real estate at value minus
  the mortgage balance (never below zero), cash, pensions when the user includes them, minus debts and
  unpaid taxes.
- Cashflow: totals by month. Amounts in another currency are converted with the fallback rates saved in the
  desktop settings. Entries without a rate are left out of the totals and counted.
- Allocation: holdings whose target mode is not `OFF`, grouped by asset class.

## Limits of this version

- Android only. The code is Flutter, so iOS is possible, but nothing is set up or tested for it.
- Only expenses can be added or deleted. Everything else is read-only.
- The FIRE calculator is synced but not shown: its result depends on formulas that live in the desktop app,
  and a second implementation that drifts would show wrong numbers.
- No charts.
- Amounts are not converted with live rates.
- Category names of built-in categories are in English, as stored by the desktop.
- Release builds are signed with the debug key. A release key and a store listing are maintainer decisions.
- Not yet run on a physical device as part of the project's checks. Tests cover the logic, the screens with
  an in-memory desktop, and the client against the real desktop server.
