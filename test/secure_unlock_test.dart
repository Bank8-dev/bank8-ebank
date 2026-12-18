// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/secure_unlock.dart';

void main() {
  group('app lock rules (APP-8)', () {
    test('a short background never locks, a long one does', () {
      expect(shouldLockAfter(const Duration(seconds: 30)), isFalse);
      expect(shouldLockAfter(const Duration(seconds: 60)), isTrue);
      expect(shouldLockAfter(const Duration(minutes: 5)), isTrue);
      expect(
        shouldLockAfter(const Duration(seconds: 10),
            lockAfter: const Duration(seconds: 5)),
        isTrue,
      );
    });

    test('a restored session locks on start; a fresh sign-in does not', () {
      expect(shouldLockOnStart(sessionRestored: true), isTrue);
      expect(shouldLockOnStart(sessionRestored: false), isFalse);
    });

    test('the lock state tracks background time and unlock', () {
      final state = AppLockState();
      final t0 = DateTime(2026, 1, 1, 12);
      expect(state.locked, isFalse);

      state.onBackground(t0);
      expect(state.onResume(t0.add(const Duration(seconds: 30))), isFalse);
      expect(state.locked, isFalse);

      state.onBackground(t0);
      expect(state.onResume(t0.add(const Duration(minutes: 5))), isTrue);
      expect(state.locked, isTrue);

      state.unlock();
      expect(state.locked, isFalse);

      state.lock();
      expect(state.locked, isTrue);
      state.signOut();
      expect(state.locked, isFalse);
    });
  });
}
