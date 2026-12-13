import 'dart:convert';

import 'package:fire_tools_mobile/src/api/desktop_api.dart';
import 'package:fire_tools_mobile/src/pairing/desktop_address.dart';
import 'package:fire_tools_mobile/src/pairing/pairing.dart';
import 'package:fire_tools_mobile/src/sync/changeset.dart';
import 'package:fire_tools_mobile/src/sync/sync_domain.dart';

/// The clock every test uses: a Saturday in December 2026.
final fixedNow = DateTime(2026, 12, 12, 10, 30);

final testDesktopAddress = DesktopAddress.parse('https://synthetic-desktop.example-tailnet.ts.net');

JsonMap _copy(JsonMap value) => jsonDecode(jsonEncode(value)) as JsonMap;

JsonMap settingsDocument({bool privacyMode = false, String separator = '.'}) => {
  'accountName': 'Mock Household',
  'decimalSeparator': separator,
  'decimalPlaces': 2,
  'currencySettings': {
    'defaultCurrency': 'EUR',
    'fallbackRates': {'USD': 0.9, 'GBP': 1.2},
    'useApiRates': false,
  },
  'privacyMode': privacyMode,
  'dateFormat': 'DD/MM/YYYY',
  'fireAssetClassInclusion': {'STOCKS': true, 'BONDS': true, 'CASH': true, 'CRYPTO': false},
  'includePrimaryResidenceInFIRE': false,
  'searchThreshold': 0.3,
  'experimentalFeatures': <String, bool>{},
  'aiFeaturesEnabled': false,
};

JsonMap cashflowDocument() => {
  'years': [
    {
      'year': 2026,
      'isArchived': false,
      'months': [
        {
          'year': 2026,
          'month': 11,
          'isClosed': true,
          'incomes': <dynamic>[],
          'expenses': [
            {
              'id': 'exp-november',
              'type': 'expense',
              'date': '2026-11-20',
              'amount': 15.0,
              'description': 'Mock bus pass',
              'category': 'TRANSPORTATION',
              'expenseType': 'NEED',
              'isRecurring': false,
            },
          ],
          'budgets': <dynamic>[],
        },
        {
          'year': 2026,
          'month': 12,
          'isClosed': false,
          'incomes': [
            {
              'id': 'inc-salary',
              'type': 'income',
              'date': '2026-12-01',
              'amount': 3000.0,
              'description': 'Mock salary',
              'source': 'SALARY',
              'isRecurring': false,
            },
          ],
          'expenses': [
            {
              'id': 'exp-groceries',
              'type': 'expense',
              'date': '2026-12-03',
              'amount': 42.5,
              'description': 'Mock groceries',
              'category': 'GROCERIES',
              'expenseType': 'NEED',
              'isRecurring': false,
            },
            {
              'id': 'exp-usd',
              'type': 'expense',
              'date': '2026-12-05',
              'amount': 10.0,
              'description': 'Mock download',
              'category': 'custom-pets',
              'expenseType': 'WANT',
              'currency': 'USD',
              'isRecurring': false,
            },
          ],
          'budgets': [
            {'category': 'GROCERIES', 'monthlyBudget': 400.0},
          ],
        },
      ],
    },
  ],
  'currentYear': 2026,
  'currentMonth': 12,
  'currency': 'EUR',
  'globalBudgets': [
    {'category': 'TRAVEL', 'monthlyBudget': 100.0},
  ],
  'customCategories': [
    {'id': 'custom-pets', 'name': 'Pets', 'icon': 'pets', 'color': '#00aa88', 'defaultExpenseType': 'NEED'},
  ],
  'categoryOverrides': [
    {'id': 'GROCERIES', 'name': 'Food shop'},
  ],
};

JsonMap netWorthDocument({bool includePensions = true}) => {
  'years': [
    {
      'year': 2026,
      'isArchived': false,
      'months': [
        {
          'year': 2026,
          'month': 10,
          'assets': [
            {
              'id': 'nw-etf',
              'ticker': 'MOCK',
              'name': 'Mock World ETF',
              'shares': 10.0,
              'pricePerShare': 100.0,
              'currency': 'EUR',
              'assetClass': 'ETF',
            },
            {
              'id': 'nw-home',
              'ticker': '',
              'name': 'Mock flat',
              'shares': 1.0,
              'pricePerShare': 200000.0,
              'currency': 'EUR',
              'assetClass': 'REAL_ESTATE',
              'mortgageInfo': {
                'principalAmount': 180000.0,
                'currentBalance': 150000.0,
                'interestRate': 3.0,
                'termYears': 25,
                'remainingYears': 21,
                'monthlyPayment': 853.58,
                'startDate': '2022-10-01',
              },
            },
          ],
          'cashEntries': [
            {
              'id': 'nw-cash',
              'accountName': 'Mock checking',
              'accountType': 'CHECKING',
              'balance': 2500.0,
              'currency': 'EUR',
            },
          ],
          'pensions': [
            {
              'id': 'nw-pension',
              'name': 'Mock pension',
              'currentValue': 18000.0,
              'currency': 'EUR',
              'pensionType': 'EMPLOYER',
            },
          ],
          'operations': <dynamic>[],
          'debts': [
            {
              'id': 'nw-loan',
              'name': 'Mock loan',
              'debtType': 'PERSONAL_LOAN',
              'currentBalance': 1000.0,
              'currency': 'EUR',
            },
          ],
          'taxes': [
            {
              'id': 'nw-tax-open',
              'name': 'Mock tax',
              'taxType': 'INCOME_TAX',
              'amount': 500.0,
              'currency': 'EUR',
              'isPaid': false,
            },
            {
              'id': 'nw-tax-paid',
              'name': 'Mock paid tax',
              'taxType': 'OTHER',
              'amount': 300.0,
              'currency': 'EUR',
              'isPaid': true,
            },
          ],
          'isFrozen': true,
          'frozenDate': '2026-11-01',
        },
      ],
    },
  ],
  'currentYear': 2026,
  'currentMonth': 10,
  'defaultCurrency': 'EUR',
  'settings': {
    'showPensionInNetWorth': includePensions,
    'includeUnrealizedGains': true,
    'syncWithAssetAllocation': false,
  },
};

JsonMap allocationDocument() => {
  'assets': [
    {
      'id': 'aa-etf',
      'name': 'Mock World ETF',
      'ticker': 'MOCK',
      'assetClass': 'STOCKS',
      'subAssetType': 'ETF',
      'currentValue': 7500.0,
      'targetMode': 'PERCENTAGE',
      'isPrimaryResidence': false,
    },
    {
      'id': 'aa-bond',
      'name': 'Mock Bond Fund',
      'ticker': 'MBND',
      'assetClass': 'BONDS',
      'subAssetType': 'ETF',
      'currentValue': 2500.0,
      'targetMode': 'PERCENTAGE',
      'isPrimaryResidence': false,
    },
    {
      'id': 'aa-off',
      'name': 'Mock excluded holding',
      'ticker': 'MOFF',
      'assetClass': 'CRYPTO',
      'subAssetType': 'COIN',
      'currentValue': 999.0,
      'targetMode': 'OFF',
      'isPrimaryResidence': false,
    },
  ],
  'assetClassTargets': {
    'STOCKS': {'targetMode': 'PERCENTAGE', 'targetPercent': 75},
  },
};

/// An in-memory Fire Tools desktop with the device listener's behaviour.
class FakeDesktop {
  FakeDesktop({this.instanceId = 'instance-a'});

  String instanceId;
  final Map<SyncDomain, JsonMap?> data = {for (final domain in SyncDomain.values) domain: null};
  final Map<SyncDomain, int> revisions = {for (final domain in SyncDomain.values) domain: 0};

  bool reachable = true;
  String pairingCode = 'ABCD2345';
  DeviceAccess accessForNextPairing = DeviceAccess.full;
  final Set<String> tokens = {};
  int _nextToken = 1;

  bool backupWorks = true;
  int backups = 0;

  /// Returned once by the next write instead of applying it.
  ApiException? failNextWrite;

  /// What a domain holds after the device replaced it; defaults to a marker document.
  final Map<SyncDomain, JsonMap> afterReplace = {};

  /// `METHOD /path` of every call, in order.
  final List<String> calls = [];
  final Map<SyncDomain, Changeset> replacements = {};
  final List<Changeset> patches = [];

  /// A write made on the desktop itself.
  void write(SyncDomain domain, JsonMap? document) {
    data[domain] = document == null ? null : _copy(document);
    revisions[domain] = revisions[domain]! + 1;
  }

  void seedAll() {
    write(SyncDomain.settings, settingsDocument());
    write(SyncDomain.expenseTracker, cashflowDocument());
    write(SyncDomain.netWorth, netWorthDocument());
    write(SyncDomain.assetAllocation, allocationDocument());
  }

  Pairing issuePairing({DeviceAccess access = DeviceAccess.full, String name = 'Mock phone'}) {
    final token = 'mock-token-${_nextToken++}';
    tokens.add(token);
    return Pairing(
      desktop: testDesktopAddress,
      token: token,
      device: PairedDevice(id: 'device-$token', name: name, access: access),
    );
  }

  void removeAllDevices() => tokens.clear();

  List<Map<dynamic, dynamic>> expenses(int year, int month) {
    final document = data[SyncDomain.expenseTracker];
    for (final y in (document?['years'] as List? ?? const [])) {
      if ((y as Map)['year'] != year) continue;
      for (final m in (y['months'] as List)) {
        if ((m as Map)['month'] == month) return (m['expenses'] as List).cast<Map<dynamic, dynamic>>();
      }
    }
    return const [];
  }
}

class FakePairingApi implements PairingApi {
  FakePairingApi(this.desktop);

  final FakeDesktop desktop;

  @override
  Future<Pairing> claim(DesktopAddress address, String code, String deviceName) async {
    desktop.calls.add('POST /device-pairings/claim');
    if (!desktop.reachable) throw const ApiException('network', 'unreachable');
    if (code != desktop.pairingCode) {
      throw const ApiException('pairing_invalid', 'This pairing code is not valid or has expired.', status: 401);
    }
    final pairing = desktop.issuePairing(access: desktop.accessForNextPairing, name: deviceName);
    return Pairing(desktop: address, token: pairing.token, device: pairing.device);
  }
}

class FakeDesktopApi implements DesktopApi {
  FakeDesktopApi(this.desktop, this.pairing);

  final FakeDesktop desktop;
  final Pairing pairing;
  bool closed = false;

  void _enter(String call, {bool write = false}) {
    desktop.calls.add(call);
    if (!desktop.reachable) throw const ApiException('network', 'unreachable');
    if (!desktop.tokens.contains(pairing.token)) {
      throw const ApiException('unauthorized', 'This device is not paired.', status: 401);
    }
    if (write && pairing.device.access == DeviceAccess.read) {
      throw const ApiException('read_only_device', 'This device is paired as view only.', status: 403);
    }
    if (write && desktop.failNextWrite != null) {
      final failure = desktop.failNextWrite!;
      desktop.failNextWrite = null;
      throw failure;
    }
  }

  @override
  Future<void> unpair() async {
    _enter('DELETE /device');
    desktop.tokens.remove(pairing.token);
  }

  @override
  Future<SyncStatus> syncStatus() async {
    _enter('GET /sync/status');
    return SyncStatus(
      instanceId: desktop.instanceId,
      domains: {
        for (final domain in SyncDomain.values)
          domain: DomainStatus(revision: desktop.revisions[domain]!, initialized: true),
      },
    );
  }

  @override
  Future<DomainState> state(SyncDomain domain) async {
    _enter('GET /state/${domain.wireName}');
    final document = desktop.data[domain];
    return DomainState(
      instanceId: desktop.instanceId,
      revision: desktop.revisions[domain]!,
      data: document == null ? null : _copy(document),
    );
  }

  @override
  Future<WriteResult> patchState(SyncDomain domain, Changeset changeset) async {
    _enter('PATCH /state/${domain.wireName}', write: true);
    final previousRevision = desktop.revisions[domain]!;
    desktop.patches.add(_copy(changeset));
    final document = _copy(
      desktop.data[domain] ?? {'years': <dynamic>[], 'currency': 'EUR', 'globalBudgets': <dynamic>[]},
    );
    final deleted = ((changeset['delete'] as Map?)?['expenses'] as List? ?? const []).toSet();
    for (final year in (document['years'] as List)) {
      for (final month in ((year as Map)['months'] as List)) {
        ((month as Map)['expenses'] as List).removeWhere((e) => deleted.contains((e as Map)['id']));
      }
    }
    for (final item in ((changeset['upsert'] as Map?)?['expenses'] as List? ?? const [])) {
      final entity = Map<String, dynamic>.from(item as Map);
      final year = entity.remove('year') as int;
      final month = entity.remove('month') as int;
      final years = document['years'] as List;
      var yearData = years.cast<Map<dynamic, dynamic>>().where((y) => y['year'] == year).firstOrNull;
      if (yearData == null) years.add(yearData = {'year': year, 'isArchived': false, 'months': <dynamic>[]});
      final months = yearData['months'] as List;
      var monthData = months.cast<Map<dynamic, dynamic>>().where((m) => m['month'] == month).firstOrNull;
      if (monthData == null) {
        months.add(
          monthData = {
            'year': year,
            'month': month,
            'isClosed': false,
            'incomes': <dynamic>[],
            'expenses': <dynamic>[],
            'budgets': <dynamic>[],
          },
        );
      }
      (monthData['expenses'] as List)
        ..removeWhere((e) => (e as Map)['id'] == entity['id'])
        ..add(entity);
    }
    desktop.write(domain, document);
    return WriteResult(revision: desktop.revisions[domain]!, previousRevision: previousRevision);
  }

  @override
  Future<void> replaceState(SyncDomain domain, Changeset changeset) async {
    _enter('PUT /state/${domain.wireName}', write: true);
    desktop.replacements[domain] = _copy(changeset);
    desktop.write(domain, desktop.afterReplace[domain] ?? {'replacedByDevice': true});
  }

  @override
  Future<void> createBackup() async {
    _enter('POST /device/backups', write: true);
    if (!desktop.backupWorks) {
      throw const ApiException('backup_failed', 'The desktop could not back up its database.', status: 500);
    }
    desktop.backups += 1;
  }

  @override
  void close() => closed = true;
}
