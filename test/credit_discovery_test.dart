// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:eBank App
// SPDX-License-Identifier: Apache-2.0

// Unit tests for the composed-credit provider discovery.
//
// The provider name is never compiled in: the app derives it from the
// session's own granted scopes, so a deployment without a credit
// provider renders no credit section with zero configuration. These
// tests pin BOTH accepted scope shapes and the fail-closed cases -
// a scope that looks almost right (an OIDC baseline, a platform
// prefix, an empty namespace) must never fabricate a service name.

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/services.dart';

void main() {
  group('EBankServices.creditProviderName', () {
    test('discovers a standalone credit vertical', () {
      // `{ns}:credit:{resource}:{action}` -> `{ns}-credit`.
      expect(
        EBankServices.creditProviderName(const ['partner:credit:lines:read']),
        'partner-credit',
      );
    });

    test('discovers credit as a service subdomain', () {
      // `{ns}:{service}:credit:{resource}:{action}` -> `{ns}-{service}`:
      // the borrowing base lives in bank8-lending, so the credit
      // surface rides the lending service itself.
      expect(
        EBankServices.creditProviderName(
          const ['bank8:lending:credit:lines:read'],
        ),
        'bank8-lending',
      );
    });

    test('picks the first matching scope in the granted set', () {
      expect(
        EBankServices.creditProviderName(const [
          'openid',
          'bank8:lending:loans:read',
          'bank8:lending:credit:draws:read',
        ]),
        'bank8-lending',
      );
    });

    test('returns null when no credit scope is granted', () {
      // Fail-closed: no provider, no section - a deployment without a
      // credit provider never fabricates a service name.
      expect(
        EBankServices.creditProviderName(const [
          'openid',
          'profile',
          'bank8:lending:loans:read',
        ]),
        isNull,
      );
    });

    test('rejects shapes that only look like the contract', () {
      expect(EBankServices.creditProviderName(const ['credit']), isNull);
      expect(EBankServices.creditProviderName(const ['credit:read']), isNull);
      expect(
        EBankServices.creditProviderName(const [':credit:lines:read']),
        isNull, // empty namespace
      );
      // `credit` in the resource position, not the contract segment.
      expect(
        EBankServices.creditProviderName(const ['bank8:loans:credit:read']),
        isNull,
      );
    });
  });
}
