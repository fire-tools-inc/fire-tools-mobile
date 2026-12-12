import '../sync/changeset.dart';

double _number(Object? value) => value is num && value.isFinite ? value.toDouble() : 0;

int? _integer(Object? value) => value is int ? value : null;

/// A calendar month; orders chronologically.
class Period implements Comparable<Period> {
  const Period(this.year, this.month);

  Period.of(DateTime date) : year = date.year, month = date.month;

  final int year;
  final int month;

  Period get previous => month == 1 ? Period(year - 1, 12) : Period(year, month - 1);

  Period get next => month == 12 ? Period(year + 1, 1) : Period(year, month + 1);

  @override
  int compareTo(Period other) => year != other.year ? year.compareTo(other.year) : month.compareTo(other.month);

  @override
  bool operator ==(Object other) => other is Period && other.year == year && other.month == month;

  @override
  int get hashCode => Object.hash(year, month);

  @override
  String toString() => '$year-${month.toString().padLeft(2, '0')}';
}

/// The synced settings this app reads.
class SettingsView {
  SettingsView(JsonMap? document)
    : accountName = document?['accountName'] is String ? document!['accountName'] as String : '',
      currency = _currency(document),
      decimalSeparator = document?['decimalSeparator'] == ',' ? ',' : '.',
      decimalPlaces = (_integer(document?['decimalPlaces']) ?? 2).clamp(0, 4),
      privacyMode = document?['privacyMode'] == true,
      rates = _rates(document);

  final String accountName;

  /// Display currency of the account.
  final String currency;
  final String decimalSeparator;
  final int decimalPlaces;

  /// The desktop hides amounts; this app hides them too.
  final bool privacyMode;

  /// Value of one unit of each currency in the display currency.
  final Map<String, double> rates;

  static String _currency(JsonMap? document) {
    final settings = document?['currencySettings'];
    final code = settings is Map ? settings['defaultCurrency'] : null;
    return code is String && code.isNotEmpty ? code : 'EUR';
  }

  static Map<String, double> _rates(JsonMap? document) {
    final settings = document?['currencySettings'];
    final rates = settings is Map ? settings['fallbackRates'] : null;
    if (rates is! Map) return const {};
    return {
      for (final entry in rates.entries)
        if (entry.key is String && entry.value is num && (entry.value as num) > 0)
          entry.key as String: (entry.value as num).toDouble(),
    };
  }
}

class CashflowEntry {
  const CashflowEntry({
    required this.id,
    required this.date,
    required this.amount,
    required this.description,
    required this.label,
    required this.currency,
  });

  final String id;
  final String date;
  final double amount;
  final String description;

  /// Category id of an expense, source of an income.
  final String label;

  /// Currency of [amount] when it differs from the account's.
  final String? currency;
}

/// One month of the cashflow tracker.
class CashflowMonth {
  const CashflowMonth({
    required this.period,
    required this.expenses,
    required this.incomes,
    required this.totalExpenses,
    required this.totalIncome,
    required this.unconverted,
  });

  final Period period;
  final List<CashflowEntry> expenses;
  final List<CashflowEntry> incomes;
  final double totalExpenses;
  final double totalIncome;

  /// Entries in a currency without a known rate; they are left out of the totals.
  final int unconverted;

  double get balance => totalIncome - totalExpenses;

  /// Months that hold at least one entry, oldest first.
  static List<Period> periods(JsonMap? document) {
    final result = <Period>[];
    for (final year in rawMaps(document?['years'])) {
      for (final month in rawMaps(year['months'])) {
        final y = _integer(year['year']);
        final m = _integer(month['month']);
        final filled = rawMaps(month['expenses']).isNotEmpty || rawMaps(month['incomes']).isNotEmpty;
        if (y != null && m != null && filled) result.add(Period(y, m));
      }
    }
    return result..sort();
  }

  static CashflowMonth of(JsonMap? document, Period period, SettingsView settings) {
    final currency = document?['currency'] is String ? document!['currency'] as String : settings.currency;
    Map<dynamic, dynamic>? found;
    for (final year in rawMaps(document?['years'])) {
      if (year['year'] != period.year) continue;
      for (final month in rawMaps(year['months'])) {
        if (month['month'] == period.month) found = month;
      }
    }

    var unconverted = 0;
    double total(List<CashflowEntry> entries) {
      var sum = 0.0;
      for (final entry in entries) {
        if (entry.currency == null) {
          sum += entry.amount;
        } else if (settings.rates[entry.currency] case final rate?) {
          sum += entry.amount * rate;
        } else {
          unconverted += 1;
        }
      }
      return sum;
    }

    List<CashflowEntry> entries(Object? items, String labelField) => [
      for (final item in rawMaps(items))
        CashflowEntry(
          id: item['id'] is String ? item['id'] as String : '',
          date: item['date'] is String ? item['date'] as String : '',
          amount: _number(item['amount']),
          description: item['description'] is String ? item['description'] as String : '',
          label: item[labelField] is String ? item[labelField] as String : '',
          currency: item['currency'] is String && item['currency'] != currency ? item['currency'] as String : null,
        ),
    ]..sort((a, b) => b.date.compareTo(a.date));

    final expenses = entries(found?['expenses'], 'category');
    final incomes = entries(found?['incomes'], 'source');
    final totalExpenses = total(expenses);
    final totalIncome = total(incomes);
    return CashflowMonth(
      period: period,
      expenses: expenses,
      incomes: incomes,
      totalExpenses: totalExpenses,
      totalIncome: totalIncome,
      unconverted: unconverted,
    );
  }
}

/// One month of the net worth tracker, totalled the way the desktop does.
class NetWorthMonth {
  const NetWorthMonth({
    required this.period,
    required this.assets,
    required this.cash,
    required this.pensions,
    required this.debts,
    required this.taxLiability,
    required this.includesPensions,
  });

  final Period period;
  final double assets;
  final double cash;
  final double pensions;
  final double debts;

  /// Unpaid taxes.
  final double taxLiability;

  /// Whether the user counts pensions in net worth.
  final bool includesPensions;

  double get netWorth => assets + cash + (includesPensions ? pensions : 0) - debts - taxLiability;

  /// Months with at least one entry, oldest first.
  static List<Period> periods(JsonMap? document) {
    final result = <Period>[];
    for (final year in rawMaps(document?['years'])) {
      for (final month in rawMaps(year['months'])) {
        final y = _integer(year['year']);
        final m = _integer(month['month']);
        final filled = ['assets', 'cashEntries', 'pensions', 'debts', 'taxes'].any((k) => rawMaps(month[k]).isNotEmpty);
        if (y != null && m != null && filled) result.add(Period(y, m));
      }
    }
    return result..sort();
  }

  static NetWorthMonth of(JsonMap? document, Period period, {required DateTime today}) {
    Map<dynamic, dynamic>? found;
    for (final year in rawMaps(document?['years'])) {
      if (year['year'] != period.year) continue;
      for (final month in rawMaps(year['months'])) {
        if (month['month'] == period.month) found = month;
      }
    }
    final settings = document?['settings'];
    final includesPensions = settings is! Map || settings['showPensionInNetWorth'] != false;

    var assets = 0.0;
    for (final asset in rawMaps(found?['assets'])) {
      final market = _number(asset['shares']) * _number(asset['pricePerShare']);
      final depreciation = asset['vehicleDepreciation'];
      final mortgage = asset['mortgageInfo'];
      if (asset['assetClass'] == 'VEHICLE' && depreciation is Map) {
        assets += depreciatedValue(depreciation, today);
      } else if (asset['assetClass'] == 'REAL_ESTATE' && mortgage is Map) {
        final equity = market - _number(mortgage['currentBalance']);
        assets += equity < 0 ? 0 : equity;
      } else {
        assets += market;
      }
    }
    double sum(String list, String field, [bool Function(Map<dynamic, dynamic> item)? where]) {
      var total = 0.0;
      for (final item in rawMaps(found?[list])) {
        if (where == null || where(item)) total += _number(item[field]);
      }
      return total;
    }

    return NetWorthMonth(
      period: period,
      assets: assets,
      cash: sum('cashEntries', 'balance'),
      pensions: sum('pensions', 'currentValue'),
      debts: sum('debts', 'currentBalance'),
      taxLiability: sum('taxes', 'amount', (tax) => tax['isPaid'] != true),
      includesPensions: includesPensions,
    );
  }
}

/// Current value of a vehicle, following the desktop's depreciation rules.
double depreciatedValue(Map<dynamic, dynamic> depreciation, DateTime today) {
  final purchasePrice = _number(depreciation['purchasePrice']);
  final salvageValue = _number(depreciation['salvageValue']);
  final usefulLifeYears = _number(depreciation['usefulLifeYears']);
  final purchaseDate = DateTime.tryParse('${depreciation['purchaseDate']}');
  if (purchaseDate == null) return purchasePrice;

  final day = DateTime.utc(today.year, today.month, today.day);
  final purchased = DateTime.utc(purchaseDate.year, purchaseDate.month, purchaseDate.day);
  final yearsElapsed = day.difference(purchased).inMilliseconds / (1000 * 60 * 60 * 24 * 365.25);
  if (yearsElapsed < 0) return purchasePrice;
  if (yearsElapsed >= usefulLifeYears) return salvageValue;

  double straightLine() => purchasePrice - (purchasePrice - salvageValue) / usefulLifeYears * yearsElapsed;

  final double value;
  switch (depreciation['method']) {
    case 'STRAIGHT_LINE':
      value = straightLine();
    case 'DECLINING_BALANCE':
      final annualRate = _number(depreciation['annualDepreciationRate']);
      final rate = (annualRate == 0 ? 20 : annualRate) / 100;
      var current = purchasePrice;
      for (var i = 0; i < yearsElapsed.floor(); i++) {
        current *= 1 - rate;
        if (current <= salvageValue) return salvageValue;
      }
      final fraction = yearsElapsed - yearsElapsed.floor();
      if (fraction > 0) current *= 1 - rate * fraction;
      value = current;
    case 'MANUAL':
      final manual = depreciation['currentDepreciation'];
      value = manual is num ? purchasePrice - manual.toDouble() : straightLine();
    default:
      value = purchasePrice;
  }
  return value < salvageValue ? salvageValue : value;
}

class AllocationSlice {
  const AllocationSlice(this.assetClass, this.value, this.share);

  final String assetClass;
  final double value;

  /// Share of the total, 0 to 1.
  final double share;
}

class AllocationHolding {
  const AllocationHolding({required this.name, required this.ticker, required this.assetClass, required this.value});

  final String name;
  final String ticker;
  final String assetClass;
  final double value;
}

/// The asset allocation, totalled the way the desktop does: holdings switched off are left out.
class Allocation {
  const Allocation({required this.total, required this.slices, required this.holdings});

  final double total;
  final List<AllocationSlice> slices;
  final List<AllocationHolding> holdings;

  static Allocation of(JsonMap? document) {
    final holdings = <AllocationHolding>[];
    final byClass = <String, double>{};
    var total = 0.0;
    for (final asset in rawMaps(document?['assets'])) {
      if (asset['targetMode'] == 'OFF') continue;
      final value = _number(asset['currentValue']);
      final assetClass = asset['assetClass'] is String ? asset['assetClass'] as String : 'OTHER';
      holdings.add(
        AllocationHolding(
          name: asset['name'] is String ? asset['name'] as String : '',
          ticker: asset['ticker'] is String ? asset['ticker'] as String : '',
          assetClass: assetClass,
          value: value,
        ),
      );
      byClass[assetClass] = (byClass[assetClass] ?? 0) + value;
      total += value;
    }
    holdings.sort((a, b) => b.value.compareTo(a.value));
    final slices = [
      for (final entry in byClass.entries) AllocationSlice(entry.key, entry.value, total > 0 ? entry.value / total : 0),
    ]..sort((a, b) => b.value.compareTo(a.value));
    return Allocation(total: total, slices: slices, holdings: holdings);
  }
}
