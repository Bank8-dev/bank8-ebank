// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/spending_summary.dart';

void main() {
  group('spending by category (APP-9)', () {
    test('a description is classified by its words, not dropped', () {
      expect(categoryFor('Coffee shop'), 'Food & dining');
      expect(categoryFor('Hydro bill'), 'Home & bills');
      expect(categoryFor('Transit fare'), 'Transport');
      expect(categoryFor('Amazon order'), 'Shopping');
      expect(categoryFor('Pharmacy'), 'Health');
      expect(categoryFor('Netflix subscription'), 'Entertainment');
      expect(categoryFor('Salary'), 'Income');
      expect(categoryFor('something unknown'), 'Other');
      expect(categoryFor(null), 'Other');
    });

    test('debits are totalled per category, largest first, credits skipped',
        () {
      final transactions = <Map<String, dynamic>>[
        {'direction': 'debit', 'amount': '12.50', 'description': 'Coffee shop'},
        {
          'direction': 'debit',
          'amount': '40.00',
          'description': 'Transit fare'
        },
        {'direction': 'debit', 'amount': '7.50', 'description': 'Cafe lunch'},
        {'direction': 'credit', 'amount': '1000.00', 'description': 'Salary'},
      ];
      final summary = summarizeSpending(transactions);
      expect(summary.length, 2);
      expect(summary.first.category, 'Transport');
      expect(summary.first.amount, 40.00);
      expect(summary[1].category, 'Food & dining');
      expect(summary[1].amount, 20.00);
    });

    test('a negative amount counts as a debit even without a direction', () {
      final summary = summarizeSpending(<Map<String, dynamic>>[
        {'amount': -15.0, 'description': 'Grocer'},
      ]);
      expect(summary.single.category, 'Food & dining');
      expect(summary.single.amount, -15.0);
    });
  });

  group('savings goals (APP-9)', () {
    test('a goal round-trips through JSON and a bad row is refused', () {
      const goal = SavingsGoal(name: 'Trip', target: 500);
      final back = SavingsGoal.fromJson(goal.toJson());
      expect(back, isNotNull);
      expect(back!.name, 'Trip');
      expect(back.target, 500);
      expect(SavingsGoal.fromJson({'name': '', 'target': 10}), isNull);
      expect(SavingsGoal.fromJson({'name': 'x', 'target': 0}), isNull);
    });

    test('progress caps at the target and never goes negative', () {
      const goal = SavingsGoal(name: 'Trip', target: 500);
      final half = progressFor(goal, 250);
      expect(half.fraction, closeTo(0.5, 0.001));
      expect(half.remaining, 250);
      final over = progressFor(goal, 900);
      expect(over.saved, 500);
      expect(over.remaining, 0);
      expect(over.fraction, 1.0);
      final negative = progressFor(goal, -10);
      expect(negative.saved, 0);
      expect(negative.fraction, 0.0);
    });
  });
}
