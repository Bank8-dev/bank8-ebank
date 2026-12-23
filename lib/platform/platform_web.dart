// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// App-level platform seam - browser implementation.

// ignore: avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';

// ignore: avoid_web_libraries_in_flutter
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import '../native_handoff.dart';
import '../statement_download.dart';

/// The app's own origin.
///
/// Requests must go to this exact origin so the TLS proxy injects the correct
/// `X-Sentin8-Hostname` and the runtime context resolves to *this* instance.
String? get appOrigin => web.window.location.origin;

/// No-op on web: the origin comes from the address bar, so there is nothing to
/// load. Present for signature parity with the native implementation - the
/// shared `main()` calls it unconditionally.
Future<String?> loadAppOrigin() async => appOrigin;

/// Not applicable on web: the browser cannot be re-pointed at another origin by
/// the app. Always false so the enrollment screen reports the failure honestly
/// if it is ever reached. (It cannot be in practice - `appOrigin` is never
/// null in a browser.)
Future<bool> saveAppOrigin(String origin) async => false;

/// No-op on web: there is no persisted enrollment to clear.
Future<void> clearAppOrigin() async {}

// ── Session persistence (web) ─────────────────────────────────────────
//
// All no-ops, and deliberately so: on web the session is the HttpOnly
// `bff-session` COOKIE, which the browser stores and sends for us. Reading it
// from JS is impossible by design (HttpOnly) and persisting a copy would be
// strictly worse than the cookie - it would move a credential into
// JS-readable storage, where an XSS could exfiltrate it.
//
// These exist only so the SHARED call sites in `main.dart` /
// `landing_page.dart` compile on both platforms; the signatures must match
// `platform_io.dart` exactly.

/// Web never persists a session id - the cookie is the credential.
String? get sessionToken => null;

/// No-op on web: there is nothing to load (the cookie is sent automatically).
Future<String?> loadSession() async => null;

/// No-op on web: the cookie jar is not writable from the app.
Future<bool> saveSession(String token) async => false;

/// No-op on web: sign-out terminates the cookie server-side
/// (`POST /auth/signout`), which is what actually revokes it.
Future<void> clearSession() async {}

/// Navigate the browser to [url] - the OAuth sign-in/sign-up handoff.
void redirectToUrl(String url) {
  web.window.location.href = url;
}

/// Open [url] in a new browser tab.
Future<bool> openExternalUrl(String url) async {
  web.window.open(url, '_blank');
  return true;
}

/// Listen to browser back/forward. Returns `null` where the platform has no
/// such concept.
Stream<void>? get browserBackEvents => web.window.onPopState;

/// Native session handoff - not available on web.
///
/// On web the session is acquired by the ordinary browser redirect: the Auth UI
/// sets a cookie and the tab navigates back. There is no custom-scheme hop and
/// no device key, so this seam exists only to keep the call site in
/// `landing_page.dart` platform-agnostic.
///
/// The signature MUST match `platform_io.dart`'s exactly - a mismatch breaks the
/// SHARED call site while `flutter analyze` stays green on the platform being
/// analysed.
Future<NativeSession> runNativeHandoff({required String bffBaseUrl}) async {
  throw const HandoffException('native sign-in is not available in a browser');
}

/// This platform's label for device registration.
///
/// Web registers as a browser device: it has no provider token, so it receives
/// deliveries over the SSE stream only. The signature must match
/// `platform_io.dart` exactly.
String get platformLabel => 'web';

/// Whether this build targets a native (non-browser) platform.
///
/// False here: the native handoff cannot run in a browser (the web half of
/// this seam throws), and the landing page must use the SDK's address-bar
/// OAuth redirect instead. Mirrors `platform_io.dart`'s constant exactly.
const bool isNativePlatform = false;

/// Deliver a deep link that arrived as a ROUTE rather than on the AppLinks
/// stream.
///
/// Web has no custom-scheme handoff at all (the OAuth redirect is the address
/// bar), so this is always a no-op. Present so the shared route generator can
/// call it on either platform - both halves must keep the same signature.
void completePendingHandoff(Uri uri) {}

// ── Savings goals (web) ────────────────────────────────────────

const _goalsKey = 'ebank.savings_goals';

/// Read the customer's savings goals from the browser's local storage.
Future<List<Map<String, dynamic>>> loadSavingsGoals() async {
  try {
    final raw = web.window.localStorage.getItem(_goalsKey);
    if (raw == null || raw.isEmpty) return [];
    final decoded = jsonDecode(raw);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
  } catch (_) {
    return [];
  }
}

/// Persist the customer's savings goals in the browser's local storage.
Future<bool> saveSavingsGoals(List<Map<String, dynamic>> goals) async {
  try {
    web.window.localStorage.setItem(_goalsKey, jsonEncode(goals));
    return true;
  } catch (_) {
    return false;
  }
}

// ── Statement download and save (APP-6) ─────────────────────────────────────

/// Fetch the bytes behind a signed URL with the browser's fetch API.
///
/// `window.fetch` rather than `HttpRequest`: the latter lives in `dart:html`,
/// which `package:web` replaced and the wasm build rejects.
Future<StatementFetchResult?> fetchSignedUrl(String url) async {
  try {
    final response = await web.window.fetch(url.toJS).toDart;
    if (!response.ok) return null;
    final buffer = await response.arrayBuffer().toDart;
    final contentType = response.headers.get('content-type');
    return StatementFetchResult(
      bytes: buffer.toDart.asUint8List(),
      contentType: contentType,
    );
  } catch (_) {
    return null;
  }
}

/// Save a statement in the browser by handing the bytes to a download.
Future<StatementSaveResult> saveStatementFile({
  required String fileName,
  required Uint8List bytes,
}) async {
  try {
    final blob = web.Blob(
      <JSAny>[bytes.toJS].toJS,
      web.BlobPropertyBag(type: 'application/octet-stream'),
    );
    final url = web.URL.createObjectURL(blob);
    final anchor = web.HTMLAnchorElement()
      ..href = url
      ..download = fileName
      ..style.display = 'none';
    web.document.body?.append(anchor);
    anchor.click();
    anchor.remove();
    web.URL.revokeObjectURL(url);
    return StatementSaveResult.saved(fileName);
  } catch (_) {
    return StatementSaveResult.failed(
      'The statement could not be saved in this browser.',
    );
  }
}

// ── Sidebar rail preference ──────────────────────────────────────────────
//
// Whether the customer left the sidebar collapsed. A presentation preference
// only (no tenant or credential data), stored in the browser's local storage
// so the rail keeps its state across reloads.
const _railKey = 'ebank.rail.collapsed';

/// Read the persisted sidebar-collapsed preference (false when unset).
Future<bool> loadSidebarCollapsed() async {
  try {
    return web.window.localStorage.getItem(_railKey) == 'true';
  } catch (_) {
    return false;
  }
}

/// Persist the sidebar-collapsed preference.
Future<void> saveSidebarCollapsed(bool collapsed) async {
  try {
    web.window.localStorage.setItem(_railKey, collapsed.toString());
  } catch (_) {
    // Storage unavailable - the in-memory state still applies this session.
  }
}
