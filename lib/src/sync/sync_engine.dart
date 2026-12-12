import 'dart:async';

import '../api/desktop_api.dart';
import '../log.dart';
import 'changeset.dart';
import 'local_store.dart';
import 'sync_domain.dart';

enum SyncPhase {
  /// The copy on this device matches the last answer from the desktop.
  idle,
  syncing,

  /// The desktop cannot be reached; the saved copy is shown and edits wait.
  offline,

  /// This device holds data from another desktop database; the user picks which copy to keep.
  conflict,

  /// The desktop removed this device.
  revoked,
  failed,
}

/// Something the user should know about: a refused edit or a failed sync.
class SyncIssue {
  const SyncIssue(this.code, this.message);

  final String code;
  final String message;
}

class SyncState {
  const SyncState({
    required this.phase,
    required this.documents,
    required this.pendingCount,
    this.lastSyncedAt,
    this.issue,
  });

  final SyncPhase phase;
  final Map<SyncDomain, JsonMap?> documents;

  /// Edits made here that the desktop has not confirmed yet.
  final int pendingCount;
  final DateTime? lastSyncedAt;
  final SyncIssue? issue;

  JsonMap? document(SyncDomain domain) => documents[domain];

  static const empty = SyncState(phase: SyncPhase.idle, documents: {}, pendingCount: 0);
}

/// Thrown when an edit is attempted on a view-only device or while syncing is blocked.
class EditNotAllowed implements Exception {
  const EditNotAllowed();
}

/// Mirrors the desktop's five domains on this device and sends local edits.
///
/// The desktop is the source of truth. Edits are applied to the local copy
/// right away, queued, and sent in order; the copy is then read again from the
/// desktop. Two different histories are never merged: when the device holds
/// data from another desktop database, the user chooses which copy to keep.
class SyncEngine {
  SyncEngine({required this._api, required this._store, required this._canEdit, this.onState, DateTime Function()? now})
    : _now = now ?? DateTime.now;

  final DesktopApi _api;
  final LocalStore _store;
  final bool _canEdit;
  final DateTime Function() _now;
  final void Function(SyncState state)? onState;

  LocalSnapshot _snapshot = LocalSnapshot();
  SyncPhase _phase = SyncPhase.idle;
  SyncIssue? _issue;
  Future<void>? _running;
  bool _disposed = false;

  SyncState get state => SyncState(
    phase: _phase,
    documents: {for (final entry in _snapshot.domains.entries) entry.key: entry.value.data},
    pendingCount: _snapshot.outbox.length,
    lastSyncedAt: _snapshot.lastSyncedAt,
    issue: _issue,
  );

  /// Loads the saved copy so the app can show it before the desktop answers.
  Future<void> start() async {
    _snapshot = await _store.load();
    _emit();
  }

  void dispose() {
    _disposed = true;
    _api.close();
  }

  void dismissIssue() {
    _issue = null;
    _emit();
  }

  /// Sends queued edits and reads what changed. Concurrent calls share one run.
  Future<void> sync() => _running ??= _guarded(_synchronize).whenComplete(() => _running = null);

  Future<void> addExpense(ExpenseDraft draft) async {
    _requireEditing();
    final entity = expenseEntity(draft, id: newEntityId());
    final year = draft.date.year;
    final month = draft.date.month;
    final cache = _snapshot.domains[SyncDomain.expenseTracker]!;
    cache.data = withExpense(cache.data, entity, year: year, month: month, today: _now());
    await _queue(upsertExpenseChangeset(entity, year: year, month: month));
  }

  Future<void> deleteExpense(String id) async {
    _requireEditing();
    final cache = _snapshot.domains[SyncDomain.expenseTracker]!;
    if (cache.data == null) return;
    cache.data = withoutExpense(cache.data!, id);
    await _queue(deleteExpenseChangeset(id));
  }

  /// Settles a [SyncPhase.conflict].
  ///
  /// Keeping the desktop copy discards this device's copy and unsent edits.
  /// Keeping this device's copy replaces the desktop's data, and only after the
  /// desktop confirmed a backup of its database.
  Future<void> resolveConflict({required bool keepDesktop}) async {
    if (_phase != SyncPhase.conflict) return;
    if (keepDesktop) {
      _snapshot = LocalSnapshot();
      await _store.save(_snapshot);
      _phase = SyncPhase.idle;
      _issue = null;
      _emit();
      return sync();
    }
    if (!_canEdit) throw const EditNotAllowed();
    await _running;
    await (_running = _guarded(_replaceDesktop, fallback: SyncPhase.conflict).whenComplete(() => _running = null));
    if (_phase == SyncPhase.idle) await sync();
  }

  void _requireEditing() {
    if (!_canEdit || _phase == SyncPhase.revoked || _phase == SyncPhase.conflict) throw const EditNotAllowed();
  }

  Future<void> _queue(Changeset changeset) async {
    _snapshot.outbox.add(PendingChange(id: newEntityId(), domain: SyncDomain.expenseTracker, changeset: changeset));
    await _store.save(_snapshot);
    _emit();
    unawaited(sync());
  }

  Future<void> _synchronize() async {
    if (_phase == SyncPhase.revoked || _phase == SyncPhase.conflict) return;
    _setPhase(SyncPhase.syncing);

    final status = await _api.syncStatus();
    if (_snapshot.instanceId != status.instanceId) {
      if (_snapshot.instanceId != null && (_snapshot.hasData || _snapshot.outbox.isNotEmpty)) {
        log.warning('sync', 'The desktop database changed; waiting for the user to pick a copy.');
        _setPhase(SyncPhase.conflict);
        return;
      }
      _snapshot.instanceId = status.instanceId;
      _forgetRevisions();
    }

    await _sendPending();
    await _readChanged(status);
    _snapshot.lastSyncedAt = _now();
    await _store.save(_snapshot);
    _setPhase(SyncPhase.idle);
  }

  Future<void> _sendPending() async {
    while (_snapshot.outbox.isNotEmpty) {
      final change = _snapshot.outbox.first;
      var dropAll = !_canEdit;
      if (dropAll) {
        _issue = const SyncIssue(
          'read_only_device',
          'This device is paired as view only, so the change was not saved.',
        );
      } else {
        try {
          await _api.patchState(change.domain, change.changeset);
        } on ApiException catch (error) {
          if (!error.isRejectedChange && !error.isReadOnlyDevice) rethrow;
          log.warning('sync', 'The desktop refused a change: $error');
          _issue = SyncIssue(error.code, error.message);
          dropAll = error.isReadOnlyDevice;
        }
      }
      if (dropAll) {
        _snapshot.outbox.clear();
        _forgetRevisions();
      } else {
        _snapshot.outbox.removeAt(0);
        _snapshot.domains[change.domain]!.revision = null;
      }
      await _store.save(_snapshot);
    }
  }

  Future<void> _readChanged(SyncStatus status) async {
    for (final domain in SyncDomain.values) {
      final cache = _snapshot.domains[domain]!;
      if (cache.revision != null && cache.revision == status.domains[domain]?.revision) continue;
      final remote = await _api.state(domain);
      if (remote.instanceId != _snapshot.instanceId) {
        throw const ApiException('instance_changed', 'The desktop database changed while syncing.');
      }
      cache
        ..revision = remote.revision
        ..data = remote.data;
    }
  }

  Future<void> _replaceDesktop() async {
    _setPhase(SyncPhase.syncing);
    final status = await _api.syncStatus();
    await _api.createBackup();
    for (final domain in SyncDomain.values) {
      final data = _snapshot.domains[domain]!.data;
      if (data == null) continue;
      await _api.replaceState(domain, fullChangeset(domain, data, initialize: true));
    }
    log.info('sync', 'The desktop data was replaced with the copy on this device.');
    _snapshot.outbox.clear();
    _snapshot.instanceId = status.instanceId;
    _forgetRevisions();
    await _store.save(_snapshot);
    _issue = null;
    _setPhase(SyncPhase.idle);
  }

  void _forgetRevisions() {
    for (final cache in _snapshot.domains.values) {
      cache.revision = null;
    }
  }

  /// Runs [task] and maps its failure to a phase. [fallback] is the phase to
  /// return to after a failure that leaves the user's decision open.
  Future<void> _guarded(Future<void> Function() task, {SyncPhase? fallback}) async {
    try {
      await task();
    } on ApiException catch (error) {
      if (error.isUnauthorized) {
        log.warning('sync', 'The desktop no longer accepts this device.');
        _setPhase(SyncPhase.revoked);
      } else if (error.isUnreachable && fallback == null) {
        _setPhase(SyncPhase.offline);
      } else {
        log.error('sync', 'Syncing failed: $error');
        _issue = SyncIssue(error.code, error.message);
        _setPhase(fallback ?? SyncPhase.failed);
      }
    } on Object catch (error, stack) {
      log.error('sync', 'Syncing failed unexpectedly.', error);
      assert(() {
        log.error('sync', '$error\n$stack');
        return true;
      }());
      _issue = const SyncIssue('unexpected', 'Syncing failed unexpectedly.');
      _setPhase(fallback ?? SyncPhase.failed);
    }
  }

  void _setPhase(SyncPhase phase) {
    _phase = phase;
    _emit();
  }

  void _emit() {
    if (!_disposed) onState?.call(state);
  }
}
