// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank main entry point
// Flutter app scaffold + Sentin8Provider initialization
//
// Bootstrap flow:
// 1. App starts, calls GET /v1/app/runtime/context (routed through TLS)
// 2. TLS injects X-Sentin8-App-Id, X-Sentin8-Env-Id headers
// 3. Receives AppRuntimeContext { authDomain, bffDomain, org, env }
// 4. Initializes AuthProvider with BFF base URL
// 5. Checks BFF /auth/session for existing session
// 6. Renders signed-in dashboard or landing page

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'platform/platform.dart';
import 'theme.dart';
import 'app_context.dart';
import 'bootstrap.dart';
import 'native_handoff.dart' show handoffCodeFrom;
import 'brand_identity.g.dart' show brandAppName;
import 'pages/pages.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Enable semantics for e2e/Playwright ARIA access (per memory notes)
  SemanticsBinding.instance.ensureSemantics();
  // Native: prime the enrolled instance origin from disk before any network
  // call. No-op on web, where the origin comes from the address bar.
  await loadAppOrigin();
  // Native: prime the persisted session id BEFORE the first bootstrap, so a
  // relaunch resumes the session the server still honours instead of starting
  // signed out. No-op on web (the HttpOnly cookie is the credential).
  await loadSession();
  runApp(const EBankApp());
}

/// eBank root widget.
///
/// Shows a bootstrap loader while fetching runtime context, then the main app.
class EBankApp extends StatefulWidget {
  const EBankApp({super.key});

  @override
  State<EBankApp> createState() => _EBankAppState();
}

class _EBankAppState extends State<EBankApp> {
  AppRuntimeContext? _runtimeContext;
  String? _bootstrapError;

  /// True when the app has no enrolled instance origin yet.
  ///
  /// Web never sets this (the address bar is the origin); on native it is the
  /// first-run state and the user is shown the pairing screen.
  bool _bootstrapNeedsEnrollment = false;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  Future<void> _bootstrap() async {
    try {
      // Use the app's own origin so the TLS proxy injects the correct
      // X-Sentin8-Hostname header for runtime context resolution.
      //
      // Web: the address bar. Native: the origin persisted at enrollment; a
      // null value is not an error, it is the un-enrolled first-run state
      // (WS9 shows the pairing screen).
      final origin = appOrigin;
      if (origin == null || origin.isEmpty) {
        if (!mounted) return;
        setState(() {
          _bootstrapNeedsEnrollment = true;
        });
        return;
      }
      final ctx = await fetchRuntimeContext(
        appBaseUrl: origin,
        hostname: Uri.parse(origin).host,
      );

      // The bootstrap is async: the widget can be disposed while the context
      // fetch is in flight (test teardown, a fast back-navigation). setState on
      // a disposed State is a real error, not a warning.
      if (!mounted) return;
      setState(() {
        _runtimeContext = ctx;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bootstrapError = e.toString();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = _runtimeContext?.themeMode == 'dark';
    return MaterialApp(
      title: _runtimeContext?.displayName ?? brandAppName,
      theme: isDark
          ? sentin8DarkThemeForContext(_runtimeContext!)
          : (_runtimeContext != null
              ? sentin8ThemeForContext(_runtimeContext!)
              : sentin8Theme()),
      debugShowCheckedModeBanner: false,
      home: _buildHome(),
      onGenerateRoute: _generateRoute,
    );
  }

  Widget _buildHome() {
    if (_bootstrapError != null) {
      return BootstrapErrorPage(
        error: _bootstrapError!,
        appName: brandAppName,
      );
    }

    if (_bootstrapNeedsEnrollment) {
      return EnrollmentPage(
        onEnrolled: () {
          setState(() {
            _bootstrapNeedsEnrollment = false;
          });
          _bootstrap();
        },
      );
    }

    if (_runtimeContext == null) {
      return const BootstrapLoaderPage(appName: brandAppName);
    }

    return EBankContextProvider(
      runtimeContext: _runtimeContext!,
      child: const EBankShell(),
    );
  }

  Route<dynamic>? _generateRoute(RouteSettings settings) {
    // Hash-based routing for web compatibility
    final uri = Uri.parse(settings.name ?? '/');
    final segments = uri.pathSegments;

    // A native handoff callback, arriving while the app is already running.
    //
    // WHY THIS IS HERE AND NOT ONLY IN THE AppLinks STREAM
    // ----------------------------------------------------
    // `runNativeHandoff` listens on `AppLinks().uriLinkStream`, which is the
    // right channel when the OS launches the app FOR the link (cold start).
    // But when the app is already in the foreground - the normal case, since
    // the user left it a second ago to sign in - Android delivers the intent
    // to the existing activity, and Flutter surfaces it as a ROUTE
    // (`RouteSettings("/oauth2redirect?handoff=...")`). The stream never sees
    // it, so the handoff sat waiting for its 3-minute timeout while a valid
    // code was already in the process.
    //
    // Handling it here hands the code to the same exchange the stream feeds;
    // the landing page then completes sign-in exactly as on a cold start.
    if (handoffCodeFrom(uri) != null) {
      completePendingHandoff(uri);
      // Deliver the code, then push NOTHING over the app.
      //
      // The obvious builder here is `_buildHome()`, but that mounts a SECOND
      // EBankContextProvider: a fresh EBankContext whose `create()` re-runs
      // `auth.init()` and starts with no session token, so the sign-in that
      // just completed is thrown away and the user drops back to the landing
      // page (observed: signed-in chrome for one frame, then the landing page,
      // while every server-side call kept succeeding). Reusing one provider
      // instance via a GlobalKey is not an option either - the old and new
      // routes are both mounted during the transition, and a GlobalKey may
      // only appear once in the tree.
      //
      // The work (handing the code to the pending exchange) is already done
      // above, so the route only has to exist: it is transparent and empty, so
      // the current page stays mounted underneath, keeps its auth state, and
      // turns into the signed-in shell when the exchange lands.
      return PageRouteBuilder<void>(
        settings: settings,
        opaque: false,
        pageBuilder: (_, __, ___) => const SizedBox.shrink(),
      );
    }

    // /admin, /admin/products, /admin/open-banking
    if (segments.isNotEmpty && segments.first == 'admin') {
      return MaterialPageRoute(
        builder: (_) => EBankContextProvider(
          runtimeContext: _runtimeContext!,
          child: const EBankShell(),
        ),
        settings: settings,
      );
    }
    return null;
  }
}
