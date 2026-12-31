import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../api/desktop_api.dart';
import '../api/mac_opener.dart';
import '../log.dart';
import '../pairing/desktop_address.dart';
import '../pairing/pairing.dart';
import '../sync/changeset.dart';
import '../sync/local_store.dart';
import '../sync/sync_engine.dart';
import '../update/app_updates.dart';

/// Everything the app needs from outside; tests replace it with fakes.
class AppDependencies {
  const AppDependencies({
    required this.pairingStore,
    required this.localStore,
    required this.pairingApi,
    required this.apiFactory,
    this.macOpener = MacOpener.new,
    this.reverseName = reverseDnsName,
    this.updates,
    this.now = DateTime.now,
    this.pollInterval = const Duration(seconds: 5),
  });

  factory AppDependencies.production() => AppDependencies(
    pairingStore: SecurePairingStore(installDirectory: Platform.isIOS ? getApplicationSupportDirectory : null),
    localStore: FileLocalStore(getApplicationSupportDirectory),
    pairingApi: const DioPairingApi(),
    apiFactory: DioDesktopApi.new,
    updates: Platform.isAndroid ? PlatformAppUpdates() : null,
  );

  final PairingStore pairingStore;
  final LocalStore localStore;
  final PairingApi pairingApi;
  final DesktopApiFactory apiFactory;
  final MacOpener Function(Uri helper) macOpener;
  final ReverseName reverseName;

  /// Null where the app cannot update itself.
  final AppUpdates? updates;
  final DateTime Function() now;

  /// How often the desktop is asked for changes while the app is in front.
  final Duration pollInterval;
}

final dependenciesProvider = Provider<AppDependencies>(
  (ref) => throw StateError('dependenciesProvider must be overridden at startup.'),
);

enum AppStage { loading, unpaired, paired }

class AppState {
  const AppState({required this.stage, this.pairing, this.sync = SyncState.empty});

  final AppStage stage;
  final Pairing? pairing;
  final SyncState sync;

  bool get canEdit => pairing?.canEdit ?? false;
}

final appControllerProvider = NotifierProvider<AppController, AppState>(AppController.new);

class AppController extends Notifier<AppState> {
  SyncEngine? _engine;
  DesktopApi? _api;
  Timer? _poll;
  bool _foreground = true;

  AppDependencies get _deps => ref.read(dependenciesProvider);

  @override
  AppState build() {
    ref.onDispose(_detach);
    unawaited(_load());
    return const AppState(stage: AppStage.loading);
  }

  Future<void> _load() async {
    final pairing = await _deps.pairingStore.load();
    if (!ref.mounted) return;
    if (pairing == null) {
      state = const AppState(stage: AppStage.unpaired);
    } else {
      await _attach(pairing);
    }
  }

  Future<void> _attach(Pairing pairing) async {
    _detach();
    late final DesktopApi api;
    api = _deps.apiFactory(
      pairing,
      onPairingChanged: (next) {
        if (identical(_api, api)) _pairingChanged(next);
      },
    );
    _api = api;
    final engine = SyncEngine(
      api: api,
      store: _deps.localStore,
      canEdit: pairing.canEdit,
      now: _deps.now,
      onState: (sync) {
        if (ref.mounted && state.pairing != null) {
          state = AppState(stage: AppStage.paired, pairing: state.pairing, sync: sync);
        }
      },
    );
    _engine = engine;
    await engine.start();
    if (!ref.mounted) return;
    state = AppState(stage: AppStage.paired, pairing: pairing, sync: engine.state);
    _poll = Timer.periodic(_deps.pollInterval, (_) {
      if (_foreground) unawaited(engine.sync());
    });
    unawaited(engine.sync());
  }

  /// The desktop is reached at another address, or listed its addresses again.
  void _pairingChanged(Pairing next) {
    unawaited(
      _deps.pairingStore.save(next).catchError((Object error) {
        log.error('pairing', 'The addresses of the desktop could not be saved.', error);
      }),
    );
    if (ref.mounted && state.pairing != null) state = AppState(stage: state.stage, pairing: next, sync: state.sync);
  }

  void _detach() {
    _poll?.cancel();
    _poll = null;
    _engine?.dispose();
    _engine = null;
    _api = null;
  }

  /// Exchanges a pairing code for a device token and starts syncing.
  /// Throws [ApiException] when the desktop refuses or cannot be reached.
  Future<void> pair(DesktopAddress desktop, String code, String deviceName) async {
    final pairing = await _deps.pairingApi.claim(desktop, code, deviceName);
    await _deps.pairingStore.save(pairing);
    log.info('pairing', 'Paired with a desktop (${pairing.device.access.name} access).');
    if (ref.mounted) await _attach(pairing);
  }

  /// Removes the pairing on the desktop and erases everything saved here.
  /// Returns false when the desktop could not be told.
  Future<bool> unpair() async {
    var told = false;
    try {
      await _api?.unpair();
      told = true;
    } on ApiException catch (error) {
      told = error.isUnauthorized;
      if (!told) log.warning('pairing', 'The desktop could not be told about the unpairing: $error');
    }
    await _forget(eraseData: true);
    return told;
  }

  /// Leaves a removed pairing behind. The saved copy is kept unless [eraseData].
  Future<void> forgetPairing({required bool eraseData}) => _forget(eraseData: eraseData);

  Future<void> _forget({required bool eraseData}) async {
    _detach();
    if (eraseData) await _deps.localStore.clear();
    await _deps.pairingStore.clear();
    if (ref.mounted) state = const AppState(stage: AppStage.unpaired);
  }

  /// Polling stops while the app is in the background.
  void setForeground(bool foreground) {
    final resumed = foreground && !_foreground;
    _foreground = foreground;
    if (resumed) unawaited(_engine?.sync());
  }

  Future<void> syncNow() async => _engine?.sync();

  Future<void> addExpense(ExpenseDraft draft) async => _engine?.addExpense(draft);

  Future<void> deleteExpense(String id) async => _engine?.deleteExpense(id);

  Future<void> resolveConflict({required bool keepDesktop}) async => _engine?.resolveConflict(keepDesktop: keepDesktop);

  /// Sends the edits held back because the desktop changed, or discards them.
  Future<void> resolveHeld({required bool send}) async => _engine?.resolveHeld(send: send);

  void dismissIssue() => _engine?.dismissIssue();
}
