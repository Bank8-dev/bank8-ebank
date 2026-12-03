// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank credit-line journey - the customer's card and its line.
//
// Renders the generic credit-line contract (the certificate, the draws,
// the sweep settings) with NO policy, NO pricing and NO LTV arithmetic
// client-side: the decisioning engine is server-side, and the
// certificate's plain-language rows arrive ready to display. The client
// never recomputes a limit - the final row's amount is the truth the
// engine computed, and this page's job is to make it legible.
//
// Everything is read through the BFF on the customer's own session; the
// credit service's holder scoping decides what is visible. The section
// is hidden entirely when the credit feature is not enabled for the
// instance (availability is a feature gate, separate from
// authorization).

import 'package:flutter/material.dart';

import '../app_context.dart';
import '../theme.dart';

String _money(Object? v) {
  if (v == null) return '-';
  return v.toString();
}

String _shortId(Object? id) {
  final s = (id ?? '').toString();
  return s.length >= 8 ? s.substring(0, 8) : s;
}

/// The customer's credit line: today's certificate in plain language.
class MyCreditLinePage extends StatefulWidget {
  const MyCreditLinePage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<MyCreditLinePage> createState() => _MyCreditLinePageState();
}

class _MyCreditLinePageState extends State<MyCreditLinePage> {
  Map<String, dynamic>? _line;
  Map<String, dynamic>? _certificate;
  List<Map<String, dynamic>> _settings = const [];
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
    Map<String, dynamic>? line;
    Map<String, dynamic>? certificate;
    List<Map<String, dynamic>> settings = const [];
    // No composed credit provider for this session: the page renders its
    // empty state rather than calling a service that is not there.
    final svc = widget.appContext.services?.credit;
    if (svc == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = null;
      });
      return;
    }
    try {
      final res = await svc.get('/v1/credit-lines');
      if (res.isSuccess) {
        final rows = (res.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList();
        line = rows.isEmpty ? null : rows.first;
        if (line != null) {
          final id = line['id'];
          final cert = await svc.get('/v1/credit-lines/$id/certificate');
          if (cert.isSuccess) {
            certificate = cert.data is Map<String, dynamic>
                ? cert.data as Map<String, dynamic>
                : null;
          }
          final sweeps = await svc.get('/v1/credit-lines/$id/sweeps');
          if (sweeps.isSuccess) {
            settings = (sweeps.data as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList(growable: false);
          }
        }
      } else {
        message = res.error ?? 'Unable to load your credit line';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _line = line;
      _certificate = certificate;
      _settings = settings;
      _message = message;
      _loading = false;
    });
  }

  /// Toggle one sweep source. The ORDER of the waterfall is the engine's
  /// policy; the customer only chooses which sources participate.
  Future<void> _toggleSweep(Map<String, dynamic> setting) async {
    final lineId = _line?['id']?.toString();
    final source = setting['source']?.toString();
    if (lineId == null || source == null) return;
    setState(() => _busy = true);
    try {
      final enabled = setting['enabled'] == true;
    final svc = widget.appContext.services?.credit;
    if (svc == null) return;
      final res = await svc.put('/v1/credit-lines/$lineId/sweeps/$source',
          body: {'enabled': !enabled});
      if (mounted) {
        if (res.isSuccess) {
          await _load();
        } else {
          setState(() {
            _message = res.error ?? 'Unable to update the sweep setting';
            _busy = false;
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _message = '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: Sentin8Colors.primary));
    }
    if (_message != null && _line == null) {
      return Center(child: Text(_message!, style: const TextStyle(color: Colors.red)));
    }
    if (_line == null) {
      return const Center(child: Text('No credit line yet.'));
    }
    final cert = _certificate;
    final rows = (cert?['rows'] as List? ?? const [])
        .whereType<Map<String, dynamic>>()
        .toList(growable: false);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('My credit line', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text(
          'Status: ${_line!['status'] ?? '-'} - ${_line!['denomination'] ?? ''}',
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 16),
        if (cert != null) ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Available today',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 4),
                  Text(_money(cert['available']),
                      style: Theme.of(context)
                          .textTheme
                          .headlineLarge
                          ?.copyWith(color: Sentin8Colors.primary)),
                  const SizedBox(height: 4),
                  Text('As of ${cert['as_of'] ?? '-'}',
                      style: Theme.of(context).textTheme.bodySmall),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (rows.isNotEmpty) ...[
            Text('How your available credit is calculated',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            ...rows.map((r) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    children: [
                      Expanded(child: Text(r['label']?.toString() ?? '')),
                      Text(_money(r['amount']),
                          style: const TextStyle(fontWeight: FontWeight.bold)),
                    ],
                  ),
                )),
          ],
        ],
        const SizedBox(height: 24),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('Repayment sweep', style: Theme.of(context).textTheme.titleMedium),
            if (_busy)
              const SizedBox(
                  width: 16, height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Choose which sources may repay your balance automatically. '
          'The order is set by your product.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (_settings.isEmpty)
          const Text('No sweep sources configured.')
        else
          ..._settings.map((s) => SwitchListTile(
                title: Text(s['label']?.toString() ?? s['source']?.toString() ?? ''),
                subtitle: s['cap'] != null
                    ? Text('Cap ${_money(s['cap'])}')
                    : null,
                value: s['enabled'] == true,
                onChanged: _busy ? null : (_) => _toggleSweep(s),
              )),
      ],
    );
  }
}

/// The card's purchase history with per-purchase funding attribution and
/// cost-to-date - the transparency view.
class CardActivityPage extends StatefulWidget {
  const CardActivityPage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<CardActivityPage> createState() => _CardActivityPageState();
}

class _CardActivityPageState extends State<CardActivityPage> {
  List<Map<String, dynamic>> _draws = const [];
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    String? message;
    List<Map<String, dynamic>> draws = const [];
    final svc = widget.appContext.services?.credit;
    if (svc == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = null;
      });
      return;
    }
    try {
      final res = await svc.get('/v1/draws');
      if (res.isSuccess) {
        draws = (res.data as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = res.error ?? 'Unable to load card activity';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _draws = draws;
      _message = message;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: Sentin8Colors.primary));
    }
    if (_message != null && _draws.isEmpty) {
      return Center(child: Text(_message!, style: const TextStyle(color: Colors.red)));
    }
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('Card activity', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 8),
        Text('Every purchase shows which part of your line funded it and what '
            'it has cost so far.',
            style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 16),
        if (_draws.isEmpty)
          const Text('No purchases yet.')
        else
          ..._draws.map((d) {
            final costs = (d['cost_rows'] as List? ?? const [])
                .whereType<Map<String, dynamic>>()
                .toList(growable: false);
            final total = costs.cast<Map<String, dynamic>?>().firstWhere(
                  (c) => c?['key'] == 'total',
                  orElse: () => null,
                );
            return Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            d['description']?.toString() ?? 'Purchase',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                        ),
                        Text(_money(d['amount']),
                            style: const TextStyle(fontWeight: FontWeight.bold)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${d['at']?.toString() ?? ''} - funded by ${d['tranche'] ?? '-'}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (total != null) ...[
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Expanded(
                              child: Text(
                                  'Cost so far: ${total['label'] ?? 'total'}',
                                  style:
                                      Theme.of(context).textTheme.bodySmall)),
                          Text(_money(total['amount'])),
                        ],
                      ),
                      Row(
                        children: [
                          Expanded(
                              child: Text('If you had paid cash instead',
                                  style:
                                      Theme.of(context).textTheme.bodySmall)),
                          Text(_money(d['cash_equivalent_cost'])),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            );
          }),
      ],
    );
  }
}

/// A named route helper so the shell can address these pages.
String creditPageRouteName(String page) => page == 'activity' ? '/card' : '/credit-line';
