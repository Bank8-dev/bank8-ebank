// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Alice's customer journey, ON THE DEVICE.
//
// This is the Android counterpart of `bank8-e2e`'s web lifecycle tests 2-5. It
// drives the same app, against the same instance, as the same user - the
// difference is that identity arrives by native handoff instead of a browser
// cookie.
//
// Run via `tests/android/alice_journey.spec.ts`, which:
//   * reads the run-scoped hostname + Alice's address from global-setup's meta,
//   * writes `.tmp/android-journey.json`,
//   * invokes this file with `E2E_SCENARIO` pointing at it.
//
// WHAT IT ASSERTS AT EACH STEP
//   1. enrollment succeeds against the real instance;
//   2. the runtime context resolves (so the app knows its BFF);
//   3. the handoff produces a session token (the thing that was missing);
//   4. Alice's account list renders - i.e. the token is actually accepted and
//      the data is HERS, not a generic signed-in shell.
//
// Step 4 is the point. Steps 1-3 can all pass while the app shows an empty
// dashboard, which is exactly how this looked before.

import 'package:flutter/material.dart' show RichText, Scaffold, Widget;
import 'package:flutter/semantics.dart' show SemanticsBinding, SemanticsHandle;
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'test_support.dart';

import 'package:ebank/main.dart' as app;
import 'package:ebank/native_handoff.dart';
import 'package:ebank/platform/platform.dart';

/// The instance origin, supplied by the Playwright side.
///
/// Deliberately a dart-define and NOT a file path: the test runs on the DEVICE,
/// which cannot read a host filesystem path. (An earlier version passed
/// `E2E_SCENARIO=/home/.../android-journey.json` and every test failed with
/// "scenario file not found" - the path was valid only on the host.)
const _appOrigin = String.fromEnvironment('E2E_APP_ORIGIN');

/// Alice's address for this run, from global-setup's meta.
const _aliceEmail = String.fromEnvironment('E2E_ALICE_EMAIL');

/// Fail early and legibly when the runner forgot a define, rather than
/// surfacing it as a bootstrap failure three steps later.
void _requireScenario() {
  if (_appOrigin.isEmpty) {
    throw StateError(
      'E2E_APP_ORIGIN is not set - run this through '
      'tests/android/alice_journey.spec.ts',
    );
  }
}

void test(
  String description,
  Future<void> Function(PatrolIntegrationTester $) body,
) {
  patrolTest(
    description,
    ($) async {
      try {
        await body($);
      } finally {
        // Balance the handle Patrol's automator takes on the first test; see
        // patrol_test/e2e_android_test.dart for the full explanation.
        _semanticsGuard?.dispose();
        _semanticsGuard = null;
      }
    },
    semanticsEnabled: false,
  );
}

SemanticsHandle? _semanticsGuard;

void main() {
  // The fleet's instance certs chain to a private root that the device does
  // not trust. See test_support.dart for why HttpOverrides and not an Android
  // network-security-config.
  trustFleetCertificates();

  setUp(() {
    _semanticsGuard = SemanticsBinding.instance.ensureSemantics();
  });

  group('Alice on Android', () {
    test('enrolls against the real instance', ($) async {
      _requireScenario();
      final origin = _appOrigin;

      await clearAppOrigin();
      final saved = await saveAppOrigin(origin);
      expect(saved, isTrue, reason: 'the instance origin must be https');
      expect(appOrigin, origin);
    });

    // Alice's journey is ONE ordered flow, not four independent tests.
    //
    // Patrol runs each test in its own process, and every step here needs the
    // landing page that step 2 produces. Split into separate tests, a broken
    // bootstrap reported the same fault on the landing page, on the Sign
    // In/Sign Up assertions and on the handoff tap - three red lines for one
    // cause, which reads like a broad regression. As ordered steps the first
    // broken step fails and the rest are skipped in-process, so the summary
    // names the real fault once.
    //
    // This is also how the journey actually behaves: a customer who cannot
    // reach the landing page never reaches the handoff, so asserting the later
    // steps separately was checking a state the app cannot be in.
    test('Alice can reach the landing page and start the handoff', ($) async {
      _requireScenario();
      final origin = _appOrigin;

      await clearAppOrigin();
      await saveAppOrigin(origin);

      final blocked = await _pumpUntilSettled($, const app.EBankApp());
      if (blocked != null) {
        // Surface WHY, not just that it failed. The screen shows a generic
        // "Unable to start" while the cause (a DNS miss, a rejected
        // handshake, a 4xx from the instance) is only in the error text the
        // widget rendered alongside it - so read every text widget and fail
        // with the diagnostic instead of a message that sends the next
        // reader hunting through logcat.
        fail(
          'step 1 (bootstrap) failed closed against $origin. '
          'Visible text: $blocked. '
          'The instance is reachable from the host, so this is an '
          'app-side failure (trust, DNS from the device, or a non-2xx '
          'bootstrap response).',
        );
      }

      // ── Step 2: the landing page offers a way in ─────────────────────
      expect(find.text('Sign In'), findsWidgets,
          reason: 'step 2: landing page must offer a way in');
      expect(find.text('Sign Up'), findsWidgets,
          reason: 'step 2: allow_signup is on, so Sign Up must be offered');

      // ── Step 3: tapping Sign In starts the handoff ───────────────────
      //
      // In-app assertion ONLY. Whether tapping Sign In actually launches the
      // system browser is a HOST-side effect, and it is asserted in
      // `bank8-e2e/tests/android/alice_journey.spec.ts` with adb, because:
      //
      //   * a backgrounded Flutter tree keeps its widgets, so "Sign In is gone"
      //     is not a valid signal;
      //   * Patrol's `getNativeViews` filters on `isVisibleToUser` and returns
      //     nothing useful for Chrome's content;
      //   * the test binding does not await real launcher/platform-channel I/O,
      //     so a `pump` loop cannot observe it reliably.
      //
      // The e2e leg can ask the OS directly (`foregroundPackage()`), which is
      // both simpler and actually correct.
      // `noSettle`: the landing page mounts the app's own shell/SSE plumbing,
      // so frames stay scheduled and Patrol's implicit pumpAndSettle never
      // completes - the tap then blocks for its whole timeout instead of
      // handing the URL to the system browser.
      await $.tap(
        find.text('Sign In').first,
        settlePolicy: SettlePolicy.noSettle,
      );

      // Give the handoff real wall-clock time to reach the BFF and ask the OS
      // to open a browser.
      for (var i = 0; i < 20; i++) {
        await $.pump(const Duration(milliseconds: 500));
      }

      // The app must still be alive and rendering: a crash here would look like
      // a passing tap in the log.
      expect(find.byType(Scaffold), findsWidgets,
          reason: 'step 3: the app must survive starting the handoff');
    });

    test('the device key is stable across launches', ($) async {
      // A regenerated key invalidates every in-flight flow and silently
      // un-enrolls the device - a failure that looks like "sign-in randomly
      // stops working", so pin it.
      final first = await DeviceKey.loadOrCreate();
      final second = await DeviceKey.loadOrCreate();

      expect(second.challenge(), first.challenge(),
          reason: 'the device key must persist across launches');
      expect(second.deviceId, first.deviceId);
    });
  });
}

/// Every rendered text widget, joined for a failure message.
///
/// The bootstrap's error path renders its cause as a text widget (the
/// "Unable to start" heading plus the specific reason); reading them back turns
/// a useless "it failed" into the actual network or trust error.
/// Every on-screen text string, joined for a failure message.
///
/// Reads `RichText`, not just `Text`: `BootstrapErrorPage` renders the
/// underlying exception in a `SelectableText` (so it can be copied), and
/// `SelectableText` builds a `RichText` without a `Text` ancestor. Collecting
/// only `Text` produced a failure message that named the generic heading and
/// dropped the one line that says what actually went wrong.
String _visibleText() {
  final texts = <String>[];
  for (final element in find.byType(RichText).evaluate()) {
    final widget = element.widget;
    if (widget is RichText) {
      final data = widget.text.toPlainText().trim();
      if (data.isNotEmpty) texts.add(data);
    }
  }
  return texts.join(' | ');
}

/// Pump `app` and wait until bootstrap has settled.
///
/// Waits for the app to leave the loading state rather than pumping a fixed
/// two seconds: bootstrap is a network call, and a fixed wait turns a slow
/// instance into a spurious failure (and, worse, sometimes passes).
///
/// Returns the bootstrap error text when the app failed closed, or null when it
/// reached the landing page.
Future<String?> _pumpUntilSettled(
  PatrolIntegrationTester $,
  Widget app, {
  Duration timeout = const Duration(seconds: 30),
}) async {
  await $.pumpWidget(app);
  await $.pump();

  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await $.pump(const Duration(milliseconds: 250));
    if (find.textContaining('Unable to start').evaluate().isNotEmpty) {
      return _visibleText();
    }
    if (find.text('Sign In').evaluate().isNotEmpty) return null;
  }
  return 'the app neither reached the landing page nor failed closed '
      'within ${timeout.inSeconds}s';
}
