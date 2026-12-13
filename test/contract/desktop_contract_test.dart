// Runs the app's client and sync engine against the real desktop server.
// Skipped unless a desktop from scripts/contract-desktop.mjs is running:
//
//   node scripts/contract-desktop.mjs ../app      (prints origin and control)
//   FIRE_TOOLS_CONTRACT_ORIGIN=... FIRE_TOOLS_CONTRACT_CONTROL=... \
//     flutter test test/contract
@TestOn('vm')
library;

import 'dart:io';

import 'package:dio/dio.dart';
import 'package:fire_tools_mobile/src/api/desktop_api.dart';
import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/sync/changeset.dart';
import 'package:fire_tools_mobile/src/sync/local_store.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:fire_tools_mobile/src/sync/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_desktop.dart';

void main() {
  final origin = Platform.environment['FIRE_TOOLS_CONTRACT_ORIGIN'];
  final controlUrl = Platform.environment['FIRE_TOOLS_CONTRACT_CONTROL'];
  final skip = origin == null || controlUrl == null ? 'No contract desktop is running.' : null;

  late Dio control;
  late DesktopAddress desktop;

  setUpAll(() {
    if (skip != null) return;
    control = Dio(BaseOptions(baseUrl: controlUrl!));
    desktop = DesktopAddress.parse(origin!);
  });

  tearDownAll(() {
    if (skip == null) control.close();
  });

  Future<Pairing> pair(DeviceAccess access) async {
    final answer = await control.post<Map<String, dynamic>>('/pairing', queryParameters: {'access': access.name});
    return DioPairingApi().claim(desktop, answer.data!['code'] as String, 'Contract ${access.name} device');
  }

  Future<JsonMap?> desktopState(SyncDomain domain) async {
    final answer = await control.get<Map<String, dynamic>>('/desktop/state/${domain.wireName}');
    return answer.data!['data'] as JsonMap?;
  }

  SyncEngine engineFor(Pairing pairing, LocalStore store) =>
      SyncEngine(api: DioDesktopApi(pairing), store: store, canEdit: pairing.canEdit, now: () => fixedNow);

  List<Object?> descriptions(JsonMap? document) => [
    for (final year in rawMaps(document?['years']))
      for (final month in rawMaps(year['months']))
        for (final expense in rawMaps(month['expenses'])) expense['description'],
  ];

  test('a wrong pairing code is refused with the documented error', () async {
    await control.post<Object>('/pairing', queryParameters: {'access': 'full'});
    await expectLater(
      DioPairingApi().claim(desktop, 'WRONG999', 'Contract device'),
      throwsA(isA<ApiException>().having((e) => e.code, 'code', 'pairing_invalid')),
    );
  }, skip: skip);

  test('the desktop proves who it is, lists its addresses, and the app follows it from a dead address', () async {
    final pairing = await pair(DeviceAccess.read);
    expect(pairing.addresses, isNotEmpty);

    // Nothing listens there, as after leaving the network the device was paired on.
    final dead = DesktopAddress.parse('http://127.0.0.1:9');
    final changes = <Pairing>[];
    final api = DioDesktopApi(
      pairing.copyWith(desktop: dead, addresses: [dead, desktop]),
      onPairingChanged: changes.add,
    );
    await api.syncStatus();
    expect(changes.last.desktop, isNot(dead));
    expect(changes.last.identityProven, isTrue);
    expect(changes.last.addresses, pairing.addresses);

    // A desktop that removed the device says so before any token is sent.
    await api.unpair();
    api.close();
    final removed = DioDesktopApi(pairing.copyWith(identityProven: true));
    await expectLater(
      removed.syncStatus(),
      throwsA(isA<ApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
    );
    removed.close();
  }, skip: skip);

  test('the desktop accepts every document shape the app can send and keeps what was sent', () async {
    final pairing = await pair(DeviceAccess.full);
    final api = DioDesktopApi(pairing);
    addTearDown(api.close);
    final documents = {
      SyncDomain.settings: settingsDocument(),
      SyncDomain.assetAllocation: allocationDocument(),
      SyncDomain.expenseTracker: cashflowDocument(),
      SyncDomain.netWorth: netWorthDocument(),
    };

    for (final entry in documents.entries) {
      try {
        await api.replaceState(entry.key, fullChangeset(entry.key, entry.value, initialize: true));
      } on ApiException catch (error) {
        fail('${entry.key.name} was refused: ${error.code} ${error.message} ${error.details}');
      }
      final stored = (await api.state(entry.key)).data!;
      _expectKept(
        fullChangeset(entry.key, entry.value, initialize: true),
        fullChangeset(entry.key, stored, initialize: true),
        entry.key.name,
      );

      await api.replaceState(entry.key, fullChangeset(entry.key, stored, initialize: true));
      expect((await api.state(entry.key)).data, stored, reason: '${entry.key.name} changed when written back.');
    }
  }, skip: skip);

  test('a write says which revision it replaced, and edits made offline wait when the desktop changed', () async {
    final pairing = await pair(DeviceAccess.full);
    final api = DioDesktopApi(pairing);
    addTearDown(api.close);
    final store = MemoryLocalStore();
    final engine = engineFor(pairing, store);
    addTearDown(engine.dispose);
    await engine.start();
    await engine.sync();
    expect(engine.state.phase, SyncPhase.idle, reason: '${engine.state.issue?.code}: ${engine.state.issue?.message}');

    Future<int> revision() async => (await api.syncStatus()).domains[SyncDomain.expenseTracker]!.revision;
    JsonMap expense(String id, String description) => upsertExpenseChangeset(
      expenseEntity(
        ExpenseDraft(
          date: DateTime(2026, 12, 12),
          amount: 4.5,
          description: description,
          category: 'DINING_OUT',
          expenseType: 'WANT',
        ),
        id: id,
      ),
      year: 2026,
      month: 12,
    );

    final before = await revision();
    final written = await api.patchState(SyncDomain.expenseTracker, expense('mob-contract-0001', 'Contract write'));
    expect(written.previousRevision, before);
    expect(written.revision, await revision());
    expect(written.revision, isNot(before));
    await engine.sync();

    // Out of reach: nothing listens at the only address this engine knows.
    final dead = DesktopAddress.parse('http://127.0.0.1:9');
    final away = engineFor(pairing.copyWith(desktop: dead, addresses: [dead], identityProven: true), store);
    await away.start();
    await away.addExpense(
      ExpenseDraft(
        date: DateTime(2026, 12, 12),
        amount: 6,
        description: 'Contract offline snack',
        category: 'DINING_OUT',
        expenseType: 'WANT',
      ),
    );
    await away.sync();
    expect(away.state.phase, SyncPhase.offline);
    expect(away.state.pendingCount, 1);
    away.dispose();

    // Meanwhile the desktop's own user adds an expense.
    final onDesktop = await control.patch<Object>(
      '/desktop/state/expenseTracker',
      data: expense('exp-contract-desktop', 'Contract desktop entry'),
    );
    expect(onDesktop.statusCode, 200);

    final back = engineFor(pairing, store);
    addTearDown(back.dispose);
    await back.start();
    await back.sync();
    expect(back.state.phase, SyncPhase.held, reason: '${back.state.issue?.code}: ${back.state.issue?.message}');
    expect(back.state.heldCount, 1);
    expect(descriptions(await desktopState(SyncDomain.expenseTracker)), isNot(contains('Contract offline snack')));

    await back.resolveHeld(send: true);
    expect(back.state.phase, SyncPhase.idle, reason: '${back.state.issue?.code}: ${back.state.issue?.message}');
    expect(back.state.issue, isNull);
    expect(
      descriptions(await desktopState(SyncDomain.expenseTracker)),
      containsAll(['Contract write', 'Contract desktop entry', 'Contract offline snack']),
    );
    expect(back.state.document(SyncDomain.expenseTracker), await desktopState(SyncDomain.expenseTracker));
  }, skip: skip);

  test('pair, mirror, edit, take over a different database, lose access', () async {
    final pairing = await pair(DeviceAccess.full);
    expect(pairing.device.access, DeviceAccess.full);
    final store = MemoryLocalStore();
    final engine = engineFor(pairing, store);
    await engine.start();
    await engine.sync();
    expect(engine.state.phase, SyncPhase.idle, reason: '${engine.state.issue?.code}: ${engine.state.issue?.message}');
    expect(engine.state.document(SyncDomain.settings), await desktopState(SyncDomain.settings));
    expect(engine.state.document(SyncDomain.expenseTracker), await desktopState(SyncDomain.expenseTracker));

    await engine.addExpense(
      ExpenseDraft(
        date: DateTime(2026, 12, 11),
        amount: 19.9,
        description: 'Contract lunch',
        category: 'DINING_OUT',
        expenseType: 'WANT',
      ),
    );
    await engine.sync();
    expect(engine.state.phase, SyncPhase.idle, reason: '${engine.state.issue?.code}: ${engine.state.issue?.message}');
    expect(engine.state.issue, isNull);
    expect(descriptions(await desktopState(SyncDomain.expenseTracker)), contains('Contract lunch'));
    expect(engine.state.document(SyncDomain.expenseTracker), await desktopState(SyncDomain.expenseTracker));

    await engine.deleteExpense('exp-groceries');
    await engine.sync();
    expect(engine.state.issue, isNull);
    expect(descriptions(await desktopState(SyncDomain.expenseTracker)), isNot(contains('Mock groceries')));

    // The same copy, as if it had come from another desktop database.
    final saved = await store.load();
    final before = {for (final domain in SyncDomain.values) domain: await desktopState(domain)};
    final foreign = MemoryLocalStore();
    await foreign.save(LocalSnapshot(instanceId: 'another-database', domains: saved.domains));
    final returning = engineFor(pairing, foreign);
    await returning.start();
    await returning.sync();
    expect(returning.state.phase, SyncPhase.conflict);

    final backupsBefore = (await control.get<Map<String, dynamic>>('/backups')).data!['count'] as int;
    await returning.resolveConflict(keepDesktop: false);
    expect(
      returning.state.phase,
      SyncPhase.idle,
      reason: '${returning.state.issue?.code}: ${returning.state.issue?.message}',
    );
    expect((await control.get<Map<String, dynamic>>('/backups')).data!['count'], backupsBefore + 1);
    for (final domain in SyncDomain.values) {
      expect(await desktopState(domain), before[domain], reason: '${domain.name} changed when it was written back.');
    }

    final viewOnly = await pair(DeviceAccess.read);
    final reader = DioDesktopApi(viewOnly);
    addTearDown(reader.close);
    expect((await reader.syncStatus()).instanceId, (await foreign.load()).instanceId);
    await expectLater(
      reader.patchState(SyncDomain.expenseTracker, deleteExpenseChangeset('exp-usd')),
      throwsA(isA<ApiException>().having((e) => e.isReadOnlyDevice, 'isReadOnlyDevice', isTrue)),
    );
    await expectLater(
      reader.createBackup(),
      throwsA(isA<ApiException>().having((e) => e.isReadOnlyDevice, 'isReadOnlyDevice', isTrue)),
    );

    await reader.unpair();
    await expectLater(
      reader.syncStatus(),
      throwsA(isA<ApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
    );

    await control.post<Object>('/revoke-all');
    await returning.sync();
    expect(returning.state.phase, SyncPhase.revoked);
    returning.dispose();
    engine.dispose();
  }, skip: skip);
}

/// Everything that was sent is stored as sent. The desktop may add defaults
/// and nulls for fields that were left out.
void _expectKept(Object? sent, Object? stored, String path) {
  if (sent is Map<dynamic, dynamic>) {
    expect(stored, isA<Map<dynamic, dynamic>>(), reason: path);
    for (final entry in sent.entries) {
      _expectKept(entry.value, (stored as Map<dynamic, dynamic>)[entry.key], '$path.${entry.key}');
    }
  } else if (sent is List<dynamic>) {
    expect(stored, isA<List<dynamic>>().having((l) => l.length, 'length', sent.length), reason: path);
    for (var i = 0; i < sent.length; i++) {
      _expectKept(sent[i], (stored as List<dynamic>)[i], '$path[$i]');
    }
  } else {
    expect(stored, sent, reason: path);
  }
}
