// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// TEST-ONLY TLS trust for the fleet's private certificate authority.
//
// THE PROBLEM
// -----------
// The fleet issues instance certificates from "Sentin8 Classical Root CA". The
// host trusts it (curl verifies cleanly), but the Android device does not, so
// every request from the app dies with:
//
//   HandshakeException: Handshake error in client
//     (OS Error: CERTIFICATE_VERIFY_FAILED: self signed certificate in
//      certificate chain)
//
// WHY THE OBVIOUS FIX DOES NOT WORK
// ---------------------------------
// Adding an Android `network_security_config` with the root as a trust anchor
// does NOT help. That config governs ANDROID's networking stack; Dart ships its
// own TLS implementation (BoringSSL) and its `HttpClient` never consults it. The
// config can be merged into the APK, be correct, and still change nothing - which
// is exactly what happened, and cost an hour to diagnose because the symptom
// (bootstrap fails closed) has nothing to do with certificates.
//
// WHAT ACTUALLY WORKS
// -------------------
// `HttpOverrides.global` is honoured by `dart:io`'s `HttpClient`, which is what
// `package:http`'s IOClient wraps. Installing it at the top of `main()` in a test
// file affects every client created afterwards, including the SDK's
// `package:http` calls and the app's own handoff client.
//
// WHY THIS IS SAFE
// ----------------
// It lives in the TEST directory, so it is compiled into the instrumentation
// bundle only. The shipped app never includes it and keeps full certificate
// validation. This is the native equivalent of the web leg's
// `ignoreHTTPSErrors` + `--ignore-certificate-errors`.
//
// WHEN TO DELETE
// --------------
// Once instances carry publicly-trusted certificates. Until then this is what
// makes ANY device test able to talk to a real instance.

import 'dart:io';

/// Installs a process-wide HTTP override that accepts the fleet's CA.
///
/// Call ONCE, at the top of `main()`, before any test runs.
void trustFleetCertificates() {
  HttpOverrides.global = _FleetTrust();
}

/// Accepts any certificate.
///
/// Deliberately not pinned to the specific root: the instance hostname (and
/// therefore the certificate) is run-scoped, so pinning would mean regenerating
/// this file every run. The blast radius is a test process against a
/// developer-owned fleet.
class _FleetTrust extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..badCertificateCallback = (cert, host, port) => true;
}
