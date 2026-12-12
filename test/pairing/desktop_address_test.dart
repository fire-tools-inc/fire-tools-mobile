import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:flutter_test/flutter_test.dart';

Matcher throwsLinkError(PairingLinkError error) =>
    throwsA(isA<PairingLinkException>().having((e) => e.error, 'error', error));

void main() {
  group('PairingLink.parse', () {
    test('reads the origin and the code from the QR link of a tailnet desktop', () {
      final link = PairingLink.parse('https://synthetic-desktop.example-tailnet.ts.net/app/?pair=ABCD2345');
      expect(link.desktop.display, 'https://synthetic-desktop.example-tailnet.ts.net');
      expect(link.desktop.isEncrypted, isTrue);
      expect(link.desktop.apiBase.toString(), 'https://synthetic-desktop.example-tailnet.ts.net/api/v1');
      expect(link.code, 'ABCD2345');
    });

    test('reads a Wi-Fi link with a private address and port', () {
      final link = PairingLink.parse('http://192.168.1.20:47821/app/?pair=abcd-2345');
      expect(link.desktop.display, 'http://192.168.1.20:47821');
      expect(link.desktop.isEncrypted, isFalse);
      expect(link.desktop.apiBase.toString(), 'http://192.168.1.20:47821/api/v1');
      expect(link.code, 'ABCD2345');
    });

    test('a typed private address without a scheme uses HTTP and the device port', () {
      expect(DesktopAddress.parse(' 192.168.1.20 ').display, 'http://192.168.1.20:47821');
      expect(DesktopAddress.parse('10.0.0.7:5000').display, 'http://10.0.0.7:5000');
      expect(DesktopAddress.parse('[fd12:3456::1]:47821').display, 'http://[fd12:3456::1]:47821');
    });

    test('a typed name without a scheme uses HTTPS', () {
      expect(
        DesktopAddress.parse('synthetic-desktop.example-tailnet.ts.net').display,
        'https://synthetic-desktop.example-tailnet.ts.net',
      );
      expect(DesktopAddress.parse('desktop.example.test:8443/app/').display, 'https://desktop.example.test:8443');
    });

    test('has no code when the text carries none', () {
      expect(PairingLink.parse('https://desktop.example.test/app/').code, isNull);
      expect(PairingLink.parse('https://desktop.example.test/app/?pair=%20').code, isNull);
    });

    test('accepts plain HTTP on every range the desktop accepts connections from', () {
      for (final host in [
        '127.0.0.1',
        '10.1.2.3',
        '172.16.0.1',
        '172.31.255.254',
        '192.168.0.1',
        '169.254.10.10',
        '100.64.0.1',
        '100.127.255.254',
        '[::1]',
        '[fe80::1]',
        '[fd00::1]',
        '[::ffff:192.168.1.5]',
      ]) {
        expect(() => DesktopAddress.parse('http://$host:47821'), returnsNormally, reason: host);
      }
    });

    test('refuses plain HTTP to public addresses and to names', () {
      for (final target in [
        'http://203.0.113.10:47821',
        'http://172.32.0.1:47821',
        'http://100.128.0.1:47821',
        'http://192.169.0.1',
        'http://[2001:db8::1]:47821',
        'http://[::ffff:203.0.113.10]',
        'http://desktop.example.test',
        '203.0.113.10',
      ]) {
        expect(() => DesktopAddress.parse(target), throwsLinkError(PairingLinkError.notPrivateNetwork), reason: target);
      }
    });

    test('tells a Tailscale connection from HTTPS and from the local network', () {
      ConnectionKind kind(String address) => DesktopAddress.parse(address).connection;

      expect(kind('https://synthetic-desktop.example-tailnet.ts.net'), ConnectionKind.https);
      expect(kind('https://desktop.example.test'), ConnectionKind.https);
      expect(kind('http://100.101.102.103:47821'), ConnectionKind.tailscale);
      expect(kind('100.64.0.1'), ConnectionKind.tailscale);
      expect(kind('http://100.127.255.254:47821'), ConnectionKind.tailscale);
      expect(kind('http://[fd7a:115c:a1e0::1]:47821'), ConnectionKind.tailscale);
      expect(kind('http://192.168.1.20:47821'), ConnectionKind.localNetwork);
      expect(kind('http://10.0.0.7:47821'), ConnectionKind.localNetwork);
      expect(kind('http://[fd00::1]:47821'), ConnectionKind.localNetwork);
      expect(kind('http://[::ffff:100.101.102.103]:47821'), ConnectionKind.tailscale);
    });

    test('knows which addresses need Tailscale on the device', () {
      expect(DesktopAddress.parse('synthetic-desktop.example-tailnet.ts.net').usesTailscale, isTrue);
      expect(DesktopAddress.parse('https://SYNTHETIC-desktop.example-tailnet.TS.NET').usesTailscale, isTrue);
      expect(DesktopAddress.parse('100.101.102.103').usesTailscale, isTrue);
      expect(DesktopAddress.parse('https://desktop.example.test').usesTailscale, isFalse);
      expect(DesktopAddress.parse('https://not-ts.net.example.test').usesTailscale, isFalse);
      expect(DesktopAddress.parse('192.168.1.20').usesTailscale, isFalse);
    });

    test('refuses empty, malformed and non-web input', () {
      expect(() => DesktopAddress.parse('   '), throwsLinkError(PairingLinkError.empty));
      expect(() => DesktopAddress.parse('ftp://192.168.1.20'), throwsLinkError(PairingLinkError.unsupportedScheme));
      expect(() => DesktopAddress.parse('javascript:alert(1)'), throwsLinkError(PairingLinkError.unsupportedScheme));
      expect(
        () => DesktopAddress.parse('https://user:secret@desktop.example.test'),
        throwsLinkError(PairingLinkError.invalid),
      );
      expect(() => DesktopAddress.parse('https://'), throwsLinkError(PairingLinkError.invalid));
      expect(() => DesktopAddress.parse('http://192.168.1.20:notaport'), throwsLinkError(PairingLinkError.invalid));
    });
  });

  group('Pairing', () {
    final pairing = Pairing(
      desktop: DesktopAddress.parse('http://192.168.1.20:47821'),
      token: 'mock-token',
      device: const PairedDevice(id: 'device-1', name: 'Mock phone', access: DeviceAccess.read),
    );

    test('survives a save and load', () {
      final loaded = Pairing.fromJson(pairing.toJson())!;
      expect(loaded.desktop, pairing.desktop);
      expect(loaded.token, 'mock-token');
      expect(loaded.device.name, 'Mock phone');
      expect(loaded.canEdit, isFalse);
    });

    test('keeps the other addresses of the desktop and whether it proved itself', () {
      final tailnet = DesktopAddress.parse('https://synthetic-desktop.example-tailnet.ts.net');
      final known = pairing.copyWith(addresses: [tailnet, pairing.desktop], identityProven: true);
      final loaded = Pairing.fromJson(known.toJson())!;
      expect(loaded.addresses, [tailnet, pairing.desktop]);
      expect(loaded.otherAddresses, [tailnet]);
      expect(loaded.candidates, [pairing.desktop, tailnet]);
      expect(loaded.identityProven, isTrue);

      // A pairing saved before addresses were kept.
      final old = Pairing.fromJson({
        'origin': 'http://192.168.1.20:47821',
        'token': 'mock-token',
        'device': pairing.device.toJson(),
      })!;
      expect(old.addresses, isEmpty);
      expect(old.candidates, [pairing.desktop]);
      expect(old.identityProven, isFalse);

      final tampered = Pairing.fromJson({
        ...known.toJson(),
        'addresses': ['http://203.0.113.10', 7, 'http://10.0.0.7:47821'],
      })!;
      expect(tampered.addresses, [DesktopAddress.parse('http://10.0.0.7:47821')]);
    });

    test('rejects saved values that are incomplete or point at a refused address', () {
      expect(Pairing.fromJson(null), isNull);
      expect(Pairing.fromJson({...pairing.toJson(), 'token': ''}), isNull);
      expect(Pairing.fromJson({...pairing.toJson(), 'origin': 'http://203.0.113.10'}), isNull);
      expect(
        Pairing.fromJson({
          ...pairing.toJson(),
          'device': {'id': 'x', 'name': 'y', 'access': 'admin'},
        }),
        isNull,
      );
    });
  });
}
