import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';
import '../api/desktop_api.dart';
import '../model/views.dart';

/// Formats an amount with the separators and decimals chosen on the desktop.
String formatMoney(double amount, SettingsView settings, {String? currency, required String hiddenLabel}) {
  if (settings.privacyMode) return hiddenLabel;
  final negative = amount < 0;
  final fixed = amount.abs().toStringAsFixed(settings.decimalPlaces);
  final parts = fixed.split('.');
  final grouping = settings.decimalSeparator == ',' ? '.' : ',';
  final digits = parts[0];
  final grouped = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) grouped.write(grouping);
    grouped.write(digits[i]);
  }
  final decimals = parts.length > 1 ? '${settings.decimalSeparator}${parts[1]}' : '';
  final symbol = NumberFormat.simpleCurrency(name: currency ?? settings.currency).currencySymbol;
  return '${negative ? '-' : ''}$symbol$grouped$decimals';
}

String formatPercent(double share) => '${(share * 100).toStringAsFixed(1)}%';

String formatMonth(Period period, Locale locale) =>
    DateFormat.yMMMM(locale.toLanguageTag()).format(DateTime(period.year, period.month));

String assetClassLabel(AppLocalizations l10n, String assetClass) => switch (assetClass) {
  'STOCKS' => l10n.assetClassStocks,
  'BONDS' => l10n.assetClassBonds,
  'CASH' => l10n.assetClassCash,
  'CRYPTO' => l10n.assetClassCrypto,
  'REAL_ESTATE' => l10n.assetClassRealEstate,
  'COMMODITIES' => l10n.assetClassCommodities,
  'VEHICLE' => l10n.assetClassVehicle,
  'COLLECTIBLE' => l10n.assetClassCollectible,
  'ART' => l10n.assetClassArt,
  _ => l10n.assetClassOther,
};

String incomeSourceLabel(AppLocalizations l10n, String source) => switch (source) {
  'SALARY' => l10n.incomeSalary,
  'FREELANCE' => l10n.incomeFreelance,
  'BUSINESS' => l10n.incomeBusiness,
  'INVESTMENTS' => l10n.incomeInvestments,
  'RENTAL' => l10n.incomeRental,
  'PENSION' => l10n.incomePension,
  'SOCIAL_SECURITY' => l10n.incomeSocialSecurity,
  'BONUS' => l10n.incomeBonus,
  'GIFT' => l10n.incomeGift,
  _ => l10n.incomeOther,
};

/// A message for a failed call, in the user's language where the code is known.
String apiErrorMessage(AppLocalizations l10n, ApiException error) => switch (error.code) {
  'pairing_invalid' => l10n.errorPairingInvalid,
  'pairing_locked' => l10n.errorPairingLocked,
  'device_limit_reached' => l10n.errorDeviceLimit,
  'rate_limited' => l10n.errorRateLimited,
  'network_not_allowed' => l10n.errorNetworkNotAllowed,
  'network' || 'timeout' => l10n.errorUnreachable,
  _ => l10n.errorUnexpected(error.code),
};
