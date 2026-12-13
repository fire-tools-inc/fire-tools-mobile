import 'dart:convert';
import 'dart:io';

import '../api/desktop_api.dart';
import '../log.dart';
import 'changeset.dart';
import 'sync_domain.dart';

/// The copy of one domain kept on this device.
class DomainCache {
  DomainCache({this.revision, int? baseRevision, this.data}) : baseRevision = baseRevision ?? revision;

  /// Desktop revision [data] was read at; null forces a fresh read.
  int? revision;

  /// Last desktop revision this device read or wrote, which the edits waiting
  /// in the outbox build on. Null when it is not known.
  int? baseRevision;
  JsonMap? data;
}

/// An edit made on this device that the desktop has not confirmed yet.
class PendingChange {
  const PendingChange({required this.id, required this.domain, required this.changeset});

  final String id;
  final SyncDomain domain;
  final Changeset changeset;

  static PendingChange? fromJson(Object? json) {
    if (json is! Map) return null;
    final domain = SyncDomain.fromWire(json['domain']);
    if (json['id'] is! String || domain == null || json['changeset'] is! Map) return null;
    return PendingChange(
      id: json['id'] as String,
      domain: domain,
      changeset: Map<String, dynamic>.from(json['changeset'] as Map),
    );
  }

  Map<String, Object?> toJson() => {'id': id, 'domain': domain.wireName, 'changeset': changeset};
}

/// Everything this device keeps about the desktop's data.
class LocalSnapshot {
  LocalSnapshot({
    this.instanceId,
    Map<SyncDomain, DomainCache>? domains,
    List<PendingChange>? outbox,
    this.lastSyncedAt,
  }) : domains = {for (final domain in SyncDomain.values) domain: domains?[domain] ?? DomainCache()},
       outbox = outbox ?? [];

  /// Id of the desktop database the copy came from.
  String? instanceId;
  final Map<SyncDomain, DomainCache> domains;
  final List<PendingChange> outbox;
  DateTime? lastSyncedAt;

  bool get hasData => domains.values.any((cache) => cache.data != null);

  static LocalSnapshot fromJson(Object? json) {
    if (json is! Map) return LocalSnapshot();
    final rawDomains = json['domains'];
    final domains = <SyncDomain, DomainCache>{};
    if (rawDomains is Map) {
      for (final domain in SyncDomain.values) {
        final entry = rawDomains[domain.wireName];
        if (entry is! Map) continue;
        domains[domain] = DomainCache(
          revision: entry['revision'] is int ? entry['revision'] as int : null,
          baseRevision: entry['baseRevision'] is int ? entry['baseRevision'] as int : null,
          data: entry['data'] is Map ? Map<String, dynamic>.from(entry['data'] as Map) : null,
        );
      }
    }
    final rawOutbox = json['outbox'];
    return LocalSnapshot(
      instanceId: json['instanceId'] is String ? json['instanceId'] as String : null,
      domains: domains,
      outbox: rawOutbox is List ? rawOutbox.map(PendingChange.fromJson).nonNulls.toList() : null,
      lastSyncedAt: json['lastSyncedAt'] is String ? DateTime.tryParse(json['lastSyncedAt'] as String) : null,
    );
  }

  Map<String, Object?> toJson() => {
    'instanceId': instanceId,
    'domains': {
      for (final entry in domains.entries)
        entry.key.wireName: {
          'revision': entry.value.revision,
          'baseRevision': entry.value.baseRevision,
          'data': entry.value.data,
        },
    },
    'outbox': [for (final change in outbox) change.toJson()],
    'lastSyncedAt': lastSyncedAt?.toUtc().toIso8601String(),
  };
}

abstract interface class LocalStore {
  Future<LocalSnapshot> load();
  Future<void> save(LocalSnapshot snapshot);
  Future<void> clear();
}

/// One JSON file in the app's private storage, replaced atomically on every save.
class FileLocalStore implements LocalStore {
  FileLocalStore(this._directory);

  static const fileName = 'fire-tools-state.json';
  final Future<Directory> Function() _directory;

  Future<File> _file() async => File('${(await _directory()).path}/$fileName');

  @override
  Future<LocalSnapshot> load() async {
    final file = await _file();
    try {
      if (!await file.exists()) return LocalSnapshot();
      return LocalSnapshot.fromJson(jsonDecode(await file.readAsString()));
    } on Object catch (error) {
      // The desktop holds the data of record; an unreadable copy is read again from it.
      log.error('local-store', 'The saved copy is unreadable and will be loaded from the desktop again.', error);
      return LocalSnapshot();
    }
  }

  @override
  Future<void> save(LocalSnapshot snapshot) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final temporary = File('${file.path}.tmp');
    await temporary.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
    await temporary.rename(file.path);
  }

  @override
  Future<void> clear() async {
    final file = await _file();
    for (final target in [file, File('${file.path}.tmp')]) {
      if (await target.exists()) await target.delete();
    }
  }
}

class MemoryLocalStore implements LocalStore {
  MemoryLocalStore([LocalSnapshot? snapshot]) : _json = jsonEncode((snapshot ?? LocalSnapshot()).toJson());

  String _json;

  @override
  Future<LocalSnapshot> load() async => LocalSnapshot.fromJson(jsonDecode(_json));

  @override
  Future<void> save(LocalSnapshot snapshot) async => _json = jsonEncode(snapshot.toJson());

  @override
  Future<void> clear() async => _json = jsonEncode(LocalSnapshot().toJson());
}
