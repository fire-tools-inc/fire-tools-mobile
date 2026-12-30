import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:fire_tools_mobile/src/api/mac_opener.dart';
import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:flutter_test/flutter_test.dart';

/// Gives the answers in order. A null answer means that nothing answers.
class _Helper implements HttpClientAdapter {
  _Helper(this.answers);

  final List<(int, Object)?> answers;
  final asked = <String>[];
  final headers = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? body, Future<void>? cancel) async {
    asked.add('${options.method} ${options.uri}');
    headers.add(options.headers);
    final answer = answers.removeAt(0);
    if (answer == null) throw DioException.connectionError(requestOptions: options, reason: 'mock');
    final (status, json) = answer;
    return ResponseBody.fromString(
      jsonEncode(json),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

const _identity = (200, {'app': 'open-on-mac', 'apiVersion': 1});

(int, Object) _state(String state, {int status = 200, String? error}) =>
    (status, {'id': 'fire-tools', 'name': 'Fire Tools', 'state': state, 'error': ?error});

Pairing _pairing(String desktop, [List<String> others = const []]) => Pairing(
  desktop: DesktopAddress.parse(desktop),
  token: 'mock-token',
  device: const PairedDevice(id: 'mock', name: 'Mock phone', access: DeviceAccess.full),
  addresses: [for (final other in others) DesktopAddress.parse(other)],
);

void main() {
  final helper = Uri.parse('https://mac.example.ts.net:8445');
  MacOpener opener(_Helper answers) => MacOpener(helper, adapter: answers, pollInterval: Duration.zero);

  test('looks next to a Tailscale name of the paired desktop only', () {
    expect(MacOpener.helperFor(_pairing('https://mac.example.ts.net:10000')), helper);
    expect(MacOpener.helperFor(_pairing('http://192.168.1.20:47821', ['https://mac.example.ts.net:10000'])), helper);
    expect(MacOpener.helperFor(_pairing('http://100.100.1.2:47821')), isNull);
    expect(MacOpener.helperFor(_pairing('https://mac.example.com')), isNull);
  });

  test('is available when the helper may open the app, and never sees the token', () async {
    final answers = _Helper([_identity, _state('stopped')]);
    expect(await opener(answers).available(), isTrue);
    expect(answers.asked, [
      'GET https://mac.example.ts.net:8445/api/v1/identity',
      'GET https://mac.example.ts.net:8445/api/v1/apps/fire-tools',
    ]);
    expect(answers.headers.any((sent) => sent.keys.any((name) => name.toLowerCase() == 'authorization')), isFalse);
  });

  test('is not available without the helper, or when it refuses', () async {
    expect(await opener(_Helper([null])).available(), isFalse);
    expect(await opener(_Helper([(502, '')])).available(), isFalse);
    expect(
      await opener(
        _Helper([
          (200, {'app': 'another-app'}),
        ]),
      ).available(),
      isFalse,
    );
    expect(
      await opener(
        _Helper([
          _identity,
          (
            403,
            {
              'error': {'code': 'identity_not_allowed'},
            },
          ),
        ]),
      ).available(),
      isFalse,
    );
  });

  test('waits until the app runs', () async {
    final answers = _Helper([_state('starting', status: 202), _state('starting'), _state('running')]);
    await opener(answers).open();
    expect(answers.asked.first, 'POST https://mac.example.ts.net:8445/api/v1/apps/fire-tools/open');
    expect(answers.asked, hasLength(3));
  });

  test('says why the app did not open', () async {
    Matcher fails(String? reason) => throwsA(isA<MacOpenException>().having((e) => e.reason, 'reason', reason));
    await expectLater(
      opener(_Helper([_state('starting', status: 202), _state('stopped', error: 'Not installed')])).open(),
      fails('Not installed'),
    );
    await expectLater(
      opener(
        _Helper([
          (
            403,
            {
              'error': {'code': 'identity_not_allowed', 'message': 'Not allowed'},
            },
          ),
        ]),
      ).open(),
      fails('Not allowed'),
    );
    await expectLater(opener(_Helper([null])).open(), fails(null));
  });
}
