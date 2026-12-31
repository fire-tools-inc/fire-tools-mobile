import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../state/updates_controller.dart';
import '../update/app_updates.dart';
import 'banner_row.dart';

/// Offers a new version of the app. Shows nothing otherwise.
class UpdateBanner extends ConsumerWidget {
  const UpdateBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(updatesControllerProvider);
    final dismissed = ref.watch(dismissedUpdateProvider);
    if (status == null || status.version == dismissed) return const SizedBox.shrink();
    final ready = status.phase == UpdatePhase.ready;
    if (!ready && status.phase != UpdatePhase.available) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final controller = ref.read(updatesControllerProvider.notifier);
    return BannerRow(
      icon: Icons.system_update,
      color: scheme.primaryContainer,
      onColor: scheme.onPrimaryContainer,
      text: _stateText(context, l10n, status),
      actionLabel: ready ? l10n.updateInstall : l10n.updateDownload,
      onAction: ready ? controller.install : controller.check,
      closeLabel: l10n.dismiss,
      onClose: () => ref.read(dismissedUpdateProvider.notifier).dismiss(status.version),
    );
  }
}

/// The settings of the app's own updates. Shows nothing in a build that does not update itself.
class UpdateSettings extends ConsumerWidget {
  const UpdateSettings({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(updatesControllerProvider);
    if (status == null) return const SizedBox.shrink();
    final l10n = AppLocalizations.of(context);
    final controller = ref.read(updatesControllerProvider.notifier);
    final (label, action) = switch (status.phase) {
      UpdatePhase.ready => (l10n.updateInstall, controller.install),
      UpdatePhase.available => (l10n.updateDownload, controller.check),
      _ => (l10n.updateCheck, controller.check),
    };
    return Column(
      children: [
        const Divider(),
        SwitchListTile(
          key: const Key('settings-automatic-updates'),
          secondary: const Icon(Icons.update),
          title: Text(l10n.updateAutomatic),
          subtitle: Text(
            [
              l10n.updateAutomaticNote,
              if (status.automatic && !status.notifications) l10n.updateNotificationsOff,
            ].join('\n'),
          ),
          value: status.automatic,
          onChanged: controller.setAutomatic,
        ),
        ListTile(
          leading: const Icon(Icons.system_update),
          title: Text(l10n.updateTitle),
          subtitle: Text(_stateText(context, l10n, status)),
          trailing: TextButton(
            key: const Key('settings-update-action'),
            onPressed: status.busy ? null : action,
            child: Text(label),
          ),
        ),
      ],
    );
  }
}

String _stateText(BuildContext context, AppLocalizations l10n, UpdateStatus status) {
  final checkedAt = status.checkedAt;
  final problem = switch (status.problem) {
    UpdateProblem.network => l10n.updateProblemNetwork,
    UpdateProblem.release => l10n.updateProblemRelease,
    UpdateProblem.verification => l10n.updateProblemVerification,
    UpdateProblem.storage => l10n.updateProblemStorage,
    UpdateProblem.install => l10n.updateProblemInstall(status.detail),
    null => null,
  };
  final state = switch (status.phase) {
    UpdatePhase.idle => problem == null ? l10n.updateIdle : null,
    UpdatePhase.checking => l10n.updateChecking,
    UpdatePhase.current => l10n.updateCurrent(
      checkedAt == null
          ? l10n.settingsNever
          : DateFormat.yMMMd(Localizations.localeOf(context).toLanguageTag()).add_Hm().format(checkedAt),
    ),
    UpdatePhase.available => l10n.updateAvailable(status.version, status.megabytes),
    UpdatePhase.downloading => l10n.updateDownloading(status.version, status.percent),
    UpdatePhase.ready => l10n.updateReady(status.version),
    UpdatePhase.installing => l10n.updateInstalling(status.version),
  };
  return [?state, ?problem].join('\n');
}
