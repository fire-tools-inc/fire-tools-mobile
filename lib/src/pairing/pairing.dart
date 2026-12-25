import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../log.dart';
import 'desktop_address.dart';

enum DeviceAccess {
  full,
  read;

  static DeviceAccess? fromWire(Object? value) => switch (value) {
    'full' => DeviceAccess.full,
    'read' => DeviceAccess.read,
    _ => null,
  };
}

/// This device as the desktop knows it.
class PairedDevice {
  const PairedDevice({required this.id, required this.name, required this.access});

  final String id;
  final String name;
  final DeviceAccess access;

  static PairedDevice? fromJson(Object? json) {
    if (json is! Map) return null;
    final id = json['id'];
    final name = json['name'];
    final access = DeviceAccess.fromWire(json['access']);
    if (id is! String || id.isEmpty || name is! String || access == null) return null;
    return PairedDevice(id: id, name: name, access: access);
  }

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'access': access.name};
}

/// A desktop this device is paired with and the token that proves it.
class Pairing {
  const Pairing({
    required this.desktop,
    required this.token,
    required this.device,
    this.addresses = const [],
    this.identityProven = false,
  });

  /// The address in use: the one the user paired with, then the last one that answered.
  final DesktopAddress desktop;
  final String token;
  final PairedDevice device;

  /// Every address the desktop said it can be reached at, best first.
  final List<DesktopAddress> addresses;

  /// Whether the desktop proved its identity at least once. From then on an
  /// address that cannot prove it is never trusted.
  final bool identityProven;

  bool get canEdit => device.access == DeviceAccess.full;

  /// Known addresses other than the one in use.
  List<DesktopAddress> get otherAddresses => [
    for (final address in addresses)
      if (address != desktop) address,
  ];

  /// Every address worth trying, the one in use first.
  List<DesktopAddress> get candidates => [desktop, ...otherAddresses];

  Pairing copyWith({DesktopAddress? desktop, List<DesktopAddress>? addresses, bool? identityProven}) => Pairing(
    desktop: desktop ?? this.desktop,
    token: token,
    device: device,
    addresses: addresses ?? this.addresses,
    identityProven: identityProven ?? this.identityProven,
  );

  static Pairing? fromJson(Object? json) {
    if (json is! Map) return null;
    final origin = json['origin'];
    final token = json['token'];
    final device = PairedDevice.fromJson(json['device']);
    if (origin is! String || token is! String || token.isEmpty || device == null) return null;
    try {
      return Pairing(
        desktop: DesktopAddress.parse(origin),
        token: token,
        device: device,
        addresses: DesktopAddress.parseList(json['addresses']),
        identityProven: json['proven'] == true,
      );
    } on PairingLinkException {
      return null;
    }
  }

  Map<String, Object?> toJson() => {
    'origin': desktop.display,
    'token': token,
    'device': device.toJson(),
    'addresses': [for (final address in addresses) address.display],
    'proven': identityProven,
  };
}

abstract interface class PairingStore {
  Future<Pairing?> load();
  Future<void> save(Pairing pairing);
  Future<void> clear();
}

/// Keeps the device token in the Android Keystore or the iOS Keychain, never in plain preferences.
class SecurePairingStore implements PairingStore {
  /// iOS keeps Keychain items when an app is deleted. With [installDirectory], a folder that is deleted
  /// with the app, a token left behind by an earlier installation is erased instead of used.
  SecurePairingStore({this._storage = const FlutterSecureStorage(iOptions: _iosOptions), this._installDirectory});

  static const _key = 'fire-tools-device-pairing';

  /// Readable only on this device: not in backups and not in iCloud Keychain.
  static const _iosOptions = IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device);

  final FlutterSecureStorage _storage;
  final Future<Directory> Function()? _installDirectory;

  Future<File?> _installMarker() async {
    final directory = _installDirectory;
    return directory == null ? null : File('${(await directory()).path}/fire-tools-installed');
  }

  @override
  Future<Pairing?> load() async {
    try {
      final marker = await _installMarker();
      if (marker != null && !await marker.exists()) {
        await _storage.delete(key: _key);
        return null;
      }
      final raw = await _storage.read(key: _key);
      if (raw == null) return null;
      final pairing = Pairing.fromJson(jsonDecode(raw));
      if (pairing == null) log.warning('pairing-store', 'The saved pairing is not readable; pair this device again.');
      return pairing;
    } on Object catch (error) {
      log.error('pairing-store', 'The saved pairing could not be read.', error);
      return null;
    }
  }

  @override
  Future<void> save(Pairing pairing) async {
    await (await _installMarker())?.create(recursive: true);
    await _storage.write(key: _key, value: jsonEncode(pairing.toJson()));
  }

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

class MemoryPairingStore implements PairingStore {
  MemoryPairingStore([this._pairing]);

  Pairing? _pairing;

  @override
  Future<Pairing?> load() async => _pairing;

  @override
  Future<void> save(Pairing pairing) async => _pairing = pairing;

  @override
  Future<void> clear() async => _pairing = null;
}
