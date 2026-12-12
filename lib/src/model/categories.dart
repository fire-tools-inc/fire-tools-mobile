import '../sync/changeset.dart';

class ExpenseCategory {
  const ExpenseCategory(this.id, this.name, this.defaultType);

  final String id;
  final String name;

  /// `NEED` or `WANT`.
  final String defaultType;
}

/// Built-in categories with the names and defaults the desktop uses.
const builtInExpenseCategories = [
  ExpenseCategory('NO_CATEGORY', 'No Category', 'WANT'),
  ExpenseCategory('HOUSING', 'Housing', 'NEED'),
  ExpenseCategory('UTILITIES', 'Utilities & Bills', 'NEED'),
  ExpenseCategory('GROCERIES', 'Groceries', 'NEED'),
  ExpenseCategory('DINING_OUT', 'Dining Out', 'WANT'),
  ExpenseCategory('TRANSPORTATION', 'Transportation', 'NEED'),
  ExpenseCategory('HEALTHCARE', 'Healthcare & Wellness', 'NEED'),
  ExpenseCategory('PERSONAL_CARE', 'Personal Care', 'WANT'),
  ExpenseCategory('INSURANCE', 'Insurance', 'NEED'),
  ExpenseCategory('DEBT_PAYMENTS', 'Debt Payments', 'NEED'),
  ExpenseCategory('EDUCATION', 'Education', 'NEED'),
  ExpenseCategory('BUSINESS', 'Business & Fees', 'NEED'),
  ExpenseCategory('SHOPPING', 'Shopping', 'WANT'),
  ExpenseCategory('CLOTHING', 'Clothing & Accessories', 'WANT'),
  ExpenseCategory('ELECTRONICS', 'Electronics & Tech', 'WANT'),
  ExpenseCategory('ENTERTAINMENT', 'Entertainment', 'WANT'),
  ExpenseCategory('LIFESTYLE_LEISURE', 'Lifestyle & Leisure', 'WANT'),
  ExpenseCategory('MUSIC', 'Music', 'NEED'),
  ExpenseCategory('COLLECTIBLES', 'Hobbies & Collectibles', 'WANT'),
  ExpenseCategory('TRAVEL', 'Travel & Holidays', 'WANT'),
  ExpenseCategory('SUBSCRIPTIONS', 'Subscriptions', 'WANT'),
  ExpenseCategory('GIFTS_DONATIONS', 'Gifts & Donations', 'WANT'),
  ExpenseCategory('OTHER', 'Other', 'WANT'),
];

/// Ids the desktop retired, and the category that absorbed each.
const _retired = {'FEES': 'BUSINESS', 'HOLIDAYS': 'TRAVEL'};

/// The categories of a cashflow document: built-ins with the user's renames, then the user's own.
List<ExpenseCategory> expenseCategories(JsonMap? document) {
  final renamed = <String, String>{
    for (final item in rawMaps(document?['categoryOverrides']))
      if (item['id'] is String && item['name'] is String && (item['name'] as String).isNotEmpty)
        item['id'] as String: item['name'] as String,
  };
  return [
    for (final category in builtInExpenseCategories)
      ExpenseCategory(category.id, renamed[category.id] ?? category.name, category.defaultType),
    for (final item in rawMaps(document?['customCategories']))
      if (item['id'] is String && item['name'] is String)
        ExpenseCategory(
          item['id'] as String,
          item['name'] as String,
          item['defaultExpenseType'] == 'NEED' ? 'NEED' : 'WANT',
        ),
  ];
}

/// Display name of a category id; unknown ids are shown as they are.
String categoryName(List<ExpenseCategory> categories, String id) {
  final resolved = _retired[id] ?? id;
  for (final category in categories) {
    if (category.id == resolved) return category.name;
  }
  return id;
}
