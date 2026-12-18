// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';

import '../app_context.dart';
import '../theme.dart';

/// Onboarding: the customer-facing half of account opening (APP-3).
///
/// Three steps the customer can see: their details, the identity capture, and
/// the outcome. The application is opened through compliance's onboarding
/// contract (BRD-10); the page then shows the real state the application is in
/// - pending, referred (with our team) or approved (with the issued account).
/// A pending or referred state is a real state, not an error, and the page
/// says so in plain words.
class OnboardingPage extends StatefulWidget {
  const OnboardingPage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<OnboardingPage> createState() => _OnboardingPageState();
}

enum _Step { details, identity, outcome }

class _OnboardingPageState extends State<OnboardingPage> {
  final _name = TextEditingController();
  final _email = TextEditingController();
  final _currency = TextEditingController(text: 'CAD');
  final _documentRef = TextEditingController();

  _Step _step = _Step.details;
  bool _busy = false;
  String? _message;
  Map<String, dynamic>? _application;

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _currency.dispose();
    _documentRef.dispose();
    super.dispose();
  }

  /// The signed-in customer's ledger customer id, when one exists.
  Future<String?> _resolveCustomerId() async {
    final svc = widget.appContext.services;
    if (svc == null) return null;
    final res = await svc.ledger.get('/v1/accounts');
    // ApiResponse.data is a decoded JSON map; the account rows live under
    // `data`, and a bare list is also accepted.
    final rows = res.data?['data'];
    if (rows is! List) return null;
    for (final row in rows.whereType<Map<String, dynamic>>()) {
      final id = row['customer_id']?.toString();
      if (id != null && id.isNotEmpty) return id;
    }
    return null;
  }

  /// Read the applicant's current application, so a pending or referred state
  /// is shown on entry rather than an empty form.
  Future<void> _loadExisting() async {
    final svc = widget.appContext.services;
    if (svc == null) return;
    try {
      final res = await svc.compliance.get('/v1/onboarding/applications');
      if (res.isSuccess && res.data is Map) {
        setState(() {
          _application = (res.data as Map).cast<String, dynamic>();
          _step = _Step.outcome;
        });
      }
    } catch (_) {
      // No application yet - the form is the right screen.
    }
  }

  @override
  void initState() {
    super.initState();
    _loadExisting();
  }

  bool _validDetails() {
    if (_name.text.trim().isEmpty) {
      setState(() => _message = 'Enter your name.');
      return false;
    }
    final currency = _currency.text.trim().toUpperCase();
    if (currency.length != 3) {
      setState(() => _message = 'Enter a three-letter currency code.');
      return false;
    }
    return true;
  }

  void _next() {
    if (_step == _Step.details) {
      if (!_validDetails()) return;
      setState(() {
        _message = null;
        _step = _Step.identity;
      });
    }
  }

  /// Submit the application with the identity check. The scene is the
  /// demonstration's scripted applicant; the real deployment's identity check
  /// runs against the same contract.
  Future<void> _submit() async {
    final svc = widget.appContext.services;
    if (svc == null) return;
    final docRef = _documentRef.text.trim();
    if (docRef.isEmpty || !docRef.startsWith('sentin8-secrets://')) {
      setState(() {
        _message =
            'Enter the identity document as a sentin8-secrets:// reference.';
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      final customerId = await _resolveCustomerId();
      final res = await svc.compliance.post(
        '/v1/onboarding/applications',
        body: {
          'display_name': _name.text.trim(),
          if (_email.text.trim().isNotEmpty) 'email': _email.text.trim(),
          'document_ref': docRef,
          'identity_scene': 'approve',
          'currency': _currency.text.trim().toUpperCase(),
          if (customerId != null) 'customer_id': customerId,
        },
      );
      if (!mounted) return;
      if (!res.isSuccess || res.data is! Map) {
        setState(() {
          _busy = false;
          _message = res.error ?? 'Unable to open your application';
        });
        return;
      }
      setState(() {
        _busy = false;
        _application = (res.data as Map).cast<String, dynamic>();
        _step = _Step.outcome;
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

  String _statusWord() {
    final status = _application?['status']?.toString() ?? 'pending';
    return switch (status) {
      'approved' => 'You are approved',
      'referred' => 'With our team',
      'rejected' => 'Not approved',
      _ => 'Pending',
    };
  }

  String _statusCopy() {
    final status = _application?['status']?.toString() ?? 'pending';
    final accounts = _application?['account_ids'];
    final issued = accounts is List && accounts.isNotEmpty;
    return switch (status) {
      'approved' => issued
          ? 'Your account is open and ready to use.'
          : 'You are approved. Your account is being issued and will appear '
              'shortly.',
      'referred' =>
        'We need one of our team to look at your application before we can '
            'open your account. We will tell you as soon as it is done.',
      'rejected' =>
        'We could not confirm your identity, so your application was not '
            'approved. Nothing was charged.',
      _ => 'We are checking your details. You will see the next step here.',
    };
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(Sentin8Spacing.lg),
      children: [
        const Text('Open an account', style: Sentin8Text.headlineLarge),
        const SizedBox(height: Sentin8Spacing.sm),
        const Text(
          'Three short steps: your details, your identity check, and your '
          'account.',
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
          _Step.identity => _identityStep(),
          _Step.outcome => _outcomeStep(),
        },
      ],
    );
  }

  Widget _stepIndicator() {
    final steps = [_Step.details, _Step.identity, _Step.outcome];
    final labels = ['Your details', 'Identity', 'Outcome'];
    final current = steps.indexOf(_step);
    return Row(
      children: [
        for (var i = 0; i < steps.length; i++) ...[
          Expanded(
            child: Column(
              children: [
                CircleAvatar(
                  radius: 14,
                  backgroundColor: i <= current
                      ? Sentin8Colors.primary
                      : Sentin8Colors.background,
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      color:
                          i <= current ? Colors.white : Sentin8Colors.primary,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(labels[i], style: Sentin8Text.labelSmall),
              ],
            ),
          ),
          if (i < steps.length - 1)
            Expanded(
              child: Divider(
                color: i < current
                    ? Sentin8Colors.primary
                    : Sentin8Colors.background,
              ),
            ),
        ],
      ],
    );
  }

  Widget _detailsStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _name,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Full name'),
          ),
          const SizedBox(height: Sentin8Spacing.sm),
          TextField(
            controller: _email,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            decoration: const InputDecoration(labelText: 'Email'),
          ),
          const SizedBox(height: Sentin8Spacing.sm),
          TextField(
            controller: _currency,
            enabled: !_busy,
            decoration: const InputDecoration(labelText: 'Currency (e.g. CAD)'),
          ),
          const SizedBox(height: Sentin8Spacing.lg),
          ElevatedButton(
            onPressed: _busy ? null : _next,
            child: const Text('Continue'),
          ),
        ],
      ),
    );
  }

  Widget _identityStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Identity check', style: Sentin8Text.labelSmall),
          const SizedBox(height: Sentin8Spacing.sm),
          const Text(
            'We confirm who you are before we open your account. Your document '
            'is a secure reference - we never store a copy of it.',
            style: Sentin8Text.bodyMedium,
          ),
          const SizedBox(height: Sentin8Spacing.sm),
          TextField(
            controller: _documentRef,
            enabled: !_busy,
            decoration: const InputDecoration(
              labelText: 'Identity document reference',
              hintText: 'sentin8-secrets://...',
            ),
          ),
          const SizedBox(height: Sentin8Spacing.lg),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            _message = null;
                            _step = _Step.details;
                          }),
                  child: const Text('Back'),
                ),
              ),
              const SizedBox(width: Sentin8Spacing.md),
              Expanded(
                child: ElevatedButton(
                  onPressed: _busy ? null : _submit,
                  child: _busy
                      ? const SizedBox(
                          height: 18,
                          width: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Run the identity check'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _outcomeStep() {
    return GlassPanel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_statusWord(), style: Sentin8Text.headlineLarge),
          const SizedBox(height: Sentin8Spacing.sm),
          Text(_statusCopy(), style: Sentin8Text.bodyMedium),
          const SizedBox(height: Sentin8Spacing.lg),
          if ((_application?['status']?.toString() ?? '') == 'pending' ||
              (_application?['status']?.toString() ?? '') == 'referred')
            TextButton(
              onPressed: _loadExisting,
              child: const Text('Check again'),
            ),
        ],
      ),
    );
  }
}
