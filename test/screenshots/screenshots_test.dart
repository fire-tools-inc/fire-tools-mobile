// Renders the screens used in the README from mock data.
//
//   FIRE_TOOLS_SCREENSHOTS=1 flutter test --update-goldens test/screenshots
//
// Skipped otherwise: the images depend on the fonts of the machine's Flutter SDK.
import 'dart:io';

import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/app_harness.dart';
import '../support/fake_desktop.dart';

Future<void> _loadFonts() async {
  final directory = '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts';
  Future<ByteData> font(String file) async => ByteData.sublistView(await File('$directory/$file').readAsBytes());

  final roboto = FontLoader('Roboto');
  for (final file in ['Roboto-Regular.ttf', 'Roboto-Medium.ttf', 'Roboto-Bold.ttf']) {
    roboto.addFont(font(file));
  }
  await roboto.load();
  await (FontLoader('MaterialIcons')..addFont(font('MaterialIcons-Regular.otf'))).load();
}

void main() {
  final skip = Platform.environment['FIRE_TOOLS_SCREENSHOTS'] == '1' ? null : 'Set FIRE_TOOLS_SCREENSHOTS=1 to render.';

  Future<void> capture(WidgetTester tester, String name) async {
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('../../docs/screenshots/$name.png'));
  }

  Future<void> open(WidgetTester tester, String destination) async {
    await tester.tap(find.descendant(of: find.byType(NavigationBar), matching: find.text(destination)));
    await tester.pumpAndSettle();
  }

  testWidgets('pairing', (tester) async {
    await tester.runAsync(_loadFonts);
    final harness = AppHarness();
    await harness.pump(tester);
    await tester.enterText(find.byKey(const Key('pair-address')), '192.168.1.20:47821');
    await tester.enterText(find.byKey(const Key('pair-code')), 'ABCD2345');
    await tester.pumpAndSettle();
    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    await capture(tester, 'pair');
  }, skip: skip != null);

  testWidgets('paired screens', (tester) async {
    await tester.runAsync(_loadFonts);
    final harness = AppHarness();
    await harness.pairAs(DeviceAccess.full);
    await harness.pump(tester);
    await capture(tester, 'overview');
    await open(tester, 'Cashflow');
    await capture(tester, 'cashflow');
    await open(tester, 'Net worth');
    await capture(tester, 'net-worth');
    await open(tester, 'Allocation');
    await capture(tester, 'allocation');
    await open(tester, 'Settings');
    await capture(tester, 'settings');
  }, skip: skip != null);

  testWidgets('an edit made offline held back', (tester) async {
    await tester.runAsync(_loadFonts);
    final harness = AppHarness();
    await harness.pairAs(DeviceAccess.full);
    await harness.pump(tester);
    harness.desktop.reachable = false;
    await harness.poll(tester);
    await open(tester, 'Cashflow');
    await tester.tap(find.byType(FloatingActionButton));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('expense-amount')), '7');
    await tester.enterText(find.byKey(const Key('expense-description')), 'Mock snack');
    await tester.tap(find.byKey(const Key('expense-save')));
    await tester.pumpAndSettle();
    harness.desktop
      ..write(SyncDomain.expenseTracker, cashflowDocument())
      ..reachable = true;
    await harness.poll(tester);
    await capture(tester, 'held');
  }, skip: skip != null);

  testWidgets('a different desktop database', (tester) async {
    await tester.runAsync(_loadFonts);
    final harness = AppHarness();
    await harness.pairAs(DeviceAccess.full);
    await harness.pump(tester);
    harness.desktop.instanceId = 'instance-b';
    await harness.poll(tester);
    await capture(tester, 'conflict');
  }, skip: skip != null);
}
