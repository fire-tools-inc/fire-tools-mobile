import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../api/desktop_api.dart';
import '../log.dart';
import '../pairing/desktop_address.dart';
import '../state/app_controller.dart';
import 'app_update.dart';
import 'format.dart';
import 'scan_screen.dart';

/// Opens the QR scanner and returns the scanned text; tests replace it.
typedef QrScanner = Future<String?> Function(BuildContext context);

Future<String?> _scanWithCamera(BuildContext context) =>
    Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const ScanScreen()));

class PairScreen extends ConsumerStatefulWidget {
  const PairScreen({super.key, this.scanner = _scanWithCamera});

  final QrScanner scanner;

  @override
  ConsumerState<PairScreen> createState() => _PairScreenState();
}

class _PairScreenState extends ConsumerState<PairScreen> {
  final _address = TextEditingController();
  final _code = TextEditingController();
  final _name = TextEditingController();
  String? _addressError;
  String? _codeError;
  String? _failure;
  bool _working = false;
  bool _nameSeeded = false;

  @override
  void initState() {
    super.initState();
    _address.addListener(_refresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_nameSeeded) {
      _name.text = _defaultName(AppLocalizations.of(context));
      _nameSeeded = true;
    }
  }

  @override
  void dispose() {
    _address.dispose();
    _code.dispose();
    _name.dispose();
    super.dispose();
  }

  void _refresh() => setState(() {});

  String _defaultName(AppLocalizations l10n) {
    if (defaultTargetPlatform != TargetPlatform.iOS) return l10n.pairDeviceNameDefault;
    return MediaQuery.sizeOf(context).shortestSide >= 600 ? l10n.pairDeviceNameIpad : l10n.pairDeviceNameIphone;
  }

  String _failureText(AppLocalizations l10n, DesktopAddress desktop, ApiException error) {
    if (error.isUnreachable && desktop.usesTailscale) return l10n.errorUnreachableTailscale;
    // iOS fails the first connection to the Wi-Fi network while it asks for permission.
    if (error.isUnreachable &&
        defaultTargetPlatform == TargetPlatform.iOS &&
        desktop.connection == ConnectionKind.localNetwork) {
      return l10n.errorUnreachableLocalNetworkIos;
    }
    return apiErrorMessage(l10n, error);
  }

  DesktopAddress? _parsedAddress() {
    try {
      return DesktopAddress.parse(_address.text);
    } on PairingLinkException {
      return null;
    }
  }

  String _linkError(AppLocalizations l10n, PairingLinkError error) => switch (error) {
    PairingLinkError.empty => l10n.errorAddressEmpty,
    PairingLinkError.invalid => l10n.errorAddressInvalid,
    PairingLinkError.unsupportedScheme => l10n.errorAddressScheme,
    PairingLinkError.notPrivateNetwork => l10n.errorAddressNotPrivate,
  };

  Future<void> _scan() async {
    final l10n = AppLocalizations.of(context);
    final scanned = await widget.scanner(context);
    if (scanned == null || !mounted) return;
    try {
      final link = PairingLink.parse(scanned);
      if (link.code == null) throw const PairingLinkException(PairingLinkError.invalid);
      _address.text = link.desktop.display;
      _code.text = link.code!;
      await _submit();
    } on PairingLinkException {
      setState(() => _failure = l10n.scanNotFireTools);
    }
  }

  Future<void> _submit() async {
    final l10n = AppLocalizations.of(context);
    DesktopAddress? desktop;
    String? addressError;
    try {
      desktop = DesktopAddress.parse(_address.text);
    } on PairingLinkException catch (error) {
      addressError = _linkError(l10n, error.error);
    }
    final code = normalizePairingCode(_code.text);
    setState(() {
      _addressError = addressError;
      _codeError = code == null ? l10n.errorCodeEmpty : null;
      _failure = null;
    });
    if (desktop == null || code == null) return;

    setState(() => _working = true);
    try {
      await ref.read(appControllerProvider.notifier).pair(desktop, code, _name.text.trim());
    } on ApiException catch (error) {
      log.warning('pairing', 'Pairing failed: $error');
      if (mounted) setState(() => _failure = _failureText(l10n, desktop!, error));
    } on Object catch (error) {
      log.error('pairing', 'Pairing failed unexpectedly.', error);
      if (mounted) setState(() => _failure = l10n.errorUnexpected('unexpected'));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final desktop = _parsedAddress();
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            const UpdateBanner(),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 16),
                  Icon(Icons.local_fire_department, size: 56, color: theme.colorScheme.primary),
                  const SizedBox(height: 16),
                  Text(l10n.pairTitle, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
                  const SizedBox(height: 12),
                  Text(l10n.pairIntro, style: theme.textTheme.bodyMedium),
                  const SizedBox(height: 8),
                  Text(
                    l10n.pairNetworks,
                    style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _working ? null : _scan,
                    icon: const Icon(Icons.qr_code_scanner),
                    label: Text(l10n.pairScan),
                  ),
                  const SizedBox(height: 24),
                  TextField(
                    key: const Key('pair-address'),
                    controller: _address,
                    enabled: !_working,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: l10n.pairAddressLabel,
                      hintText: l10n.pairAddressHint,
                      errorText: _addressError,
                      errorMaxLines: 3,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (desktop?.connection == ConnectionKind.localNetwork) ...[
                    const SizedBox(height: 8),
                    _Notice(
                      icon: Icons.lock_open,
                      text: l10n.pairUnencryptedWarning,
                      color: theme.colorScheme.tertiary,
                    ),
                  ],
                  if (desktop?.connection == ConnectionKind.tailscale) ...[
                    const SizedBox(height: 8),
                    _Notice(icon: Icons.vpn_lock, text: l10n.pairTailscaleNotice, color: theme.colorScheme.primary),
                  ],
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('pair-code'),
                    controller: _code,
                    enabled: !_working,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.characters,
                    textInputAction: TextInputAction.next,
                    decoration: InputDecoration(
                      labelText: l10n.pairCodeLabel,
                      errorText: _codeError,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const Key('pair-name'),
                    controller: _name,
                    enabled: !_working,
                    maxLength: 60,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _submit(),
                    decoration: InputDecoration(
                      labelText: l10n.pairDeviceNameLabel,
                      border: const OutlineInputBorder(),
                    ),
                  ),
                  if (_failure != null) ...[
                    const SizedBox(height: 8),
                    _Notice(icon: Icons.error_outline, text: _failure!, color: theme.colorScheme.error),
                  ],
                  const SizedBox(height: 16),
                  FilledButton.tonal(
                    key: const Key('pair-submit'),
                    onPressed: _working ? null : _submit,
                    child: Text(_working ? l10n.pairWorking : l10n.pairSubmit),
                  ),
                  const SizedBox(height: 24),
                  Text(l10n.pairStorageNote, style: theme.textTheme.bodySmall),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  const _Notice({required this.icon, required this.text, required this.color});

  final IconData icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: Theme.of(context).textTheme.bodySmall?.copyWith(color: color)),
          ),
        ],
      ),
    );
  }
}
