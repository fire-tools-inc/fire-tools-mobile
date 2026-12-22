import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../log.dart';
import '../state/app_controller.dart';
import '../sync/sync_engine.dart';

/// Asks which copy to keep when this device and the desktop hold different data.
class ConflictScreen extends ConsumerStatefulWidget {
  const ConflictScreen({super.key});

  @override
  ConsumerState<ConflictScreen> createState() => _ConflictScreenState();
}

class _ConflictScreenState extends ConsumerState<ConflictScreen> {
  bool _working = false;

  Future<void> _resolve({required bool keepDesktop}) async {
    setState(() => _working = true);
    try {
      await ref.read(appControllerProvider.notifier).resolveConflict(keepDesktop: keepDesktop);
    } on EditNotAllowed {
      log.warning('sync', 'A view-only device cannot replace the desktop data.');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final app = ref.watch(appControllerProvider);
    final issue = app.sync.issue;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Icon(Icons.call_split, size: 48, color: theme.colorScheme.tertiary),
            const SizedBox(height: 16),
            Text(l10n.conflictTitle, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(l10n.conflictBody),
            if (issue != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(l10n.conflictFailed(issue.message), style: TextStyle(color: theme.colorScheme.error)),
              ),
            ],
            const SizedBox(height: 24),
            FilledButton(
              key: const Key('conflict-keep-desktop'),
              onPressed: _working ? null : () => _resolve(keepDesktop: true),
              child: Text(l10n.conflictKeepDesktop),
            ),
            const SizedBox(height: 4),
            Text(l10n.conflictKeepDesktopHint, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            OutlinedButton(
              key: const Key('conflict-keep-device'),
              onPressed: _working || !app.canEdit ? null : () => _resolve(keepDesktop: false),
              child: Text(l10n.conflictKeepDevice),
            ),
            const SizedBox(height: 4),
            Text(
              app.canEdit ? l10n.conflictKeepDeviceHint : l10n.conflictViewOnly,
              style: theme.textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
            if (_working) ...[
              const SizedBox(height: 24),
              const Center(child: CircularProgressIndicator()),
              const SizedBox(height: 8),
              Text(l10n.working, textAlign: TextAlign.center),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shown after the desktop removed this device.
class RevokedScreen extends ConsumerWidget {
  const RevokedScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final controller = ref.read(appControllerProvider.notifier);
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const SizedBox(height: 24),
            Icon(Icons.link_off, size: 48, color: theme.colorScheme.error),
            const SizedBox(height: 16),
            Text(l10n.revokedTitle, style: theme.textTheme.headlineSmall, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            Text(l10n.revokedBody),
            const SizedBox(height: 24),
            OutlinedButton(key: const Key('revoked-retry'), onPressed: controller.syncNow, child: Text(l10n.retry)),
            const SizedBox(height: 12),
            FilledButton(
              key: const Key('revoked-pair-again'),
              onPressed: () => controller.forgetPairing(eraseData: false),
              child: Text(l10n.revokedPairAgain),
            ),
            const SizedBox(height: 4),
            Text(l10n.revokedKeepNote, style: theme.textTheme.bodySmall, textAlign: TextAlign.center),
            const SizedBox(height: 20),
            OutlinedButton(
              key: const Key('revoked-erase'),
              onPressed: () => controller.forgetPairing(eraseData: true),
              child: Text(l10n.revokedErase),
            ),
          ],
        ),
      ),
    );
  }
}
