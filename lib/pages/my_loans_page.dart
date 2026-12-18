// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank borrower journey - the customer's own loans.
//
// The existing lending product page lists what the bank OFFERS. This page
// shows what the customer actually BORROWS: their loans, the schedule the
// bank generated, arrears if any, and the repayment action.
//
// Everything is read through the BFF on the customer's own session, so the
// lending service's holder scoping decides what is visible - the client
// never filters by customer id itself.

import 'package:flutter/material.dart';

import '../app_context.dart';
import '../theme.dart';

String _shortId(Object? id) {
  final s = (id ?? '').toString();
  return s.length >= 8 ? s.substring(0, 8) : s;
}

/// The customer's loans and repayment history.
class MyLoansPage extends StatefulWidget {
  const MyLoansPage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<MyLoansPage> createState() => _MyLoansPageState();
}

class _MyLoansPageState extends State<MyLoansPage> {
  List<Map<String, dynamic>> _loans = const [];
  List<Map<String, dynamic>> _schedule = const [];
  Map<String, dynamic>? _selected;
  bool _loading = true;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? message;
    List<Map<String, dynamic>> loans = const [];
    try {
      final res = await widget.appContext.services!.lending.get('/v1/loans');
      if (res.isSuccess) {
        loans = (res.data?['data'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = res.error ?? 'Unable to load your loans';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _loans = loans;
      _message = message;
      _loading = false;
    });
    // Open the first loan so the page is useful immediately.
    if (loans.isNotEmpty && _selected == null) {
      await _openLoan(loans.first);
    }
  }

  Future<void> _openLoan(Map<String, dynamic> loan) async {
    final id = loan['id']?.toString();
    if (id == null || id.isEmpty) return;
    List<Map<String, dynamic>> schedule = const [];
    try {
      final res =
          await widget.appContext.services!.lending.get('/v1/loans/$id/schedule');
      if (res.isSuccess) {
        schedule = (res.data?['data'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      }
    } catch (_) {
      // A missing schedule leaves the list empty; the loan still renders.
    }
    if (!mounted) return;
    setState(() {
      _selected = loan;
      _schedule = schedule;
    });
  }

  /// Repay from one of the customer's own accounts. The service applies the
  /// product's allocation order and returns the posting; the client only
  /// supplies the amount and the source account.
  Future<void> _repay() async {
    final loanId = _selected?['id']?.toString();
    if (loanId == null) return;
    final amountController = TextEditingController();
    final accountController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Make a repayment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: amountController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(labelText: 'Amount'),
            ),
            const SizedBox(height: Sentin8Spacing.sm),
            TextField(
              controller: accountController,
              decoration: const InputDecoration(labelText: 'From account id'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Pay'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final res = await widget.appContext.services!.lending.post(
        '/v1/loans/$loanId/repay',
        body: {
          'amount': amountController.text.trim(),
          'source_account_id': accountController.text.trim(),
        },
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res.isSuccess
              ? 'Repayment accepted'
              : (res.error ?? 'The repayment was refused')),
          duration: const Duration(seconds: 4),
        ),
      );
      if (res.isSuccess) await _load();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_message != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(Sentin8Spacing.lg),
          child: Text(_message!, textAlign: TextAlign.center),
        ),
      );
    }
    if (_loans.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(Sentin8Spacing.lg),
          child: Text(
            'You have no loans yet.\nBrowse the lending products to apply.',
            textAlign: TextAlign.center,
          ),
        ),
      );
    }

    final selected = _selected;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_loans.length > 1)
          SizedBox(
            height: 56,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: Sentin8Spacing.md),
              children: [
                for (final loan in _loans)
                  Padding(
                    padding: const EdgeInsets.only(right: Sentin8Spacing.sm),
                    child: ChoiceChip(
                      label: Text(_shortId(loan['id'])),
                      selected: selected?['id'] == loan['id'],
                      onSelected: (_) => _openLoan(loan),
                    ),
                  ),
              ],
            ),
          ),
        if (selected != null)
          Padding(
            padding: const EdgeInsets.all(Sentin8Spacing.md),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(Sentin8Spacing.md),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Loan ${_shortId(selected['id'])}',
                        style: Sentin8Text.headlineMedium),
                    const SizedBox(height: Sentin8Spacing.xs),
                    Text('Outstanding principal: '
                        '${selected['denomination'] ?? ''} '
                        '${selected['principal_disbursed'] ?? selected['principalDisbursed'] ?? '0'}'),
                    Text('Status: ${selected['status'] ?? 'unknown'}'),
                    const SizedBox(height: Sentin8Spacing.md),
                    FilledButton.icon(
                      onPressed: _busy ? null : _repay,
                      icon: const Icon(Icons.payments_outlined),
                      label: const Text('Repay'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: Sentin8Spacing.md),
          child: Text('Repayment schedule', style: Sentin8Text.bodyMedium),
        ),
        Expanded(
          child: _schedule.isEmpty
              ? const Center(child: Text('No schedule available.'))
              : ListView.builder(
                  padding: const EdgeInsets.all(Sentin8Spacing.md),
                  itemCount: _schedule.length,
                  itemBuilder: (context, i) {
                    final p = _schedule[i];
                    return ListTile(
                      dense: true,
                      leading: CircleAvatar(child: Text('${p['period_no'] ?? i + 1}')),
                      title: Text('Due ${p['due_date'] ?? ''}'),
                      subtitle: Text(
                        'Principal ${p['principal_due'] ?? '0'} · '
                        'Interest ${p['interest_due'] ?? '0'}',
                      ),
                      trailing: Chip(label: Text('${p['status'] ?? ''}')),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
