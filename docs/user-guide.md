# User guide

## What you need

- An Android phone or tablet with Android 7.0 or newer, or an iPhone or iPad with iOS 15 or newer. The iOS
  app is an alpha that you [build or sign yourself](../README.md#ios-alpha).
- Fire Tools on your computer, with **Settings > Mobile devices** available.
- The phone and the computer on the same Wi-Fi, or both on the same Tailscale network.

## Pair

1. On the computer: **Settings > Mobile devices**, turn it on and pick a **Connection**: Wi-Fi, Tailscale,
   or **Both** to have Tailscale on top of your Wi-Fi. Pick **View and edit** or **View only**, and create
   a pairing code. The desktop shows a QR code, an address and an 8-character code. With several addresses
   it lets you choose which one the QR code uses.
2. On the phone: tap **Scan QR code** and point the camera at the screen. Or type the address and the code.
3. Give the device a name you will recognize in the desktop's device list.

The code works once and expires after ten minutes. After five wrong attempts the desktop locks the code and
you create a new one.

The camera is used only for this scan. If you refuse the permission, type the address and the code instead.

On iOS, the first connection over Wi-Fi asks to find devices on your local network. Allow it. If pairing
failed while iOS was asking, tap **Pair** again. You can change the answer in iOS **Settings > Privacy &
Security > Local Network**.

### Which address

| Address on the desktop | What it means |
| --- | --- |
| `https://...ts.net` | Tailscale Serve. Encrypted (HTTPS). Works wherever both devices reach your tailnet. |
| `http://100.x.x.x:47821` | The computer's Tailscale address, offered with **Connection: Both** before Tailscale Serve is set up. Tailscale encrypts it. Works wherever both devices reach your tailnet. |
| `http://192.168.x.x:47821` (or another private address) | Wi-Fi. Not encrypted: anyone on that network could read the traffic. Use it at home, not on public Wi-Fi. |

A Tailscale address needs the Tailscale app installed and connected on the phone, signed in to the same
tailnet as the computer. Paired that way, the app works at home and away.

### One pairing, every address

You pair once. The desktop tells the app every address it can be reached at, and the app picks the one that
answers: Wi-Fi at home, Tailscale away, and back, without asking. **Settings** shows the address in use and
the other ones it knows.

Before the app uses an address it checks that the computer behind it is your desktop. On another network
the same Wi-Fi address can belong to someone else's computer; the app does not talk to it.

For this to work away from home the desktop's connection must be **Tailscale** or **Both**, and Tailscale
must be connected on the phone. With a desktop that only offers Wi-Fi, the app works on that network only.

## Sync

- While the app is open it asks the desktop for changes every few seconds. **Settings > Sync now** asks at once.
- When the desktop is off or out of reach, a banner says so and you see the saved copy.
- With **View and edit**, you can add or delete expenses. They show at once, wait if the desktop is not
  reachable, and are sent in order later. The banner counts what is waiting, and an expense that is not on
  the desktop yet says **Waiting to be sent** in the list.
- If the desktop refuses a change, the change is dropped, the app tells you why and reads the desktop's data
  again.

Nothing syncs while the app is closed or in the background. Open the app when the desktop is reachable to
send what is waiting.

When Fire Tools is closed on a Mac, **Open on Mac** opens it and syncs again. The button appears only when the desktop
has a Tailscale name or address, the [Open on Mac](https://github.com/synctune-io/open-on-mac) helper runs on that Mac,
and it allows your Tailscale login.

## Working offline

You do not need the desktop to use the app. Away from it you see the saved copy, and with **View and edit**
you can keep adding and deleting expenses. They are kept on the phone, also if you close the app or restart
the phone.

When the desktop answers again:

- If its cashflow did not change while you were away, your changes are sent and that is all.
- If it changed, for example because you edited it on the computer, nothing is sent. A banner says that
  your changes were not sent. Tap **Review** and choose:
  - **Send**: your changes are added to what the desktop holds now. What changed on the desktop stays.
  - **Discard**: your changes are removed from the phone and the desktop's data is shown.
  - **Not now**: you decide later. Your changes stay on the phone and you can keep adding more.

<img src="screenshots/held.png" alt="Cashflow with a banner saying one change was not sent because the desktop's data changed, and the expense marked as waiting" width="230" />

Only the part you changed is checked. A new price in the portfolio on the desktop does not hold back an
expense added on the phone.

## View only

A view-only device shows everything and changes nothing. To change the access level, remove the device on
the desktop and pair it again.

## A different desktop database

If you restore another database on the desktop, or pair with a second computer, the copy on the phone no
longer matches. The app stops and asks:

- **Use the desktop's data**: the copy on the phone, including edits still waiting, is replaced.
- **Use this device's data**: the desktop backs up its database first. Only then is its data replaced with
  the phone's. If the backup fails, nothing is replaced. Not available on a view-only device.

The two copies are never merged.

## Unpair

**Settings > Unpair this device** removes the device from the desktop and erases the copy and the token on
the phone. Your data stays on the desktop. If the desktop is not reachable, the phone is still erased; remove
the device from the list on the desktop the next time you are there.

If you remove the device on the desktop instead, the app says so at the next sync. You can then pair again
and keep the saved copy, or erase it.

## Updates (Android)

The app looks for a new version on GitHub when you open it and about twice a day in the background, on Wi-Fi or
another network without a data limit. A new version is downloaded, checked and then offered: a banner in the app has
an **Install** button, and a notification opens the app and starts the install. On a mobile network the banner says
**Download** instead, and nothing is downloaded until you tap it.

- The first time, Android asks you to allow Fire Tools to install apps. Allow it and go back: the install continues.
- Android always asks you to confirm. Your data and the pairing stay.
- **Settings > Automatic updates** turns the check off. Then the app never contacts GitHub, unless you tap
  **Check now**.
- After pairing, Android asks whether the app may show notifications. They are used for updates only. If you refuse,
  new versions still show in the app.
- Version 0.1.0 has no updates yet. Install a newer APK from the
  [releases](https://github.com/fire-tools-inc/fire-tools-mobile/releases/latest) over it once.

A build you made yourself does not update itself, because Android refuses an update signed with another key. On iOS
there are no updates from the app.

## Privacy mode and formats

The app uses the desktop's settings: currency, decimal separator, decimal places, privacy mode (amounts
hidden) and your category names. Change them on the desktop.

## Troubleshooting

| What you see | What to check |
| --- | --- |
| "The desktop could not be reached" | Is Fire Tools running, with Mobile devices on? Same Wi-Fi or tailnet? Is Tailscale connected on the phone? The app tries every address it knows; away from home only the Tailscale one can answer. |
| "The desktop could not be reached through Tailscale" | Is Tailscale connected on the phone and on the computer, in the same tailnet? On the computer, is the connection set to Tailscale or Both? |
| Pairing over Wi-Fi fails on an iPhone or iPad | Is Fire Tools allowed in iOS **Settings > Privacy & Security > Local Network**? |
| "This pairing code is not valid or has expired" | Create a new code. Codes expire after ten minutes and work once. |
| "Plain HTTP only works with a private network address" | Use the Tailscale `https://` address, or the computer's private IP. |
| Pairing by HTTPS fails with a certificate error | The app trusts publicly trusted certificates only. Tailscale Serve provides one; a self-signed certificate does not work. |
| "The download did not pass its checks and was deleted" | The file was damaged or is not a genuine newer version. Tap **Check now** to try again. If it stays, report it as described in [SECURITY.md](../SECURITY.md). |
| "Android did not install the update" | The message ends with Android's reason, often missing space. The download stays and you can tap **Install** again. |
| Totals differ slightly from the desktop | Amounts in another currency use the fallback rates saved in the desktop settings, not live rates. Entries without a rate are left out and counted in a note. |
| "This device was removed" | The desktop that answered does not know this phone. If you removed it, pair again. If not, check that the right Fire Tools is running and tap **Try again**; the pairing is kept until you pair again or erase. |
| "Changes were not sent: the desktop's data changed in the meantime" | The desktop's cashflow changed while your changes waited. Tap **Review** and send or discard them. It can also appear after a bad connection cut a sync halfway; sending is safe then too. |
