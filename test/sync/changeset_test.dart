import 'dart:math';

import 'package:fire_tools_mobile/src/sync/changeset.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_desktop.dart';

void main() {
  group('fullChangeset', () {
    test('settings and calculator are sent as one singleton each', () {
      final settings = settingsDocument();
      expect(fullChangeset(SyncDomain.settings, settings, initialize: true), {
        'initialize': true,
        'set': {'settings': settings},
      });
      expect(fullChangeset(SyncDomain.calculator, {'initialSavings': 10}, initialize: false), {
        'set': {
          'inputs': {'initialSavings': 10},
        },
      });
    });

    test('asset allocation keeps the list order as positions', () {
      final changeset = fullChangeset(SyncDomain.assetAllocation, allocationDocument(), initialize: true);
      final assets = (changeset['upsert'] as Map)['assets'] as List;

      expect(assets.map((a) => (a as Map)['id']), ['aa-etf', 'aa-bond', 'aa-off']);
      expect(assets.map((a) => (a as Map)['position']), [0, 1, 2]);
      expect((changeset['set'] as Map)['assetClassTargets'], allocationDocument()['assetClassTargets']);
    });

    test('asset allocation without targets or holdings sends neither', () {
      expect(
        fullChangeset(SyncDomain.assetAllocation, {'assets': <dynamic>[], 'assetClassTargets': null}, initialize: true),
        {'initialize': true},
      );
    });

    test('cashflow places every item in its month', () {
      final changeset = fullChangeset(SyncDomain.expenseTracker, cashflowDocument(), initialize: true);
      final set = changeset['set'] as Map;
      final upsert = changeset['upsert'] as Map;

      expect(set['config'], {'currency': 'EUR', 'currentYear': 2026, 'currentMonth': 12});
      expect(set.containsKey('planning'), isFalse);
      expect(upsert['years'], [
        {'year': 2026, 'isArchived': false},
      ]);
      expect(upsert['months'], [
        {'year': 2026, 'month': 11, 'isClosed': true},
        {'year': 2026, 'month': 12, 'isClosed': false},
      ]);
      final expenses = (upsert['expenses'] as List).cast<Map<dynamic, dynamic>>();
      expect(expenses.map((e) => [e['id'], e['year'], e['month'], e['position']]), [
        ['exp-november', 2026, 11, 0],
        ['exp-groceries', 2026, 12, 0],
        ['exp-usd', 2026, 12, 1],
      ]);
      expect(expenses.last['currency'], 'USD');
      expect((upsert['incomes'] as List).single, containsPair('source', 'SALARY'));
      expect(upsert['monthBudgets'], [
        {'category': 'GROCERIES', 'monthlyBudget': 400.0, 'year': 2026, 'month': 12, 'position': 0},
      ]);
      expect(upsert['globalBudgets'], [
        {'category': 'TRAVEL', 'monthlyBudget': 100.0, 'position': 0},
      ]);
      expect((upsert['customCategories'] as List).single, containsPair('id', 'custom-pets'));
      expect((upsert['categoryOverrides'] as List).single, containsPair('name', 'Food shop'));
    });

    test('cashflow planning is sent when the document has it', () {
      final document = {
        ...cashflowDocument(),
        'planning': {'schedules': <dynamic>[], 'goals': <dynamic>[]},
      };
      final set = fullChangeset(SyncDomain.expenseTracker, document, initialize: true)['set'] as Map;
      expect(set['planning'], document['planning']);
    });

    test('net worth sends the month flags and every kind of entry', () {
      final changeset = fullChangeset(SyncDomain.netWorth, netWorthDocument(), initialize: true);
      final upsert = changeset['upsert'] as Map;

      expect((changeset['set'] as Map)['config'], {
        'defaultCurrency': 'EUR',
        'currentYear': 2026,
        'currentMonth': 10,
        'settings': {'showPensionInNetWorth': true, 'includeUnrealizedGains': true, 'syncWithAssetAllocation': false},
      });
      expect(upsert['months'], [
        {'year': 2026, 'month': 10, 'isFrozen': true, 'frozenDate': '2026-11-01'},
      ]);
      expect((upsert['assets'] as List).map((a) => (a as Map)['id']), ['nw-etf', 'nw-home']);
      expect(((upsert['assets'] as List).last as Map)['mortgageInfo'], isNotNull);
      expect(((upsert['cashEntries'] as List).single as Map), containsPair('month', 10));
      expect((upsert['taxes'] as List), hasLength(2));
      expect(upsert.containsKey('operations'), isFalse, reason: 'Empty collections are left out.');
    });

    test('does not change the document it reads', () {
      final document = cashflowDocument();
      fullChangeset(SyncDomain.expenseTracker, document, initialize: true);
      expect(document, cashflowDocument());
    });
  });

  group('expense edits', () {
    final draft = ExpenseDraft(
      date: DateTime(2026, 3, 4),
      amount: 42.5,
      description: 'Mock groceries',
      category: 'GROCERIES',
      expenseType: 'NEED',
    );

    test('the entity matches what the desktop stores for an expense', () {
      expect(expenseEntity(draft, id: 'mob-1'), {
        'id': 'mob-1',
        'type': 'expense',
        'date': '2026-03-04',
        'amount': 42.5,
        'description': 'Mock groceries',
        'category': 'GROCERIES',
        'expenseType': 'NEED',
        'isRecurring': false,
      });
    });

    test('ids are unpredictable and marked as coming from a device', () {
      final first = newEntityId();
      expect(first, matches(RegExp(r'^mob-[0-9a-f]{16}$')));
      expect(newEntityId(), isNot(first));
      expect(newEntityId(Random(1)), newEntityId(Random(1)));
    });

    test('adding to an empty device creates a document the app can show', () {
      final document = withExpense(null, expenseEntity(draft, id: 'mob-1'), year: 2026, month: 3, today: fixedNow);
      expect(document['currency'], 'EUR');
      expect(document['currentYear'], 2026);
      final month = ((document['years'] as List).single as Map)['months'] as List;
      expect(((month.single as Map)['expenses'] as List).single, containsPair('id', 'mob-1'));
    });

    test('adding keeps years and months in order and the original untouched', () {
      final original = cashflowDocument();
      var document = withExpense(original, expenseEntity(draft, id: 'mob-1'), year: 2026, month: 3, today: fixedNow);
      document = withExpense(document, expenseEntity(draft, id: 'mob-2'), year: 2025, month: 6, today: fixedNow);

      expect((document['years'] as List).map((y) => (y as Map)['year']), [2025, 2026]);
      final months2026 = ((document['years'] as List).last as Map)['months'] as List;
      expect(months2026.map((m) => (m as Map)['month']), [3, 11, 12]);
      expect(original, cashflowDocument());
    });

    test('deleting removes the expense wherever it is', () {
      final document = withoutExpense(cashflowDocument(), 'exp-november');
      final november = (((document['years'] as List).single as Map)['months'] as List).first as Map;
      expect(november['expenses'], isEmpty);
      expect(withoutExpense(cashflowDocument(), 'unknown-id'), cashflowDocument());
    });
  });
}
