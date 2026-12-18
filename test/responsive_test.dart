// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/responsive.dart';

void main() {
  group('responsive layout rules (APP-7)', () {
    test('a narrow viewport stacks a label/value row', () {
      expect(shouldStackRow(320, 1.0), isTrue);
      expect(shouldStackRow(419, 1.0), isTrue);
      expect(shouldStackRow(420, 1.0), isFalse);
      expect(shouldStackRow(840, 1.0), isFalse);
    });

    test('large text stacks the row even on a wide viewport', () {
      expect(shouldStackRow(1024, 1.3), isTrue);
      expect(shouldStackRow(1024, 2.0), isTrue);
      expect(shouldStackRow(1024, 1.29), isFalse);
    });
  });
}
