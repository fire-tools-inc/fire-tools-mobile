import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../update/app_updates.dart';
import 'app_controller.dart';

/// Null on iOS and in builds that do not update themselves.
final updatesControllerProvider = NotifierProvider<UpdatesController, UpdateStatus?>(UpdatesController.new);

class UpdatesController extends Notifier<UpdateStatus?> {
  AppUpdates? get _updates => ref.read(dependenciesProvider).updates;

  @override
  UpdateStatus? build() {
    final updates = _updates;
    if (updates == null) return null;
    final changes = updates.changes.listen((status) => state = status);
    ref.onDispose(changes.cancel);
    unawaited(_load(updates));
    ref.listen(appControllerProvider.select((app) => app.stage), (_, stage) {
      if (stage == AppStage.paired) unawaited(updates.askNotifications());
    }, fireImmediately: true);
    return null;
  }

  Future<void> _load(AppUpdates updates) async {
    final status = await updates.status();
    if (ref.mounted && status != null) state = status;
  }

  Future<void> check() async => _updates?.check();

  Future<void> install() async => _updates?.install();

  Future<void> setAutomatic(bool automatic) async => _updates?.setAutomatic(automatic);
}

/// The version whose banner the user closed. It comes back at the next start.
final dismissedUpdateProvider = NotifierProvider<DismissedUpdate, String?>(DismissedUpdate.new);

class DismissedUpdate extends Notifier<String?> {
  @override
  String? build() => null;

  void dismiss(String version) => state = version;
}
