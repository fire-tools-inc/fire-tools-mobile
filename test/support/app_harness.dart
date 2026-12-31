import 'package:fire_tools_mobile/src/api/mac_opener.dart';
import 'package:fire_tools_mobile/src/app.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/state/app_controller.dart';
import 'package:fire_tools_mobile/src/sync/local_store.dart';
import 'package:fire_tools_mobile/src/ui/pair_screen.dart';
import 'package:fire_tools_mobile/src/update/app_updates.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_desktop.dart';
import 'fake_mac_opener.dart';

/// The whole app wired to an in-memory desktop.
class AppHarness {
  final desktop = FakeDesktop()..seedAll();
  final pairingStore = MemoryPairingStore();
  final localStore = MemoryLocalStore();

  /// A computer without the helper, unless a test sets another one.
  MacOpener macOpener = FakeMacOpener(present: false);

  /// The DNS name of every Tailscale IP.
  String? reverseName;

  /// None, as on iOS, unless a test sets it.
  AppUpdates? updates;

  /// Reports what the API client would: the desktop is reached at another address, or listed its addresses.
  void Function(Pairing pairing)? pairingChanged;

  Future<void> pairAs(DeviceAccess access) => pairingStore.save(desktop.issuePairing(access: access));

  Future<void> pump(
    WidgetTester tester, {
    QrScanner? scanner,
    Locale? locale,
    Size size = const Size(1080, 2400),
    double pixelRatio = 2.625,
  }) async {
    tester.view
      ..physicalSize = size
      ..devicePixelRatio = pixelRatio;
    addTearDown(tester.view.reset);
    if (locale != null) {
      tester.platformDispatcher.localesTestValue = [locale];
      addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dependenciesProvider.overrideWithValue(
            AppDependencies(
              pairingStore: pairingStore,
              localStore: localStore,
              pairingApi: FakePairingApi(desktop),
              apiFactory: (pairing, {onPairingChanged}) {
                pairingChanged = onPairingChanged;
                return FakeDesktopApi(desktop, pairing);
              },
              macOpener: (_) => macOpener,
              reverseName: (_) async => reverseName,
              updates: updates,
              now: () => fixedNow,
            ),
          ),
        ],
        child: FireToolsApp(scanner: scanner),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// Lets the app ask the desktop for changes, as it does every few seconds.
  Future<void> poll(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }
}
