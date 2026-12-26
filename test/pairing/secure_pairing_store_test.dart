import 'dart:io';

import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_desktop.dart';

void main() {
  late Directory installation;
  final pairing = FakeDesktop().issuePairing();

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    installation = await Directory.systemTemp.createTemp('fire-tools-install-');
  });

  tearDown(() async {
    if (await installation.exists()) await installation.delete(recursive: true);
  });

  SecurePairingStore store() => SecurePairingStore(installDirectory: () async => installation);

  test('a pairing survives a restart until it is cleared', () async {
    await store().save(pairing);
    expect((await store().load())!.token, pairing.token);

    await store().clear();
    expect(await store().load(), isNull);
  });

  test('a token left in the Keychain by a deleted installation is erased, not used', () async {
    await store().save(pairing);
    await installation.delete(recursive: true);

    expect(await store().load(), isNull);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);

    await store().save(pairing);
    expect((await store().load())!.token, pairing.token);
  });

  test('without an installation folder the saved token is always used', () async {
    await SecurePairingStore().save(pairing);
    expect((await SecurePairingStore().load())!.token, pairing.token);
  });
}
