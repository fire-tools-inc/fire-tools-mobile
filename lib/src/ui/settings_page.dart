import 'package:flutter/services.dart' show appBuildName;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../pairing/desktop_address.dart';
import '../state/app_controller.dart';
import 'app_update.dart';

class SettingsPage extends ConsumerWidget {
  const SettingsPage({super.key});

  Future<void> _unpair(BuildContext context, WidgetRef ref, int pending) async {
    final l10n = AppLocalizations.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.unpairTitle),
        content: Text([l10n.unpairBody, if (pending > 0) l10n.unpairPending(pending)].join('\n\n')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.unpairConfirm)),
        ],
      ),
    );
    if (confirmed != true) return;
    final told = await ref.read(appControllerProvider.notifier).unpair();
    if (!told) {
      messenger.showSnackBar(SnackBar(content: Text(l10n.unpairNotTold), duration: const Duration(seconds: 10)));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    final app = ref.watch(appControllerProvider);
    final pairing = app.pairing;
    if (pairing == null) return const SizedBox.shrink();
    final lastSync = app.sync.lastSyncedAt;

    return ListView(
      children: [
        ListTile(
          leading: const Icon(Icons.smartphone),
          title: Text(l10n.settingsDevice),
          subtitle: Text(pairing.device.name),
        ),
        ListTile(
          leading: Icon(pairing.canEdit ? Icons.edit_outlined : Icons.visibility_outlined),
          title: Text(l10n.settingsAccess),
          subtitle: Text(pairing.canEdit ? l10n.accessFull : l10n.accessRead),
        ),
        ListTile(
          leading: const Icon(Icons.computer),
          title: Text(l10n.settingsDesktop),
          subtitle: Text(pairing.desktop.display),
        ),
        ListTile(
          leading: Icon(switch (pairing.desktop.connection) {
            ConnectionKind.https => Icons.lock_outline,
            ConnectionKind.tailscale => Icons.vpn_lock,
            ConnectionKind.localNetwork => Icons.lock_open,
          }),
          title: Text(l10n.settingsConnection),
          subtitle: Text(switch (pairing.desktop.connection) {
            ConnectionKind.https => l10n.connectionEncrypted,
            ConnectionKind.tailscale => l10n.connectionTailscale,
            ConnectionKind.localNetwork => l10n.connectionPlain,
          }),
        ),
        if (pairing.otherAddresses.isNotEmpty)
          ListTile(
            key: const Key('settings-other-addresses'),
            leading: const Icon(Icons.alt_route),
            title: Text(l10n.settingsOtherAddresses),
            subtitle: Text(
              [
                for (final address in pairing.otherAddresses) address.display,
                l10n.settingsOtherAddressesNote,
              ].join('\n'),
            ),
            isThreeLine: true,
          ),
        ListTile(
          leading: const Icon(Icons.sync),
          title: Text(l10n.settingsLastSync),
          subtitle: Text(
            lastSync == null ? l10n.settingsNever : DateFormat.yMMMd(locale).add_Hm().format(lastSync.toLocal()),
          ),
          trailing: TextButton(
            onPressed: ref.read(appControllerProvider.notifier).syncNow,
            child: Text(l10n.settingsSyncNow),
          ),
        ),
        const Divider(),
        ListTile(
          leading: Icon(Icons.link_off, color: Theme.of(context).colorScheme.error),
          title: Text(l10n.settingsUnpair),
          onTap: () => _unpair(context, ref, app.sync.pendingCount),
        ),
        const UpdateSettings(),
        const Divider(),
        ListTile(
          leading: const Icon(Icons.info_outline),
          title: Text(l10n.settingsVersion),
          subtitle: const Text(appBuildName ?? '-'),
        ),
      ],
    );
  }
}
