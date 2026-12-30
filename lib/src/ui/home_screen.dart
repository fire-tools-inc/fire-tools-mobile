import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../api/mac_opener.dart';
import '../model/views.dart';
import '../state/app_controller.dart';
import '../sync/sync_domain.dart';
import '../sync/sync_engine.dart';
import 'allocation_page.dart';
import 'cashflow_page.dart';
import 'net_worth_page.dart';
import 'open_on_mac.dart';
import 'overview_page.dart';
import 'settings_page.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final app = ref.watch(appControllerProvider);
    final settings = SettingsView(app.sync.document(SyncDomain.settings));
    final title = settings.accountName.isEmpty ? l10n.appTitle : settings.accountName;
    final pages = [
      const OverviewPage(),
      const CashflowPage(),
      const NetWorthPage(),
      const AllocationPage(),
      const SettingsPage(),
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(title),
        actions: [
          if (!app.canEdit)
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Chip(
                avatar: const Icon(Icons.visibility, size: 18),
                label: Text(l10n.statusViewOnly),
                visualDensity: VisualDensity.compact,
              ),
            ),
          if (app.sync.busy)
            const Padding(
              padding: EdgeInsets.only(right: 16),
              child: SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2)),
            ),
        ],
      ),
      body: Column(
        children: [
          const StatusBanner(),
          Expanded(
            child: IndexedStack(index: _index, children: pages),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (index) => setState(() => _index = index),
        destinations: [
          NavigationDestination(icon: const Icon(Icons.dashboard_outlined), label: l10n.navOverview),
          NavigationDestination(icon: const Icon(Icons.receipt_long_outlined), label: l10n.navCashflow),
          NavigationDestination(icon: const Icon(Icons.account_balance_outlined), label: l10n.navNetWorth),
          NavigationDestination(icon: const Icon(Icons.pie_chart_outline), label: l10n.navAllocation),
          NavigationDestination(icon: const Icon(Icons.settings_outlined), label: l10n.navSettings),
        ],
      ),
    );
  }
}

/// Tells the user when the copy on screen may be stale or an edit did not go through.
class StatusBanner extends ConsumerWidget {
  const StatusBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final scheme = Theme.of(context).colorScheme;
    final sync = ref.watch(appControllerProvider.select((app) => app.sync));
    final controller = ref.read(appControllerProvider.notifier);
    final pairing = ref.watch(appControllerProvider.select((app) => app.pairing));
    final helper = pairing == null ? null : MacOpener.helperFor(pairing);
    final rows = <Widget>[];

    final issue = sync.issue;
    if (issue != null) {
      final text = sync.phase == SyncPhase.failed
          ? l10n.statusSyncFailed(issue.message)
          : l10n.statusChangeRefused(issue.message);
      rows.add(
        _BannerRow(
          icon: Icons.error_outline,
          color: scheme.errorContainer,
          onColor: scheme.onErrorContainer,
          text: text,
          actionLabel: sync.phase == SyncPhase.failed ? l10n.retry : l10n.dismiss,
          onAction: sync.phase == SyncPhase.failed ? controller.syncNow : controller.dismissIssue,
        ),
      );
    }
    if (sync.phase == SyncPhase.offline) {
      rows.add(
        _BannerRow(
          icon: Icons.cloud_off,
          color: scheme.surfaceContainerHighest,
          onColor: scheme.onSurface,
          text: l10n.statusOffline,
          actionLabel: l10n.retry,
          onAction: controller.syncNow,
        ),
      );
      if (helper != null) rows.add(OpenOnMacBar(key: ValueKey(helper), helper: helper));
    }
    if (sync.heldCount > 0) {
      rows.add(
        _BannerRow(
          icon: Icons.sync_problem,
          color: scheme.tertiaryContainer,
          onColor: scheme.onTertiaryContainer,
          text: l10n.statusHeld(sync.heldCount),
          actionLabel: l10n.heldReview,
          onAction: () => _reviewHeld(context, controller, sync.heldCount),
        ),
      );
    }
    final waiting = sync.pendingCount - sync.heldCount;
    if (waiting > 0) {
      rows.add(
        _BannerRow(
          icon: Icons.schedule_send,
          color: scheme.secondaryContainer,
          onColor: scheme.onSecondaryContainer,
          text: l10n.statusPending(waiting),
        ),
      );
    }
    return Column(mainAxisSize: MainAxisSize.min, children: rows);
  }

  /// Asks whether the edits held back are sent on top of the desktop's changes or discarded.
  Future<void> _reviewHeld(BuildContext context, AppController controller, int count) async {
    final l10n = AppLocalizations.of(context);
    final send = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.heldTitle),
        content: Text(l10n.heldBody(count)),
        actionsOverflowButtonSpacing: 4,
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(l10n.heldLater)),
          OutlinedButton(
            key: const Key('held-discard'),
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(l10n.heldDiscard),
          ),
          FilledButton(
            key: const Key('held-send'),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(l10n.heldSend),
          ),
        ],
      ),
    );
    if (send != null) await controller.resolveHeld(send: send);
  }
}

class _BannerRow extends StatelessWidget {
  const _BannerRow({
    required this.icon,
    required this.color,
    required this.onColor,
    required this.text,
    this.actionLabel,
    this.onAction,
  });

  final IconData icon;
  final Color color;
  final Color onColor;
  final String text;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Material(
        color: color,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(
            children: [
              Icon(icon, size: 20, color: onColor),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(text, style: TextStyle(color: onColor)),
                ),
              ),
              if (actionLabel != null)
                TextButton(
                  onPressed: onAction,
                  child: Text(actionLabel!, style: TextStyle(color: onColor)),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Month title with previous and next buttons.
class MonthSwitcher extends StatelessWidget {
  const MonthSwitcher({super.key, required this.label, required this.onPrevious, required this.onNext});

  final String label;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          IconButton(icon: const Icon(Icons.chevron_left), tooltip: l10n.previousMonth, onPressed: onPrevious),
          Expanded(
            child: Text(label, textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleMedium),
          ),
          IconButton(icon: const Icon(Icons.chevron_right), tooltip: l10n.nextMonth, onPressed: onNext),
        ],
      ),
    );
  }
}

/// A labelled amount on one line.
class AmountRow extends StatelessWidget {
  const AmountRow({super.key, required this.label, required this.amount, this.emphasis = false, this.subtitle});

  final String label;
  final String amount;
  final bool emphasis;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = emphasis ? theme.textTheme.titleMedium : theme.textTheme.bodyLarge;
    return ListTile(
      title: Text(label, style: style),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: Text(amount, style: style?.copyWith(fontFeatures: const [FontFeature.tabularFigures()])),
    );
  }
}

/// Centered text for a page with nothing to list.
class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Text(text, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
      ),
    );
  }
}
