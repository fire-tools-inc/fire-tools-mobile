import 'dart:async';

import 'package:flutter/services.dart';

import '../log.dart';

enum UpdatePhase { idle, checking, current, available, downloading, ready, installing }

enum UpdateProblem { network, release, verification, storage, install }

/// Where the app's own update stands.
class UpdateStatus {
  const UpdateStatus({
    this.automatic = true,
    this.notifications = true,
    this.phase = UpdatePhase.idle,
    this.version = '',
    this.size = 0,
    this.done = 0,
    this.checkedAt,
    this.problem,
    this.detail = '',
  });

  final bool automatic;

  /// Whether Android lets the app show notifications.
  final bool notifications;
  final UpdatePhase phase;
  final String version;
  final int size;
  final int done;
  final DateTime? checkedAt;
  final UpdateProblem? problem;

  /// What Android said when an install failed.
  final String detail;

  bool get busy => phase == UpdatePhase.checking || phase == UpdatePhase.downloading || phase == UpdatePhase.installing;

  int get percent => size > 0 ? done * 100 ~/ size : 0;

  int get megabytes => (size / 1000000).ceil();

  /// Null when this build does not update itself.
  static UpdateStatus? fromPlatform(Object? value) {
    if (value is! Map) return null;
    T? read<T>(String key) => value[key] is T ? value[key] as T : null;
    final checkedAt = read<int>('checkedAt');
    return UpdateStatus(
      automatic: read<bool>('automatic') ?? true,
      notifications: read<bool>('notifications') ?? true,
      phase: UpdatePhase.values.asNameMap()[value['phase']] ?? UpdatePhase.idle,
      version: read<String>('version') ?? '',
      size: read<int>('size') ?? 0,
      done: read<int>('done') ?? 0,
      checkedAt: checkedAt == null ? null : DateTime.fromMillisecondsSinceEpoch(checkedAt),
      problem: UpdateProblem.values.asNameMap()[value['problem']],
      detail: read<String>('detail') ?? '',
    );
  }
}

/// Updates of the app from its GitHub releases. Android only.
abstract interface class AppUpdates {
  /// Null when this build does not update itself.
  Future<UpdateStatus?> status();

  Stream<UpdateStatus> get changes;

  /// Looks for a new version and downloads it on any network.
  Future<void> check();

  /// Hands the downloaded version to Android, which asks the user to confirm.
  Future<void> install();

  Future<void> setAutomatic(bool automatic);

  /// Asks once for permission to show notifications.
  Future<void> askNotifications();
}

/// The work is done in Kotlin (`android/app/.../update`), where the background check can run without the app.
class PlatformAppUpdates implements AppUpdates {
  PlatformAppUpdates() {
    _channel.setMethodCallHandler((call) async {
      final status = UpdateStatus.fromPlatform(call.arguments);
      if (call.method == 'changed' && status != null) _changes.add(status);
    });
  }

  static const _channel = MethodChannel('dev.mbconsulting.firetools/updates');
  final _changes = StreamController<UpdateStatus>.broadcast();

  @override
  Stream<UpdateStatus> get changes => _changes.stream;

  @override
  Future<UpdateStatus?> status() async => UpdateStatus.fromPlatform(await _call('status'));

  @override
  Future<void> check() => _call('check');

  @override
  Future<void> install() => _call('install');

  @override
  Future<void> setAutomatic(bool automatic) => _call('setAutomatic', automatic);

  @override
  Future<void> askNotifications() => _call('askNotifications');

  Future<Object?> _call(String method, [Object? argument]) async {
    try {
      return await _channel.invokeMethod<Object?>(method, argument);
    } on PlatformException catch (error) {
      log.error('updates', 'Android refused "$method": ${error.message}', error);
    } on MissingPluginException catch (error) {
      log.error('updates', 'This build cannot answer "$method".', error);
    }
    return null;
  }
}
