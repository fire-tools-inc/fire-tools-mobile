import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';

import '../log.dart';
import '../pairing/desktop_address.dart';
import '../pairing/pairing.dart';
import '../sync/sync_domain.dart';
import 'desktop_route.dart';

/// A failed call to the desktop. [code] is the desktop's error code, or one of
/// `network`, `timeout`, `invalid_response` for failures on this side.
class ApiException implements Exception {
  const ApiException(this.code, this.message, {this.status = 0, this.details});

  final String code;
  final String message;
  final int status;
  final Object? details;

  bool get isUnreachable => code == 'network' || code == 'timeout';

  /// The desktop removed this device, or the token was never valid.
  bool get isUnauthorized => status == 401 && code == 'unauthorized';

  bool get isReadOnlyDevice => status == 403 && code == 'read_only_device';

  /// The desktop refused this particular change (validation or conflict); retrying cannot help.
  bool get isRejectedChange => status == 400 || status == 409 || status == 413;

  @override
  String toString() => 'ApiException($code, status $status)';
}

class DomainStatus {
  const DomainStatus({required this.revision, required this.initialized});

  final int revision;
  final bool initialized;
}

class SyncStatus {
  const SyncStatus({required this.instanceId, required this.domains});

  final String instanceId;
  final Map<SyncDomain, DomainStatus> domains;
}

class DomainState {
  const DomainState({required this.instanceId, required this.revision, required this.data});

  final String instanceId;
  final int revision;

  /// The document the desktop shows, or null when the domain was never written.
  final Map<String, dynamic>? data;
}

/// What the desktop answers to a write.
class WriteResult {
  const WriteResult({required this.revision, required this.previousRevision});

  /// Revision of the domain after this write.
  final int revision;

  /// Revision just before this write. When it is not the one this device last
  /// saw, someone else wrote in between.
  final int previousRevision;
}

typedef Changeset = Map<String, dynamic>;

/// Calls that need no device token.
abstract interface class PairingApi {
  /// Exchanges a one-time code for this device's token.
  Future<Pairing> claim(DesktopAddress desktop, String code, String deviceName);
}

/// The desktop's API as one paired device sees it.
abstract interface class DesktopApi {
  /// Removes this device's pairing on the desktop.
  Future<void> unpair();

  Future<SyncStatus> syncStatus();

  Future<DomainState> state(SyncDomain domain);

  /// Merges a changeset into a domain.
  Future<WriteResult> patchState(SyncDomain domain, Changeset changeset);

  /// Replaces a domain with a changeset.
  Future<void> replaceState(SyncDomain domain, Changeset changeset);

  /// Asks the desktop to back up its database. Completes only when the backup exists.
  Future<void> createBackup();

  void close();
}

/// [onPairingChanged] reports a new address in use or a new list of addresses, to be saved.
typedef DesktopApiFactory = DesktopApi Function(Pairing pairing, {void Function(Pairing pairing)? onPairingChanged});

Dio _client({
  String? token,
  HttpClientAdapter? adapter,
  Duration connectTimeout = const Duration(seconds: 8),
  Duration receiveTimeout = const Duration(seconds: 30),
}) {
  final dio = Dio(
    BaseOptions(
      connectTimeout: connectTimeout,
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: receiveTimeout,
      responseType: ResponseType.json,
      followRedirects: false,
      headers: {'Accept': 'application/json', if (token != null) 'Authorization': 'Bearer $token'},
    ),
  );
  if (adapter != null) dio.httpClientAdapter = adapter;
  return dio;
}

ApiException _toApiException(DioException error) {
  switch (error.type) {
    case DioExceptionType.connectionTimeout:
    case DioExceptionType.sendTimeout:
    case DioExceptionType.receiveTimeout:
      return const ApiException('timeout', 'The desktop did not answer in time.');
    case DioExceptionType.badResponse:
      final status = error.response?.statusCode ?? 0;
      final body = error.response?.data;
      final failure = body is Map ? body['error'] : null;
      if (failure is Map && failure['code'] is String) {
        return ApiException(
          failure['code'] as String,
          failure['message'] is String ? failure['message'] as String : 'HTTP $status',
          status: status,
          details: failure['details'],
        );
      }
      return ApiException('http_$status', 'HTTP $status', status: status);
    default:
      return const ApiException('network', 'The desktop could not be reached.');
  }
}

Future<T> _guard<T>(Future<T> Function() call) async {
  try {
    return await call();
  } on DioException catch (error) {
    throw _toApiException(error);
  }
}

const _invalidResponse = ApiException('invalid_response', 'The desktop sent an unexpected answer.');

class DioPairingApi implements PairingApi {
  const DioPairingApi({this.adapter});

  /// Transport override for tests.
  final HttpClientAdapter? adapter;

  @override
  Future<Pairing> claim(DesktopAddress desktop, String code, String deviceName) async {
    final dio = _client(adapter: adapter);
    try {
      final response = await _guard(
        () => dio.post<Object?>(
          '${desktop.apiBase}/device-pairings/claim',
          data: {'code': code, 'deviceName': deviceName},
        ),
      );
      final body = response.data;
      final token = body is Map ? body['token'] : null;
      final device = PairedDevice.fromJson(body is Map ? body['device'] : null);
      if (token is! String || token.isEmpty || device == null) throw _invalidResponse;
      return Pairing(
        desktop: desktop,
        token: token,
        device: device,
        addresses: DesktopAddress.parseList(body is Map ? body['addresses'] : null),
      );
    } finally {
      dio.close();
    }
  }
}

/// Asks an address to prove it is the paired desktop. Never sends the token.
class HttpIdentityProber {
  HttpIdentityProber({required this.token, required this.deviceId, HttpClientAdapter? adapter, Random? random})
    : _random = random ?? Random.secure(),
      _dio = _client(
        adapter: adapter,
        connectTimeout: const Duration(seconds: 4),
        receiveTimeout: const Duration(seconds: 4),
      );

  final String token;
  final String deviceId;
  final Random _random;
  final Dio _dio;

  Future<ProbeResult> probe(DesktopAddress address) async {
    final nonce = base64Url.encode([for (var i = 0; i < 24; i += 1) _random.nextInt(256)]);
    try {
      final response = await _dio.post<Object?>(
        '${address.apiBase}/device-proofs',
        data: {'deviceId': deviceId, 'nonce': nonce},
      );
      final body = response.data;
      final proof = body is Map ? body['proof'] : null;
      if (proof == desktopProof(token: token, deviceId: deviceId, nonce: nonce)) return ProbeResult.proven;
      log.warning('route', 'A computer that is not the paired desktop answered at a known address; it was not used.');
      return ProbeResult.failed;
    } on DioException catch (error) {
      final failure = _toApiException(error);
      if (failure.code == 'device_unknown') return ProbeResult.deviceUnknown;
      // Before identity proofs the path fell through to the token check or to "not found".
      if (failure.status == 401 || failure.status == 404 || failure.status == 405) return ProbeResult.unsupported;
      return ProbeResult.failed;
    }
  }

  void close() => _dio.close();
}

class DioDesktopApi implements DesktopApi {
  DioDesktopApi(
    Pairing pairing, {
    HttpClientAdapter? adapter,
    void Function(Pairing pairing)? onPairingChanged,
    this._now = DateTime.now,
  }) : _dio = _client(token: pairing.token, adapter: adapter),
       _prober = HttpIdentityProber(token: pairing.token, deviceId: pairing.device.id, adapter: adapter) {
    _route = DesktopRoute(pairing, probe: _prober.probe, onPairingChanged: onPairingChanged);
  }

  /// How often the desktop is asked whether its addresses changed.
  static const addressRefresh = Duration(minutes: 10);

  final Dio _dio;
  final HttpIdentityProber _prober;
  final DateTime Function() _now;
  late final DesktopRoute _route;
  DateTime? _addressesReadAt;

  /// An address that proved it is the desktop; the token goes nowhere else.
  Future<DesktopAddress> _address() async {
    final verified = _route.verified;
    final address = verified ?? await _route.resolve();
    final readAt = _addressesReadAt;
    if (verified == null || readAt == null || _now().difference(readAt) >= addressRefresh) {
      await _learnAddresses(address);
    }
    return address;
  }

  Future<void> _learnAddresses(DesktopAddress address) async {
    _addressesReadAt = _now();
    try {
      final response = await _dio.get<Object?>('${address.apiBase}/device');
      final body = response.data;
      _route.learn(DesktopAddress.parseList(body is Map ? body['addresses'] : null));
    } on DioException catch (error) {
      log.warning('route', 'The addresses of the desktop could not be read: ${_toApiException(error)}');
    }
  }

  /// Sends a request to the desktop, moving to another of its addresses when
  /// the current one cannot be connected to.
  Future<Response<Object?>> _send(String method, String path, {Object? data}) => _guard(() async {
    final address = await _address();
    try {
      return await _request(address, method, path, data);
    } on DioException catch (error) {
      final neverLeft =
          error.type == DioExceptionType.connectionError || error.type == DioExceptionType.connectionTimeout;
      // Another app may have taken over the address since it was checked, and its refusal says nothing about
      // the pairing: the address has to prove itself again.
      if (!neverLeft && !_toApiException(error).isUnauthorized) rethrow;
      _route.invalidate(address);
    }
    return _request(await _address(), method, path, data);
  });

  Future<Response<Object?>> _request(DesktopAddress address, String method, String path, Object? data) =>
      _dio.request<Object?>(
        '${address.apiBase}$path',
        data: data,
        options: Options(method: method),
      );

  @override
  Future<void> unpair() => _send('DELETE', '/device');

  @override
  Future<SyncStatus> syncStatus() async {
    final response = await _send('GET', '/sync/status');
    final body = response.data;
    if (body is! Map || body['instanceId'] is! String || body['domains'] is! Map) throw _invalidResponse;
    final domains = <SyncDomain, DomainStatus>{};
    for (final domain in SyncDomain.values) {
      final entry = (body['domains'] as Map)[domain.wireName];
      if (entry is! Map || entry['revision'] is! int || entry['initialized'] is! bool) throw _invalidResponse;
      domains[domain] = DomainStatus(revision: entry['revision'] as int, initialized: entry['initialized'] as bool);
    }
    return SyncStatus(instanceId: body['instanceId'] as String, domains: domains);
  }

  @override
  Future<DomainState> state(SyncDomain domain) async {
    final response = await _send('GET', '/state/${domain.wireName}');
    final body = response.data;
    if (body is! Map || body['instanceId'] is! String || body['revision'] is! int) throw _invalidResponse;
    final data = body['data'];
    if (data != null && data is! Map) throw _invalidResponse;
    return DomainState(
      instanceId: body['instanceId'] as String,
      revision: body['revision'] as int,
      data: data == null ? null : Map<String, dynamic>.from(data as Map),
    );
  }

  @override
  Future<WriteResult> patchState(SyncDomain domain, Changeset changeset) async {
    final response = await _send('PATCH', '/state/${domain.wireName}', data: changeset);
    final body = response.data;
    if (body is! Map || body['revision'] is! int || body['previousRevision'] is! int) throw _invalidResponse;
    return WriteResult(revision: body['revision'] as int, previousRevision: body['previousRevision'] as int);
  }

  @override
  Future<void> replaceState(SyncDomain domain, Changeset changeset) =>
      _send('PUT', '/state/${domain.wireName}', data: changeset);

  @override
  Future<void> createBackup() async {
    final response = await _send('POST', '/device/backups');
    if (response.statusCode != 201) throw _invalidResponse;
  }

  @override
  void close() {
    _dio.close();
    _prober.close();
  }
}
