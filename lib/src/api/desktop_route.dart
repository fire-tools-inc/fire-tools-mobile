import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../log.dart';
import '../pairing/desktop_address.dart';
import '../pairing/pairing.dart';
import 'desktop_api.dart';

/// How an address answered when asked to prove it is the paired desktop.
enum ProbeResult {
  /// It holds this device's pairing.
  proven,

  /// It is a desktop, and this device is not paired with it (any more).
  deviceUnknown,

  /// It does not know the question: a desktop from before identity proofs.
  unsupported,

  /// No answer, a wrong proof, or anything else.
  failed,
}

typedef IdentityProbe = Future<ProbeResult> Function(DesktopAddress address);

/// What the desktop answers to a nonce: an HMAC keyed with the SHA-256 of the
/// device token, which the desktop stores and nobody else knows.
String desktopProof({required String token, required String deviceId, required String nonce}) {
  final key = sha256.convert(utf8.encode(token)).bytes;
  return Hmac(sha256, key).convert(utf8.encode('fire-tools-desktop-proof-v1\n$deviceId\n$nonce')).toString();
}

/// Picks the address to reach the desktop at, among the ones it is known by.
///
/// Private addresses are reused on other networks, so an address is used only
/// after it proved, in this session, that the paired desktop is behind it.
class DesktopRoute {
  DesktopRoute(this._pairing, {required this._probe, this._onPairingChanged});

  final IdentityProbe _probe;
  final void Function(Pairing pairing)? _onPairingChanged;
  Pairing _pairing;
  DesktopAddress? _verified;
  Future<DesktopAddress>? _resolving;

  Pairing get pairing => _pairing;

  /// The address that proved itself in this session, if any.
  DesktopAddress? get verified => _verified;

  /// Forgets that [address] proved itself, after it stopped answering.
  void invalidate(DesktopAddress address) {
    if (_verified == address) _verified = null;
  }

  /// Takes the addresses the desktop says it can be reached at.
  void learn(List<DesktopAddress> addresses) {
    if (addresses.isEmpty || _sameAddresses(addresses, _pairing.addresses)) return;
    _update(_pairing.copyWith(addresses: addresses));
  }

  /// Finds an address the desktop answers at. Throws [ApiException]: `network`
  /// when none does, `unauthorized` when the desktop removed this device.
  Future<DesktopAddress> resolve() => _resolving ??= _resolve().whenComplete(() => _resolving = null);

  Future<DesktopAddress> _resolve() async {
    final candidates = _pairing.candidates;
    final results = <DesktopAddress, ProbeResult>{};
    final firstProven = Completer<DesktopAddress?>();
    var pending = candidates.length;
    for (final candidate in candidates) {
      unawaited(
        _ask(candidate).then((result) {
          results[candidate] = result;
          pending -= 1;
          if (firstProven.isCompleted) return;
          if (result == ProbeResult.proven) {
            firstProven.complete(candidate);
          } else if (pending == 0) {
            firstProven.complete(null);
          }
        }),
      );
    }

    final proven = await firstProven.future;
    if (proven != null) {
      if (proven != _pairing.desktop) {
        log.info('route', 'The desktop is now reached over ${proven.connection.name}.');
      }
      _verified = proven;
      if (proven != _pairing.desktop || !_pairing.identityProven) {
        _update(_pairing.copyWith(desktop: proven, identityProven: true));
      }
      return proven;
    }
    if (results.containsValue(ProbeResult.deviceUnknown)) {
      throw const ApiException('unauthorized', 'The desktop removed this device.', status: 401);
    }
    final paired = _pairing.desktop;
    if (!_pairing.identityProven && results[paired] == ProbeResult.unsupported) {
      // A desktop from before identity proofs: keep using the address the user paired with.
      _verified = paired;
      return paired;
    }
    throw const ApiException('network', 'The desktop could not be reached.');
  }

  Future<ProbeResult> _ask(DesktopAddress address) async {
    try {
      return await _probe(address);
    } on Object catch (error) {
      log.warning('route', 'An address of the desktop could not be checked: $error');
      return ProbeResult.failed;
    }
  }

  void _update(Pairing next) {
    _pairing = next;
    _onPairingChanged?.call(next);
  }
}

bool _sameAddresses(List<DesktopAddress> a, List<DesktopAddress> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i += 1) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
