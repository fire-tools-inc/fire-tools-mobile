import 'dart:async';

import '../api/desktop_api.dart';
import '../log.dart';
import 'changeset.dart';
import 'local_store.dart';
import 'sync_domain.dart';

/// How the last sync run ended. It stays while the next run is in progress
/// ([SyncState.busy]), so a retry does not hide what the user was told.
enum SyncPhase {
  /// The copy on this device matches the last answer from the desktop.
  idle,

  /// The desktop cannot be reached; the saved copy is shown and edits wait.
  offline,

  /// The desktop's data changed since this device last read it, so edits made
  /// here were not sent; the user sends them anyway or discards them.
  held,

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
    this.busy = false,
    this.heldCount = 0,
    this.pendingExpenseIds = const {},
    this.lastSyncedAt,
    this.issue,
  });

  final SyncPhase phase;

  /// A sync run is in progress.
  final bool busy;
  final Map<SyncDomain, JsonMap?> documents;

  /// Edits made here that the desktop has not confirmed yet.
  final int pendingCount;

  /// How many of them wait for the user's decision in [SyncPhase.held].
  final int heldCount;

  /// Expenses added here that the desktop has not confirmed yet.
  final Set<String> pendingExpenseIds;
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
/// desktop. Queued edits are sent by themselves only while the desktop still
/// holds the revision they were made on; otherwise the user decides. Two
/// different histories are never merged: when the device holds data from
/// another desktop database, the user chooses which copy to keep.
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
  bool _busy = false;
  bool _disposed = false;

  /// Domains whose queued edits wait for the user's decision.
  Set<SyncDomain> _held = const {};

  /// The user chose to send held edits on top of the desktop's changes; used by the next run.
  bool _sendHeld = false;

  SyncState get state => SyncState(
    phase: _phase,
    busy: _busy,
    documents: {for (final entry in _snapshot.domains.entries) entry.key: entry.value.data},
    pendingCount: _snapshot.outbox.length,
    heldCount: _phase == SyncPhase.held ? _snapshot.outbox.where((change) => _held.contains(change.domain)).length : 0,
    pendingExpenseIds: {for (final change in _snapshot.outbox) ...upsertedExpenseIds(change.changeset)},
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

  /// Settles a [SyncPhase.held].
  ///
  /// Sending merges the held edits into what the desktop holds now. Discarding
  /// drops them and reads the desktop's data again.
  Future<void> resolveHeld({required bool send}) async {
    await _running;
    if (_phase != SyncPhase.held) return;
    if (send) {
      _sendHeld = true;
    } else {
      _snapshot.outbox.removeWhere((change) => _held.contains(change.domain));
      for (final domain in _held) {
        _snapshot.domains[domain]!.revision = null;
      }
      await _store.save(_snapshot);
      log.info('sync', 'Edits made on this device were discarded: the desktop changed in the meantime.');
      _held = const {};
      _setPhase(SyncPhase.idle);
    }
    return sync();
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
    final failure = _phase == SyncPhase.failed ? _issue : null;
    final sendHeld = _sendHeld;

    final status = await _api.syncStatus();
    _sendHeld = false;
    if (_snapshot.instanceId != status.instanceId) {
      if (_snapshot.instanceId != null && (_snapshot.hasData || _snapshot.outbox.isNotEmpty)) {
        log.warning('sync', 'The desktop database changed; waiting for the user to pick a copy.');
        _held = const {};
        _setPhase(SyncPhase.conflict);
        return;
      }
      _snapshot.instanceId = status.instanceId;
      _forgetRevisions();
    }

    _held = await _sendPending(status, sendHeld: sendHeld);
    await _readChanged(status);
    _snapshot.lastSyncedAt = _now();
    await _store.save(_snapshot);
    if (identical(_issue, failure)) _issue = null;
    _setPhase(_held.isEmpty ? SyncPhase.idle : SyncPhase.held);
  }

  /// Sends the queued edits in order and returns the domains whose edits were
  /// held back because the desktop no longer holds the revision they build on.
  Future<Set<SyncDomain>> _sendPending(SyncStatus status, {required bool sendHeld}) async {
    final remote = {for (final entry in status.domains.entries) entry.key: entry.value.revision};
    final held = <SyncDomain>{};
    var next = 0;
    while (next < _snapshot.outbox.length) {
      final change = _snapshot.outbox[next];
      final cache = _snapshot.domains[change.domain]!;
      var dropAll = !_canEdit;
      if (dropAll) {
        _issue = const SyncIssue(
          'read_only_device',
          'This device is paired as view only, so the change was not saved.',
        );
      } else {
        final base = cache.baseRevision;
        if (base != null && base != remote[change.domain]) {
          if (!sendHeld) {
            if (held.add(change.domain)) {
              log.warning('sync', 'The desktop changed ${change.domain.wireName}; edits made here wait for the user.');
            }
            next += 1;
            continue;
          }
          cache.baseRevision = remote[change.domain];
        }
        try {
          final written = await _api.patchState(change.domain, change.changeset);
          remote[change.domain] = written.revision;
          // A write by someone else between the status and this one keeps the rest of the queue back.
          if (cache.baseRevision == null || written.previousRevision == cache.baseRevision) {
            cache.baseRevision = written.revision;
          }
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
        held.clear();
      } else {
        _snapshot.outbox.removeAt(next);
        cache.revision = null;
      }
      await _store.save(_snapshot);
    }
    return held;
  }

  Future<void> _readChanged(SyncStatus status) async {
    for (final domain in SyncDomain.values) {
      // Reading would erase the held edits from the copy on screen.
      if (_held.contains(domain)) continue;
      final cache = _snapshot.domains[domain]!;
      if (cache.revision != null && cache.revision == status.domains[domain]?.revision) continue;
      final remote = await _api.state(domain);
      if (remote.instanceId != _snapshot.instanceId) {
        throw const ApiException('instance_changed', 'The desktop database changed while syncing.');
      }
      cache
        ..revision = remote.revision
        ..baseRevision = remote.revision
        ..data = remote.data;
    }
  }

  Future<void> _replaceDesktop() async {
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
      cache
        ..revision = null
        ..baseRevision = null;
    }
  }

  /// Runs [task] and maps its failure to a phase. [fallback] is the phase to
  /// return to after a failure that leaves the user's decision open.
  Future<void> _guarded(Future<void> Function() task, {SyncPhase? fallback}) async {
    _busy = true;
    _emit();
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
    } finally {
      _busy = false;
      _emit();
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
