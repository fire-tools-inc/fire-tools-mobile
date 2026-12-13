import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../log.dart';
import '../model/categories.dart';
import '../model/views.dart';
import '../state/app_controller.dart';
import '../sync/changeset.dart';
import '../sync/sync_domain.dart';
import '../sync/sync_engine.dart';
import 'format.dart';
import 'home_screen.dart';

class CashflowPage extends ConsumerStatefulWidget {
  const CashflowPage({super.key});

  @override
  ConsumerState<CashflowPage> createState() => _CashflowPageState();
}

class _CashflowPageState extends ConsumerState<CashflowPage> {
  Period? _selected;

  Future<void> _add(Period period, List<ExpenseCategory> categories) async {
    final today = ref.read(dependenciesProvider).now();
    final initial = Period.of(today) == period ? today : DateTime(period.year, period.month);
    final draft = await showModalBottomSheet<ExpenseDraft>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => ExpenseForm(categories: categories, initialDate: initial),
    );
    if (draft == null) return;
    try {
      await ref.read(appControllerProvider.notifier).addExpense(draft);
      if (mounted) setState(() => _selected = Period.of(draft.date));
    } on EditNotAllowed {
      log.warning('cashflow', 'An expense was not added: editing is not allowed right now.');
    }
  }

  Future<void> _delete(CashflowEntry entry) async {
    final l10n = AppLocalizations.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(l10n.expenseDeleteTitle),
        content: Text(l10n.expenseDeleteBody),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(l10n.cancel)),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(l10n.delete)),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await ref.read(appControllerProvider.notifier).deleteExpense(entry.id);
    } on EditNotAllowed {
      log.warning('cashflow', 'An expense was not deleted: editing is not allowed right now.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context);
    final theme = Theme.of(context);
    final app = ref.watch(appControllerProvider);
    final today = ref.watch(dependenciesProvider).now();
    final settings = SettingsView(app.sync.document(SyncDomain.settings));
    final document = app.sync.document(SyncDomain.expenseTracker);
    final categories = expenseCategories(document);
    final period = _selected ?? Period.of(today);
    final month = CashflowMonth.of(document, period, settings);
    String money(double value, {String? currency}) =>
        formatMoney(value, settings, currency: currency, hiddenLabel: l10n.hiddenAmount);

    Widget tile(CashflowEntry entry, {required bool expense}) {
      final label = expense ? categoryName(categories, entry.label) : incomeSourceLabel(l10n, entry.label);
      final waiting = expense && app.sync.pendingExpenseIds.contains(entry.id);
      return ListTile(
        title: Text(entry.description.isEmpty ? label : entry.description),
        subtitle: Text([entry.date, label, if (waiting) l10n.cashflowWaiting].join(' · ')),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(money(entry.amount, currency: entry.currency)),
            if (expense && app.canEdit)
              IconButton(icon: const Icon(Icons.delete_outline), tooltip: l10n.delete, onPressed: () => _delete(entry)),
          ],
        ),
      );
    }

    return Scaffold(
      floatingActionButton: app.canEdit
          ? FloatingActionButton.extended(
              onPressed: () => _add(period, categories),
              icon: const Icon(Icons.add),
              label: Text(l10n.cashflowAdd),
            )
          : null,
      body: Column(
        children: [
          MonthSwitcher(
            label: formatMonth(period, locale),
            onPrevious: () => setState(() => _selected = period.previous),
            onNext: () => setState(() => _selected = period.next),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.only(bottom: 88),
              children: [
                AmountRow(label: l10n.cashflowIncome, amount: money(month.totalIncome)),
                AmountRow(label: l10n.cashflowExpenses, amount: money(month.totalExpenses)),
                AmountRow(label: l10n.cashflowBalance, amount: money(month.balance), emphasis: true),
                if (month.unconverted > 0)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Text(l10n.cashflowUnconverted(month.unconverted), style: theme.textTheme.bodySmall),
                  ),
                const Divider(),
                if (month.expenses.isEmpty && month.incomes.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(32),
                    child: Text(l10n.cashflowEmpty, textAlign: TextAlign.center),
                  ),
                if (month.expenses.isNotEmpty) _SectionTitle(l10n.cashflowExpenses),
                for (final entry in month.expenses) tile(entry, expense: true),
                if (month.incomes.isNotEmpty) _SectionTitle(l10n.cashflowIncome),
                for (final entry in month.incomes) tile(entry, expense: false),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Text(text, style: Theme.of(context).textTheme.titleSmall),
    );
  }
}

/// Parses an amount typed with either decimal separator; null when it is not a positive number.
double? parseAmount(String text) {
  final value = double.tryParse(text.trim().replaceAll(',', '.'));
  return value != null && value.isFinite && value > 0 ? value : null;
}

/// Bottom sheet that returns an [ExpenseDraft].
class ExpenseForm extends StatefulWidget {
  const ExpenseForm({super.key, required this.categories, required this.initialDate});

  final List<ExpenseCategory> categories;
  final DateTime initialDate;

  @override
  State<ExpenseForm> createState() => _ExpenseFormState();
}

class _ExpenseFormState extends State<ExpenseForm> {
  final _amount = TextEditingController();
  final _description = TextEditingController();
  late DateTime _date = widget.initialDate;
  late ExpenseCategory _category = widget.categories.first;
  late String _type = _category.defaultType;
  String? _amountError;

  @override
  void dispose() {
    _amount.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(1900),
      lastDate: DateTime(2200, 12, 31),
    );
    if (picked != null) setState(() => _date = picked);
  }

  void _save() {
    final amount = parseAmount(_amount.text);
    if (amount == null) {
      setState(() => _amountError = AppLocalizations.of(context).expenseAmountInvalid);
      return;
    }
    Navigator.of(context).pop(
      ExpenseDraft(
        date: _date,
        amount: amount,
        description: _description.text.trim(),
        category: _category.id,
        expenseType: _type,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final locale = Localizations.localeOf(context).toLanguageTag();
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l10n.cashflowAdd, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            TextField(
              key: const Key('expense-amount'),
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(
                labelText: l10n.expenseAmount,
                errorText: _amountError,
                border: const OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const Key('expense-description'),
              controller: _description,
              maxLength: 200,
              decoration: InputDecoration(labelText: l10n.expenseDescription, border: const OutlineInputBorder()),
            ),
            const SizedBox(height: 4),
            DropdownButtonFormField<ExpenseCategory>(
              key: const Key('expense-category'),
              initialValue: _category,
              isExpanded: true,
              decoration: InputDecoration(labelText: l10n.expenseCategory, border: const OutlineInputBorder()),
              items: [
                for (final category in widget.categories) DropdownMenuItem(value: category, child: Text(category.name)),
              ],
              onChanged: (category) {
                if (category == null) return;
                setState(() {
                  _category = category;
                  _type = category.defaultType;
                });
              },
            ),
            const SizedBox(height: 12),
            SegmentedButton<String>(
              segments: [
                ButtonSegment(value: 'NEED', label: Text(l10n.expenseNeed)),
                ButtonSegment(value: 'WANT', label: Text(l10n.expenseWant)),
              ],
              selected: {_type},
              onSelectionChanged: (selection) => setState(() => _type = selection.first),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_today),
              label: Text('${l10n.expenseDate}: ${DateFormat.yMMMd(locale).format(_date)}'),
            ),
            const SizedBox(height: 16),
            FilledButton(key: const Key('expense-save'), onPressed: _save, child: Text(l10n.expenseSave)),
          ],
        ),
      ),
    );
  }
}
