import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../model/views.dart';
import '../state/app_controller.dart';
import '../sync/sync_domain.dart';
import '../sync/sync_engine.dart';
import 'format.dart';
import 'home_screen.dart';

class OverviewPage extends ConsumerWidget {
  const OverviewPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final theme = Theme.of(context);
    final sync = ref.watch(appControllerProvider.select((app) => app.sync));
    final today = ref.watch(dependenciesProvider).now();
    final settings = SettingsView(sync.document(SyncDomain.settings));
    String money(double value) => formatMoney(value, settings, hiddenLabel: l10n.hiddenAmount);

    final netWorthDocument = sync.document(SyncDomain.netWorth);
    final netWorthPeriods = NetWorthMonth.periods(netWorthDocument);
    final netWorth = netWorthPeriods.isEmpty
        ? null
        : NetWorthMonth.of(netWorthDocument, netWorthPeriods.last, today: today);
    final cashflowDocument = sync.document(SyncDomain.expenseTracker);
    final cashflow = CashflowMonth.of(cashflowDocument, Period.of(today), settings);
    final allocation = Allocation.of(sync.document(SyncDomain.assetAllocation));

    final hasAnything =
        netWorth != null || allocation.holdings.isNotEmpty || CashflowMonth.periods(cashflowDocument).isNotEmpty;
    if (!hasAnything) {
      final waiting = sync.lastSyncedAt == null && sync.phase != SyncPhase.failed && sync.phase != SyncPhase.offline;
      return EmptyState(waiting ? l10n.overviewWaiting : l10n.overviewEmpty);
    }

    return RefreshIndicator(
      onRefresh: ref.read(appControllerProvider.notifier).syncNow,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (netWorth != null)
            Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.navNetWorth, style: theme.textTheme.labelLarge),
                    const SizedBox(height: 8),
                    Text(
                      money(netWorth.netWorth),
                      key: const Key('overview-net-worth'),
                      style: theme.textTheme.headlineMedium?.copyWith(color: theme.colorScheme.primary),
                    ),
                    const SizedBox(height: 4),
                    Text(l10n.overviewAsOf(formatMonth(netWorth.period, locale)), style: theme.textTheme.bodySmall),
                  ],
                ),
              ),
            ),
          Card(
            child: Column(
              children: [
                AmountRow(label: l10n.overviewSpent, amount: money(cashflow.totalExpenses)),
                AmountRow(label: l10n.overviewIncome, amount: money(cashflow.totalIncome)),
              ],
            ),
          ),
          if (allocation.holdings.isNotEmpty)
            Card(
              child: AmountRow(label: l10n.overviewPortfolio, amount: money(allocation.total)),
            ),
        ],
      ),
    );
  }
}
