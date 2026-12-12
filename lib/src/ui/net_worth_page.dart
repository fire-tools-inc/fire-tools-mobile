import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../model/views.dart';
import '../state/app_controller.dart';
import '../sync/sync_domain.dart';
import 'format.dart';
import 'home_screen.dart';

class NetWorthPage extends ConsumerStatefulWidget {
  const NetWorthPage({super.key});

  @override
  ConsumerState<NetWorthPage> createState() => _NetWorthPageState();
}

class _NetWorthPageState extends ConsumerState<NetWorthPage> {
  Period? _selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final sync = ref.watch(appControllerProvider.select((app) => app.sync));
    final today = ref.watch(dependenciesProvider).now();
    final settings = SettingsView(sync.document(SyncDomain.settings));
    final document = sync.document(SyncDomain.netWorth);
    final periods = NetWorthMonth.periods(document);
    if (periods.isEmpty) return EmptyState(l10n.netWorthEmpty);

    final period = periods.contains(_selected) ? _selected! : periods.last;
    final index = periods.indexOf(period);
    final month = NetWorthMonth.of(document, period, today: today);
    String money(double value) => formatMoney(value, settings, hiddenLabel: l10n.hiddenAmount);

    return Column(
      children: [
        MonthSwitcher(
          label: formatMonth(period, locale),
          onPrevious: index > 0 ? () => setState(() => _selected = periods[index - 1]) : null,
          onNext: index < periods.length - 1 ? () => setState(() => _selected = periods[index + 1]) : null,
        ),
        Expanded(
          child: ListView(
            children: [
              AmountRow(label: l10n.navNetWorth, amount: money(month.netWorth), emphasis: true),
              const Divider(),
              AmountRow(label: l10n.netWorthAssets, amount: money(month.assets)),
              AmountRow(label: l10n.netWorthCash, amount: money(month.cash)),
              AmountRow(
                label: month.includesPensions ? l10n.netWorthPensions : l10n.netWorthPensionsExcluded,
                amount: money(month.pensions),
              ),
              AmountRow(label: l10n.netWorthDebts, amount: money(-month.debts)),
              AmountRow(label: l10n.netWorthTaxes, amount: money(-month.taxLiability)),
            ],
          ),
        ),
      ],
    );
  }
}
