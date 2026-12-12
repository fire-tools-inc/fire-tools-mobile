import 'package:fire_tools_mobile/src/api/desktop_api.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/sync/changeset.dart';
import 'package:fire_tools_mobile/src/sync/local_store.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:fire_tools_mobile/src/sync/sync_engine.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_desktop.dart';

void main() {
  late FakeDesktop desktop;
  late MemoryLocalStore store;

  setUp(() {
    desktop = FakeDesktop()..seedAll();
    store = MemoryLocalStore();
  });

  Future<SyncEngine> engineFor({DeviceAccess access = DeviceAccess.full, List<SyncState>? states}) async {
    final pairing = desktop.issuePairing(access: access);
    final engine = SyncEngine(
      api: FakeDesktopApi(desktop, pairing),
      store: store,
      canEdit: pairing.canEdit,
      now: () => fixedNow,
      onState: states?.add,
    );
    await engine.start();
    return engine;
  }

  final draft = ExpenseDraft(
    date: DateTime(2026, 12, 11),
    amount: 19.9,
    description: 'Mock lunch',
    category: 'DINING_OUT',
    expenseType: 'WANT',
  );

  List<String> writes() => desktop.calls.where((c) => !c.startsWith('GET')).toList();

  group('mirroring the desktop', () {
    test('the first sync copies every domain and remembers it', () async {
      final states = <SyncState>[];
      final engine = await engineFor(states: states);
      await engine.sync();

      expect(engine.state.phase, SyncPhase.idle);
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Mock Household');
      expect(engine.state.document(SyncDomain.calculator), isNull);
      expect(engine.state.lastSyncedAt, fixedNow);
      expect(states.map((s) => s.phase), containsAllInOrder([SyncPhase.syncing, SyncPhase.idle]));
      expect(writes(), isEmpty);

      final saved = await store.load();
      expect(saved.instanceId, 'instance-a');
      expect(saved.domains[SyncDomain.netWorth]!.data, desktop.data[SyncDomain.netWorth]);
    });

    test('a later sync reads only the domains whose revision changed', () async {
      final engine = await engineFor();
      await engine.sync();
      desktop.calls.clear();
      desktop.write(SyncDomain.settings, settingsDocument(privacyMode: true));

      await engine.sync();

      expect(desktop.calls, ['GET /sync/status', 'GET /state/settings']);
      expect(engine.state.document(SyncDomain.settings)!['privacyMode'], isTrue);
    });

    test('the saved copy is shown when the desktop is unreachable, and syncing recovers', () async {
      await (await engineFor()).sync();
      desktop.reachable = false;

      final engine = await engineFor();
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Mock Household');
      await engine.sync();
      expect(engine.state.phase, SyncPhase.offline);
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Mock Household');

      desktop.reachable = true;
      await engine.sync();
      expect(engine.state.phase, SyncPhase.idle);
    });

    test('a device the desktop removed stops syncing and keeps its copy', () async {
      final engine = await engineFor();
      await engine.sync();
      desktop.removeAllDevices();
      desktop.calls.clear();

      await engine.sync();
      expect(engine.state.phase, SyncPhase.revoked);
      expect(engine.state.document(SyncDomain.settings), isNotNull);

      await engine.sync();
      expect(desktop.calls, ['GET /sync/status']);
    });

    test('a database replaced in the middle of a sync fails that sync instead of mixing copies', () async {
      final engine = await engineFor();
      await engine.sync();
      desktop.write(SyncDomain.settings, settingsDocument());
      final api = _StateInstanceMismatch(desktop, desktop.issuePairing());
      final broken = SyncEngine(api: api, store: store, canEdit: true, now: () => fixedNow);
      await broken.start();
      await broken.sync();

      expect(broken.state.phase, SyncPhase.failed);
      expect(broken.state.issue!.code, 'instance_changed');
    });

    test('concurrent sync calls share one run', () async {
      final engine = await engineFor();
      await Future.wait([engine.sync(), engine.sync(), engine.sync()]);
      expect(desktop.calls.where((c) => c == 'GET /sync/status'), hasLength(1));
    });
  });

  group('editing', () {
    test('an added expense shows at once, reaches the desktop and comes back confirmed', () async {
      final engine = await engineFor();
      await engine.sync();

      await engine.addExpense(draft);
      await engine.sync();

      final sent = desktop.patches.single;
      final entity = ((sent['upsert'] as Map)['expenses'] as List).single as Map;
      expect(entity, containsPair('description', 'Mock lunch'));
      expect(entity, containsPair('amount', 19.9));
      expect(entity, containsPair('date', '2026-12-11'));
      expect(entity, containsPair('year', 2026));
      expect(entity, containsPair('month', 12));
      expect(entity, containsPair('type', 'expense'));
      expect(entity, containsPair('isRecurring', false));
      expect(entity['id'], startsWith('mob-'));

      expect(desktop.expenses(2026, 12).map((e) => e['description']), contains('Mock lunch'));
      expect(engine.state.pendingCount, 0);
      expect(engine.state.document(SyncDomain.expenseTracker), desktop.data[SyncDomain.expenseTracker]);
    });

    test('edits made offline are kept across restarts and sent in order', () async {
      final first = await engineFor();
      await first.sync();
      desktop.reachable = false;
      await first.addExpense(draft);
      await first.deleteExpense('exp-groceries');
      await first.sync();
      expect(first.state.phase, SyncPhase.offline);
      expect(first.state.pendingCount, 2);

      final restarted = await engineFor();
      expect(restarted.state.pendingCount, 2);
      final shown = _descriptions(restarted.state.document(SyncDomain.expenseTracker)!, 2026, 12);
      expect(shown, contains('Mock lunch'));
      expect(shown, isNot(contains('Mock groceries')));

      desktop.reachable = true;
      await restarted.sync();

      expect(writes(), ['PATCH /state/expenseTracker', 'PATCH /state/expenseTracker']);
      expect(desktop.patches.first.keys, ['upsert']);
      expect(desktop.patches.last, deleteExpenseChangeset('exp-groceries'));
      expect(restarted.state.pendingCount, 0);
      final onDesktop = desktop.expenses(2026, 12).map((e) => e['description']);
      expect(onDesktop, contains('Mock lunch'));
      expect(onDesktop, isNot(contains('Mock groceries')));
    });

    test('an expense in a month the desktop does not have yet creates that month', () async {
      final engine = await engineFor();
      await engine.sync();
      await engine.addExpense(
        ExpenseDraft(
          date: DateTime(2027, 1, 2),
          amount: 5,
          description: 'Mock coffee',
          category: 'DINING_OUT',
          expenseType: 'WANT',
        ),
      );
      await engine.sync();
      expect(desktop.expenses(2027, 1).single['description'], 'Mock coffee');
    });

    test('a change the desktop refuses is dropped, reported, and the copy is read again', () async {
      final engine = await engineFor();
      await engine.sync();
      desktop.reachable = false;
      await engine.addExpense(draft);
      await engine.sync();
      desktop
        ..reachable = true
        ..failNextWrite = const ApiException('invalid_body', 'Mock: the amount is not valid.', status: 400);

      await engine.sync();

      expect(engine.state.phase, SyncPhase.idle);
      expect(engine.state.pendingCount, 0);
      expect(engine.state.issue!.code, 'invalid_body');
      expect(engine.state.issue!.message, 'Mock: the amount is not valid.');
      expect(_descriptions(engine.state.document(SyncDomain.expenseTracker)!, 2026, 12), isNot(contains('Mock lunch')));

      engine.dismissIssue();
      expect(engine.state.issue, isNull);
    });

    test('a server error keeps the change queued for the next sync', () async {
      final engine = await engineFor();
      await engine.sync();
      desktop.failNextWrite = const ApiException('internal_error', 'Mock failure', status: 500);
      await engine.addExpense(draft);
      await engine.sync();

      expect(engine.state.phase, SyncPhase.failed);
      expect(engine.state.pendingCount, 1);

      await engine.sync();
      expect(engine.state.phase, SyncPhase.idle);
      expect(engine.state.pendingCount, 0);
      expect(desktop.expenses(2026, 12).map((e) => e['description']), contains('Mock lunch'));
    });

    test('a view-only device cannot edit and never writes', () async {
      final engine = await engineFor(access: DeviceAccess.read);
      await engine.sync();

      await expectLater(engine.addExpense(draft), throwsA(isA<EditNotAllowed>()));
      await expectLater(engine.deleteExpense('exp-groceries'), throwsA(isA<EditNotAllowed>()));
      await engine.sync();

      expect(writes(), isEmpty);
      expect(engine.state.pendingCount, 0);
      expect(engine.state.document(SyncDomain.expenseTracker), desktop.data[SyncDomain.expenseTracker]);
    });

    test('edits queued with full access are discarded when the device is paired again as view only', () async {
      final full = await engineFor();
      await full.sync();
      desktop.reachable = false;
      await full.addExpense(draft);
      await full.sync();
      desktop.reachable = true;

      final viewOnly = await engineFor(access: DeviceAccess.read);
      await viewOnly.sync();

      expect(writes(), isEmpty);
      expect(viewOnly.state.pendingCount, 0);
      expect(viewOnly.state.issue!.code, 'read_only_device');
      expect(viewOnly.state.document(SyncDomain.expenseTracker), desktop.data[SyncDomain.expenseTracker]);
    });
  });

  group('a different desktop database', () {
    Future<SyncEngine> conflicted({DeviceAccess access = DeviceAccess.full}) async {
      final first = await engineFor();
      await first.sync();
      desktop
        ..instanceId = 'instance-b'
        ..write(SyncDomain.settings, {...settingsDocument(), 'accountName': 'Other Mock Household'})
        ..write(SyncDomain.calculator, {'initialSavings': 1})
        ..calls.clear();
      final engine = await engineFor(access: access);
      await engine.sync();
      return engine;
    }

    test('asks which copy to keep and changes nothing meanwhile', () async {
      final engine = await conflicted();

      expect(engine.state.phase, SyncPhase.conflict);
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Mock Household');
      expect(desktop.calls, ['GET /sync/status']);
      await expectLater(engine.addExpense(draft), throwsA(isA<EditNotAllowed>()));

      await engine.sync();
      expect(desktop.calls, ['GET /sync/status']);
    });

    test('desktop first: the copy on the device is replaced and nothing is written', () async {
      final engine = await conflicted();
      await engine.resolveConflict(keepDesktop: true);

      expect(engine.state.phase, SyncPhase.idle);
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Other Mock Household');
      expect(engine.state.document(SyncDomain.calculator), {'initialSavings': 1});
      expect(writes(), isEmpty);
      expect((await store.load()).instanceId, 'instance-b');
    });

    test('mobile first: the desktop is backed up, then replaced domain by domain', () async {
      final engine = await conflicted();
      final phoneCopy = {for (final d in SyncDomain.values) d: engine.state.document(d)};
      desktop.afterReplace[SyncDomain.settings] = phoneCopy[SyncDomain.settings]!;

      await engine.resolveConflict(keepDesktop: false);

      expect(writes(), [
        'POST /device/backups',
        'PUT /state/settings',
        'PUT /state/assetAllocation',
        'PUT /state/expenseTracker',
        'PUT /state/netWorth',
      ]);
      expect(desktop.backups, 1);
      for (final domain in desktop.replacements.keys) {
        expect(
          desktop.replacements[domain],
          fullChangeset(domain, phoneCopy[domain]!, initialize: true),
          reason: domain.name,
        );
      }
      expect(desktop.data[SyncDomain.calculator], {
        'initialSavings': 1,
      }, reason: 'A domain the device has no copy of is left alone.');
      expect(engine.state.phase, SyncPhase.idle);
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Mock Household');
      expect((await store.load()).instanceId, 'instance-b');
    });

    test('mobile first without a backup replaces nothing and asks again', () async {
      final engine = await conflicted();
      desktop.backupWorks = false;

      await engine.resolveConflict(keepDesktop: false);

      expect(writes(), ['POST /device/backups']);
      expect(desktop.replacements, isEmpty);
      expect(engine.state.phase, SyncPhase.conflict);
      expect(engine.state.issue!.code, 'backup_failed');
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Mock Household');
    });

    test('mobile first while the desktop is unreachable keeps the question open', () async {
      final engine = await conflicted();
      desktop.reachable = false;

      await engine.resolveConflict(keepDesktop: false);

      expect(engine.state.phase, SyncPhase.conflict);
      expect(engine.state.issue!.code, 'network');
      expect(desktop.replacements, isEmpty);
    });

    test('a view-only device can only take the desktop copy', () async {
      final engine = await conflicted(access: DeviceAccess.read);
      expect(engine.state.phase, SyncPhase.conflict);

      await expectLater(engine.resolveConflict(keepDesktop: false), throwsA(isA<EditNotAllowed>()));
      expect(writes(), isEmpty);

      await engine.resolveConflict(keepDesktop: true);
      expect(engine.state.document(SyncDomain.settings)!['accountName'], 'Other Mock Household');
      expect(writes(), isEmpty);
    });

    test('a device with nothing saved simply adopts the new database', () async {
      desktop.instanceId = 'instance-b';
      final engine = await engineFor();
      await engine.sync();
      expect(engine.state.phase, SyncPhase.idle);
      expect((await store.load()).instanceId, 'instance-b');
    });
  });
}

List<Object?> _descriptions(JsonMap document, int year, int month) => [
  for (final y in document['years'] as List)
    if ((y as Map)['year'] == year)
      for (final m in y['months'] as List)
        if ((m as Map)['month'] == month)
          for (final e in m['expenses'] as List) (e as Map)['description'],
];

/// A desktop whose database is replaced between the status call and a state call.
class _StateInstanceMismatch extends FakeDesktopApi {
  _StateInstanceMismatch(super.desktop, super.pairing);

  @override
  Future<DomainState> state(SyncDomain domain) async {
    final state = await super.state(domain);
    return DomainState(instanceId: 'instance-replaced', revision: state.revision, data: state.data);
  }
}
