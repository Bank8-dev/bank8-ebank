// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Spending summary by category, and savings goals (APP-9).
//
// The pure half: a transaction's description is classified into a category,
// and the debits are totalled per category. No I/O, no clock, no randomness -
// the page reads the transactions and renders what this computes.
//
// A category is assigned by the words in the description, never by a merchant
// database this app does not have: a description that names no known category
// lands in "Other" rather than being dropped.

/// One category's total in a spending summary.
class CategoryTotal {
  final String category;
  final double amount;

  const CategoryTotal(this.category, this.amount);
}

/// Classify a transaction description into a spending category.
///
/// The words are matched case-insensitively against the common spending
/// families; a description that matches none lands in `Other`.
String categoryFor(String? description) {
  final d = (description ?? '').toLowerCase();
  if (d.isEmpty) return 'Other';

  bool has(List<String> words) => words.any(d.contains);

  if (has([
    'coffee',
    'cafe',
    'restaurant',
    'grocer',
    'market',
    'food',
    'bakery',
    'dining'
  ])) {
    return 'Food & dining';
  }
  if (has([
    'rent',
    'mortgage',
    'utility',
    'hydro',
    'electric',
    'water',
    'internet',
    'phone',
    'bill'
  ])) {
    return 'Home & bills';
  }
  if (has([
    'transit',
    'bus',
    'train',
    'taxi',
    'uber',
    'fuel',
    'gas',
    'parking',
    'flight',
    'airline'
  ])) {
    return 'Transport';
  }
  if (has([
    'amazon',
    'shop',
    'store',
    'mall',
    'clothing',
    'electronics',
    'retail'
  ])) {
    return 'Shopping';
  }
  if (has([
    'drug',
    'pharmacy',
    'clinic',
    'hospital',
    'doctor',
    'dental',
    'health'
  ])) {
    return 'Health';
  }
  if (has([
    'netflix',
    'spotify',
    'cinema',
    'movie',
    'game',
    'subscription',
    'stream'
  ])) {
    return 'Entertainment';
  }
  if (has(['salary', 'payroll', 'deposit', 'interest', 'dividend'])) {
    return 'Income';
  }
  if (has(['transfer', 'savings', 'investment'])) {
    return 'Transfers & savings';
  }
  return 'Other';
}

/// Total the debits of a transaction list per category, largest first.
///
/// A transaction is a debit when its `direction` reads `debit` (or the amount
/// is negative); credits are skipped - the summary is what the customer spent,
/// not what they received. An amount is read as a number or a decimal string
/// (the ledger sends decimal strings).
List<CategoryTotal> summarizeSpending(List<Map<String, dynamic>> transactions) {
  final totals = <String, double>{};
  for (final txn in transactions) {
    final direction = (txn['direction'] ?? '').toString().toLowerCase();
    final raw = txn['amount'];
    double value;
    if (raw is num) {
      value = raw.toDouble();
    } else {
      value = double.tryParse(raw?.toString() ?? '') ?? 0;
    }
    // A debit is what leaves the account. The ledger sends `direction: debit`
    // with a positive amount; a negative amount is treated as a debit too.
    final isDebit = direction == 'debit' || value < 0;
    if (!isDebit) continue;
    // The amount is kept as the ledger sent it: the direction field already
    // says which way the money moved, and a negative amount is the same debit
    // written the other way. Negating it here would turn a spend into a
    // credit-sized figure and break the largest-first ordering below.
    final category = categoryFor(txn['description'] as String?);
    totals[category] = (totals[category] ?? 0) + value;
  }
  final list = totals.entries.map((e) => CategoryTotal(e.key, e.value)).toList()
    ..sort((a, b) => b.amount.abs().compareTo(a.amount.abs()));
  return list;
}

/// One savings goal: a name and the amount the customer is saving towards.
class SavingsGoal {
  final String name;
  final double target;

  const SavingsGoal({required this.name, required this.target});

  Map<String, dynamic> toJson() => {'name': name, 'target': target};

  static SavingsGoal? fromJson(Map<String, dynamic> json) {
    final name = json['name']?.toString();
    final target = json['target'];
    final amount = target is num
        ? target.toDouble()
        : double.tryParse(target?.toString() ?? '');
    if (name == null || name.isEmpty || amount == null || amount <= 0)
      return null;
    return SavingsGoal(name: name, target: amount);
  }
}

/// The progress of a goal against the customer's savings total.
class GoalProgress {
  final SavingsGoal goal;
  final double saved;
  final double remaining;
  final double fraction;

  const GoalProgress({
    required this.goal,
    required this.saved,
    required this.remaining,
    required this.fraction,
  });
}

/// Progress towards one goal given the amount currently held in savings.
GoalProgress progressFor(SavingsGoal goal, double saved) {
  final capped = saved < 0 ? 0.0 : (saved > goal.target ? goal.target : saved);
  final fraction = goal.target <= 0 ? 0.0 : capped / goal.target;
  return GoalProgress(
    goal: goal,
    saved: capped,
    remaining: (goal.target - capped).clamp(0, double.infinity).toDouble(),
    fraction: fraction.clamp(0, 1).toDouble(),
  );
}
