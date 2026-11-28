// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Alice's SIGNED-IN banking journey, ON THE DEVICE.
//
// The difference from alice_journey_test.dart: that file proves the app can
// enroll and reach the landing page. This one proves the customer experience
// PAST sign-in, with real data:
//
//   1. the native handoff completes (the browser leg is driven by the host -
//      Patrol cannot drive the system browser meaningfully);
//   2. the HOME page renders - the dashboard with a total balance;
//   3. the ACCOUNTS page renders her real accounts by name;
//   4. an account opens and its TRANSACTIONS render.
//
// The host leg is `bank8-e2e/tests/android/alice_journey.spec.ts`. The
// rendezvous is a pair of small JSON files under the app-scoped media dir,
// which the host reaches over `adb`:
//
//   handoff-url.json     written HERE (step 1): the authorize_url to open
//   handoff-code.json    written by the HOST: the captured deep-link code
//
// WHY A FILE RENDEZVOUS AND NOT dart-defines. The handoff flow is minted per
// run and bound to THIS install's device key (the challenge is part of the
// flow record), so the host cannot pre-mint the URL; and the handoff code only
// exists after the hosted sign-in completes, so it cannot be an input either.
// The two legs must overlap in time, and files are the one channel both sides
// see. `path_provider`'s Dart API does not expose the media dir, but its
// absolute path is stable per package, app-scoped, permission-free, and
// `adb`-visible.

import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'package:flutter/material.dart'
    show
        ElevatedButton,
        GestureDetector,
        ListTile,
        RichText,
        Scaffold,
        ScaffoldState,
        VoidCallback;
import 'package:flutter/rendering.dart' show RenderBox;
import 'package:flutter/semantics.dart' show SemanticsBinding, SemanticsHandle;
import 'package:flutter_test/flutter_test.dart';
import 'package:patrol/patrol.dart';

import 'test_support.dart';

import 'package:ebank/app_context.dart' show EBankContextProvider;
import 'package:ebank/main.dart' as app;
import 'package:ebank/pages/landing_page.dart' as landing;
import 'package:ebank/native_handoff.dart';
import 'package:ebank/platform/platform.dart';
import 'package:ebank/url_router.dart' show navigateTo;

const _appOrigin = String.fromEnvironment('E2E_APP_ORIGIN');

/// This run's id (host global-setup mints it). The rendezvous file names carry
/// it so a file from an earlier run can never be mistaken for this one - the
/// device storage persists across app reinstalls, and a stale authorize_url
/// pointed the host at a previous run's auth.
const _runId = String.fromEnvironment('E2E_RUN_ID');

/// The rendezvous directory, visible to BOTH the app process and the host.
///
/// The app's external files dir (`getExternalStorageDirectory()` resolves to
/// this) is the one location both sides see: the app owns it outright, so raw
/// `File` I/O works without permissions, and `adb push/pull` reaches it on the
/// emulator.
///
/// (An earlier revision used `/sdcard/Android/media/{pkg}/additional_test_output`
/// - Patrol's artefact dir. That was the bug: under scoped storage the app
/// process CANNOT see that path, so the poll for the host's file timed out
/// while `adb` happily listed it. The path exists for the shell, not the app.)
const _mediaOutDir =
    '/storage/emulated/0/Android/data/com.bank8.ebank/files/e2e-rendezvous';

Future<Map<String, dynamic>?> _readJson(String path) async {
  final f = File(path);
  if (!await f.exists()) return null;
  try {
    return jsonDecode(await f.readAsString()) as Map<String, dynamic>;
  } catch (_) {
    return null; // A torn write from the host; the retry loop re-reads.
  }
}

Future<void> _writeJson(String name, Map<String, dynamic> payload) async {
  await Directory(_mediaOutDir).create(recursive: true);
  await File('$_mediaOutDir/$name').writeAsString(jsonEncode(payload));
}

Future<void> _deleteQuietly(String path) async {
  try {
    await File(path).delete();
  } on FileSystemException {
    // Already gone. The only failure that matters is a STALE file, and this
    // run's step 1 deletes both sides before opening a new flow.
  }
}

void _requireScenario() {
  if (_appOrigin.isEmpty) {
    throw StateError(
      'E2E_APP_ORIGIN is not set - run this through '
      'tests/android/alice_banking.spec.ts',
    );
  }
}

/// A semantics handle taken before Patrol's automator configures itself and
/// released at the end of each test body. Patrol takes its own handle inside
/// the first test callback - after the framework has recorded its baseline -
/// so without this the first test reports a handle leak and fails. See
/// e2e_android_test.dart for the full explanation.
SemanticsHandle? _semanticsGuard;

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

void main() {
  // The fleet's instance certs chain to a private root the device does not
  // trust. See test_support.dart for why HttpOverrides and not an Android
  // network-security-config.
  trustFleetCertificates();

  setUp(() {
    _semanticsGuard = SemanticsBinding.instance.ensureSemantics();
  });

  test('Alice completes the handoff and reaches the banking UI', ($) async {
    _requireScenario();
    final origin = _appOrigin;

    // ── Step 0: fresh enrollment ───────────────────────────────────────
    await clearAppOrigin();
    final saved = await saveAppOrigin(origin);
    expect(saved, isTrue, reason: 'the instance origin must be https');
    expect(appOrigin, origin);

    // ── Step 1: the app starts its OWN handoff ─────────────────────────
    //
    // Tap Sign In rather than calling HandoffClient ourselves. The app's own
    // handler is the only thing that registers the pending-handoff completer,
    // so a code that arrives later (as a warm-start route) has something to
    // complete. Driving the client directly produced a perfectly valid code
    // and a handoff that ignored it.
    await $.pumpWidget(const app.EBankApp());
    await $.pump();

    var atLanding = false;
    final bootDeadline = DateTime.now().add(const Duration(seconds: 45));
    while (DateTime.now().isBefore(bootDeadline)) {
      await $.pump(const Duration(milliseconds: 250));
      if (find.textContaining('Unable to start').evaluate().isNotEmpty) {
        fail('bootstrap failed closed. Visible: ${_visibleText()}');
      }
      if (find.text('Sign In').evaluate().isNotEmpty) {
        atLanding = true;
        break;
      }
    }
    expect(atLanding, isTrue,
        reason:
            'the app must reach the landing page. Visible: ${_visibleText()}');

    // `noSettle`: the landing page's shell keeps frames scheduled, so Patrol's
    // implicit settle never completes and the tap blocks instead of opening
    // the system browser.
    await $.tap(
      find.text('Sign In').first,
      settlePolicy: SettlePolicy.noSettle,
    );

    // ── Step 2: the host completes the browser leg in the DEVICE's Chrome,
    //            then fires the handoff deep link back at this app ────────
    //
    // Nothing to do here: the app opened the system browser itself, the host
    // signs in there, and the resulting `com.bank8.ebank:/oauth2redirect` is
    // delivered to this process, which redeems it itself.
    var signedIn = false;
    final deadline = DateTime.now().add(const Duration(seconds: 180));
    var ticks = 0;
    while (DateTime.now().isBefore(deadline)) {
      await $.pump(const Duration(milliseconds: 250));
      ticks++;
      if (ticks % 40 == 0) {
        // ignore: avoid_print
        print('[alice-banking] waiting for sign-in (${ticks ~/ 4}s). '
            'Visible: ${_visibleText()}');
      }
      if (find.textContaining('Unable to start').evaluate().isNotEmpty) {
        fail('bootstrap failed closed. Visible: ${_visibleText()}');
      }
      // The signed-in HOME is the observable here, not the navigation.
      //
      // An earlier version waited for the nav's 'Accounts' label, which worked
      // only while the sidebar was always mounted; below the shell's phone
      // breakpoint the nav lives in a closed Drawer, so that label is absent
      // from a perfectly signed-in app and the wait timed out. 'Dashboard' is
      // the home page's own heading and is always present.
      if (find.text('Dashboard').evaluate().isNotEmpty) {
        signedIn = true;
        break;
      }
    }
    if (!signedIn) {
      fail(
        'the app never became signed in within 120s. The device browser leg '
        'runs concurrently and must complete the hosted sign-in; the 60s flow '
        'TTL may have expired, or the deep link did not return to the app. '
        'Visible: ${_visibleText()}',
      );
    }

    // ── Step 3: the HOME page renders Alice's banking summary ──────────
    //
    // NOT pumpAndSettle: a signed-in shell runs periodic work (the SSE
    // stream, the push client), so frames are always scheduled and a settle
    // never completes - it times out and fails a healthy app. Wait for the
    // DATA instead: the nav's "Dashboard" label appears before any account
    // has loaded, so the observable is her real account name (or the total
    // balance) - the thing this step exists to prove.
    var settled = false;
    final uiDeadline = DateTime.now().add(const Duration(seconds: 30));
    while (DateTime.now().isBefore(uiDeadline)) {
      await $.pump(const Duration(milliseconds: 250));
      if (find.textContaining('Unable to start').evaluate().isNotEmpty) {
        fail('bootstrap failed closed. Visible: ${_visibleText()}');
      }
      // The signed-in HOME, not an account name: this run's Alice starts with
      // NO accounts (the Android leg leads and opens them itself in Step 4b), so
      // waiting for "iBank Checking" here can never succeed. "Total Balance" is
      // the dashboard's own marker and is present as soon as she is signed in.
      if (find.textContaining('Total Balance', findRichText: true)
              .evaluate()
              .isNotEmpty &&
          find.text('Sign In').evaluate().isEmpty) {
        settled = true;
        break;
      }
    }
    expect(
      settled,
      isTrue,
      reason: 'the signed-in home page must show Alice\'s accounts. '
          'Visible: ${_visibleText()}',
    );
    expect(
      find.textContaining('Total Balance', findRichText: true),
      findsWidgets,
      reason: 'the home page must show the total balance. '
          'Visible: ${_visibleText()}',
    );

    // ── Step 4b: Alice opens her 3 accounts THROUGH THE APP ───────────
    //
    // The ANDROID leg leads this journey (no host browser signs Alice up any
    // more), so her account rows are created here, in the app, exactly the way
    // a customer does it: Products -> product card -> Open Account. That
    // exercises the signed-in shell, the ledger proxy and the ledger write in
    // one go - and it is what makes the later Accounts assertions real data
    // this run created, rather than state a browser leg left behind.
    const productNames = [
      'iBank Checking',
      'iBank Savings',
      'iBank Credit Card',
    ];
    for (final name in productNames) {
      // Drawer -> Products.
      final scaffoldForProducts =
          $.tester.firstState<ScaffoldState>(find.byType(Scaffold));
      scaffoldForProducts.openDrawer();
      await $.pump(const Duration(milliseconds: 500));
      final productsTile = find.widgetWithText(ListTile, 'Products');
      expect(productsTile, findsOneWidget,
          reason: 'the shell offers Products. Visible: ${_visibleText()}');
      final productsItem = $.tester.widget<ListTile>(productsTile);
      expect(productsItem.onTap, isNotNull);
      productsItem.onTap!();
      await $.pump(const Duration(milliseconds: 500));
      scaffoldForProducts.closeDrawer();
      await $.pump(const Duration(milliseconds: 400));

      // Wait for the product row, then invoke its onTap (the row is tappable;
      // Patrol's visibility gate has been unreliable on this scroll view).
      await _pumpUntil(
        $,
        find.textContaining(name, findRichText: true),
        reason: 'the products page must list $name. Visible: ${_visibleText()}',
      );
      // The product row navigates to its detail page.
      final gesture = $.tester.widget<GestureDetector>(find.ancestor(
        of: find.textContaining(name, findRichText: true).first,
        matching: find.byType(GestureDetector),
      ));
      expect(gesture.onTap, isNotNull, reason: '$name row must be tappable');
      gesture.onTap!();
      await $.pump(const Duration(milliseconds: 600));

      // The detail page defaults the nickname to the product name; invoke the
      // Open Account button and wait for its confirmation snackbar.
      // The detail page's submit is an ElevatedButton (product_detail_page.dart).
      final openButton = find.widgetWithText(ElevatedButton, 'Open Account');
      expect(openButton, findsOneWidget,
          reason: 'the $name detail page offers Open Account. '
              'Visible: ${_visibleText()}');
      final btn = $.tester.widget<ElevatedButton>(openButton);
      expect(btn.onPressed, isNotNull);
      btn.onPressed!();
      await _pumpUntil(
        $,
        find.textContaining('Account opened', findRichText: true),
        reason: 'opening $name must confirm. Visible: ${_visibleText()}',
      );
      // The page pops itself on success; let the shell settle.
      await $.pump(const Duration(milliseconds: 800));
    }

    // ── Step 6: the ACCOUNTS page lists her real accounts ───────────────
    //
    // These are the products the web leg opened for this run's Alice - the
    // same user, the same ledger - so finding them by name proves the token
    // is HERS and the data path is real.
    //
    // Tap the ListTile, not the label Text: the tile owns the onTap, and a
    // text-target tap can land on the tile's inert label (observed as a 10s
    // "successful" tap that never navigated, leaving the Accounts page
    // unmounted and its fetch never issued).
    // Navigate through the app's OWN router rather than hit-testing the nav
    // tile. On a phone-width device the sidebar lives inside a
    // SingleChildScrollView and the tile can sit outside the viewport, so a
    // coordinate tap lands on nothing while still reporting success - which
    // is exactly what happened (a "successful" tap, no page, no fetch).
    // `navigateTo` is what the nav tile itself calls.
    // Tap the tile by its measured CENTRE.
    //
    // `$.tap(finder)` resolves through Patrol's visibility logic and, on this
    // shell, reported success without the onTap ever firing (no page, no
    // fetch). The tile is provably on screen (240x56 at y=188), so a direct
    // coordinate tap removes the finder's hit-testing from the equation.
    // Open the navigation drawer first.
    //
    // Below the shell's 700px breakpoint (this device is 411px wide) the nav
    // lives in a Drawer rather than a permanent sidebar - a 240px sidebar on a
    // phone left the page barely 170px and every page overflowed horizontally.
    final scaffold = $.tester.firstState<ScaffoldState>(find.byType(Scaffold));
    scaffold.openDrawer();
    await $.pump(const Duration(milliseconds: 600));

    final accountsTile = find.widgetWithText(ListTile, 'Accounts');
    expect(accountsTile, findsOneWidget, reason: 'the shell offers Accounts');
    // Invoke the tile's own onTap instead of hit-testing a coordinate.
    //
    // `navigateTo` is a documented NO-OP on native (`url_router_io.dart`): the
    // shell's `_currentRoute` state IS the router. So the tile callback is the
    // only way to navigate, and a coordinate tap is an unreliable way to reach
    // it - a tap measured at the Accounts tile's centre landed on a different
    // row and rendered the PRODUCTS page while reporting success. Calling the
    // handler the tile would call removes the gesture from the equation and
    // still exercises the app's real navigation path.
    final tile = $.tester.widget<ListTile>(accountsTile);
    expect(tile.onTap, isNotNull, reason: 'the Accounts tile must be tappable');
    tile.onTap!();
    await $.pump(const Duration(milliseconds: 600));
    // The tile navigates AND closes the drawer via the shell's own handler.
    scaffold.closeDrawer();
    await $.pump(const Duration(milliseconds: 400));
    // Prove we left the dashboard: the dashboard owns "Total Balance", the
    // accounts page owns the account rows.
    await _pumpUntil(
      $,
      find.textContaining('iBank', findRichText: true),
      reason: 'the accounts page must load',
    );

    const accountNames = [
      'iBank Checking',
      'iBank Savings',
      'iBank Credit Card'
    ];
    for (final name in accountNames) {
      expect(
        find.textContaining(name, findRichText: true),
        findsWidgets,
        reason:
            'the accounts page must list "$name". Visible: ${_visibleText()}',
      );
    }

    // ── Step 7: an account opens and shows its TRANSACTIONS ────────────
    // The account tile opens the detail via its own onTap; tapping the
    // text is fine here because the tile is inside the page's scroll view
    // and on screen. Keep the settle disabled (see _tap).
    // Same reasoning as the nav tile: `navigateTo` is a no-op on native, so the
    // account row's own GestureDetector is the real navigation path. A
    // coordinate/text tap is unreliable here - the row sits inside the page's
    // scroll view and Patrol's visibility gate rejects it.
    //
    // The row nests several GestureDetectors (ListTile adds its own), and only
    // the row's handler navigates, so take the first ancestor that HAS an
    // onTap rather than assuming the innermost one does.
    final accountRows = find.ancestor(
      of: find.textContaining('iBank Checking', findRichText: true).first,
      matching: find.byType(GestureDetector),
    );
    expect(accountRows, findsWidgets,
        reason: 'the account row must be tappable');
    VoidCallback? openAccount;
    for (final element in accountRows.evaluate()) {
      final gesture = element.widget as GestureDetector;
      if (gesture.onTap != null) {
        openAccount = gesture.onTap;
        break;
      }
    }
    expect(openAccount, isNotNull,
        reason: 'the account row must expose an onTap that opens the account');
    openAccount!();
    await $.pump(const Duration(milliseconds: 500));
    await _pumpUntil(
      $,
      find.textContaining('Transaction', findRichText: true),
      reason: 'the account detail page must load its transactions',
    );
    expect(
      find.textContaining('Transaction', findRichText: true).evaluate(),
      isNotEmpty,
      reason: 'the account detail page must render a transactions section. '
          'Visible: ${_visibleText()}',
    );

    // Leave the rendezvous clean so a later run cannot mistake a stale code
    // for a fresh one.
    await _deleteQuietly('$_mediaOutDir/handoff-code-$_runId.json');
    await _deleteQuietly('$_mediaOutDir/handoff-url-$_runId.json');
  });
}

/// Every on-screen text, joined for a failure message.
///
/// Reads `RichText`, not just `Text`: several app strings render inside
/// `SelectableText` or `RichText` and have no `Text` ancestor. Collecting only
/// `Text` produced failure messages that named the generic heading and
/// dropped the line that says what actually went wrong.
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

/// Pump until [finder] finds something, or fail with [reason].
///
/// The signed-in shell schedules frames continuously (the SSE stream, the
/// push client), so `pumpAndSettle` can NEVER complete on a healthy app -
/// it times out and fails a working journey. Waiting for the specific state
/// is both correct and faster.
Future<void> _pumpUntil(
  PatrolIntegrationTester $,
  Finder finder, {
  required String reason,
  Duration timeout = const Duration(seconds: 30),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    await $.pump(const Duration(milliseconds: 250));
    if (finder.evaluate().isNotEmpty) return;
  }
  fail('$reason. Visible: ${_visibleText()}');
}

/// Tap WITHOUT Patrol's implicit `pumpAndSettle`.
///
/// `PatrolTester.tap` settles by default, and the signed-in shell ALWAYS has
/// frames scheduled (the SSE stream and the push client keep the scheduler
/// busy), so the settle cannot complete: the tap stalls for its full timeout
/// and the gesture lands late or not at all. That is why tapping "Accounts"
/// "succeeded" in 10s yet the page never mounted and never fetched.
Future<void> _tap(PatrolIntegrationTester $, Finder finder) async {
  await $.tap(finder, settlePolicy: SettlePolicy.noSettle);
}
