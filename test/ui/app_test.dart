import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/fake_desktop.dart';

Future<void> _open(WidgetTester tester, String destination) async {
  await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(destination)));
  await tester.pumpAndSettle();
}

void main() {
  group('pairing', () {
    testWidgets('typing the address and the code pairs the device and shows the desktop data', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester);
      expect(find.text('Pair with your desktop'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('pair-address')), 'synthetic-desktop.example-tailnet.ts.net');
      await tester.enterText(find.byKey(const Key('pair-code')), 'abcd-2345');
      await tester.enterText(find.byKey(const Key('pair-name')), 'Mock tablet');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();

      expect(find.text('Mock Household'), findsOneWidget);
      expect(find.byKey(const Key('overview-net-worth')), findsOneWidget);
      expect(find.text('€70,000.00'), findsOneWidget);
      expect(find.text('As of October 2026'), findsOneWidget);

      final saved = (await harness.pairingStore.load())!;
      expect(saved.device.name, 'Mock tablet');
      expect(saved.desktop.display, 'https://synthetic-desktop.example-tailnet.ts.net');
      expect(harness.desktop.tokens, contains(saved.token));
    });

    for (final origin in [
      'http://192.168.1.20:47821',
      'http://100.100.1.2:47821',
      'https://mac.example.ts.net',
      'https://mac.example.ts.net:8443',
    ]) {
      testWidgets('scanning the QR code of $origin pairs without typing', (tester) async {
        final harness = AppHarness();
        await harness.pump(tester, scanner: (_) async => '$origin/app/?pair=ABCD2345');

        await tester.tap(find.text('Scan QR code'));
        await tester.pumpAndSettle();

        expect(find.text('Mock Household'), findsOneWidget);
        expect((await harness.pairingStore.load())!.desktop.display, origin);
      });
    }

    testWidgets('a QR code that is not a pairing link is refused', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester, scanner: (_) async => 'https://example.test/some-menu');

      await tester.tap(find.text('Scan QR code'));
      await tester.pumpAndSettle();

      expect(find.text('This QR code is not a Fire Tools pairing code.'), findsOneWidget);
      expect(harness.desktop.calls, isEmpty);
    });

    testWidgets('missing and refused values are explained and nothing is sent', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester);

      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.text('Enter the address shown on the desktop.'), findsOneWidget);
      expect(find.text('Enter the pairing code.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('pair-address')), 'http://203.0.113.10:47821');
      await tester.enterText(find.byKey(const Key('pair-code')), 'ABCD2345');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Plain HTTP only works with a private network address'), findsOneWidget);
      expect(harness.desktop.calls, isEmpty);
    });

    testWidgets('a plain HTTP address shows that the connection is not encrypted', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester);
      expect(find.textContaining('data is not encrypted'), findsNothing);

      await tester.enterText(find.byKey(const Key('pair-address')), '192.168.1.20:47821');
      await tester.pumpAndSettle();
      expect(find.textContaining('data is not encrypted'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('pair-address')), 'https://desktop.example.test');
      await tester.pumpAndSettle();
      expect(find.textContaining('data is not encrypted'), findsNothing);
    });

    testWidgets('a Tailscale address is shown as Tailscale, not as unencrypted Wi-Fi', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester);
      expect(find.textContaining('anywhere with Tailscale'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('pair-address')), '100.101.102.103:47821');
      await tester.pumpAndSettle();
      expect(find.textContaining('This is a Tailscale address'), findsOneWidget);
      expect(find.textContaining('data is not encrypted'), findsNothing);

      await tester.enterText(find.byKey(const Key('pair-code')), 'ABCD2345');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect((await harness.pairingStore.load())!.desktop.display, 'http://100.101.102.103:47821');

      await _open(tester, 'Settings');
      expect(find.text('Tailscale (encrypted between your devices)'), findsOneWidget);
      expect(find.textContaining('Not encrypted'), findsNothing);
    });

    testWidgets('Settings follows the desktop to another address and keeps it for the next start', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      await _open(tester, 'Settings');
      expect(find.byKey(const Key('settings-other-addresses')), findsNothing);

      final paired = (await harness.pairingStore.load())!;
      final wifi = DesktopAddress.parse('http://192.168.1.20:47821');
      harness.pairingChanged!(paired.copyWith(desktop: wifi, addresses: [paired.desktop, wifi], identityProven: true));
      await tester.pumpAndSettle();

      expect(find.text('http://192.168.1.20:47821'), findsOneWidget);
      expect(find.text('Not encrypted (HTTP on the local network)'), findsOneWidget);
      expect(find.textContaining('https://synthetic-desktop.example-tailnet.ts.net\nThe app switches'), findsOneWidget);
      final saved = (await harness.pairingStore.load())!;
      expect(saved.desktop, wifi);
      expect(saved.otherAddresses, [paired.desktop]);
    });

    testWidgets('an unreachable Tailscale address says to check Tailscale on both sides', (tester) async {
      final harness = AppHarness();
      harness.desktop.reachable = false;
      await harness.pump(tester);
      await tester.enterText(find.byKey(const Key('pair-address')), 'synthetic-desktop.example-tailnet.ts.net');
      await tester.enterText(find.byKey(const Key('pair-code')), 'ABCD2345');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('could not be reached through Tailscale'), findsOneWidget);
    });

    testWidgets('a wrong code and an unreachable desktop are reported in words', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester);
      await tester.enterText(find.byKey(const Key('pair-address')), 'desktop.example.test');
      await tester.enterText(find.byKey(const Key('pair-code')), 'WRONG999');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('This pairing code is not valid or has expired'), findsOneWidget);
      expect(find.text('Pair with your desktop'), findsOneWidget);

      harness.desktop.reachable = false;
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('The desktop could not be reached'), findsOneWidget);
    });
  });

  group('pairing on iOS', () {
    final ios = TargetPlatformVariant.only(TargetPlatform.iOS);

    testWidgets('the device name says what the device is', (tester) async {
      await AppHarness().pump(tester);
      expect(find.text('iPhone'), findsOneWidget);
      expect(find.text('Android phone'), findsNothing);
    }, variant: ios);

    testWidgets('a tablet is called an iPad', (tester) async {
      await AppHarness().pump(tester, size: const Size(1640, 2360), pixelRatio: 2);
      expect(find.text('iPad'), findsOneWidget);
    }, variant: ios);

    testWidgets('an unreachable Wi-Fi address mentions the Local Network permission', (tester) async {
      final harness = AppHarness();
      harness.desktop.reachable = false;
      await harness.pump(tester, size: const Size(1080, 4000));
      await tester.enterText(find.byKey(const Key('pair-address')), '192.168.1.20:47821');
      await tester.enterText(find.byKey(const Key('pair-code')), 'ABCD2345');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Privacy & Security > Local Network'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('pair-address')), 'desktop.example.test');
      await tester.tap(find.byKey(const Key('pair-submit')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Local Network'), findsNothing);
      expect(find.textContaining('The desktop could not be reached'), findsOneWidget);
    }, variant: ios);
  });

  group('a paired device with full access', () {
    testWidgets('shows cashflow, net worth and allocation from the desktop', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);

      await _open(tester, 'Cashflow');
      expect(find.text('December 2026'), findsOneWidget);
      expect(find.text('Mock groceries'), findsOneWidget);
      expect(find.textContaining('Food shop'), findsOneWidget, reason: 'The category rename from the desktop is used.');
      expect(find.text('€51.50'), findsOneWidget, reason: 'USD expense converted with the saved rate.');
      expect(find.text('\$10.00'), findsOneWidget);

      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.text('November 2026'), findsOneWidget);
      expect(find.text('Mock bus pass'), findsOneWidget);

      await _open(tester, 'Net worth');
      expect(find.text('October 2026'), findsOneWidget);
      expect(find.text('€70,000.00'), findsOneWidget);
      expect(find.text('-€1,000.00'), findsOneWidget);

      await _open(tester, 'Allocation');
      expect(find.text('€10,000.00'), findsOneWidget);
      expect(find.textContaining('75.0%'), findsOneWidget);
      expect(find.text('Mock excluded holding'), findsNothing);
    });

    testWidgets('an expense added here reaches the desktop', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      await _open(tester, 'Cashflow');

      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('expense-save')));
      await tester.pumpAndSettle();
      expect(find.text('Enter an amount greater than zero.'), findsOneWidget);

      await tester.enterText(find.byKey(const Key('expense-amount')), '12,50');
      await tester.enterText(find.byKey(const Key('expense-description')), 'Mock taxi');
      await tester.tap(find.byKey(const Key('expense-save')));
      await tester.pumpAndSettle();

      expect(find.text('Mock taxi'), findsOneWidget);
      expect(find.text('€12.50'), findsOneWidget);
      final sent = harness.desktop.expenses(2026, 12).singleWhere((e) => e['description'] == 'Mock taxi');
      expect(sent['amount'], 12.5);
      expect(sent['date'], '2026-12-12');
      expect(sent['category'], 'NO_CATEGORY');
      expect(sent['expenseType'], 'WANT');
    });

    testWidgets('an expense deleted here is deleted on the desktop after confirming', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      await _open(tester, 'Cashflow');

      final row = find.widgetWithText(ListTile, 'Mock groceries');
      await tester.tap(find.descendant(of: row, matching: find.byIcon(Icons.delete_outline)));
      await tester.pumpAndSettle();
      expect(find.text('Delete this expense?'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
      await tester.pumpAndSettle();
      expect(harness.desktop.patches, isEmpty);

      await tester.tap(find.descendant(of: row, matching: find.byIcon(Icons.delete_outline)));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();

      expect(find.text('Mock groceries'), findsNothing);
      expect(harness.desktop.expenses(2026, 12).map((e) => e['id']), ['exp-usd']);
    });

    testWidgets('a change made on the desktop appears after the next poll', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      expect(find.text('Mock Household'), findsOneWidget);

      harness.desktop.write(SyncDomain.settings, {...settingsDocument(), 'accountName': 'Renamed Mock Household'});
      await harness.poll(tester);

      expect(find.text('Renamed Mock Household'), findsOneWidget);
    });

    testWidgets('edits made while the desktop is off wait and are sent when it is back', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      harness.desktop.reachable = false;
      await harness.poll(tester);
      expect(find.text('Desktop not reachable. Showing the saved copy.'), findsOneWidget);

      await _open(tester, 'Cashflow');
      await tester.tap(find.byType(FloatingActionButton));
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('expense-amount')), '7');
      await tester.enterText(find.byKey(const Key('expense-description')), 'Mock snack');
      await tester.tap(find.byKey(const Key('expense-save')));
      await tester.pumpAndSettle();
      expect(find.text('Mock snack'), findsOneWidget);
      expect(find.text('1 change waiting to be sent'), findsOneWidget);
      expect(find.textContaining('Waiting to be sent'), findsOneWidget);

      harness.desktop.reachable = true;
      await harness.poll(tester);
      expect(find.text('1 change waiting to be sent'), findsNothing);
      expect(find.textContaining('Waiting to be sent'), findsNothing);
      expect(find.text('Desktop not reachable. Showing the saved copy.'), findsNothing);
      expect(harness.desktop.expenses(2026, 12).map((e) => e['description']), contains('Mock snack'));
    });

    group('the desktop changed while an edit made offline waited', () {
      Future<AppHarness> held(WidgetTester tester) async {
        final harness = AppHarness();
        await harness.pairAs(DeviceAccess.full);
        await harness.pump(tester);
        harness.desktop.reachable = false;
        await harness.poll(tester);
        await _open(tester, 'Cashflow');
        await tester.tap(find.byType(FloatingActionButton));
        await tester.pumpAndSettle();
        await tester.enterText(find.byKey(const Key('expense-amount')), '7');
        await tester.enterText(find.byKey(const Key('expense-description')), 'Mock snack');
        await tester.tap(find.byKey(const Key('expense-save')));
        await tester.pumpAndSettle();

        final onDesktop = cashflowDocument()..['currentMonth'] = 12;
        harness.desktop
          ..write(SyncDomain.expenseTracker, onDesktop)
          ..reachable = true;
        await harness.poll(tester);
        return harness;
      }

      const banner = "1 change was not sent: the desktop's data changed in the meantime.";

      testWidgets('nothing is sent and the app asks', (tester) async {
        final harness = await held(tester);

        expect(find.text(banner), findsOneWidget);
        expect(find.text('1 change waiting to be sent'), findsNothing);
        expect(find.text('Mock snack'), findsOneWidget);
        expect(harness.desktop.patches, isEmpty);

        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();
        expect(find.text('Send the changes made on this device?'), findsOneWidget);
        await tester.tap(find.text('Not now'));
        await tester.pumpAndSettle();
        expect(find.text(banner), findsOneWidget);
        expect(harness.desktop.patches, isEmpty);
      });

      testWidgets('send adds the edit to what the desktop holds', (tester) async {
        final harness = await held(tester);

        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('held-send')));
        await tester.pumpAndSettle();

        expect(find.text(banner), findsNothing);
        expect(find.text('Mock snack'), findsOneWidget);
        expect(harness.desktop.expenses(2026, 12).map((e) => e['description']), contains('Mock snack'));
        expect(harness.desktop.data[SyncDomain.expenseTracker]!['currentMonth'], 12);
      });

      testWidgets('discard removes the edit from the device', (tester) async {
        final harness = await held(tester);

        await tester.tap(find.text('Review'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('held-discard')));
        await tester.pumpAndSettle();

        expect(find.text(banner), findsNothing);
        expect(find.text('Mock snack'), findsNothing);
        expect(harness.desktop.patches, isEmpty);
        expect((await harness.localStore.load()).outbox, isEmpty);
      });
    });

    testWidgets('unpairing asks first, tells the desktop and erases the copy', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      await _open(tester, 'Settings');
      expect(find.text('View and edit'), findsOneWidget);
      expect(find.text('Encrypted (HTTPS)'), findsOneWidget);

      await tester.tap(find.text('Unpair this device'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Your data stays on the desktop'), findsOneWidget);
      await tester.tap(find.text('Unpair and erase'));
      await tester.pumpAndSettle();

      expect(find.text('Pair with your desktop'), findsOneWidget);
      expect(harness.desktop.tokens, isEmpty);
      expect(await harness.pairingStore.load(), isNull);
      expect((await harness.localStore.load()).hasData, isFalse);
    });

    testWidgets('unpairing while the desktop is off still erases and says what is left to do', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      harness.desktop.reachable = false;
      await _open(tester, 'Settings');

      await tester.tap(find.text('Unpair this device'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Unpair and erase'));
      await tester.pumpAndSettle();

      expect(find.textContaining('The desktop could not be told'), findsOneWidget);
      expect(find.text('Pair with your desktop'), findsOneWidget);
      expect(harness.desktop.tokens, hasLength(1), reason: 'The desktop still lists the device.');
      expect((await harness.localStore.load()).hasData, isFalse);
    });
  });

  group('a view-only device', () {
    testWidgets('shows the data and offers no way to change it', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.read);
      await harness.pump(tester);
      expect(find.text('View only'), findsOneWidget);

      await _open(tester, 'Cashflow');
      expect(find.text('Mock groceries'), findsOneWidget);
      expect(find.byType(FloatingActionButton), findsNothing);
      expect(find.byIcon(Icons.delete_outline), findsNothing);

      await _open(tester, 'Settings');
      expect(find.text('View only'), findsNWidgets(2));
      expect(harness.desktop.calls.where((c) => !c.startsWith('GET')), isEmpty);
    });
  });

  group('privacy and language', () {
    testWidgets('amounts are hidden when privacy mode is on at the desktop', (tester) async {
      final harness = AppHarness();
      harness.desktop.write(SyncDomain.settings, settingsDocument(privacyMode: true));
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);

      expect(find.textContaining('€'), findsNothing);
      expect(find.text('Hidden'), findsWidgets);
    });

    testWidgets('the separators chosen on the desktop are used', (tester) async {
      final harness = AppHarness();
      harness.desktop.write(SyncDomain.settings, settingsDocument(separator: ','));
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      expect(find.text('€70.000,00'), findsOneWidget);
    });

    testWidgets('the app follows the device language', (tester) async {
      final harness = AppHarness();
      await harness.pump(tester, locale: const Locale('it'));
      expect(find.text('Associa al tuo computer'), findsOneWidget);
      expect(find.text('Telefono Android'), findsOneWidget);
    });

    testWidgets('dates and labels are translated together', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.read);
      await harness.pump(tester, locale: const Locale('de'));
      expect(find.text('Nur ansehen'), findsOneWidget);
      expect(find.text('Stand Oktober 2026'), findsOneWidget);
    });
  });

  group('when the desktop changes under the device', () {
    testWidgets('a removed device says so, and pairing again keeps the saved copy', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      harness.desktop.removeAllDevices();
      await harness.poll(tester);

      expect(find.text('This device was removed'), findsOneWidget);
      await tester.tap(find.byKey(const Key('revoked-pair-again')));
      await tester.pumpAndSettle();

      expect(find.text('Pair with your desktop'), findsOneWidget);
      expect(await harness.pairingStore.load(), isNull);
      expect((await harness.localStore.load()).hasData, isTrue);
    });

    testWidgets('a refused device can try again without pairing', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      final known = Set.of(harness.desktop.tokens);
      harness.desktop.removeAllDevices();
      await harness.poll(tester);
      expect(find.text('This device was removed'), findsOneWidget);

      harness.desktop.tokens.addAll(known);
      await tester.tap(find.byKey(const Key('revoked-retry')));
      await tester.pumpAndSettle();

      expect(find.text('This device was removed'), findsNothing);
      expect(await harness.pairingStore.load(), isNotNull);
    });

    testWidgets('a removed device can erase what it saved', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      harness.desktop.removeAllDevices();
      await harness.poll(tester);

      await tester.tap(find.byKey(const Key('revoked-erase')));
      await tester.pumpAndSettle();

      expect(find.text('Pair with your desktop'), findsOneWidget);
      expect((await harness.localStore.load()).hasData, isFalse);
    });

    testWidgets('data from another database asks which copy to keep: desktop first', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      harness.desktop
        ..instanceId = 'instance-b'
        ..write(SyncDomain.settings, {...settingsDocument(), 'accountName': 'Other Mock Household'});
      await harness.poll(tester);

      expect(find.text('Which copy do you want to keep?'), findsOneWidget);
      await tester.tap(find.byKey(const Key('conflict-keep-desktop')));
      await tester.pumpAndSettle();

      expect(find.text('Other Mock Household'), findsOneWidget);
      expect(harness.desktop.calls.where((c) => !c.startsWith('GET')), isEmpty);
    });

    testWidgets('mobile first replaces the desktop only after its backup', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.full);
      await harness.pump(tester);
      harness.desktop
        ..instanceId = 'instance-b'
        ..write(SyncDomain.settings, {...settingsDocument(), 'accountName': 'Other Mock Household'})
        ..afterReplace[SyncDomain.settings] = settingsDocument()
        ..backupWorks = false;
      await harness.poll(tester);

      await tester.tap(find.byKey(const Key('conflict-keep-device')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nothing was replaced'), findsOneWidget);
      expect(harness.desktop.replacements, isEmpty);

      harness.desktop.backupWorks = true;
      await tester.tap(find.byKey(const Key('conflict-keep-device')));
      await tester.pumpAndSettle();

      expect(find.text('Mock Household'), findsOneWidget);
      expect(harness.desktop.backups, 1);
      expect(harness.desktop.replacements.keys, contains(SyncDomain.expenseTracker));
    });

    testWidgets('a view-only device can only take the desktop copy', (tester) async {
      final harness = AppHarness();
      await harness.pairAs(DeviceAccess.read);
      await harness.pump(tester);
      harness.desktop.instanceId = 'instance-b';
      await harness.poll(tester);

      expect(find.textContaining('This device is view only'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.byKey(const Key('conflict-keep-device'))).onPressed, isNull);
    });
  });
}
