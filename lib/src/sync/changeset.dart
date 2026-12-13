import 'dart:convert';
import 'dart:math';

import '../api/desktop_api.dart';
import 'sync_domain.dart';

typedef JsonMap = Map<String, dynamic>;

JsonMap deepCopy(JsonMap value) => jsonDecode(jsonEncode(value)) as JsonMap;

List<JsonMap> _maps(Object? value) => value is List
    ? [
        for (final item in value)
          if (item is Map) Map<String, dynamic>.from(item),
      ]
    : const [];

const _netWorthLeaves = ['assets', 'cashEntries', 'pensions', 'debts', 'taxes', 'operations'];

/// Every singleton and item of a cached document, for a replace (`PUT /state/{domain}`).
///
/// The desktop deletes the domain first and then applies this changeset, so it
/// must carry the whole document. Items get the placement fields the API
/// expects: `position`, and `year`/`month` for items that live in a month.
Changeset fullChangeset(SyncDomain domain, JsonMap document, {required bool initialize}) {
  final set = <String, dynamic>{};
  final upsert = <String, List<JsonMap>>{};
  void add(String collection, JsonMap item) => (upsert[collection] ??= []).add(item);
  List<JsonMap> placed(Object? items, [JsonMap extra = const {}]) {
    final list = _maps(items);
    return [
      for (var i = 0; i < list.length; i++) {...list[i], ...extra, 'position': i},
    ];
  }

  switch (domain) {
    case SyncDomain.settings:
      set['settings'] = document;
    case SyncDomain.calculator:
      set['inputs'] = document;
    case SyncDomain.assetAllocation:
      if (document['assetClassTargets'] != null) set['assetClassTargets'] = document['assetClassTargets'];
      placed(document['assets']).forEach((item) => add('assets', item));
    case SyncDomain.expenseTracker:
      set['config'] = {
        'currency': document['currency'],
        'currentYear': document['currentYear'],
        'currentMonth': document['currentMonth'],
      };
      if (document['planning'] is Map) set['planning'] = document['planning'];
      for (final year in _maps(document['years'])) {
        add('years', {'year': year['year'], 'isArchived': year['isArchived'] == true});
        for (final month in _maps(year['months'])) {
          final at = {'year': year['year'], 'month': month['month']};
          add('months', {...at, 'isClosed': month['isClosed'] == true});
          placed(month['expenses'], at).forEach((item) => add('expenses', item));
          placed(month['incomes'], at).forEach((item) => add('incomes', item));
          placed(month['budgets'], at).forEach((item) => add('monthBudgets', item));
        }
      }
      placed(document['globalBudgets']).forEach((item) => add('globalBudgets', item));
      placed(document['customCategories']).forEach((item) => add('customCategories', item));
      placed(document['categoryOverrides']).forEach((item) => add('categoryOverrides', item));
    case SyncDomain.netWorth:
      set['config'] = {
        'defaultCurrency': document['defaultCurrency'],
        'currentYear': document['currentYear'],
        'currentMonth': document['currentMonth'],
        'settings': document['settings'],
      };
      for (final year in _maps(document['years'])) {
        add('years', {'year': year['year'], 'isArchived': year['isArchived'] == true});
        for (final month in _maps(year['months'])) {
          final at = {'year': year['year'], 'month': month['month']};
          add('months', {
            ...at,
            'isFrozen': month['isFrozen'] == true,
            if (month['frozenDate'] != null) 'frozenDate': month['frozenDate'],
            if (month['monthNote'] != null) 'monthNote': month['monthNote'],
          });
          for (final leaf in _netWorthLeaves) {
            placed(month[leaf], at).forEach((item) => add(leaf, item));
          }
        }
      }
  }

  return {if (initialize) 'initialize': true, if (set.isNotEmpty) 'set': set, if (upsert.isNotEmpty) 'upsert': upsert};
}

/// What the user enters for a new expense.
class ExpenseDraft {
  const ExpenseDraft({
    required this.date,
    required this.amount,
    required this.description,
    required this.category,
    required this.expenseType,
  });

  final DateTime date;
  final double amount;
  final String description;
  final String category;

  /// `NEED` or `WANT`.
  final String expenseType;
}

String _isoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String newEntityId([Random? random]) {
  final source = random ?? Random.secure();
  final hex = [for (var i = 0; i < 8; i++) source.nextInt(256).toRadixString(16).padLeft(2, '0')].join();
  return 'mob-$hex';
}

/// The expense as the desktop stores it, without placement fields.
JsonMap expenseEntity(ExpenseDraft draft, {required String id}) => {
  'id': id,
  'type': 'expense',
  'date': _isoDate(draft.date),
  'amount': draft.amount,
  'description': draft.description,
  'category': draft.category,
  'expenseType': draft.expenseType,
  'isRecurring': false,
};

Changeset upsertExpenseChangeset(JsonMap entity, {required int year, required int month}) => {
  'upsert': {
    'expenses': [
      {...entity, 'year': year, 'month': month},
    ],
  },
};

Changeset deleteExpenseChangeset(String id) => {
  'delete': {
    'expenses': [id],
  },
};

/// Ids of the expenses a changeset adds or changes.
Iterable<String> upsertedExpenseIds(Changeset changeset) sync* {
  final upsert = changeset['upsert'];
  for (final item in rawMaps(upsert is Map ? upsert['expenses'] : null)) {
    if (item['id'] case final String id) yield id;
  }
}

/// Returns the cashflow document with [entity] added to its month, creating the
/// year and month when they do not exist yet. Shown until the desktop confirms.
JsonMap withExpense(
  JsonMap? document,
  JsonMap entity, {
  required int year,
  required int month,
  required DateTime today,
}) {
  final next = document == null
      ? <String, dynamic>{
          'years': <dynamic>[],
          'currentYear': today.year,
          'currentMonth': today.month,
          'currency': 'EUR',
          'globalBudgets': <dynamic>[],
        }
      : deepCopy(document);
  final years = (next['years'] as List?) ?? (next['years'] = <dynamic>[]);
  var yearData = years.whereType<Map<dynamic, dynamic>>().where((y) => y['year'] == year).firstOrNull;
  if (yearData == null) {
    yearData = <String, dynamic>{'year': year, 'isArchived': false, 'months': <dynamic>[]};
    years
      ..add(yearData)
      ..sort((a, b) => ((a as Map)['year'] as int).compareTo((b as Map)['year'] as int));
  }
  final months = (yearData['months'] as List?) ?? (yearData['months'] = <dynamic>[]);
  var monthData = months.whereType<Map<dynamic, dynamic>>().where((m) => m['month'] == month).firstOrNull;
  if (monthData == null) {
    monthData = <String, dynamic>{
      'year': year,
      'month': month,
      'isClosed': false,
      'incomes': <dynamic>[],
      'expenses': <dynamic>[],
      'budgets': <dynamic>[],
    };
    months
      ..add(monthData)
      ..sort((a, b) => ((a as Map)['month'] as int).compareTo((b as Map)['month'] as int));
  }
  ((monthData['expenses'] as List?) ?? (monthData['expenses'] = <dynamic>[])).add(entity);
  return next;
}

/// Returns the cashflow document without the expense [id].
JsonMap withoutExpense(JsonMap document, String id) {
  final next = deepCopy(document);
  for (final year in rawMaps(next['years'])) {
    for (final month in rawMaps(year['months'])) {
      final expenses = month['expenses'];
      if (expenses is List) expenses.removeWhere((e) => e is Map && e['id'] == id);
    }
  }
  return next;
}

/// The maps inside a JSON list; anything else in it is skipped.
Iterable<Map<dynamic, dynamic>> rawMaps(Object? value) =>
    value is List ? value.whereType<Map<dynamic, dynamic>>() : const [];
