import 'package:dio/dio.dart';

import '../pairing/desktop_address.dart';
import '../pairing/pairing.dart';
import '../sync/sync_domain.dart';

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
  Future<void> patchState(SyncDomain domain, Changeset changeset);

  /// Replaces a domain with a changeset.
  Future<void> replaceState(SyncDomain domain, Changeset changeset);

  /// Asks the desktop to back up its database. Completes only when the backup exists.
  Future<void> createBackup();

  void close();
}

typedef DesktopApiFactory = DesktopApi Function(Pairing pairing);

Dio _client(DesktopAddress desktop, {String? token, HttpClientAdapter? adapter}) {
  final dio = Dio(
    BaseOptions(
      baseUrl: desktop.apiBase.toString(),
      connectTimeout: const Duration(seconds: 8),
      sendTimeout: const Duration(seconds: 30),
      receiveTimeout: const Duration(seconds: 30),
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
    final dio = _client(desktop, adapter: adapter);
    try {
      final response = await _guard(
        () => dio.post<Object?>('/device-pairings/claim', data: {'code': code, 'deviceName': deviceName}),
      );
      final body = response.data;
      final token = body is Map ? body['token'] : null;
      final device = PairedDevice.fromJson(body is Map ? body['device'] : null);
      if (token is! String || token.isEmpty || device == null) throw _invalidResponse;
      return Pairing(desktop: desktop, token: token, device: device);
    } finally {
      dio.close();
    }
  }
}

class DioDesktopApi implements DesktopApi {
  DioDesktopApi(Pairing pairing, {HttpClientAdapter? adapter})
    : _dio = _client(pairing.desktop, token: pairing.token, adapter: adapter);

  final Dio _dio;

  @override
  Future<void> unpair() => _guard(() => _dio.delete<Object?>('/device'));

  @override
  Future<SyncStatus> syncStatus() async {
    final response = await _guard(() => _dio.get<Object?>('/sync/status'));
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
    final response = await _guard(() => _dio.get<Object?>('/state/${domain.wireName}'));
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
  Future<void> patchState(SyncDomain domain, Changeset changeset) =>
      _guard(() => _dio.patch<Object?>('/state/${domain.wireName}', data: changeset));

  @override
  Future<void> replaceState(SyncDomain domain, Changeset changeset) =>
      _guard(() => _dio.put<Object?>('/state/${domain.wireName}', data: changeset));

  @override
  Future<void> createBackup() async {
    final response = await _guard(() => _dio.post<Object?>('/device/backups'));
    if (response.statusCode != 201) throw _invalidResponse;
  }

  @override
  void close() => _dio.close();
}
