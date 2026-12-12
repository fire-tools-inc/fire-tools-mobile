/// The five domains the desktop keeps in its database and serves to devices.
enum SyncDomain {
  settings,
  calculator,
  assetAllocation,
  expenseTracker,
  netWorth;

  /// Name in API paths and in `/sync/status`.
  String get wireName => name;

  static SyncDomain? fromWire(Object? value) {
    for (final domain in SyncDomain.values) {
      if (domain.wireName == value) return domain;
    }
    return null;
  }
}
