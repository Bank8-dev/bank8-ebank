// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Safe external links (APP-6).
//
// A message body can carry any text a sender chose to put there, and the app
// turns URLs into tappable links. Handing that string straight to the OS
// browser was the old behaviour, and it has two problems on a phone:
//
//   * a `javascript:` / `data:` / `intent:` / `file:` link is a real
//     attack surface on Android - an untrusted scheme can launch another app
//     or read a local file, so only https is ever opened;
//   * a tappable link with no interstitial hides where the customer is being
//     sent. A bank shows the destination before leaving the app, because the
//     address is the one piece of evidence a customer can check.
//
// The decision is pure so it is testable without a browser or a device:
// [classifyExternalLink] answers whether a URL may be opened at all, and
// [externalLinkWarning] gives the human-readable destination for the
// interstitial.

/// Why a link may not be opened.
enum ExternalLinkBlock {
  /// The string is not a parseable absolute URL.
  malformed,

  /// The scheme is not `https` (an `http` link is refused too: the app is
  /// https-only by design - DESIGN.md invariant).
  scheme,

  /// The URL carries credentials (`https://bank.example@evil.example/`). A
  /// customer reads the trustworthy part and lands somewhere else.
  credentials,

  /// The URL has no host.
  host,
}

/// The outcome of classifying a link.
class ExternalLinkDecision {
  /// True when the link may be opened in the system browser.
  final bool allowed;

  /// The parsed destination, when the URL parsed at all.
  final Uri? uri;

  /// Why the link was refused, when it was.
  final ExternalLinkBlock? blocked;

  const ExternalLinkDecision._(this.allowed, this.uri, this.blocked);

  const ExternalLinkDecision.allowed(Uri uri) : this._(true, uri, null);

  const ExternalLinkDecision.blocked(ExternalLinkBlock reason, [Uri? uri])
      : this._(false, uri, reason);

  /// The host to show the customer, or an empty string when there is none.
  String get host => uri?.host ?? '';
}

/// Whether [url] may be opened in the system browser, and why not.
///
/// Only absolute `https` URLs with a host and no embedded credentials are
/// allowed. Everything else - `http`, `javascript:`, `data:`, `intent:`,
/// `file:`, `mailto:`, `tel:`, a relative path, a bare string - is refused.
ExternalLinkDecision classifyExternalLink(String url) {
  final trimmed = url.trim();
  if (trimmed.isEmpty) {
    return const ExternalLinkDecision.blocked(ExternalLinkBlock.malformed);
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasScheme) {
    return const ExternalLinkDecision.blocked(ExternalLinkBlock.malformed);
  }
  if (uri.scheme.toLowerCase() != 'https') {
    return ExternalLinkDecision.blocked(ExternalLinkBlock.scheme, uri);
  }
  if (uri.userInfo.isNotEmpty) {
    return ExternalLinkDecision.blocked(ExternalLinkBlock.credentials, uri);
  }
  if (uri.host.isEmpty) {
    return ExternalLinkDecision.blocked(ExternalLinkBlock.host, uri);
  }
  return ExternalLinkDecision.allowed(uri);
}

/// The destination shown in the interstitial, trimmed to something a customer
/// can read on a phone.
///
/// A bank shows the host prominently and the full address as a secondary line:
/// a long path with a look-alike host is exactly the trick the interstitial is
/// there to expose.
String externalLinkDestination(ExternalLinkDecision decision) {
  if (!decision.allowed) return '';
  final uri = decision.uri!;
  final path = uri.path.isEmpty ? '/' : uri.path;
  final query = uri.hasQuery ? '?${uri.query}' : '';
  return '${uri.host}$path$query';
}
