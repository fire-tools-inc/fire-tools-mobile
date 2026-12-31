import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

import '../log.dart';
import '../pairing/desktop_address.dart';
import '../pairing/pairing.dart';

/// The app did not open. [reason] comes from the Mac, or is null when it gave none.
class MacOpenException implements Exception {
  const MacOpenException(this.reason);

  final String? reason;

  @override
  String toString() => 'MacOpenException(${reason ?? 'no reason'})';
}

/// The DNS name of an address, or null.
typedef ReverseName = Future<String?> Function(InternetAddress address);

/// Asks the DNS of this device. With Tailscale connected, MagicDNS knows the names of the tailnet.
Future<String?> reverseDnsName(InternetAddress address) async {
  try {
    return (await address.reverse().timeout(const Duration(seconds: 4))).host;
  } on SocketException {
    return null;
  } on TimeoutException {
    return null;
  }
}

/// Opens Fire Tools on the paired Mac through Open on Mac, a helper that keeps
/// running there when Fire Tools is closed. It knows this device by its
/// Tailscale login, so it never gets the device token.
class MacOpener {
  MacOpener(Uri helper, {HttpClientAdapter? adapter, this.pollInterval = const Duration(milliseconds: 1500)})
    : _dio = Dio(
        BaseOptions(
          baseUrl: '${helper.origin}/api/v1/',
          connectTimeout: const Duration(seconds: 8),
          receiveTimeout: const Duration(seconds: 10),
          followRedirects: false,
          validateStatus: (_) => true,
          headers: {'Accept': 'application/json', 'X-Open-On-Mac': '1'},
        ),
      ) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  static const _port = 8445;
  static const _app = 'apps/fire-tools';

  final Dio _dio;
  final Duration pollInterval;

  static final _tailscaleName = RegExp(r'^([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+ts\.net$');

  /// Where the helper of the paired computer would be: next to the Tailscale name the desktop reported, or else
  /// the name [reverseName] finds for its Tailscale IP. Null when there is none.
  static Future<Uri?> helperFor(Pairing pairing, ReverseName reverseName) async {
    for (final address in pairing.candidates) {
      final helper = address.isEncrypted ? _helperAt(address.origin.host) : null;
      if (helper != null) return helper;
    }
    for (final address in pairing.candidates) {
      if (address.connection != ConnectionKind.tailscale) continue;
      final ip = InternetAddress.tryParse(address.origin.host);
      final name = ip == null ? null : await reverseName(ip);
      final helper = name == null ? null : _helperAt(name);
      if (helper != null) return helper;
    }
    log.info('open-on-mac', 'The computer has no known Tailscale name.');
    return null;
  }

  static Uri? _helperAt(String name) {
    final host = name.toLowerCase().replaceFirst(RegExp(r'\.$'), '');
    return _tailscaleName.hasMatch(host) ? Uri(scheme: 'https', host: host, port: _port) : null;
  }

  /// False when the computer has no helper, or its helper may not open Fire Tools for this device.
  Future<bool> available() async {
    try {
      final identity = await _dio.get<Object?>('identity');
      if (identity.statusCode != 200 || _text(identity.data, 'app') != 'open-on-mac') return false;
      return (await _dio.get<Object?>(_app)).statusCode == 200;
    } on DioException catch (error) {
      log.info('open-on-mac', 'No helper answers: ${error.type.name}');
      return false;
    }
  }

  /// Completes once Fire Tools runs on the Mac. Throws a [MacOpenException] when it did not open.
  Future<void> open() async {
    try {
      var answer = await _dio.post<Object?>('$_app/open');
      while (_succeeded(answer) && _text(answer.data, 'state') == 'starting') {
        await Future<void>.delayed(pollInterval);
        answer = await _dio.get<Object?>(_app);
      }
      if (_succeeded(answer) && _text(answer.data, 'state') == 'running') return;
      throw MacOpenException(_text(answer.data, 'error'));
    } on DioException catch (error) {
      log.warning('open-on-mac', 'The helper stopped answering: ${error.type.name}');
      throw const MacOpenException(null);
    }
  }

  void close() => _dio.close(force: true);

  static bool _succeeded(Response<Object?> answer) => (answer.statusCode ?? 0) ~/ 100 == 2;

  /// A text field of the answer, or the message of its error.
  static String? _text(Object? body, String key) {
    if (body is! Map) return null;
    final value = body[key];
    final text = value is Map ? value['message'] : value;
    return text is String ? text : null;
  }
}
