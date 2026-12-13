import 'dart:io';

import 'package:fire_tools_mobile/src/sync/changeset.dart';
import 'package:fire_tools_mobile/src/sync/local_store.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_desktop.dart';

void main() {
  late Directory directory;
  late FileLocalStore store;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('fire-tools-store-test');
    store = FileLocalStore(() async => directory);
  });

  tearDown(() => directory.deleteSync(recursive: true));

  LocalSnapshot snapshot() => LocalSnapshot(
    instanceId: 'instance-a',
    domains: {
      SyncDomain.settings: DomainCache(revision: 4, data: settingsDocument()),
      SyncDomain.expenseTracker: DomainCache(baseRevision: 9, data: cashflowDocument()),
    },
    outbox: [
      PendingChange(id: 'mob-1', domain: SyncDomain.expenseTracker, changeset: deleteExpenseChangeset('exp-groceries')),
    ],
    lastSyncedAt: fixedNow,
  );

  test('starts empty', () async {
    final loaded = await store.load();
    expect(loaded.instanceId, isNull);
    expect(loaded.hasData, isFalse);
    expect(loaded.outbox, isEmpty);
    expect(loaded.domains.keys, SyncDomain.values);
  });

  test('keeps documents, revisions and queued edits across a restart', () async {
    await store.save(snapshot());
    final loaded = await FileLocalStore(() async => directory).load();

    expect(loaded.instanceId, 'instance-a');
    expect(loaded.domains[SyncDomain.settings]!.revision, 4);
    expect(loaded.domains[SyncDomain.settings]!.data, settingsDocument());
    expect(loaded.domains[SyncDomain.settings]!.baseRevision, 4);
    expect(loaded.domains[SyncDomain.expenseTracker]!.revision, isNull);
    expect(loaded.domains[SyncDomain.expenseTracker]!.baseRevision, 9);
    expect(loaded.domains[SyncDomain.netWorth]!.data, isNull);
    expect(loaded.outbox.single.id, 'mob-1');
    expect(loaded.outbox.single.changeset, deleteExpenseChangeset('exp-groceries'));
    expect(loaded.lastSyncedAt!.isAtSameMomentAs(fixedNow), isTrue);
  });

  test('leaves no temporary file behind', () async {
    await store.save(snapshot());
    expect(directory.listSync().map((f) => f.uri.pathSegments.last), [FileLocalStore.fileName]);
  });

  test('an unreadable file is treated as empty so the desktop copy is read again', () async {
    File('${directory.path}/${FileLocalStore.fileName}').writeAsStringSync('{"instanceId": "instance-a", "domains": ');
    final loaded = await store.load();
    expect(loaded.instanceId, isNull);
    expect(loaded.hasData, isFalse);
  });

  test('a copy saved before base revisions takes the revision it was read at', () {
    final loaded = LocalSnapshot.fromJson({
      'domains': {
        'expenseTracker': {'revision': 6, 'data': cashflowDocument()},
        'netWorth': {'revision': null, 'data': netWorthDocument()},
      },
    });
    expect(loaded.domains[SyncDomain.expenseTracker]!.baseRevision, 6);
    expect(loaded.domains[SyncDomain.netWorth]!.baseRevision, isNull);
  });

  test('skips queued edits it cannot understand instead of failing', () async {
    final loaded = LocalSnapshot.fromJson({
      'outbox': [
        {'id': 'mob-1', 'domain': 'expenseTracker', 'changeset': <String, dynamic>{}},
        {'id': 'mob-2', 'domain': 'unknownDomain', 'changeset': <String, dynamic>{}},
        'not a change',
      ],
    });
    expect(loaded.outbox.map((c) => c.id), ['mob-1']);
  });

  test('clear removes everything', () async {
    await store.save(snapshot());
    await store.clear();
    expect(directory.listSync(), isEmpty);
    expect((await store.load()).hasData, isFalse);
    await store.clear();
  });
}
