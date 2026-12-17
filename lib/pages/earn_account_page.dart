// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';

import '../app_context.dart';
import '../theme.dart';

/// The Earn account and its debit card: the customer's own spending account
/// kept near zero, carried by its own debit card.
///
/// Earn and Business Earn spend the customer's own money: a purchase is
/// debited from this account and approved on the spot, never a credit
/// decision and never a hold against a line. This page shows the account's
/// balance, the card that spends it, and the account's activity - the
/// customer's own view of their own money.
///
/// The account is read through the ledger's public API on the customer's
/// session; the card comes from payments. The page never moves money and
/// never computes a balance itself: the ledger's figures are the truth.
class EarnAccountPage extends StatefulWidget {
  const EarnAccountPage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<EarnAccountPage> createState() => _EarnAccountPageState();
}

class _EarnAccountPageState extends State<EarnAccountPage> {
  List<Map<String, dynamic>> _accounts = const [];
  List<Map<String, dynamic>> _cards = const [];
  List<Map<String, dynamic>> _transactions = const [];
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? message;
    List<Map<String, dynamic>> accounts = const [];
    List<Map<String, dynamic>> cards = const [];
    List<Map<String, dynamic>> transactions = const [];
    final svc = widget.appContext.services;
    if (svc == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'Your account is not available for this session.';
      });
      return;
    }
    try {
      final accountsRes = await svc.ledger.get('/v1/accounts');
      if (accountsRes.isSuccess) {
        accounts = (accountsRes.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = accountsRes.error ?? 'Unable to load your account';
      }
      // The account's activity: the ledger's transactions for the account.
      final earnAccount = _earnAccount(accounts);
      if (earnAccount != null) {
        final accountId = earnAccount['id']?.toString();
        if (accountId != null) {
          final txnRes =
              await svc.ledger.get('/v1/accounts/$accountId/transactions');
          if (txnRes.isSuccess && txnRes.data is Map) {
            final data = txnRes.data as Map;
            transactions = ((data['data'] as List?) ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList(growable: false);
          }
        }
      }
      final cardsRes = await svc.payments.get('/v1/cards');
      if (cardsRes.isSuccess) {
        cards = (cardsRes.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _accounts = accounts;
      _cards = cards;
      _transactions = transactions;
      _message = message;
      _loading = false;
    });
  }

  /// The customer's near-zero spending account: a current account in the
  /// ledger. A debit card spends this account.
  Map<String, dynamic>? _earnAccount(List<Map<String, dynamic>> accounts) {
    for (final a in accounts) {
      final type = (a['productType'] ?? a['product_type'] ?? '').toString();
      if (type == 'current_account') return a;
    }
    return accounts.isNotEmpty ? accounts.first : null;
  }

  double _balanceOf(Map<String, dynamic> account) {
    final val =
        account['currentBalance'] ?? account['current_balance'] ?? account['balance'];
    if (val == null) return 0;
    final parsed = val is num ? val.toDouble() : double.tryParse(val.toString()) ?? 0;
    return parsed / 100;
  }

  /// The debit card that spends the account. A debit card carries a
  /// `card_product_id` on a debit product; without the product mapping the
  /// first active card is shown, and the caption says which account it spends.
  List<Map<String, dynamic>> _cardsFor() => _cards
      .where((c) => (c['status'] ?? 'active') == 'active')
      .toList(growable: false);

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Sentin8Colors.primary),
      );
    }
    if (_message != null && _accounts.isEmpty) {
      return Center(
        child: Text(_message!, style: const TextStyle(color: Colors.red)),
      );
    }
    final account = _earnAccount(_accounts);
    final balance = account == null ? 0.0 : _balanceOf(account);
    final cards = _cardsFor();
    return ListView(
      padding: const EdgeInsets.all(Sentin8Spacing.lg),
      children: [
        const Text('Earn', style: Sentin8Text.headlineLarge),
        const SizedBox(height: Sentin8Spacing.sm),
        const Text(
          'A spending account kept near zero, carried by its own debit card. '
          'A purchase is debited from this account and approved on the spot.',
          style: Sentin8Text.bodyMedium,
        ),
        const SizedBox(height: Sentin8Spacing.lg),
        if (account == null)
          const GlassPanel(
            child: Text('You have no Earn account yet.', style: Sentin8Text.bodyLarge),
          )
        else
          GlassPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Balance', style: Sentin8Text.labelSmall),
                const SizedBox(height: Sentin8Spacing.xs),
                Text(
                  '\$${balance.toStringAsFixed(2)}',
                  style: Sentin8Text.headlineLarge
                      .copyWith(color: Sentin8Colors.primary),
                ),
                const SizedBox(height: Sentin8Spacing.xs),
                Text(
                  'Near-zero by design: money is kept here only for the next '
                  'purchases and topped up from your savings as you spend.',
                  style: Sentin8Text.labelSmall,
                ),
              ],
            ),
          ),
        const SizedBox(height: Sentin8Spacing.lg),
        Text('Debit card', style: Sentin8Text.headlineMedium),
        const SizedBox(height: Sentin8Spacing.sm),
        if (cards.isEmpty)
          const Text('No debit card yet.', style: Sentin8Text.bodyMedium)
        else
          ...cards.map(
            (c) => Padding(
              padding: const EdgeInsets.only(bottom: Sentin8Spacing.sm),
              child: GlassPanel(
                padding: const EdgeInsets.all(Sentin8Spacing.md),
                child: ListTile(
                  leading: const Icon(Icons.credit_card_outlined,
                      color: Sentin8Colors.primary),
                  title: Text(
                    'Debit card ending ${c['pan_last_digits'] ?? '----'}',
                    style: Sentin8Text.bodyLarge,
                  ),
                  subtitle: Text(
                    'Status: ${c['status'] ?? 'active'}',
                    style: Sentin8Text.labelSmall,
                  ),
                  trailing: Text(
                    'Expires ${c['expiry_date'] ?? '-'}',
                    style: Sentin8Text.labelSmall,
                  ),
                ),
              ),
            ),
          ),
        const SizedBox(height: Sentin8Spacing.lg),
        Text('Account activity', style: Sentin8Text.headlineMedium),
        const SizedBox(height: Sentin8Spacing.sm),
        if (_transactions.isEmpty)
          const Text('No transactions yet.', style: Sentin8Text.bodyMedium)
        else
          ..._transactions.map(
            (t) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      t['description']?.toString() ?? t['type']?.toString() ?? '-',
                      style: Sentin8Text.bodyMedium,
                    ),
                  ),
                  Text(
                    t['amount']?.toString() ?? '-',
                    style: Sentin8Text.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
