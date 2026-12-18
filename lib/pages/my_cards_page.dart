// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';
import 'package:sentin8/sentin8.dart';

import '../app_context.dart';

/// My cards: the physical card and its digital twin side by side, each with
/// its state, a freeze toggle, a reveal, and the card's own history.
///
/// The list a customer receives is already their own: the service binds it
/// to the caller's cardholders, so this page never filters by owner itself.
/// A reveal is an explicit POST that the service journals on every read, so
/// it happens only when the customer asks for it and never on page load.
class MyCardsPage extends StatefulWidget {
  const MyCardsPage({super.key, required this.appContext});

  final EBankContext appContext;

  @override
  State<MyCardsPage> createState() => _MyCardsPageState();
}

class _MyCardsPageState extends State<MyCardsPage> {
  List<Map<String, dynamic>> _cards = const [];

  /// The revealed details, keyed by card id. Cleared when the page is left.
  final Map<String, Map<String, dynamic>> _revealed = {};
  bool _loading = true;
  String? _busyCard;
  String? _message;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // Revealed details are held no longer than the page is open.
    _revealed.clear();
    super.dispose();
  }

  Future<void> _load() async {
    String? message;
    List<Map<String, dynamic>> cards = const [];
    final svc = widget.appContext.services?.payments;
    if (svc == null) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = 'Cards are not available for this session.';
      });
      return;
    }
    try {
      final res = await svc.get('/v1/cards');
      if (res.isSuccess) {
        cards = (res.data?['data'] as List? ?? const [])
            .whereType<Map<String, dynamic>>()
            .toList(growable: false);
      } else {
        message = res.error ?? 'Unable to load your cards';
      }
    } catch (e) {
      message = '$e';
    }
    if (!mounted) return;
    setState(() {
      _cards = cards;
      _message = message;
      _loading = false;
    });
  }

  /// Freeze or unfreeze one card, then reload so the card's state is the
  /// service's, never what the page hoped it became.
  Future<void> _toggleFreeze(Map<String, dynamic> card) async {
    final id = card['id']?.toString();
    if (id == null) return;
    final frozen = card['status'] == 'suspended';
    setState(() => _busyCard = id);
    try {
      final svc = widget.appContext.services?.payments;
      if (svc == null) {
        if (mounted) {
          setState(
            () => _message = 'Cards are not available for this session.',
          );
        }
        return;
      }
      final res =
          await svc.post('/v1/cards/$id/${frozen ? 'unfreeze' : 'freeze'}');
      if (!mounted) return;
      if (res.isSuccess) {
        await _load();
      } else {
        setState(() => _message = res.error ?? 'Unable to change the card');
      }
    } catch (e) {
      if (mounted) {
        setState(() => _message = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _busyCard = null);
      }
    }
  }

  /// Reveal one card's clear details. This is the customer asking; the
  /// service writes a journal row for every reveal.
  Future<void> _reveal(Map<String, dynamic> card) async {
    final id = card['id']?.toString();
    if (id == null || _revealed.containsKey(id)) return;
    setState(() => _busyCard = id);
    try {
      final svc = widget.appContext.services?.payments;
      if (svc == null) {
        if (mounted) {
          setState(
            () => _message = 'Cards are not available for this session.',
          );
        }
        return;
      }
      final res = await svc.post('/v1/cards/$id/reveal');
      if (!mounted) return;
      if (res.isSuccess && res.data is Map<String, dynamic>) {
        setState(() => _revealed[id] = res.data as Map<String, dynamic>);
      } else {
        setState(
          () => _message = res.error ?? 'Card details are not available',
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _message = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _busyCard = null);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
        child: CircularProgressIndicator(color: Sentin8Colors.primary),
      );
    }
    if (_cards.isEmpty) {
      return Center(
        child: Text(
          _message ?? 'You have no cards yet.',
          style: TextStyle(color: _message == null ? null : Colors.red),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('My cards', style: Theme.of(context).textTheme.headlineMedium),
        if (_message != null) ...[
          const SizedBox(height: 8),
          Text(_message!, style: const TextStyle(color: Colors.red)),
        ],
        const SizedBox(height: 16),
        // The physical card and its digital twin sit together: the twin is
        // the same card, in the app.
        for (final group in _grouped())
          Padding(
            padding: const EdgeInsets.only(bottom: 20),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _titleFor(group),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 12),
                    for (final card in group) _cardTile(card),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  /// Group a physical card with its twin, so they are shown together.
  List<List<Map<String, dynamic>>> _grouped() {
    final byPhysical = <String, List<Map<String, dynamic>>>{};
    for (final card in _cards) {
      final twinOf = card['twin_of_card_id']?.toString();
      final key = twinOf ?? card['id']?.toString() ?? '';
      byPhysical.putIfAbsent(key, () => []).add(card);
    }
    return byPhysical.values.toList(growable: false);
  }

  String _titleFor(List<Map<String, dynamic>> group) {
    final physical = group.any((c) => c['form_factor'] == 'physical');
    if (group.length > 1) return 'Physical card and its digital twin';
    return physical ? 'Physical card' : 'Digital card';
  }

  Widget _cardTile(Map<String, dynamic> card) {
    final id = card['id']?.toString() ?? '';
    final status = card['status']?.toString() ?? 'unknown';
    final frozen = status == 'suspended';
    final last4 = card['pan_last_digits']?.toString();
    final revealed = _revealed[id];
    final busy = _busyCard == id;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(
            card['form_factor'] == 'physical'
                ? Icons.credit_card
                : Icons.smartphone,
            color: Sentin8Colors.primary,
          ),
          title: Text(
            card['form_factor'] == 'digital_twin'
                ? 'Digital twin'
                : (card['card_type']?.toString() ?? 'Card'),
          ),
          subtitle: Text(
            [
              last4 == null ? null : '•••• $last4',
              card['expiry_date']?.toString(),
              status,
            ].whereType<String>().join('  ·  '),
          ),
          trailing: busy
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextButton(
                      onPressed: revealed == null ? () => _reveal(card) : null,
                      child: Text(revealed == null ? 'Reveal' : 'Shown'),
                    ),
                    TextButton(
                      onPressed: () => _toggleFreeze(card),
                      child: Text(frozen ? 'Unfreeze' : 'Freeze'),
                    ),
                  ],
                ),
        ),
        if (revealed != null)
          Padding(
            padding: const EdgeInsets.only(left: 40, bottom: 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SelectableText(
                  revealed['pan']?.toString() ?? '',
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    letterSpacing: 1.2,
                  ),
                ),
                Text(
                  'Expires ${revealed['expiry_date'] ?? '-'}  ·  '
                  'Security code ${revealed['cvv'] ?? '-'}',
                ),
              ],
            ),
          ),
      ],
    );
  }
}
