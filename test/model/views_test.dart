import 'package:fire_tools_mobile/src/model/categories.dart';
import 'package:fire_tools_mobile/src/model/views.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/fake_desktop.dart';

void main() {
  group('Period', () {
    test('steps across year boundaries and sorts by time', () {
      expect(const Period(2026, 1).previous, const Period(2025, 12));
      expect(const Period(2026, 12).next, const Period(2027, 1));
      expect([const Period(2026, 3), const Period(2025, 12), const Period(2026, 1)]..sort(), [
        const Period(2025, 12),
        const Period(2026, 1),
        const Period(2026, 3),
      ]);
      expect(const Period(2026, 3).toString(), '2026-03');
    });
  });

  group('SettingsView', () {
    test('reads what the app needs and falls back when nothing is synced yet', () {
      final settings = SettingsView(settingsDocument(privacyMode: true, separator: ','));
      expect(settings.accountName, 'Mock Household');
      expect(settings.currency, 'EUR');
      expect(settings.decimalSeparator, ',');
      expect(settings.privacyMode, isTrue);
      expect(settings.rates['USD'], 0.9);

      final empty = SettingsView(null);
      expect(empty.currency, 'EUR');
      expect(empty.decimalSeparator, '.');
      expect(empty.decimalPlaces, 2);
      expect(empty.privacyMode, isFalse);
    });

    test('ignores rates that cannot convert anything', () {
      final settings = SettingsView({
        'currencySettings': {
          'defaultCurrency': 'EUR',
          'fallbackRates': {'USD': 0, 'GBP': -1, 'CHF': 'one', 'JPY': 0.006},
        },
        'decimalPlaces': 9,
      });
      expect(settings.rates, {'JPY': 0.006});
      expect(settings.decimalPlaces, 4);
    });
  });

  group('CashflowMonth', () {
    final settings = SettingsView(settingsDocument());

    test('totals a month and converts other currencies with the saved rates', () {
      final month = CashflowMonth.of(cashflowDocument(), const Period(2026, 12), settings);
      expect(month.totalIncome, 3000);
      expect(month.totalExpenses, closeTo(42.5 + 10 * 0.9, 1e-9));
      expect(month.balance, closeTo(3000 - 51.5, 1e-9));
      expect(month.unconverted, 0);
      expect(month.expenses.map((e) => e.id), ['exp-usd', 'exp-groceries'], reason: 'Newest first.');
      expect(month.expenses.first.currency, 'USD');
      expect(month.expenses.last.currency, isNull);
      expect(month.incomes.single.label, 'SALARY');
    });

    test('leaves entries without a rate out of the totals and counts them', () {
      final month = CashflowMonth.of(cashflowDocument(), const Period(2026, 12), SettingsView(null));
      expect(month.totalExpenses, 42.5);
      expect(month.unconverted, 1);
    });

    test('a month without data is empty, not an error', () {
      final month = CashflowMonth.of(cashflowDocument(), const Period(2030, 1), settings);
      expect(month.expenses, isEmpty);
      expect(month.totalExpenses, 0);
      expect(CashflowMonth.of(null, const Period(2026, 12), settings).incomes, isEmpty);
    });

    test('lists the months that hold entries', () {
      expect(CashflowMonth.periods(cashflowDocument()), [const Period(2026, 11), const Period(2026, 12)]);
      expect(CashflowMonth.periods(null), isEmpty);
    });
  });

  group('categories', () {
    test('built-ins keep their order, take the user rename, and custom ones follow', () {
      final categories = expenseCategories(cashflowDocument());
      expect(categories.first.id, 'NO_CATEGORY');
      expect(categoryName(categories, 'GROCERIES'), 'Food shop');
      expect(categoryName(categories, 'TRAVEL'), 'Travel & Holidays');
      expect(categories.last.id, 'custom-pets');
      expect(categories.last.defaultType, 'NEED');
      expect(categories, hasLength(builtInExpenseCategories.length + 1));
    });

    test('retired ids show the category that absorbed them and unknown ids show as they are', () {
      final categories = expenseCategories(null);
      expect(categoryName(categories, 'FEES'), 'Business & Fees');
      expect(categoryName(categories, 'HOLIDAYS'), 'Travel & Holidays');
      expect(categoryName(categories, 'deleted-custom'), 'deleted-custom');
    });
  });

  group('NetWorthMonth', () {
    test('totals a month the way the desktop does', () {
      final month = NetWorthMonth.of(netWorthDocument(), const Period(2026, 10), today: fixedNow);
      expect(month.assets, 1000 + (200000 - 150000));
      expect(month.cash, 2500);
      expect(month.pensions, 18000);
      expect(month.debts, 1000);
      expect(month.taxLiability, 500, reason: 'Paid taxes are not a liability.');
      expect(month.netWorth, 51000 + 2500 + 18000 - 1000 - 500);
    });

    test('pensions are shown but not counted when the user excludes them', () {
      final month = NetWorthMonth.of(netWorthDocument(includePensions: false), const Period(2026, 10), today: fixedNow);
      expect(month.includesPensions, isFalse);
      expect(month.pensions, 18000);
      expect(month.netWorth, 51000 + 2500 - 1000 - 500);
    });

    test('a property worth less than its mortgage counts as zero', () {
      final document = netWorthDocument();
      final home = ((((document['years'] as List).single as Map)['months'] as List).single as Map)['assets'] as List;
      ((home.last as Map)['mortgageInfo'] as Map)['currentBalance'] = 250000.0;
      expect(NetWorthMonth.of(document, const Period(2026, 10), today: fixedNow).assets, 1000);
    });

    test('lists months with entries and handles a missing document', () {
      expect(NetWorthMonth.periods(netWorthDocument()), [const Period(2026, 10)]);
      expect(NetWorthMonth.periods(null), isEmpty);
      expect(NetWorthMonth.of(null, const Period(2026, 10), today: fixedNow).netWorth, 0);
    });
  });

  group('depreciatedValue', () {
    Map<dynamic, dynamic> vehicle(String method, {Object? rate, Object? manual, String purchased = '2024-12-12'}) => {
      'method': method,
      'purchasePrice': 20000.0,
      'purchaseDate': purchased,
      'salvageValue': 2000.0,
      'usefulLifeYears': 10,
      'annualDepreciationRate': ?rate,
      'currentDepreciation': ?manual,
    };

    test('straight line loses the same amount every year', () {
      // Two years of 365 days are 730 / 365.25 years.
      final expected = 20000 - 1800 * (730 / 365.25);
      expect(depreciatedValue(vehicle('STRAIGHT_LINE'), fixedNow), closeTo(expected, 1e-6));
    });

    test('declining balance compounds whole years, then the part of a year', () {
      final years = 730 / 365.25;
      final expected = 20000 * 0.8 * (1 - 0.2 * (years - 1));
      expect(depreciatedValue(vehicle('DECLINING_BALANCE', rate: 20), fixedNow), closeTo(expected, 1e-6));
      expect(
        depreciatedValue(vehicle('DECLINING_BALANCE'), fixedNow),
        closeTo(expected, 1e-6),
        reason: '20% when no rate is saved.',
      );
    });

    test('manual uses the entered depreciation, or straight line without one', () {
      expect(depreciatedValue(vehicle('MANUAL', manual: 5000), fixedNow), 15000);
      expect(depreciatedValue(vehicle('MANUAL'), fixedNow), depreciatedValue(vehicle('STRAIGHT_LINE'), fixedNow));
    });

    test('never drops below the salvage value and handles the edges of the life span', () {
      expect(depreciatedValue(vehicle('MANUAL', manual: 19999), fixedNow), 2000);
      expect(depreciatedValue(vehicle('STRAIGHT_LINE', purchased: '2010-01-01'), fixedNow), 2000);
      expect(depreciatedValue(vehicle('STRAIGHT_LINE', purchased: '2027-06-01'), fixedNow), 20000);
      expect(depreciatedValue(vehicle('DECLINING_BALANCE', rate: 90, purchased: '2020-01-01'), fixedNow), 2000);
      expect(depreciatedValue({...vehicle('STRAIGHT_LINE'), 'purchaseDate': 'not a date'}, fixedNow), 20000);
    });

    test('a depreciating vehicle replaces its market value in net worth', () {
      final document = netWorthDocument();
      final assets = ((((document['years'] as List).single as Map)['months'] as List).single as Map)['assets'] as List;
      assets.add({
        'id': 'nw-car',
        'name': 'Mock car',
        'ticker': '',
        'shares': 1.0,
        'pricePerShare': 99999.0,
        'currency': 'EUR',
        'assetClass': 'VEHICLE',
        'vehicleDepreciation': vehicle('MANUAL', manual: 5000),
      });
      expect(NetWorthMonth.of(document, const Period(2026, 10), today: fixedNow).assets, 51000 + 15000);
    });
  });

  group('Allocation', () {
    test('totals holdings that are switched on and groups them by class', () {
      final allocation = Allocation.of(allocationDocument());
      expect(allocation.total, 10000);
      expect(allocation.holdings.map((h) => h.ticker), ['MOCK', 'MBND']);
      expect(allocation.slices.map((s) => s.assetClass), ['STOCKS', 'BONDS']);
      expect(allocation.slices.first.share, 0.75);
      expect(allocation.slices.last.value, 2500);
    });

    test('an empty or missing document has nothing and no division by zero', () {
      expect(Allocation.of(null).total, 0);
      final zero = Allocation.of({
        'assets': [
          {
            'id': 'a',
            'name': 'Mock empty',
            'ticker': 'ZERO',
            'assetClass': 'CASH',
            'currentValue': 0,
            'targetMode': 'SET',
          },
        ],
      });
      expect(zero.slices.single.share, 0);
    });
  });
}
