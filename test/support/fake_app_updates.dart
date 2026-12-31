import 'dart:async';

import 'package:fire_tools_mobile/src/update/app_updates.dart';

/// Plays the Android side of the updates.
class FakeAppUpdates implements AppUpdates {
  FakeAppUpdates(this.current);

  UpdateStatus? current;
  final calls = <String>[];
  final _changes = StreamController<UpdateStatus>.broadcast();

  void change(UpdateStatus status) => _changes.add(current = status);

  @override
  Stream<UpdateStatus> get changes => _changes.stream;

  @override
  Future<UpdateStatus?> status() async => current;

  @override
  Future<void> check() async => calls.add('check');

  @override
  Future<void> install() async => calls.add('install');

  @override
  Future<void> setAutomatic(bool automatic) async {
    calls.add('automatic $automatic');
    change(UpdateStatus(automatic: automatic));
  }

  @override
  Future<void> askNotifications() async => calls.add('notifications');
}
