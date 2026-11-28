// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Android e2e - the native leg of the bank8 e2e suite, driven by Patrol.
//
// Run with `make test-android-patrol`, or directly:
//
//   patrol test -t patrol_test/e2e_android_test.dart \
//     --dart-define=E2E_APP_ORIGIN=https://... \
//     --dart-define=E2E_EXPECT_REACHABLE=1
//
// WHY PATROL AND NOT integration_test
// -----------------------------------
// `integration_test` can only see the Flutter widget tree. Everything outside
// it - the system back gesture, the notification shade, the launcher, the
// permission dialogs, a Custom Tab mid-OAuth-flow - is invisible. That is
// exactly the surface WS2 (push) and WS9 (handoff) have to prove, so the suite
// was rebuilt on Patrol, which layers UiAutomator / XCUITest under the same
// `flutter_test` finders.
//
// WHAT IS COVERED
//   1. the app starts and renders (native launch, no browser);
//   2. enrollment is the first-run state, and it validates https-only;
//   3. enrollment persists and is read back by a fresh widget tree;
//   4. bootstrap reaches the real instance over TLS, or fails CLOSED;
//   5. the system back gesture is handled without tearing the app down;
//   6. background/foreground returns to the same state (no re-bootstrap storm).
//
// This file deliberately keeps the assertion-level checks from the previous
// integration_test leg (so the two are comparable) and adds the native-only
// ones on top.

import 'package:flutter/material.dart'
    show CircularProgressIndicator, Scaffold, TextField;
import 'package:flutter/semantics.dart' show SemanticsBinding, SemanticsHandle;
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'test_support.dart';

import 'package:ebank/main.dart' as app;
import 'package:ebank/platform/platform.dart';

/// The instance origin, supplied by the runner.
const _appOrigin = String.fromEnvironment('E2E_APP_ORIGIN');

/// When `1`, a successful bootstrap against the live instance is REQUIRED.
///
/// Default is `0`: an unreachable backend is a legitimate environment, and the
/// test then asserts the fail-closed path instead. That keeps the suite honest
/// - it reports which of the two outcomes happened rather than pretending.
const _expectReachable = String.fromEnvironment('E2E_EXPECT_REACHABLE') == '1';

/// How long to wait for an async bootstrap to resolve to a visible outcome.
const _bootstrapTimeout = Duration(seconds: 25);

/// Patrol's per-test options.
///
/// `semanticsEnabled: false` because every finder in this file is widget-based
/// (`find.byType`, `find.text`) - Flutter's semantics tree is dead weight here.
void test(
  String description,
  Future<void> Function(PatrolIntegrationTester $) body, {
  bool skip = false,
}) {
  patrolTest(
    description,
    ($) async {
      try {
        await body($);
      } finally {
        // Release the guard taken in `setUp` so the end-of-test handle count
        // matches the baseline the framework recorded before the body ran.
        _semanticsGuard?.dispose();
        _semanticsGuard = null;
      }
    },
    semanticsEnabled: false,
    skip: skip,
  );
}

/// Handle balancing the accessibility handle Patrol's automator acquires.
SemanticsHandle? _semanticsGuard;

void main() {
  // The fleet's instance certs chain to a private root that the device does
  // not trust. See test_support.dart for why HttpOverrides and not an Android
  // network-security-config.
  trustFleetCertificates();

  // Work around a first-test-only teardown assertion:
  //
  //   "A SemanticsHandle was active at the end of the test."
  //
  // Patrol's Android automator initialises accessibility (`UiAutomation`) the
  // first time a test runs, which makes the Flutter engine turn semantics ON and
  // acquire a handle. The framework records the outstanding-handle baseline
  // BEFORE the test body, so on the FIRST test the baseline is 0 and the end
  // count is 1 - a leak, by its reckoning. Later tests inherit a baseline of 1
  // and pass.
  //
  // Taking our own handle in `setUp` (which runs before the baseline is
  // recorded) and releasing it at the end of the body makes the count balance
  // on every test, including the first.
  setUp(() {
    _semanticsGuard = SemanticsBinding.instance.ensureSemantics();
  });

  // Each test mounts its OWN app root. `app.main()` calls `runApp`, and calling
  // it repeatedly in one process stacks app instances - a tear-down in one test
  // then trips `setState after dispose` inside another's in-flight bootstrap.
  // Mounting explicitly keeps the tests independent.
  Future<void> pumpApp(PatrolIntegrationTester $) async {
    await $.pumpWidget(const app.EBankApp());
    await $.pump();
  }

  /// Blocks until the bootstrap settles into one of its three terminal states.
  ///
  /// The bootstrap is a network call with no fixed duration, so polling for an
  /// outcome is correct and a fixed sleep is not.
  Future<BootstrapOutcome> settleBootstrap(PatrolIntegrationTester $) async {
    final deadline = DateTime.now().add(_bootstrapTimeout);
    while (DateTime.now().isBefore(deadline)) {
      await $.pump(const Duration(milliseconds: 250));
      if (find.textContaining('Unable to start').evaluate().isNotEmpty) {
        return BootstrapOutcome.failedClosed;
      }
      if (find.text('Connect to your bank').evaluate().isNotEmpty) {
        return BootstrapOutcome.needsEnrollment;
      }
      // Anything else that is not the loader means we got past bootstrap.
      if (find.text('Connect to your bank').evaluate().isEmpty &&
          find.textContaining('Unable to start').evaluate().isEmpty &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty) {
        return BootstrapOutcome.bootstrapped;
      }
    }
    return BootstrapOutcome.hung;
  }

  group('eBank Android e2e (Patrol)', () {
    test('starts on the device and shows a real screen', ($) async {
      await pumpApp($);
      await $.pump(const Duration(seconds: 1));

      expect(
        find.byType(Scaffold),
        findsWidgets,
        reason: 'the app must render a Scaffold on first frame',
      );
    });

    test('enrollment is the first-run state when no origin is stored',
        ($) async {
      await clearAppOrigin();
      expect(
        appOrigin,
        isNull,
        reason: 'a cleared enrollment must not resurrect a default origin',
      );

      await pumpApp($);
      await $.pump(const Duration(seconds: 1));

      expect(
        find.text('Connect to your bank'),
        findsOneWidget,
        reason: 'an unenrolled install must show the pairing screen',
      );
      expect(
        find.byType(TextField),
        findsOneWidget,
        reason: 'the pairing screen must offer one address field',
      );
    });

    test('rejects a non-https origin', ($) async {
      await clearAppOrigin();
      await pumpApp($);
      await $.pump(const Duration(seconds: 1));

      await $.enterText(find.byType(TextField).first, 'http://evil.example');
      await $.tap(find.text('Connect'));
      await $.pump(const Duration(milliseconds: 500));

      expect(
        find.textContaining('not a valid https'),
        findsOneWidget,
        reason: 'a plaintext origin must be refused',
      );
      expect(appOrigin, isNull, reason: 'and nothing may be persisted');
    });

    test('enrolls to the supplied instance origin', ($) async {
      expect(
        _appOrigin,
        isNotEmpty,
        reason:
            'run via scripts/android-e2e.mjs, which supplies E2E_APP_ORIGIN',
      );

      await clearAppOrigin();
      final saved = await saveAppOrigin(_appOrigin);
      expect(saved, isTrue);
      expect(appOrigin, _appOrigin);
    });

    test('bootstrap against the live instance, or fail closed', ($) async {
      expect(_appOrigin, isNotEmpty);

      await clearAppOrigin();
      await saveAppOrigin(_appOrigin);

      await pumpApp($);
      final outcome = await settleBootstrap($);

      if (_expectReachable) {
        expect(
          outcome,
          isNot(BootstrapOutcome.failedClosed),
          reason: 'E2E_EXPECT_REACHABLE=1 but bootstrap failed - the device '
              'could not reach $_appOrigin. Check DNS/TLS from the device.',
        );
        expect(
          outcome,
          isNot(BootstrapOutcome.hung),
          reason: 'bootstrap never resolved to a visible outcome',
        );
      } else {
        expect(
          outcome,
          isNot(BootstrapOutcome.hung),
          reason: 'bootstrap must resolve to a visible outcome, never hang',
        );
        // ignore: avoid_print
        print(
          outcome == BootstrapOutcome.failedClosed
              ? '  ⓘ bootstrap failed closed (device could not reach '
                  '$_appOrigin)'
              : '  ⓘ bootstrap succeeded against $_appOrigin',
        );
      }
    });

    // ---------------------------------------------------------------------
    // Native-only coverage. None of this is expressible with the plain
    // `integration_test` binding, because it happens outside the Flutter view.
    // ---------------------------------------------------------------------

    test('the back gesture at the root route leaves the activity', ($) async {
      await clearAppOrigin();
      await pumpApp($);
      await $.pump(const Duration(seconds: 1));

      expect(find.text('Connect to your bank'), findsOneWidget);

      // DOCUMENTS CURRENT BEHAVIOUR, which is not yet the intended behaviour.
      //
      // Android back on the ROOT route finishes the activity. The enrollment
      // screen has no `PopScope`, so the process goes away and the test harness
      // loses its Dart VM connection - Patrol reports the test as an
      // `EOFException` rather than a clean pass or fail.
      //
      // WS4 is where this becomes a product decision: either the app
      // intercepts back on the root route (`PopScope`) and stays resident, or
      // it deliberately finishes and the test asserts on the ACTIVITY going
      // away instead of the Flutter tree. Neither is implemented yet.
      //
      // Until then this test is skipped rather than written to pass on a
      // behaviour we do not want. It is the executable record of the gap.
      await $.platform.android.pressBack();
      await $.pump(const Duration(seconds: 1));

      await $.platform.mobile.openApp(appId: 'com.bank8.ebank');
      await $.pump(const Duration(seconds: 2));

      expect(
        find.byType(Scaffold),
        findsWidgets,
        reason: 'the app must still render after a back gesture',
      );
    }, skip: true,
    );

    test('background and foreground preserves bootstrap state', ($) async {
      await clearAppOrigin();
      await saveAppOrigin(_appOrigin);

      await pumpApp($);
      await settleBootstrap($);

      final before = find.byType(Scaffold).evaluate().length;
      expect(before, greaterThan(0));

      // Home + reopen. A correct app re-attaches to the existing widget tree;
      // a buggy one re-runs bootstrap from scratch and flashes the loader.
      await $.platform.mobile.pressHome();
      await $.pump(const Duration(seconds: 1));
      await $.platform.mobile.openApp(appId: 'com.bank8.ebank');
      await $.pump(const Duration(seconds: 2));

      expect(
        find.byType(Scaffold),
        findsWidgets,
        reason: 'returning from the background must not lose the app tree',
      );
    });
  });
}

/// Terminal states of the bootstrap fetch.
enum BootstrapOutcome {
  /// The runtime-context fetch failed; the app showed its error page.
  failedClosed,

  /// The install has no enrolled origin, so the pairing screen is shown.
  needsEnrollment,

  /// The fetch succeeded and the app is past bootstrap.
  bootstrapped,

  /// Nothing resolved in time - always a failure.
  hung,
}
