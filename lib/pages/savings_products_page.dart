// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank savings & deposit products page - US Checking, US Savings, Shariah, Time Deposit, Wallet.
// Savings/deposit product views.
import 'dart:async';

import 'package:flutter/material.dart';
import '../theme.dart';
import '../app_context.dart';
import '../platform/platform.dart';
import '../spending_summary.dart';

class SavingsProductsPage extends StatefulWidget {
  final EBankContext appContext;

  const SavingsProductsPage({super.key, required this.appContext});

  @override
  State<SavingsProductsPage> createState() => _SavingsProductsPageState();
}

class _SavingsProductsPageState extends State<SavingsProductsPage> {
  List<dynamic> _depositAccounts = [];
  List<SavingsGoal> _goals = [];
  List<CategoryTotal> _spending = [];
  bool _loading = true;

  final _goalName = TextEditingController();
  final _goalTarget = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadDepositAccounts();
    _loadGoals();
    _loadSpending();
  }

  @override
  void dispose() {
    _goalName.dispose();
    _goalTarget.dispose();
    super.dispose();
  }

  Future<void> _loadGoals() async {
    final raw = await loadSavingsGoals();
    final goals = <SavingsGoal>[];
    for (final row in raw) {
      final goal = SavingsGoal.fromJson(row);
      if (goal != null) goals.add(goal);
    }
    if (mounted) setState(() => _goals = goals);
  }

  Future<void> _addGoal() async {
    final name = _goalName.text.trim();
    final target = double.tryParse(_goalTarget.text.trim());
    if (name.isEmpty || target == null || target <= 0) return;
    final goals = [..._goals, SavingsGoal(name: name, target: target)];
    await saveSavingsGoals(goals.map((g) => g.toJson()).toList());
    if (!mounted) return;
    setState(() {
      _goals = goals;
      _goalName.clear();
      _goalTarget.clear();
    });
  }

  /// The customer's savings total: the sum of their deposit account balances.
  double get _savingsTotal {
    var total = 0.0;
    for (final a in _depositAccounts) {
      final balance =
          (a as Map<String, dynamic>)['currentBalance'] ?? a['balance'] ?? 0;
      total += balance is num ? balance.toDouble() : 0;
    }
    return total;
  }

  /// The spending summary: the debits of every deposit account's transactions,
  /// grouped by category. A read that fails leaves the summary empty rather
  /// than failing the page.
  Future<void> _loadSpending() async {
    final svc = widget.appContext.services;
    if (svc == null) return;
    final all = <Map<String, dynamic>>[];
    for (final a in _depositAccounts) {
      final id = (a as Map<String, dynamic>)['id']?.toString();
      if (id == null || id.isEmpty) continue;
      try {
        final res = await svc.ledger.get('/v1/accounts/$id/transactions');
        final data = res.data;
        final rows = data is List ? data : (data is Map ? data['data'] : null);
        if (rows is List) {
          all.addAll(
              rows.whereType<Map>().map((m) => m.cast<String, dynamic>()));
        }
      } catch (_) {
        // A read that fails leaves this account out of the summary.
      }
    }
    if (mounted) setState(() => _spending = summarizeSpending(all));
  }

  Future<void> _loadDepositAccounts() async {
    try {
      final response =
          await widget.appContext.services!.ledger.get('/v1/accounts');
      if (response.isSuccess && response.data != null) {
        final accounts = (response.data!['data'] as List<dynamic>?)
                ?.map((e) => e as Map<String, dynamic>)
                .where((a) => _isDepositType(a))
                .toList() ??
            [];
        setState(() {
          _depositAccounts = accounts;
          _loading = false;
        });
        unawaited(_loadSpending());
      } else {
        setState(() => _loading = false);
      }
    } catch (_) {
      setState(() => _loading = false);
    }
  }

  bool _isDepositType(Map<String, dynamic> account) {
    final type = (account['accountType'] ?? account['productType'] ?? '')
        .toString()
        .toUpperCase();
    return type.contains('CHECKING') ||
        type.contains('SAVINGS') ||
        type.contains('DEPOSIT') ||
        type.contains('WALLET') ||
        type.contains('SHARIAH');
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
            child: CircularProgressIndicator(color: Sentin8Colors.primary)),
      );
    }

    return Scaffold(
      backgroundColor: Sentin8Colors.background,
      body: Padding(
        padding: const EdgeInsets.all(Sentin8Spacing.lg),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Savings & Deposits', style: Sentin8Text.headlineLarge),
            const SizedBox(height: Sentin8Spacing.sm),
            const Text(
              'US Checking, US Savings, Shariah Savings, Time Deposit, Wallet',
              style: Sentin8Text.bodyMedium,
            ),
            const SizedBox(height: Sentin8Spacing.lg),
            _goalsSection(),
            const SizedBox(height: Sentin8Spacing.lg),
            _spendingSection(),
            const SizedBox(height: Sentin8Spacing.lg),
            if (_depositAccounts.isEmpty)
              const GlassPanel(
                child: Center(
                  child: Column(
                    children: [
                      Icon(Icons.savings_outlined,
                          size: 48, color: Sentin8Colors.textSecondary),
                      SizedBox(height: Sentin8Spacing.md),
                      Text('No savings/deposit products yet',
                          style: Sentin8Text.headlineMedium),
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.builder(
                  itemCount: _depositAccounts.length,
                  itemBuilder: (context, index) {
                    final account =
                        _depositAccounts[index] as Map<String, dynamic>;
                    return _buildDepositCard(account);
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _goalsSection() {
    final total = _savingsTotal;
    return GlassPanel(
      padding: const EdgeInsets.all(Sentin8Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Savings goals', style: Sentin8Text.headlineMedium),
          const SizedBox(height: Sentin8Spacing.sm),
          if (_goals.isEmpty)
            const Text(
              'Set a goal and watch your savings close the gap.',
              style: Sentin8Text.bodyMedium,
            )
          else
            for (final goal in _goals) _goalRow(progressFor(goal, total)),
          const SizedBox(height: Sentin8Spacing.md),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _goalName,
                  decoration: const InputDecoration(labelText: 'Goal name'),
                ),
              ),
              const SizedBox(width: Sentin8Spacing.sm),
              SizedBox(
                width: 110,
                child: TextField(
                  controller: _goalTarget,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(labelText: 'Target'),
                ),
              ),
              const SizedBox(width: Sentin8Spacing.sm),
              IconButton(
                onPressed: _addGoal,
                icon: const Icon(Icons.add_circle_outline,
                    color: Sentin8Colors.primary),
                tooltip: 'Add goal',
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _goalRow(GoalProgress progress) {
    final pct = (progress.fraction * 100).round();
    return Padding(
      padding: const EdgeInsets.only(bottom: Sentin8Spacing.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(progress.goal.name, style: Sentin8Text.bodyLarge),
              ),
              Text('$pct%', style: Sentin8Text.labelSmall),
            ],
          ),
          const SizedBox(height: 4),
          LinearProgressIndicator(
            value: progress.fraction,
            backgroundColor: Sentin8Colors.background,
            color: Sentin8Colors.primary,
          ),
          const SizedBox(height: 4),
          Text(
            '\$${progress.saved.toStringAsFixed(2)} of '
            '\$${progress.goal.target.toStringAsFixed(2)}',
            style: Sentin8Text.labelSmall,
          ),
        ],
      ),
    );
  }

  Widget _spendingSection() {
    return GlassPanel(
      padding: const EdgeInsets.all(Sentin8Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Spending by category', style: Sentin8Text.headlineMedium),
          const SizedBox(height: Sentin8Spacing.sm),
          if (_spending.isEmpty)
            const Text(
              'Your spending will appear here as you use your accounts.',
              style: Sentin8Text.bodyMedium,
            )
          else
            for (final row in _spending)
              Padding(
                padding: const EdgeInsets.only(bottom: Sentin8Spacing.xs),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(row.category, style: Sentin8Text.bodyMedium),
                    ),
                    Text('\$${row.amount.abs().toStringAsFixed(2)}',
                        style: Sentin8Text.bodyMedium),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  Widget _buildDepositCard(Map<String, dynamic> account) {
    final type =
        (account['accountType'] ?? account['productType'] ?? '').toString();
    final name = account['nickname'] ?? account['name'] ?? type;
    final balance =
        (account['currentBalance'] ?? account['balance'] ?? 0) as num;
    final rate = account['interestRate'];

    return Padding(
      padding: const EdgeInsets.only(bottom: Sentin8Spacing.sm),
      child: GlassPanel(
        padding: const EdgeInsets.all(Sentin8Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(_iconForType(type), color: Sentin8Colors.primary),
                const SizedBox(width: Sentin8Spacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name as String, style: Sentin8Text.bodyLarge),
                      Text(type, style: Sentin8Text.labelSmall),
                    ],
                  ),
                ),
                Text('\$${balance.toDouble().toStringAsFixed(2)}',
                    style: Sentin8Text.bodyLarge),
              ],
            ),
            if (rate != null) ...[
              const SizedBox(height: Sentin8Spacing.xs),
              if (type.toUpperCase().contains('SHARIAH'))
                Text('Expected Profit Rate: $rate%',
                    style: Sentin8Text.labelSmall)
              else
                Text('Interest Rate: $rate%', style: Sentin8Text.labelSmall),
            ],
            if (type.toUpperCase().contains('TIME_DEPOSIT')) ...[
              const SizedBox(height: Sentin8Spacing.xs),
              Text('Maturity: ${account['maturityDate'] ?? 'N/A'}',
                  style: Sentin8Text.labelSmall),
            ],
          ],
        ),
      ),
    );
  }

  IconData _iconForType(String type) {
    final t = type.toUpperCase();
    if (t.contains('WALLET')) return Icons.account_balance_wallet;
    if (t.contains('DEPOSIT')) return Icons.lock_clock;
    if (t.contains('CHECKING')) return Icons.payment;
    return Icons.savings;
  }
}
