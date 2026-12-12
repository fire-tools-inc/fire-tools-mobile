import 'package:flutter/foundation.dart';

/// Console logging for diagnosis. Messages never carry tokens, pairing codes
/// or financial values; pass those nowhere near this class.
class AppLog {
  const AppLog();

  void info(String section, String message) => _write('INFO', section, message);

  void warning(String section, String message) => _write('WARN', section, message);

  void error(String section, String message, [Object? error]) =>
      _write('ERROR', section, error == null ? message : '$message (${error.runtimeType})');

  void _write(String level, String section, String message) {
    debugPrint('${DateTime.now().toUtc().toIso8601String()} $level [$section] $message');
  }
}

const log = AppLog();
