import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fire_tools_mobile/src/api/desktop_api.dart';
import 'package:fire_tools_mobile/src/api/desktop_route.dart';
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

const _token = 'mock-token';
const _deviceId = '11111111-2222-4333-8444-555555555555';

/// Plays the desktop behind every address: proves its identity and lists its
/// addresses by itself, hands every other request to [answer] and records it.
class _Transport implements HttpClientAdapter {
  _Transport(this.answer);

  final ResponseBody Function(_Request request) answer;

  /// Requests the tests are about: everything but identity proofs and address reads.
  final requests = <_Request>[];
  final proofs = <_Request>[];
  final addressReads = <_Request>[];

  /// What `GET /device` lists, or null for a desktop from before address lists.
  List<Object?>? addresses = const [];

  /// `host:port` of addresses nothing answers at.
  final down = <String>{};

  /// `host:port` of addresses where another computer answers.
  final impostors = <String>{};

  /// `host:port` of addresses another app took over: it knows no route and refuses every token.
  final takenOver = <String>{};

  /// A desktop from before identity proofs.
  bool legacy = false;

  /// The desktop removed this device.
  bool removed = false;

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
    if (down.contains(request.uri.authority)) {
      throw DioException.connectionError(requestOptions: options, reason: 'mock: nothing answers');
    }
    if (takenOver.contains(request.uri.authority)) {
      (request.uri.path == '/api/v1/device-proofs' ? proofs : requests).add(request);
      return _error(401, 'unauthorized');
    }
    if (request.uri.path == '/api/v1/device-proofs') {
      proofs.add(request);
      if (legacy) return _error(401, 'unauthorized');
      if (removed) return _error(404, 'device_unknown');
      final body = request.body as Map;
      final proof = desktopProof(
        token: impostors.contains(request.uri.authority) ? 'another-token' : _token,
        deviceId: body['deviceId'] as String,
        nonce: body['nonce'] as String,
      );
      return _json(200, {'proof': proof});
    }
    if (request.method == 'GET' && request.uri.path == '/api/v1/device') {
      addressReads.add(request);
      return _json(200, {
        'device': {'id': _deviceId, 'name': 'Mock phone', 'access': 'full'},
        'addresses': ?addresses,
      });
    }
    requests.add(request);
    if (removed) return _error(401, 'unauthorized');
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

/// What the desktop answers to a write.
const _written = {'domain': 'expenseTracker', 'revision': 8, 'previousRevision': 7, 'initialized': true};

void main() {
  final desktop = DesktopAddress.parse('http://192.168.1.20:47821');
  final tailnet = DesktopAddress.parse('http://100.101.102.103:47821');
  const device = PairedDevice(id: _deviceId, name: 'Mock phone', access: DeviceAccess.full);
  final pairing = Pairing(desktop: desktop, token: _token, device: device);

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

    test('keeps the addresses the desktop lists, without the ones the app would refuse', () async {
      final transport = _Transport(
        (_) => _json(201, {
          'token': 'mock-token',
          'device': device.toJson(),
          'addresses': [
            'http://100.101.102.103:47821',
            'http://203.0.113.10:47821',
            'ftp://192.168.1.20',
            42,
            'http://192.168.1.20:47821',
            'http://192.168.1.20:47821',
          ],
        }),
      );
      final result = await DioPairingApi(adapter: transport).claim(desktop, 'ABCD2345', 'Mock phone');
      expect(result.addresses, [tailnet, desktop]);
      expect(result.otherAddresses, [tailnet]);
      expect(result.identityProven, isFalse);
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

  group('following the desktop between its addresses', () {
    final both = pairing.copyWith(addresses: [tailnet, desktop]);
    const lanHost = '192.168.1.20:47821';
    const tailnetHost = '100.101.102.103:47821';
    _Transport statusTransport() => _Transport(
      (request) => request.method == 'PATCH'
          ? _json(200, _written)
          : _json(200, {
              'instanceId': 'instance-a',
              'domains': {
                for (final domain in SyncDomain.values) domain.wireName: {'revision': 1, 'initialized': true},
              },
            }),
    );
    Matcher unreachable() => throwsA(isA<ApiException>().having((e) => e.isUnreachable, 'isUnreachable', isTrue));

    test('computes the same proof as the desktop', () {
      expect(
        desktopProof(token: 'mock-token', deviceId: _deviceId, nonce: 'c3ludGhldGljLW5vbmNlLTAwMDE'),
        'b442e8c05228da7d86f2611f4bc4fa5a9732a844f9bec755d6ef5556f6834ccd',
      );
    });

    test('asks an address to prove itself, without the token, before the first request', () async {
      final transport = statusTransport();
      final changes = <Pairing>[];
      final client = DioDesktopApi(pairing, adapter: transport, onPairingChanged: changes.add);
      await client.syncStatus();
      await client.syncStatus();

      final proof = transport.proofs.single;
      expect(proof.method, 'POST');
      expect(proof.uri.toString(), 'http://192.168.1.20:47821/api/v1/device-proofs');
      expect((proof.body as Map)['deviceId'], _deviceId);
      expect((proof.body as Map)['nonce'], matches(RegExp(r'^[A-Za-z0-9_-]{22,128}$')));
      expect(proof.headers.keys.map((k) => k.toLowerCase()), isNot(contains('authorization')));
      expect(transport.requests, hasLength(2));
      expect(changes.single.identityProven, isTrue);
      expect(changes.single.desktop, desktop);

      await DioDesktopApi(pairing, adapter: transport).syncStatus();
      expect((transport.proofs.last.body as Map)['nonce'], isNot((proof.body as Map)['nonce']));
    });

    test('moves to another address when the one in use stops answering, and back', () async {
      final transport = statusTransport()..addresses = null;
      final changes = <Pairing>[];
      final client = DioDesktopApi(both, adapter: transport, onPairingChanged: changes.add);

      await client.syncStatus();
      expect(transport.requests.last.uri.authority, lanHost);

      transport.down.add(lanHost);
      await client.patchState(SyncDomain.expenseTracker, {'initialize': true});
      expect(transport.requests.map((r) => '${r.method} ${r.uri.authority}'), ['GET $lanHost', 'PATCH $tailnetHost']);
      expect(changes.last.desktop, tailnet);
      expect(changes.last.addresses, [tailnet, desktop]);

      transport.down
        ..clear()
        ..add(tailnetHost);
      await client.syncStatus();
      expect(transport.requests.last.uri.authority, lanHost);
      expect(changes.last.desktop, desktop);
    });

    test('starts on whichever address answers', () async {
      final transport = statusTransport()..down.add(lanHost);
      await DioDesktopApi(both, adapter: transport).syncStatus();
      expect(transport.requests.single.uri.authority, tailnetHost);
    });

    test('is offline when no address answers, and recovers', () async {
      final transport = statusTransport()..down.addAll([lanHost, tailnetHost]);
      final client = DioDesktopApi(both, adapter: transport);
      await expectLater(client.syncStatus(), unreachable());
      transport.down.clear();
      await client.syncStatus();
      expect(transport.requests, hasLength(1));
    });

    test('never sends the token to a computer that cannot prove it is the desktop', () async {
      final transport = statusTransport()..impostors.add(lanHost);
      await expectLater(DioDesktopApi(pairing, adapter: transport).syncStatus(), unreachable());
      expect(transport.requests, isEmpty);
      expect(transport.addressReads, isEmpty);

      transport.down.add(tailnetHost);
      await expectLater(DioDesktopApi(both, adapter: transport).syncStatus(), unreachable());
      expect(transport.requests, isEmpty);

      transport.down.clear();
      await DioDesktopApi(both, adapter: transport).syncStatus();
      expect(transport.requests.single.uri.authority, tailnetHost);
    });

    test('reports a device the desktop removed', () async {
      final transport = statusTransport()..removed = true;
      await expectLater(
        DioDesktopApi(both, adapter: transport).syncStatus(),
        throwsA(isA<ApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
      );
      expect(transport.requests, isEmpty);
    });

    test('another app that takes over a proven address does not end the pairing', () async {
      final transport = statusTransport()..addresses = null;
      final client = DioDesktopApi(both, adapter: transport);
      await client.syncStatus();

      transport.takenOver.add(lanHost);
      await client.syncStatus();
      expect(transport.requests.last.uri.authority, tailnetHost);

      transport
        ..takenOver.add(tailnetHost)
        ..requests.clear();
      await expectLater(client.syncStatus(), unreachable());
      expect(transport.requests, hasLength(1));
      await expectLater(client.syncStatus(), unreachable());
      expect(transport.requests, hasLength(1), reason: 'the token goes to no unproven address');

      transport.takenOver.clear();
      await client.syncStatus();
    });

    test('a refusal counts as a removal once the desktop confirms it', () async {
      final transport = statusTransport();
      final client = DioDesktopApi(pairing, adapter: transport);
      await client.syncStatus();
      transport.removed = true;
      await expectLater(
        client.syncStatus(),
        throwsA(isA<ApiException>().having((e) => e.isUnauthorized, 'isUnauthorized', isTrue)),
      );
    });

    test('works with a desktop that cannot prove itself yet, but only at the paired address', () async {
      final transport = statusTransport()
        ..legacy = true
        ..addresses = null;
      final changes = <Pairing>[];
      await DioDesktopApi(both, adapter: transport, onPairingChanged: changes.add).syncStatus();
      expect(transport.requests.single.uri.authority, lanHost);
      expect(changes, isEmpty);

      transport.down.add(lanHost);
      await expectLater(DioDesktopApi(both, adapter: transport).syncStatus(), unreachable());
      expect(transport.requests, hasLength(1));

      transport.down.clear();
      await expectLater(
        DioDesktopApi(both.copyWith(identityProven: true), adapter: transport).syncStatus(),
        unreachable(),
      );
      expect(transport.requests, hasLength(1));
    });

    test('learns the addresses the desktop lists and asks again every ten minutes', () async {
      var now = DateTime(2026, 12, 12, 10);
      final transport = statusTransport()..addresses = ['http://100.101.102.103:47821', 'http://192.168.1.20:47821'];
      final changes = <Pairing>[];
      final client = DioDesktopApi(pairing, adapter: transport, onPairingChanged: changes.add, now: () => now);

      await client.syncStatus();
      expect(transport.addressReads.single.headers['Authorization'], 'Bearer mock-token');
      expect(changes.last.addresses, [tailnet, desktop]);
      expect(changes.last.desktop, desktop);

      transport.addresses = ['http://192.168.1.20:47821', 'http://203.0.113.10:47821'];
      now = now.add(const Duration(minutes: 9, seconds: 59));
      await client.syncStatus();
      expect(transport.addressReads, hasLength(1));
      now = now.add(const Duration(seconds: 1));
      await client.syncStatus();
      expect(transport.addressReads, hasLength(2));
      expect(changes.last.addresses, [desktop]);

      // An empty list means the desktop cannot tell; what is known is kept.
      transport.addresses = [];
      now = now.add(const Duration(minutes: 10));
      final before = changes.length;
      await client.syncStatus();
      expect(changes, hasLength(before));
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
        (request) => request.method == 'DELETE' ? ResponseBody.fromString('', 204) : _json(200, _written),
      );
      final client = api(transport);
      final written = await client.patchState(SyncDomain.expenseTracker, {
        'delete': {
          'expenses': ['exp-1'],
        },
      });
      expect(written.revision, 8);
      expect(written.previousRevision, 7);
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

    test('refuses the answer to a patch that does not say which revision it replaced', () async {
      final transport = _Transport((_) => _json(200, {'domain': 'expenseTracker', 'revision': 8, 'initialized': true}));
      await expectLater(
        api(transport).patchState(SyncDomain.expenseTracker, {}),
        throwsA(isA<ApiException>().having((e) => e.code, 'code', 'invalid_response')),
      );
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
