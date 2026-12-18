// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Safe external links (APP-6). A message body is untrusted text, so the link
// policy is checked directly: only https with a host and no embedded
// credentials may leave the app, and the interstitial names the destination.

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/external_links.dart';

void main() {
  group('external link policy (APP-6)', () {
    test('an https link with a host is allowed and its destination is shown',
        () {
      final decision = classifyExternalLink('https://bank8.dev/help?x=1');
      expect(decision.allowed, isTrue);
      expect(decision.blocked, isNull);
      expect(decision.host, 'bank8.dev');
      expect(externalLinkDestination(decision), 'bank8.dev/help?x=1');
    });

    test(
        'only https may open - http, javascript, data, intent and file are '
        'refused', () {
      for (final url in [
        'http://bank8.dev/',
        'javascript:alert(1)',
        'data:text/html,<script>alert(1)</script>',
        'intent://scan/#Intent;scheme=zxing;end',
        'file:///etc/passwd',
        'mailto:someone@example.com',
        'tel:+15550100',
      ]) {
        final decision = classifyExternalLink(url);
        expect(decision.allowed, isFalse, reason: '$url must not open');
        expect(decision.blocked, ExternalLinkBlock.scheme,
            reason: '$url is refused on scheme');
        expect(externalLinkDestination(decision), isEmpty);
      }
    });

    test('the scheme check is case-insensitive', () {
      expect(classifyExternalLink('HTTPS://bank8.dev/').allowed, isTrue);
      expect(classifyExternalLink('JavaScript:alert(1)').allowed, isFalse);
    });

    test('a URL with embedded credentials is refused', () {
      final decision =
          classifyExternalLink('https://bank.example@evil.example/login');
      expect(decision.allowed, isFalse);
      expect(decision.blocked, ExternalLinkBlock.credentials);
    });

    test('a URL with no host is refused', () {
      final decision = classifyExternalLink('https:///path');
      expect(decision.allowed, isFalse);
      expect(decision.blocked, ExternalLinkBlock.host);
    });

    test('a malformed or empty string is refused', () {
      expect(classifyExternalLink('').blocked, ExternalLinkBlock.malformed);
      expect(classifyExternalLink('   ').blocked, ExternalLinkBlock.malformed);
      expect(classifyExternalLink('not a url').blocked,
          ExternalLinkBlock.malformed);
      expect(classifyExternalLink('/relative/path').blocked,
          ExternalLinkBlock.malformed);
    });

    test('the destination carries the full path, not just the host', () {
      final decision =
          classifyExternalLink('https://bank8.dev/a/b/c?token=short');
      expect(externalLinkDestination(decision), 'bank8.dev/a/b/c?token=short');
    });
  });
}
