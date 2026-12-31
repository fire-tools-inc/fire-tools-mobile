import 'dart:async';

import 'package:fire_tools_mobile/src/api/mac_opener.dart';

/// Plays the helper on the Mac.
class FakeMacOpener implements MacOpener {
  FakeMacOpener({this.present = true});

  final bool present;
  final opened = Completer<void>();

  @override
  Duration get pollInterval => Duration.zero;

  @override
  Future<bool> available() async => present;

  @override
  Future<void> open() => opened.future;

  @override
  void close() {}
}
