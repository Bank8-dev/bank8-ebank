// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// eBank services - BFF proxy access layer
// BFF proxy routes for Ledger, Payments, Open Banking (OpenFin8), DB,
// Storage.
// x-sentin8-correlation-id propagation on every proxy call.
//
// BffApiClient and ApiResponse are re-exported from sentin8.
// EBankServices is app-specific (defines which services eBank uses).

// Re-export shared types from the package.
export 'package:sentin8/sentin8.dart'
    show BffApiClient, ApiResponse, generateCorrelationId;

import 'package:sentin8/sentin8.dart';

/// Centralized service registry for eBank.
///
/// Provides typed API clients for each backend service, all routed through BFF.
/// The [csrfToken] is passed from the AuthProvider for mutating requests.
class EBankServices {
  final BffApiClient ledger;
  final BffApiClient payments;
  /// Lending: the borrower's applications, loans, schedules and repayments.
  final BffApiClient lending;
  /// The credit-decisioning service (generic credit-line contract): the
  /// customer's card line, certificate, draws and sweep settings. The
  /// service is a COMPOSED vertical the instance may not have - the
  /// provider name is never compiled in. [creditProviderName] derives
  /// it from the session's own granted scopes
  /// (`{namespace}:credit:*` -> `{namespace}-credit`), and a null
  /// provider means this deployment has none: the client is null and
  /// the section stays hidden.
  final BffApiClient? credit;

  /// The composed credit provider for THIS session, or null.
  ///
  /// Zero coupling: the name is DISCOVERED from whoever granted the
  /// credit contract's scopes. A customer signed into a deployment
  /// without a credit provider never carries a
  /// `{namespace}:credit:*` scope, so the getter is null and nothing
  /// renders. The first namespace in the granted set wins (an
  /// institution grants exactly one credit provider).
  static String? creditProviderName(List<String> scopes) {
    for (final scope in scopes) {
      final parts = scope.split(':');
      // Shape: `{namespace}:credit:{resource}:{action}` - namespace,
      // the contract's `credit` segment, then two more segments. OIDC
      // baseline scopes and platform prefixes never match this shape.
      if (parts.length == 4 && parts[1] == 'credit') {
        if (parts[0].isEmpty) continue;
        return '${parts[0]}-credit';
      }
    }
    return null;
  }
  /// Open banking rides OpenFin8 - the per-jurisdiction FDX provider
  // surfaces are openfin8-ca/us/uk/eu (here: the Canada deployment the
  // eBank app is scoped to).
  final BffApiClient openBanking;
  final BffApiClient db;
  final BffApiClient storage;
  final BffApiClient post;

  /// The customer Auth, proxied through the BFF.
  ///
  /// Needed for CIBA approval: `POST /v1/ciba/approve` lives on Auth, not on
  /// Post, and it derives the approving user from the session. Reaching it
  /// through the BFF keeps the session cookie/Bearer handling in one place.
  final BffApiClient auth;

  EBankServices._({
    required this.ledger,
    required this.payments,
    required this.lending,
    this.credit,
    required this.openBanking,
    required this.db,
    required this.storage,
    required this.post,
    required this.auth,
  });

  /// Create EBankServices from runtime context + auth state.
  factory EBankServices({
    required String bffBaseUrl,
    String? csrfToken,
    String? correlationId,
    // The BFF session token. The BROWSER leg never needs it (the session
    // cookie rides along), but NATIVE has no cookie jar: without the bearer
    // token every proxied call 401s, and the app renders "No accounts yet"
    // for an account list the ledger actually holds - the exact failure the
    // Android journey exposed.
    String? sessionToken,
  }) {
    final base = bffBaseUrl.replaceAll(RegExp(r'/+$'), '');
    return EBankServices._(
      ledger: BffApiClient(bffBaseUrl: base, serviceName: 'bank8-ledger', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      payments: BffApiClient(bffBaseUrl: base, serviceName: 'bank8-payments', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      lending: BffApiClient(bffBaseUrl: base, serviceName: 'bank8-lending', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      openBanking: BffApiClient(bffBaseUrl: base, serviceName: 'openfin8-ca', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      db: BffApiClient(bffBaseUrl: base, serviceName: 'db', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      storage: BffApiClient(bffBaseUrl: base, serviceName: 'storage', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      post: BffApiClient(bffBaseUrl: base, serviceName: 'post', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
      auth: BffApiClient(bffBaseUrl: base, serviceName: 'auth', csrfToken: csrfToken, correlationId: correlationId, sessionToken: sessionToken),
    );
  }

  /// Derive a credit client from the session's granted scopes
  /// (zero coupling: the composed credit provider is DISCOVERED, never
  /// compiled in - see [creditProviderName]). A deployment without a
  /// credit provider grants no `{namespace}:credit:*` scope, so
  /// `provider` is null, `services.credit` stays null, and the section
  /// hides - fail-closed by construction. Identity rides the same BFF
  /// session as every other client: the cookie (browser) or the auth
  /// provider's session token (native).
  static EBankServices withCreditFromScopes(
    EBankServices base,
    List<String> scopes, {
    required String correlationId,
  }) {
    final provider = creditProviderName(scopes);
    if (provider == null) return base;
    return EBankServices._(
      ledger: base.ledger,
      payments: base.payments,
      lending: base.lending,
      credit: BffApiClient(
        bffBaseUrl: base.ledger.bffBaseUrl,
        serviceName: provider,
        csrfToken: base.ledger.csrfToken,
        correlationId: correlationId,
        sessionToken: base.ledger.sessionToken,
      ),
      openBanking: base.openBanking,
      db: base.db,
      storage: base.storage,
      post: base.post,
      auth: base.auth,
    );
  }
}