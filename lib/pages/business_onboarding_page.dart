// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';

import '../app_context.dart';
import '../theme.dart';

/// Business onboarding: the entity details and the authorised signatory who
/// acts for a business, opening a Business Earn business account.
///
/// The journey is the customer-facing half of business onboarding: the entity
/// is opened through compliance's public API (the business analogue of a
/// person's KYC record), the signatory is named against it, and the business
/// account is opened through the ledger. A pending state is a real state the
/// customer sees, not an error; an approved state names the account that was
/// issued.
class BusinessOnboardingPage extends StatefulWidget {
  const BusinessOnboardingPage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<BusinessOnboardingPage> createState() => _BusinessOnboardingPageState();
}

enum _Step { details, signatory, account, done }

class _BusinessOnboardingPageState extends State<BusinessOnboardingPage> {
  final _legalName = TextEditingController();
  final _registrationRef = TextEditingController();
  final _signatoryRef = TextEditingController();

  _Step _step = _Step.details;
  bool _busy = false;
  String? _message;
  String? _customerId;
  String? _entityId;
  String? _accountId;

  @override
  void dispose() {
    _legalName.dispose();
    _registrationRef.dispose();
    _signatoryRef.dispose();
    super.dispose();
  }

  /// The signed-in customer's ledger customer id, read from their own account.
  /// A customer with no account yet has no business account to open against.
  Future<String?> _resolveCustomerId() async {
    if (_customerId != null) return _customerId;
    final svc = widget.appContext.services;
    if (svc == null) return null;
    final res = await svc.ledger.get('/v1/accounts');
    if (!res.isSuccess || res.data is! List) return null;
    for (final row in (res.data as List).whereType<Map<String, dynamic>>()) {
      final id = row['customer_id']?.toString();
      if (id != null && id.isNotEmpty) {
        _customerId = id;
        return id;
      }
    }
    return null;
  }

  Future<void> _openEntity() async {
    final svc = widget.appContext.services;
    if (svc == null) return;
    if (_legalName.text.trim().isEmpty) {
      setState(() => _message = 'Enter the business legal name.');
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final customerId = await _resolveCustomerId();
      if (customerId == null) {
        setState(() {
          _busy = false;
          _message = 'Open a personal account before opening a business account.';
        });
        return;
      }
      final res = await svc.compliance.post(
        '/v1/customers/$customerId/business',
        body: {
          'legal_name': _legalName.text.trim(),
          if (_registrationRef.text.trim().isNotEmpty)
            'registration_ref': _registrationRef.text.trim(),
        },
      );
      if (!mounted) return;
      if (!res.isSuccess || res.data is! Map) {
        setState(() {
          _busy = false;
          _message = res.error ?? 'Unable to open the business record';
        });
        return;
      }
      final data = res.data as Map;
      _entityId = data['id']?.toString();
      setState(() {
        _busy = false;
        _step = _Step.signatory;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '$e';
        });
      }
    }
  }

  Future<void> _nameSignatory() async {
    final svc = widget.appContext.services;
    if (svc == null) return;
    final ref = _signatoryRef.text.trim();
    if (!ref.startsWith('sentin8-secrets://')) {
      setState(() {
        _message = 'Enter the signatory as a sentin8-secrets:// reference.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final customerId = _customerId;
      if (customerId == null) {
        setState(() {
          _busy = false;
          _message = 'The business customer could not be resolved.';
        });
        return;
      }
      final res = await svc.compliance.post(
        '/v1/customers/$customerId/signatories',
        body: {'identity_ref': ref, 'role': 'authorised'},
      );
      if (!mounted) return;
      if (!res.isSuccess) {
        setState(() {
          _busy = false;
          _message = res.error ?? 'Unable to name the signatory';
        });
        return;
      }
      setState(() {
        _busy = false;
        _step = _Step.account;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '$e';
        });
      }
    }
  }

  Future<void> _openAccount() async {
    final svc = widget.appContext.services;
    if (svc == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final customerId = _customerId;
      if (customerId == null) {
        setState(() {
          _busy = false;
          _message = 'The business customer could not be resolved.';
        });
        return;
      }
      // A business account: a current account in the ledger, kept near zero
      // by Business Earn.
      final products = await svc.ledger.get('/v1/products');
      String? productId;
      if (products.isSuccess && products.data is List && (products.data as List).isNotEmpty) {
        final first = (products.data as List).first;
        if (first is Map) productId = first['id']?.toString();
      }
      final res = await svc.ledger.post(
        '/v1/accounts',
        body: {
          'customer_id': customerId,
          'account_type': 'customer',
          if (productId != null) 'product_id': productId,
          'denomination': 'CAD',
        },
      );
      if (!mounted) return;
      if (!res.isSuccess || res.data is! Map) {
        setState(() {
          _busy = false;
          _message = res.error ?? 'Unable to open the business account';
        });
        return;
      }
      final data = res.data as Map;
      _accountId = data['id']?.toString();
      setState(() {
        _busy = false;
        _step = _Step.done;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _message = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(Sentin8Spacing.lg),
      children: [
        const Text('Open a business account', style: Sentin8Text.headlineLarge),
        const SizedBox(height: Sentin8Spacing.sm),
        const Text(
          'Business Earn is the same zero-balance account and debit card as '
          'Earn, for a business. Business onboarding verifies the entity and '
          'names the authorised signatory who acts for it.',
          style: Sentin8Text.bodyMedium,
        ),
        const SizedBox(height: Sentin8Spacing.lg),
        _stepIndicator(),
        const SizedBox(height: Sentin8Spacing.lg),
        if (_message != null) ...[
          Text(_message!, style: const TextStyle(color: Colors.red)),
          const SizedBox(height: Sentin8Spacing.sm),
        ],
        switch (_step) {
          _Step.details => _detailsStep(),
          _Step.signatory => _signatoryStep(),
          _Step.account => _accountStep(),
          _Step.done => _doneStep(),
        },
      ],
    );
  }

  Widget _stepIndicator() {
    final steps = [_Step.details, _Step.signatory, _Step.account, _Step.done];
    final labels = ['Entity', 'Signatory', 'Account', 'Done'];
    final current = steps.indexOf(_step);
    return Row(
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          Icon(
            i <= current ? Icons.check_circle : Icons.radio_button_unchecked,
            color: i <= current ? Sentin8Colors.primary : Sentin8Colors.textSecondary,
            size: 20,
          ),
          const SizedBox(width: Sentin8Spacing.xs),
          Text(labels[i], style: Sentin8Text.labelSmall),
          if (i < steps.length - 1) const SizedBox(width: Sentin8Spacing.md),
        ],
      ],
    );
  }

  Widget _detailsStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('The business entity', style: Sentin8Text.headlineMedium),
          const SizedBox(height: Sentin8Spacing.md),
          TextField(
            controller: _legalName,
            decoration: const InputDecoration(labelText: 'Legal name'),
          ),
          const SizedBox(height: Sentin8Spacing.sm),
          TextField(
            controller: _registrationRef,
            decoration: const InputDecoration(
              labelText: 'Registration reference (optional)',
              helperText: 'A registry id, never a document.',
            ),
          ),
          const SizedBox(height: Sentin8Spacing.md),
          ElevatedButton(
            onPressed: _busy ? null : _openEntity,
            child: Text(_busy ? 'Opening...' : 'Continue'),
          ),
        ],
      ),
    );
  }

  Widget _signatoryStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('The authorised signatory', style: Sentin8Text.headlineMedium),
          const SizedBox(height: Sentin8Spacing.sm),
          const Text(
            'The person who acts for the business. Identity is held only as a '
            'platform reference, never as plaintext.',
            style: Sentin8Text.bodyMedium,
          ),
          const SizedBox(height: Sentin8Spacing.md),
          TextField(
            controller: _signatoryRef,
            decoration: const InputDecoration(
              labelText: 'Signatory identity reference',
              hintText: 'sentin8-secrets://...',
            ),
          ),
          const SizedBox(height: Sentin8Spacing.md),
          ElevatedButton(
            onPressed: _busy ? null : _nameSignatory,
            child: Text(_busy ? 'Naming...' : 'Continue'),
          ),
        ],
      ),
    );
  }

  Widget _accountStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('The business account', style: Sentin8Text.headlineMedium),
          const SizedBox(height: Sentin8Spacing.sm),
          const Text(
            'The business account is kept near zero by Business Earn and '
            'carried by its own debit card.',
            style: Sentin8Text.bodyMedium,
          ),
          const SizedBox(height: Sentin8Spacing.md),
          ElevatedButton(
            onPressed: _busy ? null : _openAccount,
            child: Text(_busy ? 'Opening...' : 'Open the business account'),
          ),
        ],
      ),
    );
  }

  Widget _doneStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: const [
              Icon(Icons.check_circle, color: Sentin8Colors.primary),
              SizedBox(width: Sentin8Spacing.sm),
              Text('Business account opened', style: Sentin8Text.headlineMedium),
            ],
          ),
          const SizedBox(height: Sentin8Spacing.md),
          if (_entityId != null)
            Text('Entity: $_entityId', style: Sentin8Text.labelSmall),
          if (_accountId != null)
            Text('Account: $_accountId', style: Sentin8Text.labelSmall),
          const SizedBox(height: Sentin8Spacing.md),
          const Text(
            'The business account is pending approval; your Business Earn debit '
            'card is issued once it is approved.',
            style: Sentin8Text.bodyMedium,
          ),
        ],
      ),
    );
  }
}
