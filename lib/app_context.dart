// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank app context - central runtime state
// Holds the AppRuntimeContext, AuthProvider, and EBankServices
// Provides them to the widget tree via InheritedWidget

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'platform/platform.dart';
import 'bootstrap.dart';
import 'auth_provider.dart';
import 'services.dart';
import 'push_client.dart';
import 'platform/platform.dart';

/// Central app context that ties together runtime context, auth, and services.
///
/// Created after bootstrap completes. The AppRuntimeContext provides the
/// per-instance BFF domain and Auth domain. AuthProvider manages the BFF
/// session. EBankServices provides typed API clients for all backend services.
class EBankContext extends ChangeNotifier {
  final AppRuntimeContext runtimeContext;
  final AuthProvider auth;
  EBankServices? services;
  final String correlationId;

  EBankContext._({
    required this.runtimeContext,
    required this.auth,
    required this.correlationId,
  }) {
    // Wire up services once auth is loaded
    auth.addListener(_onAuthChanged);
    _updateServices();
  }

  /// Create the app context after bootstrap.
  static Future<EBankContext> create(AppRuntimeContext runtimeContext) async {
    final corrId = generateCorrelationId();
    final auth = AuthProvider(
      bffBaseUrl: runtimeContext.bffBaseUrl,
      authDomain: runtimeContext.authDomain,
      // Native: the persisted session id, presented as
      // `Authorization: Bearer <id>`. Null on web, where the HttpOnly
      // `bff-session` cookie is the credential and the browser sends it.
      //
      // Without this the app started every launch signed OUT even though the
      // session was still alive server-side: the id only ever lived in
      // memory (set by the handoff), so a process restart - or the OS
      // reclaiming a backgrounded app - silently discarded a valid
      // credential. `loadSession()` is primed at start-up by `main()`.
      sessionToken: sessionToken,
    );
    // Wire up the OAuth redirect: the address bar on web, the system browser
    // handoff on native (WS1).
    auth.onRedirect = redirectToUrl;
    await auth.init();
    return EBankContext._(
      runtimeContext: runtimeContext,
      auth: auth,
      correlationId: corrId,
    );
  }

  /// True once this install has registered with Sentin8:Push for the current
  /// session. Reset on sign-out so a new user re-registers.
  bool _pushRegistered = false;

  /// Register this device with Sentin8:Push once a session exists.
  ///
  /// Registration is what makes a delivery to this user reach this install. It
  /// runs on the auth transition rather than at boot because the endpoint is
  /// session-authenticated, and it is idempotent server-side (one row per
  /// env/user/device), so re-running on every auth change is harmless.
  ///
  /// Failures are logged, never surfaced: push being unavailable must not block
  /// sign-in or the in-app inbox, which is the source of truth for messages.
  Future<void> _maybeRegisterForPush() async {
    final token = auth.sessionToken;
    if (token == null || token.isEmpty) {
      // Signed out: forget the registration so the next user re-registers.
      _pushRegistered = false;
      return;
    }
    if (_pushRegistered) return;
    _pushRegistered = true;
    final origin = appOrigin;
    if (origin == null || origin.isEmpty) return;
    final client = PushClient(
      baseUrl: origin,
      deviceId: _deviceIdForThisInstall(),
    );
    final ok = await client.register(
      sessionToken: token,
      platform: platformLabel,
    );
    if (!ok) {
      // Allow a later auth change to retry.
      _pushRegistered = false;
    }
  }

  /// A stable id for this install.
  ///
  /// Derived from the runtime context plus the platform so two installs on the
  /// same device (a debug and a release build, say) register separately rather
  /// than overwriting each other.
  String _deviceIdForThisInstall() =>
      'ebank-$platformLabel-${runtimeContext.applicationId}';

  void _onAuthChanged() {
    _updateServices();
    _maybeRegisterForPush();
    _syncSessionPersistence();
    notifyListeners();
  }

  /// Persist the session id on sign-in, drop it on sign-out.
  ///
  /// Runs on every auth transition so the two can never disagree with what
  /// the app is actually using. Both halves are no-ops on web (the HttpOnly
  /// cookie is the credential there).
  ///
  /// Sign-out is the one that matters for safety: leaving a session id on
  /// disk after the user signs out is a credential leak, so a signed-out
  /// transition CLEARS rather than merely skipping the save.
  void _syncSessionPersistence() {
    if (!isNativePlatform) return;
    final token = auth.sessionToken;
    if (auth.isSignedIn && token != null && token.isNotEmpty) {
      if (token == _persistedSession) return;
      _persistedSession = token;
      // Fire-and-forget: a failed write must not break sign-in. The
      // consequence is only that the NEXT launch starts signed out, which is
      // the behaviour that shipped before this existed.
      saveSession(token);
    } else if (!auth.isSignedIn && _persistedSession != null) {
      _persistedSession = null;
      clearSession();
    }
  }

  /// The session id this context has already written to disk, so an auth
  /// notification that does not change it does not rewrite the file.
  String? _persistedSession;

  /// Ensure a Ledger customer row exists for the signed-in user.
  /// Called by the app before account opening (e.g. product_detail_page).
  /// Idempotent: Ledger returns 409 if the customer already exists, which
  /// we treat as success. Only eBank calls this - eOpenCA doesn't use Ledger.
  Future<void> ensureLedgerCustomer() async {
    final user = auth.user;
    final s = services;
    if (user == null || s == null) return;
    try {
      final resp = await s.ledger.post('/v1/customers', body: {
        'display_name': user.displayName ?? user.email,
        'email': user.email,
      });
      if (resp.statusCode == 201 || resp.statusCode == 409) {
        // Created or already exists - fine.
      } else {
        print('[eBank] ensureLedgerCustomer: unexpected status ${resp.statusCode}');
      }
    } catch (e) {
      print('[eBank] ensureLedgerCustomer error: $e');
    }
  }

  void _updateServices() {
    services = EBankServices(
      bffBaseUrl: runtimeContext.bffBaseUrl,
      csrfToken: auth.csrfToken,
      correlationId: correlationId,
      // Native has no cookie jar: the bearer token is the session. It is
      // re-attached on every auth change (sign-in, sign-out, refresh), the
      // same transition that already rebuilds the clients.
      sessionToken: auth.sessionToken,
    );
    // The composed credit provider is DISCOVERED from the session's own
    // granted scopes (zero coupling: the provider's name never appears
    // in this app). Whoever issued the session stamped its scopes from
    // the instance whitelist, which the owning vertical's enrollment
    // wrote. No scope, no provider, `services.credit` stays null - the
    // section hides, fail-closed by construction.
    services = EBankServices.withCreditFromScopes(
      services!,
      auth.state.scopes,
      correlationId: correlationId,
    );
  }

  /// Feature gate check against the runtime context's enabled features.
  bool isFeatureEnabled(String feature) {
    return runtimeContext.featureFlags[feature] ?? true;
  }

  @override
  void dispose() {
    auth.removeListener(_onAuthChanged);
    auth.dispose();
    super.dispose();
  }
}

/// StatefulWidget providing EBankContext to the widget tree.
/// Initializes EBankContext asynchronously from the runtime context.
class EBankContextProvider extends StatefulWidget {
  final AppRuntimeContext runtimeContext;
  final Widget child;

  const EBankContextProvider({
    super.key,
    required this.runtimeContext,
    required this.child,
  });

  @override
  State<EBankContextProvider> createState() => _EBankContextProviderState();

  static EBankContext? of(BuildContext context) {
    final inh = context.dependOnInheritedWidgetOfExactType<_EBankContextInherited>();
    return inh?.eBankContext;
  }
}

class _EBankContextProviderState extends State<EBankContextProvider> {
  EBankContext? _context;

  @override
  void initState() {
    super.initState();
    _initContext();
  }

  Future<void> _initContext() async {
    final ctx = await EBankContext.create(widget.runtimeContext);
    if (mounted) {
      setState(() {
        _context = ctx;
      });
    }
  }

  @override
  void dispose() {
    _context?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_context == null) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }
    return _EBankContextInherited(
      eBankContext: _context!,
      child: widget.child,
    );
  }
}

class _EBankContextInherited extends InheritedWidget {
  final EBankContext eBankContext;

  const _EBankContextInherited({required this.eBankContext, required super.child});

  @override
  bool updateShouldNotify(_EBankContextInherited old) =>
      eBankContext != old.eBankContext;
}