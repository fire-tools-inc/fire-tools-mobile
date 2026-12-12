import 'dart:io' show InternetAddress, InternetAddressType;

/// Port of the desktop's device listener when the address has none.
const int defaultDevicePort = 47821;

/// Query parameter of the pairing link the desktop shows as a QR code.
const String pairingParameter = 'pair';

enum PairingLinkError { empty, invalid, unsupportedScheme, notPrivateNetwork }

/// What protects the traffic between this device and the desktop.
enum ConnectionKind {
  /// TLS, for example through Tailscale Serve.
  https,

  /// Plain HTTP to a tailnet address: inside the tunnel Tailscale encrypts.
  tailscale,

  /// Plain HTTP on the Wi-Fi or wired network: not encrypted.
  localNetwork,
}

class PairingLinkException implements Exception {
  const PairingLinkException(this.error);

  final PairingLinkError error;

  @override
  String toString() => 'PairingLinkException(${error.name})';
}

/// Origin of a Fire Tools desktop: `https://name` or `http://private-ip:port`.
class DesktopAddress {
  const DesktopAddress._(this.origin);

  final Uri origin;

  bool get isEncrypted => origin.scheme == 'https';

  ConnectionKind get connection {
    if (isEncrypted) return ConnectionKind.https;
    final address = InternetAddress.tryParse(origin.host);
    return address != null && isTailscaleAddress(address) ? ConnectionKind.tailscale : ConnectionKind.localNetwork;
  }

  /// True when the desktop is only reachable with Tailscale connected on this device.
  bool get usesTailscale => connection == ConnectionKind.tailscale || origin.host.toLowerCase().endsWith('.ts.net');

  Uri get apiBase => origin.replace(path: '/api/v1');

  String get display {
    final text = origin.toString();
    return text.endsWith('/') ? text.substring(0, text.length - 1) : text;
  }

  /// Accepts an origin, a host with an optional port, or a full pairing link.
  ///
  /// Plain HTTP is accepted for private, link-local, loopback and Tailscale
  /// addresses only, the same ranges the desktop accepts connections from.
  static DesktopAddress parse(String raw) => PairingLink.parse(raw).desktop;

  /// The addresses in a list the desktop sent, without the ones [parse] refuses.
  static List<DesktopAddress> parseList(Object? value, {int limit = 8}) {
    final addresses = <DesktopAddress>[];
    if (value is! List) return addresses;
    for (final entry in value) {
      if (entry is! String) continue;
      try {
        final address = DesktopAddress.parse(entry);
        if (!addresses.contains(address)) addresses.add(address);
      } on PairingLinkException {
        continue;
      }
      if (addresses.length == limit) break;
    }
    return addresses;
  }

  @override
  bool operator ==(Object other) => other is DesktopAddress && other.origin == origin;

  @override
  int get hashCode => origin.hashCode;

  @override
  String toString() => display;
}

/// What the desktop's QR code encodes: `<origin>/app/?pair=<CODE>`.
class PairingLink {
  const PairingLink(this.desktop, this.code);

  final DesktopAddress desktop;

  /// One-time pairing code, when the text carried one.
  final String? code;

  static PairingLink parse(String raw) {
    final text = raw.trim();
    if (text.isEmpty) throw const PairingLinkException(PairingLinkError.empty);

    final hasScheme = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*://').hasMatch(text);
    if (!hasScheme && RegExp(r'^[a-zA-Z][a-zA-Z0-9+.\-]*:(?!\d)').hasMatch(text)) {
      throw const PairingLinkException(PairingLinkError.unsupportedScheme);
    }
    final Uri uri;
    try {
      uri = Uri.parse(hasScheme ? text : '${_isIpAuthority(text) ? 'http' : 'https'}://$text');
    } on FormatException {
      throw const PairingLinkException(PairingLinkError.invalid);
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      throw const PairingLinkException(PairingLinkError.unsupportedScheme);
    }
    if (uri.host.isEmpty || uri.userInfo.isNotEmpty) {
      throw const PairingLinkException(PairingLinkError.invalid);
    }

    final address = InternetAddress.tryParse(uri.host);
    if (uri.scheme == 'http' && (address == null || !isPrivateNetworkAddress(address))) {
      throw const PairingLinkException(PairingLinkError.notPrivateNetwork);
    }

    final int? port;
    if (uri.hasPort) {
      port = uri.port;
    } else {
      port = !hasScheme && uri.scheme == 'http' ? defaultDevicePort : null;
    }
    final origin = Uri(scheme: uri.scheme, host: uri.host, port: port);
    return PairingLink(DesktopAddress._(origin), normalizePairingCode(uri.queryParameters[pairingParameter]));
  }

  static bool _isIpAuthority(String text) {
    final authority = text.split(RegExp(r'[/?#]')).first;
    if (authority.startsWith('[')) return true;
    final host = authority.contains(':') ? authority.substring(0, authority.lastIndexOf(':')) : authority;
    return InternetAddress.tryParse(host) != null;
  }
}

/// Upper-case letters and digits only, as the desktop compares codes; null when nothing is left.
String? normalizePairingCode(String? raw) {
  if (raw == null) return null;
  final code = raw.toUpperCase().replaceAll(RegExp('[^A-Z0-9]'), '');
  return code.isEmpty ? null : code;
}

/// True for loopback, private, link-local and Tailscale (carrier-grade NAT) addresses.
bool isPrivateNetworkAddress(InternetAddress address) {
  final bytes = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) return _isPrivateIPv4(bytes);
  if (address.type != InternetAddressType.IPv6 || bytes.length != 16) return false;
  final mapped = bytes.sublist(0, 10).every((b) => b == 0) && bytes[10] == 0xff && bytes[11] == 0xff;
  if (mapped) return _isPrivateIPv4(bytes.sublist(12));
  final loopback = bytes.sublist(0, 15).every((b) => b == 0) && bytes[15] == 1;
  final uniqueLocal = (bytes[0] & 0xfe) == 0xfc;
  final linkLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80;
  return loopback || uniqueLocal || linkLocal;
}

/// True for the ranges Tailscale gives to devices: `100.64.0.0/10` and `fd7a:115c:a1e0::/48`.
bool isTailscaleAddress(InternetAddress address) {
  final b = address.rawAddress;
  if (address.type == InternetAddressType.IPv4) return _isCarrierGradeNat(b);
  if (address.type != InternetAddressType.IPv6 || b.length != 16) return false;
  final mapped = b.sublist(0, 10).every((byte) => byte == 0) && b[10] == 0xff && b[11] == 0xff;
  if (mapped) return _isCarrierGradeNat(b.sublist(12));
  return b[0] == 0xfd && b[1] == 0x7a && b[2] == 0x11 && b[3] == 0x5c && b[4] == 0xa1 && b[5] == 0xe0;
}

bool _isCarrierGradeNat(List<int> b) => b.length == 4 && b[0] == 100 && b[1] >= 64 && b[1] <= 127;

bool _isPrivateIPv4(List<int> b) {
  if (b.length != 4) return false;
  return b[0] == 127 ||
      b[0] == 10 ||
      (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
      (b[0] == 192 && b[1] == 168) ||
      (b[0] == 169 && b[1] == 254) ||
      _isCarrierGradeNat(b);
}
