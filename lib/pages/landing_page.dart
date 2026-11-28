// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank landing page - delegates to sentin8's LandingPage.
//
// The shared LandingPage takes runtimeContext + auth separately.
// eBank's EBankContext wraps both, so we unpack them here.
import 'package:flutter/material.dart';
import 'package:sentin8/sentin8.dart' as s8;
import '../app_context.dart';
import '../native_handoff.dart';
import '../platform/platform.dart';

/// Landing page shown when the user is not signed in.
/// Delegates to the shared [s8.LandingPage] from sentin8.
class LandingPage extends StatefulWidget {
  final EBankContext appContext;

  /// Called after a successful native handoff so the root can rebuild into the
  /// signed-in shell. Unused on web, where the redirect reloads the app.
  final VoidCallback? onSignedIn;

  const LandingPage({super.key, required this.appContext, this.onSignedIn});

  @override
  State<LandingPage> createState() => _LandingPageState();
}

class _LandingPageState extends State<LandingPage> {
  EBankContext get appContext => widget.appContext;

  /// Set when a handoff fails, so the reason is visible on screen rather than
  /// only in a log the user will never read.
  String? _error;

  /// True while the handoff is in flight.
  ///
  /// The user is about to leave the app for a browser tab, and the handoff waits
  /// up to 3 minutes for the return. Without this the button looks dead.
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    return s8.LandingPage(
      runtimeContext: appContext.runtimeContext,
      auth: appContext.auth,
      descriptionText: _busy
          ? 'Finish signing in on the page we just opened, then come back here.'
          : _error ??
              (appContext.runtimeContext.instanceDescription.isNotEmpty
                  ? appContext.runtimeContext.instanceDescription
                  : 'Your full-service digital bank. Manage accounts, '
                      'make transfers, and share data securely.'),
      // Web keeps the SDK default (address-bar redirect): on web the
      // platform seam's `runNativeHandoff` throws, so overriding here would
      // break BOTH buttons with "native sign-in is not available in a
      // browser" - exactly the regression that took out the web lifecycle.
      // Native overrides both: sign-in and sign-up take the same handoff,
      // because the Auth hosted UI decides which one the user gets.
      onSignIn: isNativePlatform ? _handoff : null,
      onSignUp: isNativePlatform ? _handoff : null,
    );
  }

  /// Runs the native handoff (see `native_handoff.dart`).
  ///
  /// On web this throws immediately and the error is swallowed: the SDK's
  /// default redirect is what should happen there, so callers must not use this
  /// on web. It is wired unconditionally because the button has to exist before
  /// we know whether the platform supports it, and a throwing override is worse
  /// than no override - hence the platform check inside [build] is unnecessary
  /// only because `platform.dart` selects the implementation at compile time.
  Future<void> _handoff() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = await runNativeHandoff(
        bffBaseUrl: appContext.runtimeContext.bffBaseUrl,
      );
      appContext.auth.sessionToken = session.token;
      // Persist BEFORE init(): `init()` fetches `/auth/session` with the token
      // and notifies listeners, and the auth-change handler saves from
      // `auth.sessionToken`. Writing here as well makes the credential durable
      // even if that notification is coalesced or the fetch throws - a session
      // the server has already minted must not be lost to a transient error.
      await saveSession(session.token);
      await appContext.auth.init();
      widget.onSignedIn?.call();
    } on HandoffException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = e.message;
      });
    } catch (e, st) {
      // Deliberately logged: the UI can only show a generic message, and a
      // swallowed error here looks exactly like "the bank did not sign me in"
      // even when every network call succeeded.
      // ignore: avoid_print
      print('[App] handoff failed after the browser leg: $e\n$st');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Sign-in could not be completed.';
      });
    }
  }
}
