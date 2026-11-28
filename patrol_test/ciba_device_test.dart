// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-License-Identifier: Apache-2.0

// ciba_device_test.dart - Alice approves a CIBA request ON HER DEVICE.
//
// THIS IS THE REAL DECOUPLED FLOW
// ------------------------------
// The web lifecycle test drives CIBA with ONE browser playing both roles: Bob
// opens the assisted link in the same tab Alice "approves" in. That tests the
// protocol but not the decoupling - which is CIBA's entire reason to exist.
//
// Here the two halves are genuinely separate:
//   1. `POST /delegate/start` (staff side, host) opens a CIBA request with
//      `delivery=decoupled_device`; the OP queues a Post notification for Alice.
//   2. Alice's app reads that notification from her inbox and approves it with
//      her own session - a different device, a different credential.
//
// Run by `tests/android/ciba.spec.ts`, which seeds the request and passes its
// `auth_req_id` in as a dart-define.
//
// WHY THE REQUEST IS SEEDED FROM THE HOST
// ---------------------------------------
// Bob's staff session and eTeller UI are browser concerns. Reproducing staff
// sign-in inside this file would make it a browser test running on a phone. The
// staff half is already covered by the web leg; this file's subject is the
// customer's DEVICE decision.

import 'dart:convert';

import 'package:flutter/material.dart'
    show Icons, ListTile, RichText, Scaffold, ScaffoldState;
import 'package:flutter/semantics.dart' show SemanticsBinding, SemanticsHandle;
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'package:ebank/main.dart' as app;
import 'package:ebank/platform/platform.dart';

import 'test_support.dart';

/// Instance origin, e.g. https://ebank.prod.<org>.<domain>.
const _appOrigin = String.fromEnvironment('E2E_APP_ORIGIN');

/// The `auth_req_id` the host seeded.
const _authReqId = String.fromEnvironment('E2E_AUTH_REQ_ID');

/// The binding message the host used, so the test can assert the customer sees
/// exactly what was requested.
const _bindingMessage = String.fromEnvironment('E2E_BINDING_MESSAGE');

/// A pre-established BFF session id for Alice, minted by the host.
///
/// Sign-in on native is the system-browser handoff, which needs a human and a
/// live Chrome tab per run. For an automated run the host instead signs Alice
/// in over the app's own BFF (exactly what the hosted UI's callback produces)
/// and hands the resulting session id here. This is the "the host
/// pre-establishes the session by injecting a token" that this file's step 1
/// always described - it was never implemented, so the leg could not pass.
///
/// A BFF session id is transport-agnostic (`sentin8-bff/src/session.rs`:
/// "Two transports carry the same opaque Valkey session id"), so the same id
/// the browser would carry in a cookie works as `Authorization: Bearer`.
const _sessionToken = String.fromEnvironment('E2E_SESSION_TOKEN');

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
        _semanticsGuard?.dispose();
        _semanticsGuard = null;
      }
    },
    semanticsEnabled: false,
  );
}

SemanticsHandle? _semanticsGuard;

void main() {
  trustFleetCertificates();

  setUp(() {
    _semanticsGuard = SemanticsBinding.instance.ensureSemantics();
  });

  group('CIBA on Alice\'s device', () {
    // Alice's CIBA approval is ONE ordered flow, not three independent tests.
    //
    // All three need the same signed-in shell and the same open CIBA message,
    // and each one used to establish them itself. Patrol runs every test in its
    // own process (`clearPackageData`), so when sign-in or delivery broke all
    // three reported the same fault on three "different" assertions - a single
    // cause that reads like a broad regression. As ordered steps the first
    // broken step fails and the rest are skipped in-process, so the summary
    // names the real fault once.
    //
    // It is also the honest shape: a customer who never gets the request in
    // their inbox cannot inspect its binding message or approve it.
    test('Alice receives the CIBA request, sees the binding message, and '
        'approves it', ($) async {
      _requireSeed();

      await clearAppOrigin();
      await saveAppOrigin(_appOrigin);

      // ── Step 0: install the host-minted session ──────────────────────
      //
      // This must happen BEFORE `pumpWidget`: `EBankContext.create` reads the
      // persisted session id and hands it to `AuthProvider`, so a token
      // written after the widget tree boots is never consulted. That ordering
      // is also why the app now persists the session at all - without
      // persistence there was no seam for the host to use, and the app started
      // every launch signed out.
      //
      // Patrol clears package data per test, so the session from a previous
      // leg (or a previous run) cannot leak in; it is always this run's token.
      await clearSession();
      if (_sessionToken.isNotEmpty) {
        final saved = await saveSession(_sessionToken);
        expect(saved, isTrue,
            reason: 'step 0: the host session must reach app storage');
      }
      await $.pumpWidget(const app.EBankApp());

      // ── Step 1: reach a signed-in shell ──────────────────────────────
      //
      // The session is already installed above; this waits for the app to
      // resolve it against `/auth/session` and mount the signed-in shell.
      final signedIn = await _ensureSession($);
      expect(
        signedIn,
        isTrue,
        reason: 'step 1: a customer session is required to read the inbox. '
            'On screen: ${_visibleText()}',
      );

      // ── Step 2: the request is visible in Alice's inbox ──────────────
      //
      // The OP queues the notification when `bc-authorize` runs, so it should
      // already be there; poll because delivery through Post is asynchronous.
      final found = await _openCibaMessage($, timeout: const Duration(seconds: 40));
      expect(
        found,
        isTrue,
        reason: 'step 2: the CIBA request must appear in the inbox. If the '
            'notification never lands, the OP did not queue it (check delivery '
            'mode) or the inbox query is filtered away from this user. '
            'On screen: ${_visibleText()}',
      );

      // ── Step 3: the binding message is shown verbatim ────────────────
      //
      // OIDC CIBA requires a binding message so the customer can recognise the
      // operation. Showing anything other than the exact string defeats it.
      expect(
        find.textContaining(_bindingMessage, findRichText: true),
        findsWidgets,
        reason: 'step 3: the customer must see what is being approved, verbatim',
      );
      // And the actionable controls must be present - a CIBA message that is
      // read-only is the bug this whole workstream fixes.
      expect(find.text('Approve'), findsWidgets, reason: 'step 3: Approve');
      expect(find.text('Deny'), findsWidgets, reason: 'step 3: Deny');

      // ── Step 4: Alice starts the approval ────────────────────────────
      //
      // Approve does NOT call the API in-process. The app cannot: the approve
      // endpoint is on Sentin8:Auth and needs an AUTH session, while app BFFs
      // reject `/proxy/auth/*` outright. So the button hands off to the
      // Auth-hosted assisted page (`verification_uri`), and the HOST drives
      // that page and asserts the delegation flips to approved - see
      // `tests/android/ciba.spec.ts`.
      //
      // ASSERT THE HAND-OFF, NOT THE PANEL COPY.
      //
      // The tap launches an external browser, which takes the FOREGROUND. Once
      // this app is backgrounded its frames stop, so a `pump` loop here never
      // sees the panel's "Finish approving…" line and the test hangs until the
      // runner kills it. (Observed exactly that: three taps green, then a
      // stall with Chrome resumed.)
      //
      // The only honest device-side assertion is therefore that the app
      // survived the tap. The browser actually opening is a HOST fact
      // (`foregroundPackage()`), asserted in the spec - Patrol cannot see the
      // launcher.
      //
      // `noSettle` is REQUIRED, not defensive: this tap starts an external
      // navigation, so the app is backgrounded mid-gesture and its frame
      // scheduler stops. Patrol's implicit `pumpAndSettle` then waits forever
      // and the runner kills the whole test (observed: three taps green, then
      // a stall with Chrome resumed). `alice_journey_test.dart` needs the same
      // flag for the same reason.
      await $.tap(
        find.text('Approve').first,
        settlePolicy: SettlePolicy.noSettle,
      );
      // NOTHING after this tap.
      //
      // A backgrounded Flutter app produces no frames, so ANY further
      // `pump`/finder evaluation can block until the instrumentation timeout -
      // indistinguishable from a hang, and it kills the whole leg. The body
      // therefore ends on the tap; the host asserts the consequences (browser
      // foregrounded, delegation approved) from outside the app.
    });
  });
}

void _requireSeed() {
  if (_appOrigin.isEmpty) {
    throw StateError('E2E_APP_ORIGIN is not set - run via tests/android/ciba.spec.ts');
  }
  if (_authReqId.isEmpty) {
    throw StateError(
      'E2E_AUTH_REQ_ID is not set - the host must seed a CIBA request first',
    );
  }
  if (_sessionToken.isEmpty) {
    throw StateError(
      'E2E_SESSION_TOKEN is not set - the host must establish Alice\'s BFF '
      'session first (there is no in-app sign-in path an automated run can '
      'drive: the native handoff needs a human in the system browser)',
    );
  }
}

/// Bring the app to a signed-in state and return whether that worked.
///
/// Sign-in is the native handoff, which needs a human in a browser. For an
/// automated run the host pre-establishes the session by injecting a token, so
/// this only has to wait for the shell to appear.
Future<bool> _ensureSession(PatrolIntegrationTester $) async {
  final deadline = DateTime.now().add(const Duration(seconds: 45));
  while (DateTime.now().isBefore(deadline)) {
    await $.pump(const Duration(milliseconds: 300));
    // Signed in means the CUSTOMER DASHBOARD is up.
    //
    // Two earlier versions of this check were wrong in the same direction -
    // they returned true on a screen nobody was signed in to:
    //   1. `Sign In` absent + any Scaffold - both true while the landing page
    //      is mid-mount;
    //   2. looking for `Messages`/`Accounts`/`Home` text - the shell's
    //      navigation is ICONS, so those strings do not exist even when
    //      signed in.
    // The dashboard's own copy is the reliable signal: it is rendered only
    // past sign-in and its strings are stable. Verified on the emulator -
    // a signed-in device shows "Dashboard | Total Balance | ...".
    final signedOut = find.text('Sign In').evaluate().isNotEmpty;
    final failedClosed =
        find.textContaining('Unable to start').evaluate().isNotEmpty;
    final dashboardUp =
        find.textContaining('Total Balance', findRichText: true)
                .evaluate()
                .isNotEmpty ||
            find.text('Dashboard').evaluate().isNotEmpty;
    if (!signedOut && !failedClosed && dashboardUp) {
      return true;
    }
    if (failedClosed) {
      return false;
    }
  }
  return false;
}

/// Every on-screen text string, joined for a failure message.
///
/// Reads `RichText`, not just `Text`: the bootstrap error page renders its
/// cause in a `SelectableText`, which builds a `RichText` with no `Text`
/// ancestor. Without this a failure names only "it failed" and drops the one
/// line saying WHY - which is how a missing session looked like a delivery
/// bug for several runs.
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

/// Navigate to Messages and open the CIBA request.
Future<bool> _openCibaMessage(
  PatrolIntegrationTester $, {
  required Duration timeout,
}) async {
  // Open the Messages page.
  //
  // On a PHONE the shell is COMPACT (`MediaQuery.width < 700`): the 240px
  // sidebar is replaced by a Drawer that is CLOSED by default, so none of the
  // navigation widgets are mounted at all - `find.text('Messages')` and
  // `find.byIcon(...)` return nothing and every earlier attempt to tap them
  // silently did nothing, which is why the inbox never opened and the failure
  // looked like non-delivery.
  //
  // The drawer is opened with `ScaffoldState.openDrawer()` (the AppBar
  // hamburger calls exactly this). Do it before looking for the destination.
  final scaffold = $.tester.firstState<ScaffoldState>(find.byType(Scaffold));
  scaffold?.openDrawer();
  await $.pump(const Duration(seconds: 1));

  // The drawer body is the sidebar, whose nav list scrolls; `Messages` is the
  // LAST destination, so on a short phone screen it can sit below the fold.
  //
  // Tap the TEXT and stop: the previous fall-through ("if no Messages text,
  // tap Icons.mail_outline") fired even after the text tap succeeded, because
  // the destination had already been left - and then failed on some unrelated
  // widget carrying that icon.
  final messagesNav = find.text('Messages');
  if (messagesNav.evaluate().isNotEmpty) {
    await $.tap(messagesNav.first);
  } else {
    final messagesIcon = find.byIcon(Icons.mail_outline);
    if (messagesIcon.evaluate().isNotEmpty) {
      await $.tap(messagesIcon.first);
    } else {
      throw StateError(
        'the drawer has no Messages destination. On screen: ${_visibleText()}',
      );
    }
  }
  // Navigating from a Drawer leaves it OPEN until the Navigator settles, and an
  // open drawer OVERLAYS the page: taps on the list underneath are swallowed
  // by the modal barrier, which is why the detail view never opened and the
  // failure looked like a missing notification. Close it explicitly.
  scaffold?.closeDrawer();
  await $.pump(const Duration(seconds: 2));

  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await $.pump(const Duration(milliseconds: 400));

    // The row is an ordinary `ListTile` whose `title` is a plain `Text`
    // (messages_page.dart `_MessageTile`), so `find.widgetWithText` locates the
    // real tappable widget. `findRichText: true` matched the inner RichText of
    // that Text, whose tap target is not guaranteed hit-testable.
    final row = find.widgetWithText(ListTile, 'Approve sign-in request');
    final subject = find.textContaining('Approve sign-in request', findRichText: true);
    final candidate = row.evaluate().isNotEmpty ? row : subject;
    if (candidate.evaluate().isNotEmpty) {
      try {
        await $.tap(candidate.first);
      } catch (_) {
        // Not hit-testable yet - retry on the next poll.
      }
      // The detail view fetches the message body, so give it a real window
      // before concluding the tap did nothing.
      final panelDeadline = DateTime.now().add(const Duration(seconds: 6));
      while (DateTime.now().isBefore(panelDeadline)) {
        await $.pump(const Duration(milliseconds: 300));
        if (find.text('Approve').evaluate().isNotEmpty) return true;
      }
    }

    // Refresh: the notification may have landed after the first fetch.
    final refresh = find.byIcon(Icons.refresh);
    if (refresh.evaluate().isNotEmpty) {
      // Best-effort: `tap` waits for hit-testability and THROWS after 10s when
      // the icon is inside a drawer/offstage subtree. That timeout aborted
      // the whole poll even though the notification may have landed moments
      // later, so a transient non-tappable refresh must not end the wait.
      try {
        await $.tap(refresh.first);
      } catch (_) {
        // Retry on the next iteration.
      }
      await $.pump(const Duration(seconds: 2));
    }
  }
  return false;
}

// Kept so an accidental import of dart:convert (used by callers' JSON) does not
// produce an unused-import warning if this file is trimmed later.
// ignore: unused_element
const _unused = JsonEncoder.withIndent(' ');
