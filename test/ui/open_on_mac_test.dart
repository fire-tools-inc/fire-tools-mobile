import 'package:fire_tools_mobile/src/api/mac_opener.dart';
import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/app_harness.dart';
import '../support/fake_mac_opener.dart';

void main() {
  Future<AppHarness> offline(
    WidgetTester tester,
    FakeMacOpener opener, {
    String at = 'https://mac.example.ts.net',
  }) async {
    final harness = AppHarness()..macOpener = opener;
    final pairing = harness.desktop.issuePairing(access: DeviceAccess.full);
    await harness.pairingStore.save(pairing.copyWith(desktop: DesktopAddress.parse(at)));
    await harness.pump(tester);
    harness.desktop.reachable = false;
    await harness.poll(tester);
    return harness;
  }

  testWidgets('opens the app on the Mac and connects again', (tester) async {
    final opener = FakeMacOpener();
    final harness = await offline(tester, opener);
    await tester.tap(find.text('Open on Mac'));
    await tester.pump();
    expect(find.text('Opening on Mac…'), findsOneWidget);
    harness.desktop.reachable = true;
    opener.opened.complete();
    await tester.pumpAndSettle();
    expect(find.textContaining('on Mac'), findsNothing);
    expect(find.text('Desktop not reachable. Showing the saved copy.'), findsNothing);
  });

  testWidgets('says why it did not open', (tester) async {
    final opener = FakeMacOpener();
    await offline(tester, opener);
    await tester.tap(find.text('Open on Mac'));
    opener.opened.completeError(const MacOpenException('Mock reason'));
    await tester.pumpAndSettle();
    expect(find.text('Mock reason'), findsOneWidget);
    expect(find.text('Open on Mac'), findsOneWidget);
  });

  testWidgets('offers nothing without the helper or a Tailscale name', (tester) async {
    await offline(tester, FakeMacOpener(present: false));
    expect(find.text('Open on Mac'), findsNothing);
  });
}
