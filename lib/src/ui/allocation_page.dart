import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../model/views.dart';
import '../state/app_controller.dart';
import '../sync/sync_domain.dart';
import 'format.dart';
import 'home_screen.dart';

class AllocationPage extends ConsumerWidget {
  const AllocationPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final sync = ref.watch(appControllerProvider.select((app) => app.sync));
    final settings = SettingsView(sync.document(SyncDomain.settings));
    final allocation = Allocation.of(sync.document(SyncDomain.assetAllocation));
    if (allocation.holdings.isEmpty) return EmptyState(l10n.allocationEmpty);
    String money(double value) => formatMoney(value, settings, hiddenLabel: l10n.hiddenAmount);

    return ListView(
      children: [
        AmountRow(label: l10n.allocationTotal, amount: money(allocation.total), emphasis: true),
        const Divider(),
        for (final slice in allocation.slices)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(assetClassLabel(l10n, slice.assetClass), style: theme.textTheme.bodyLarge)),
                    Text('${formatPercent(slice.share)}  ${money(slice.value)}'),
                  ],
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  value: slice.share.clamp(0, 1).toDouble(),
                  minHeight: 6,
                  borderRadius: BorderRadius.circular(3),
                  semanticsLabel: assetClassLabel(l10n, slice.assetClass),
                  semanticsValue: formatPercent(slice.share),
                ),
              ],
            ),
          ),
        const Divider(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Text(l10n.allocationHoldings, style: theme.textTheme.titleSmall),
        ),
        for (final holding in allocation.holdings)
          ListTile(
            title: Text(holding.name.isEmpty ? holding.ticker : holding.name),
            subtitle: Text(
              [if (holding.ticker.isNotEmpty) holding.ticker, assetClassLabel(l10n, holding.assetClass)].join(' · '),
            ),
            trailing: Text(money(holding.value)),
          ),
      ],
    );
  }
}
