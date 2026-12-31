import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/update/app_updates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/fake_app_updates.dart';

const _ready = UpdateStatus(phase: UpdatePhase.ready, version: '0.1.7');

void main() {
  Future<FakeAppUpdates> open(WidgetTester tester, UpdateStatus? status, {bool settings = false}) async {
    final updates = FakeAppUpdates(status);
    final harness = AppHarness()..updates = updates;
    await harness.pairAs(DeviceAccess.full);
    await harness.pump(tester);
    if (settings) {
      await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text('Settings')));
      await tester.pumpAndSettle();
    }
    return updates;
  }

  Future<void> change(WidgetTester tester, FakeAppUpdates updates, UpdateStatus status) async {
    updates.change(status);
    await tester.pumpAndSettle();
  }

  testWidgets('a version that is ready can be installed from the banner', (tester) async {
    final updates = await open(tester, _ready);
    expect(find.text('Version 0.1.7 is ready to install.'), findsOneWidget);
    await tester.tap(find.text('Install'));
    expect(updates.calls, contains('install'));
  });

  testWidgets('the banner can be closed until the next version', (tester) async {
    final updates = await open(tester, _ready);
    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Install'), findsNothing);
    await change(tester, updates, const UpdateStatus(phase: UpdatePhase.available, version: '0.1.8', size: 71500000));
    expect(find.text('Version 0.1.8 is available (72 MB).'), findsOneWidget);
    await tester.tap(find.text('Download'));
    expect(updates.calls, contains('check'));
  });

  testWidgets('the banner also shows before pairing, and notifications are asked for only after it', (tester) async {
    final updates = FakeAppUpdates(_ready);
    final harness = AppHarness()..updates = updates;
    await harness.pump(tester, scanner: (_) async => 'https://mac.example.ts.net/app/?pair=ABCD2345');
    expect(find.text('Install'), findsOneWidget);
    expect(updates.calls, isEmpty);
    await tester.tap(find.text('Scan QR code'));
    await tester.pumpAndSettle();
    expect(updates.calls, ['notifications']);
  });

  testWidgets('Settings shows the state, checks and turns the automatic check off', (tester) async {
    final updates = await open(tester, const UpdateStatus(notifications: false), settings: true);
    expect(find.text('Not checked yet.'), findsOneWidget);
    expect(find.textContaining('Notifications are off'), findsOneWidget);

    await tester.ensureVisible(find.text('Check now'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Check now'));
    expect(updates.calls, contains('check'));
    await change(
      tester,
      updates,
      const UpdateStatus(phase: UpdatePhase.downloading, version: '0.1.7', size: 200, done: 50),
    );
    expect(find.text('Downloading version 0.1.7: 25%'), findsOneWidget);
    expect(tester.widget<TextButton>(find.byKey(const Key('settings-update-action'))).onPressed, isNull);

    await change(tester, updates, const UpdateStatus(problem: UpdateProblem.network));
    expect(find.text('GitHub could not be reached. Try again later.'), findsOneWidget);
    await change(tester, updates, UpdateStatus(phase: UpdatePhase.current, checkedAt: DateTime(2026, 10, 5, 9, 30)));
    expect(find.textContaining('This is the latest version. Checked: Oct 5, 2026'), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-automatic-updates')));
    await tester.pumpAndSettle();
    expect(updates.calls, contains('automatic false'));
    expect(tester.widget<SwitchListTile>(find.byKey(const Key('settings-automatic-updates'))).value, isFalse);
  });

  testWidgets('a build that does not update itself shows nothing', (tester) async {
    await open(tester, null, settings: true);
    expect(find.text('Automatic updates'), findsNothing);
    expect(find.text('Check now'), findsNothing);
  });
}
