import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fire_tools_mobile/src/api/desktop_api.dart';
import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:flutter_test/flutter_test.dart';

class _Request {
  _Request(this.method, this.uri, this.headers, this.body);

  final String method;
  final Uri uri;
  final Map<String, dynamic> headers;
  final Object? body;
}

/// Answers Dio requests from a function and records what was sent.
class _Transport implements HttpClientAdapter {
  _Transport(this.answer);

  final ResponseBody Function(_Request request) answer;
  final requests = <_Request>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final bytes = requestStream == null ? <int>[] : await requestStream.expand((chunk) => chunk).toList();
    final request = _Request(
      options.method,
      options.uri,
      options.headers,
      bytes.isEmpty ? null : jsonDecode(utf8.decode(bytes)),
    );
    requests.add(request);
    return answer(request);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody _json(int status, Object? body) => ResponseBody.fromString(
  jsonEncode(body),
  status,
  headers: {
    Headers.contentTypeHeader: [Headers.jsonContentType],
  },
);

ResponseBody _error(int status, String code, [Object? details]) => _json(status, {
  'error': {'code': code, 'message': 'Mock message for $code', 'details': ?details},
});

void main() {
  final desktop = DesktopAddress.parse('http://192.168.1.20:47821');
  const device = PairedDevice(id: 'device-1', name: 'Mock phone', access: DeviceAccess.full);
  final pairing = Pairing(desktop: desktop, token: 'mock-token', device: device);

  group('DioPairingApi.claim', () {
    test('posts the code without a token and returns the pairing', () async {
      final transport = _Transport((_) => _json(201, {'token': 'mock-token', 'device': device.toJson()}));
      final result = await DioPairingApi(adapter: transport).claim(desktop, 'ABCD2345', 'Mock phone');

      final request = transport.requests.single;
      expect(request.method, 'POST');
      expect(request.uri.toString(), 'http://192.168.1.20:47821/api/v1/device-pairings/claim');
      expect(request.body, {'code': 'ABCD2345', 'deviceName': 'Mock phone'});
      expect(request.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(result.token, 'mock-token');
      expect(result.desktop, desktop);
      expect(result.device.access, DeviceAccess.full);
    });

    test('reports the desktop error code', () async {
      final transport = _Transport((_) => _error(401, 'pairing_invalid'));
      await expectLater(
        DioPairingApi(adapter: transport).claim(desktop, 'WRONG', 'Mock phone'),
        throwsA(
          isA<ApiException>().having((e) => e.code, 'code', 'pairing_invalid').having((e) => e.status, 'status', 401),
        ),
      );
    });

    test('refuses an answer without a token', () async {
      final transport = _Transport((_) => _json(201, {'device': device.toJson()}));
      await expectLater(
        DioPairingApi(adapter: transport).claim(desktop, 'ABCD2345', 'Mock phone'),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_response')),
      );
    });
  });

  group('DioDesktopApi', () {
    DioDesktopApi api(_Transport transport) => DioDesktopApi(pairing, adapter: transport);

    test('sends the device token and parses the sync status', () async {
      final transport = _Transport(
        (_) => _json(200, {
          'instanceId': 'instance-a',
          'domains': {
            for (final domain in SyncDomain.values)
              domain.wireName: {'revision': domain.index + 1, 'initialized': true},
          },
        }),
      );
      final status = await api(transport).syncStatus();

      final request = transport.requests.single;
      expect(request.method, 'GET');
      expect(request.uri.path, '/api/v1/sync/status');
      expect(request.headers['Authorization'], 'Bearer mock-token');
      expect(status.instanceId, 'instance-a');
      expect(status.domains[SyncDomain.netWorth]!.revision, 5);
      expect(status.domains[SyncDomain.settings]!.initialized, isTrue);
    });

    test('refuses a sync status that misses a domain', () async {
      final transport = _Transport(
        (_) => _json(200, {
          'instanceId': 'instance-a',
          'domains': {
            'settings': {'revision': 1, 'initialized': true},
          },
        }),
      );
      await expectLater(
        api(transport).syncStatus(),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_response')),
      );
    });

    test('reads a domain, including one that was never written', () async {
      final transport = _Transport(
        (request) => _json(200, {
          'domain': 'calculator',
          'instanceId': 'instance-a',
          'revision': 3,
          'initialized': true,
          'data': request.uri.path.endsWith('calculator') ? null : {'currency': 'EUR'},
        }),
      );
      final empty = await api(transport).state(SyncDomain.calculator);
      final filled = await api(transport).state(SyncDomain.expenseTracker);

      expect(transport.requests.map((r) => r.uri.path), ['/api/v1/state/calculator', '/api/v1/state/expenseTracker']);
      expect(empty.data, isNull);
      expect(empty.revision, 3);
      expect(filled.data, {'currency': 'EUR'});
    });

    test('patches, replaces and unpairs with the right method and path', () async {
      final transport = _Transport(
        (request) => request.method == 'DELETE' ? ResponseBody.fromString('', 204) : _json(200, {}),
      );
      final client = api(transport);
      await client.patchState(SyncDomain.expenseTracker, {
        'delete': {
          'expenses': ['exp-1'],
        },
      });
      await client.replaceState(SyncDomain.calculator, {'initialize': true});
      await client.unpair();

      expect(transport.requests.map((r) => '${r.method} ${r.uri.path}'), [
        'PATCH /api/v1/state/expenseTracker',
        'PUT /api/v1/state/calculator',
        'DELETE /api/v1/device',
      ]);
      expect(transport.requests.first.body, {
        'delete': {
          'expenses': ['exp-1'],
        },
      });
    });

    test('a backup counts only when the desktop answers 201', () async {
      await api(_Transport((_) => _json(201, {'ok': true}))).createBackup();
      await expectLater(
        api(_Transport((_) => _json(200, {'ok': true}))).createBackup(),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_response')),
      );
      await expectLater(
        api(_Transport((_) => _error(500, 'backup_failed'))).createBackup(),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'backup_failed')),
      );
    });

    test('classifies failures the sync engine acts on', () async {
      Future<ApiException> failure(ResponseBody Function() answer) async {
        try {
          await api(_Transport((_) => answer())).patchState(SyncDomain.expenseTracker, {});
        } on ApiException catch (error) {
          return error;
        }
        fail('The call did not fail.');
      }

      final unauthorized = await failure(() => _error(401, 'unauthorized'));
      expect(unauthorized.isUnauthorized, isTrue);

      final readOnly = await failure(() => _error(403, 'read_only_device'));
      expect(readOnly.isReadOnlyDevice, isTrue);
      expect(readOnly.isRejectedChange, isFalse);

      final invalid = await failure(() => _error(400, 'invalid_body', {'collection': 'expenses', 'key': 'exp-1'}));
      expect(invalid.isRejectedChange, isTrue);
      expect(invalid.details, {'collection': 'expenses', 'key': 'exp-1'});
      expect(invalid.message, 'Mock message for invalid_body');

      final html = await failure(() => ResponseBody.fromString('<html>', 502));
      expect(html.code, 'http_502');
      expect(html.isUnreachable, isFalse);

      final offline = await failure(
        () => throw DioException.connectionError(requestOptions: RequestOptions(), reason: 'mock'),
      );
      expect(offline.isUnreachable, isTrue);

      final slow = await failure(
        () =>
            throw DioException.connectionTimeout(timeout: const Duration(seconds: 8), requestOptions: RequestOptions()),
      );
      expect(slow.code, 'timeout');
      expect(slow.isUnreachable, isTrue);
    });
  });
}
