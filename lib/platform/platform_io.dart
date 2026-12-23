// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// App-level platform seam - native implementation (Android / iOS / desktop).
//
// Native has no address bar and no browser back button, so each web concern
// becomes an explicit app decision:
//
//   * origin        - the instance host established at enrollment (WS9), read
//                     from disk. There is NO fallback: an app that has not been
//                     pointed at an instance must show the pairing screen.
//   * redirect      - the OAuth flow runs in the system browser (WS1 handoff);
//                     the address-bar assignment has no native equivalent.
//   * link opening  - handed to the OS via url_launcher.
//   * back button   - the platform's own gesture/back key, not a URL event.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:app_links/app_links.dart';
import 'package:path_provider/path_provider.dart';
import 'package:url_launcher/url_launcher.dart';

import '../native_handoff.dart';
import '../statement_download.dart';

/// File holding the enrolled instance origin.
///
/// WS9 replaces this with a Keystore-sealed record carrying the assurance tier
/// and a hash of the origin (see `docs/06-runtime-enrollment.md` §5). Until
/// then it is a plain file: enough to boot on a device, not enough to ship.
const _originFileName = 'enrolled_origin.txt';

File? _cachedOriginFile;

Future<File> _originFile() async {
  final dir = await getApplicationSupportDirectory();
  return _cachedOriginFile ??= File('${dir.path}/$_originFileName');
}

/// Read a previously enrolled origin, or `null` when the app has not been
/// pointed at an instance yet.
String? get appOrigin {
  // Synchronous accessor: the value is primed by [loadAppOrigin] at start-up.
  return _primedOrigin;
}

String? _primedOrigin;

/// Load the persisted origin into [appOrigin]. Call once before bootstrap.
Future<String?> loadAppOrigin() async {
  try {
    final file = await _originFile();
    if (!await file.exists()) return null;
    final value = (await file.readAsString()).trim();
    if (value.isEmpty) return null;
    _primedOrigin = value;
    return value;
  } catch (_) {
    return null;
  }
}

/// Persist the instance origin (enrollment). Returns false when the value is
/// not a plain https origin.
Future<bool> saveAppOrigin(String origin) async {
  final uri = Uri.tryParse(origin.trim());
  if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return false;
  final normalised = 'https://${uri.host}';
  final file = await _originFile();
  await file.writeAsString(normalised);
  _primedOrigin = normalised;
  return true;
}

/// Clear the enrollment (sign-out + re-enroll).
Future<void> clearAppOrigin() async {
  final file = await _originFile();
  if (await file.exists()) await file.delete();
  _primedOrigin = null;
}

// ── Session persistence (native) ───────────────────────────────────────
//
// The BFF session id IS the native credential: the same opaque Valkey id that
// the browser carries in an HttpOnly cookie, presented explicitly as
// `Authorization: Bearer <id>` (`sentin8-bff/src/session.rs` - "Two transports
// carry the same opaque Valkey session id"). A mobile process has no cookie
// jar and is routinely killed by the OS, so without this the customer is
// signed out every time the app is backgrounded past its lifetime - and the
// device also had no way to recover the session after a restart at all.
//
// SECURITY / ASSURANCE TIER: a plain file in the app-private support dir
// (`getApplicationSupportDirectory()`), readable only by this app's uid on a
// non-rooted device. That is the SAME tier the enrolled origin already uses.
// It is deliberately NOT presented as more than it is: the target state is
// Android Keystore / iOS Keychain sealing with biometric gating
// (docs/06-runtime-enrollment.md §5, WS9), the same workstream that replaces
// `enrolled_origin.txt`. Shipping a keystore would mean adding
// `flutter_secure_storage`, which this offline tree does not have cached.
//
// `clearSession` MUST be called on sign-out: leaving a session id on disk
// after the user signs out is a credential leak.

/// File holding the BFF session id.
const _sessionFileName = 'session_token.txt';

/// The primed session id, mirroring [_primedOrigin]'s accessor shape.
String? _primedSession;

/// Load the persisted session id into memory. Call once at start-up, after
/// [loadAppOrigin] (a session is meaningless without the instance it belongs
/// to).
Future<String?> loadSession() async {
  try {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/$_sessionFileName');
    if (!await file.exists()) return null;
    final value = (await file.readAsString()).trim();
    if (value.isEmpty) return null;
    _primedSession = value;
    return value;
  } catch (_) {
    return null;
  }
}

/// The primed session id, for synchronous reads on the widget path.
String? get sessionToken => _primedSession;

/// Persist the session id. Empty input clears it rather than writing a blank
/// file that would later be read back as "signed in with no credential".
Future<bool> saveSession(String token) async {
  final trimmed = token.trim();
  if (trimmed.isEmpty) {
    await clearSession();
    return false;
  }
  try {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File('${dir.path}/$_sessionFileName');
    await file.writeAsString(trimmed);
    _primedSession = trimmed;
    return true;
  } catch (_) {
    return false;
  }
}

/// Drop the persisted session id (sign-out).
Future<void> clearSession() async {
  _primedSession = null;
  try {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/$_sessionFileName');
    if (await file.exists()) await file.delete();
  } catch (_) {
    // Nothing to clear, or no storage access - the in-memory value is gone,
    // which is what actually stops the credential being used.
  }
}

/// OAuth redirect.
///
/// On native the flow completes in the system browser and returns through the
/// `com.bank8.ebank` deep link (WS1). Opening the URL externally is the closest
/// correct behaviour until the handoff handler lands; assigning an address bar
/// is impossible.
void redirectToUrl(String url) {
  final uri = Uri.tryParse(url);
  if (uri != null) {
    launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}

/// Open [url] in whatever app the OS chooses.
Future<bool> openExternalUrl(String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null) return false;
  try {
    // `externalApplication` hands the URL to the SYSTEM browser. A Custom Tab
    // would also work, but only the system browser guarantees the
    // custom-scheme redirect comes back to us - a WebView or in-app tab can
    // swallow it.
    final ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!ok) {
      // The commonest cause is the missing <queries> declaration: since
      // Android 11 the app cannot see browsers at all without it, and
      // launchUrl then returns false rather than throwing.
      // ignore: avoid_print
      print('[App] openExternalUrl: launchUrl returned false for $uri');
    }
    return ok;
  } catch (e) {
    // ignore: avoid_print
    print('[App] openExternalUrl failed for $uri: $e');
    return false;
  }
}

/// No browser history on native: the back button is the platform's gesture and
/// is handled with `PopScope` in the shell.
Stream<void>? get browserBackEvents => null;

/// Run the native session handoff and return the acquired session.
///
/// Orchestrates the four steps in `native_handoff.dart`'s header comment:
/// start the flow, open the system browser, wait for the custom-scheme return,
/// then exchange the code. Kept here (not in the UI) so the landing page stays a
/// presentation concern, and so this can be driven headlessly from a test.
///
/// Throws [HandoffException] with a user-safe message on any failure.
Future<NativeSession> runNativeHandoff({required String bffBaseUrl}) async {
  // The `bff.{app}` host is the ONLY origin that serves `/auth/native/*`:
  // the app origin serves the SPA bundle and answers `/auth/native/start`
  // with the index.html fallback (a 200 whose body is HTML), which surfaces
  // downstream as a JSON FormatException.
  //
  // (An earlier revision preferred the app origin to dodge the public-ACME
  // per-host budget - a per_host_per_day=3 allowance that a fresh-RUN_ID e2e
  // run could exhaust, leaving the `bff.*` cert unminted and the handshake
  // rejected. Internal ACME (SENTIN8_ACME_FORCE_INTERNAL) has no such
  // constraint, and the `bff.*` cert mints on demand, so the budget concern
  // is obsolete and the correct endpoint wins.)
  final base = bffBaseUrl.replaceAll(RegExp(r'/+$'), '');
  final key = await DeviceKey.loadOrCreate();
  final client = HandoffClient(
    bffBaseUrl: base,
    deviceName: Platform.operatingSystem,
  );

  // Subscribe BEFORE opening the browser: the redirect can land the moment the
  // callback completes, and a listener attached afterwards would miss it.
  //
  // Also publish it at process level: on a WARM start Android delivers the
  // deep link to the running activity and Flutter raises it as a ROUTE, not on
  // `uriLinkStream` - so the app's route handler has to be able to complete
  // this same completer (see `completePendingHandoff`).
  final completer = Completer<String>();
  _pendingHandoff = completer;
  final subscription = AppLinks().uriLinkStream.listen(
    (uri) {
      final code = handoffCodeFrom(uri);
      if (code != null && !completer.isCompleted) completer.complete(code);
    },
    onError: (Object e) {
      if (!completer.isCompleted) completer.completeError(e);
    },
  );

  // E2E rendezvous (debug builds only; the define is empty in release).
  //
  // A custom-scheme deep link is delivered to the app's ACTIVITY, so under
  // `patrol test` it reaches the instrumentation process, and the code the
  // host captured is never seen by this completer. In a real install the
  // activity and the app are the same process, so this gap is a harness
  // artefact rather than a product path - the host writes the code it
  // captured to the same directory it already reads the authorize URL from,
  // and we complete the flow with it.
  //
  // The app still redeems the code itself at `/auth/native/exchange`; nothing
  // about the sign-in is simulated beyond the delivery of the redirect.
  const e2eDirName = String.fromEnvironment('E2E_RENDEZVOUS_DIR');
  if (e2eDirName.isNotEmpty) {
    unawaited(_watchHandoffCodeFile(e2eDirName, completer));
  }

  try {
    // ignore: avoid_print
    print('[App] handoff: starting flow against $base '
        '(bff domain was $bffBaseUrl)');
    final authorizeUrl = await client.start(key);
    // ignore: avoid_print
    print('[App] handoff: opening browser at $authorizeUrl');
    // E2E hook: publish the authorize URL so an automated host can complete
    // the browser leg in the DEVICE's Chrome. Compiled out of release builds
    // because the define is empty.
    //
    // The host supplies a path RELATIVE to this app's private data dir, not an
    // absolute one. Scoped storage denies the app any access to
    // /storage/emulated/0/Android/data/<pkg> on this emulator image (`Creation
    // failed ... Permission denied`), so that location cannot be written at
    // all; `getApplicationSupportDirectory()` is the app's own writable tree,
    // and the host reaches it with `adb shell run-as <pkg>`.
    const e2eDirName = String.fromEnvironment('E2E_RENDEZVOUS_DIR');
    if (e2eDirName.isNotEmpty) {
      try {
        final base = await getApplicationSupportDirectory();
        final dir = Directory('${base.path}/$e2eDirName');
        await dir.create(recursive: true);
        await File('${dir.path}/handoff-url.json').writeAsString(
          jsonEncode({'authorize_url': authorizeUrl}),
        );
      } catch (e) {
        // Never fail a real sign-in because a test hook could not write - but
        // DO say so. A silent failure here is indistinguishable from "the app
        // never started a handoff", which cost a long diagnosis.
        // ignore: avoid_print
        print('[App] handoff: E2E rendezvous write failed: $e');
      }
    }

    // Automated-run gating.
    //
    // The app's VIEW intent opens a SECOND tab (a different one from the fixture's)
    // and whichever tab Android DISPLAYS is the only one CDP input reaches. Two
    // tabs from two flows leave the harness typing into one while the device shows
    // the other - the sign-in form filled correctly, every click reported success,
    // and no request ever left (the "password was missed" failure). With one tab,
    // the fixture's `Page.bringToFront` + fresh-tab open delivers input reliably
    // (verified 6/6 direct probes).
    //
    // Real users are unaffected: E2E_RENDEZVOUS_DIR is a test-only define, empty in
    // release, so the open always runs.
    // ALWAYS open the system browser - in tests too.
    //
    // This intent is what makes the product's real flow happen: Chrome comes to
    // the ANDROID FOREGROUND on a tab at the authorize URL, which is the only
    // state in which synthetic input can reach Flutter (a background tab accepts
    // clicks and reports success while Flutter receives nothing). Suppressing it
    // for the harness forced the e2e to raise Chrome itself, which landed on the
    // wrong tab and swallowed every click. The harness attaches to THIS tab.
    if (!await openExternalUrl(authorizeUrl)) {
      throw const HandoffException('could not open the sign-in page');
    }

    // The BFF mints the handoff with a 60s TTL, so waiting much longer can only
    // produce a rejection. Bounding the wait turns a hang into a message the
    // user can act on.
    final code = await completer.future.timeout(const Duration(minutes: 3));
    return await client.exchange(key, code);
  } on TimeoutException {
    throw const HandoffException('sign-in timed out - please try again');
  } finally {
    _pendingHandoff = null;
    await subscription.cancel();
  }
}

/// The in-flight handoff, if any. See [completePendingHandoff].
Completer<String>? _pendingHandoff;

/// Poll `$dir/handoff-code.json` for a code published by an automated host.
///
/// See the call site for why this exists: under `patrol test` a custom-scheme
/// deep link lands in the instrumentation process instead of this one, so the
/// redirect that a real install receives as an intent is delivered as a file
/// instead. Gives up after ~3 minutes, matching the handoff wait.
Future<void> _watchHandoffCodeFile(
    String dirName, Completer<String> completer) async {
  // `dirName` is relative to this app's own data dir; resolve it here instead
  // of trusting a host-supplied absolute path.
  final base = await getApplicationSupportDirectory();
  final file = File('${base.path}/$dirName/handoff-code.json');
  final deadline = DateTime.now().add(const Duration(minutes: 3));
  while (!completer.isCompleted && DateTime.now().isBefore(deadline)) {
    try {
      if (await file.exists()) {
        final raw = await file.readAsString();
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          final code = decoded['handoff'];
          if (code is String && code.isNotEmpty && !completer.isCompleted) {
            // ignore: avoid_print
            print('[App] handoff: code delivered via rendezvous file');
            completer.complete(code);
            break;
          }
        }
      }
    } catch (_) {
      // A partially written file, or one deleted under us. Retry next tick.
    }
    await Future<void>.delayed(const Duration(milliseconds: 250));
  }
}

/// Deliver a deep link that arrived as a ROUTE rather than on the AppLinks
/// stream.
///
/// Android hands a custom-scheme link to the ALREADY-RUNNING activity when the
/// app is in the foreground, and Flutter surfaces that as `RouteSettings`
/// instead of a link-stream event. Without this the handoff waits out its
/// timeout while holding a perfectly valid code - observed with a code that
/// arrived 10s after sign-in and was ignored.
///
/// No-op when no handoff is in flight (a stale link, or a cold start where the
/// stream already handled it).
void completePendingHandoff(Uri uri) {
  final code = handoffCodeFrom(uri);
  final pending = _pendingHandoff;
  if (code == null || pending == null || pending.isCompleted) return;
  // ignore: avoid_print
  print('[App] handoff: deep link arrived as a route; completing the flow');
  pending.complete(code);
}

/// This platform's label for device registration.
///
/// Kept in the seam so app code never imports `dart:io` (which the web build
/// cannot compile). Sentin8:Push stores it on the device row and uses it to pick
/// a provider adapter, so the values must match what the adapters accept.
String get platformLabel => Platform.isAndroid ? 'android' : 'ios';

/// Whether this build targets a native (non-browser) platform.
///
/// The landing page's Sign In / Sign Up overrides exist only for the native
/// handoff: on web the same callbacks must stay null so the shared
/// `s8.LandingPage` falls back to the address-bar OAuth redirect. The web half
/// of this seam returns false; both halves must keep identical signatures.
const bool isNativePlatform = true;

/// File holding the customer's savings goals (APP-9).
const _goalsFileName = 'savings_goals.json';

/// Read the persisted savings goals (a JSON list), or an empty list when the
/// customer has none yet.
Future<List<Map<String, dynamic>>> loadSavingsGoals() async {
  try {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/$_goalsFileName');
    if (!await file.exists()) return [];
    final text = await file.readAsString();
    final decoded = jsonDecode(text);
    if (decoded is! List) return [];
    return decoded
        .whereType<Map>()
        .map((m) => m.cast<String, dynamic>())
        .toList();
  } catch (_) {
    return [];
  }
}

/// Persist the customer's savings goals.
Future<bool> saveSavingsGoals(List<Map<String, dynamic>> goals) async {
  try {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File('${dir.path}/$_goalsFileName');
    await file.writeAsString(jsonEncode(goals));
    return true;
  } catch (_) {
    return false;
  }
}

// ── Statement download and save (APP-6) ─────────────────────────────────────
//
// The statement bytes come from the short-lived signed URL the storage service
// issues, and land in the customer's Downloads directory on the phone. The URL
// is https and short-lived; the app buffers one statement at a time (the size
// guard lives in `statement_download.dart`).

/// Fetch the bytes behind a signed URL.
///
/// Returns null on a non-2xx answer so the caller reports the failed read
/// rather than saving an error page as a statement.
Future<StatementFetchResult?> fetchSignedUrl(String url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    final response = await request.close();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.drain<void>();
      return null;
    }
    final builder = BytesBuilder(copy: false);
    await for (final chunk in response) {
      builder.add(chunk);
    }
    return StatementFetchResult(
      bytes: builder.takeBytes(),
      contentType: response.headers.contentType?.mimeType,
    );
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

/// Save a statement file to the customer's Downloads directory.
///
/// Native has no browser download shelf, so the file goes to the app's
/// external files directory (`Android/data/<package>/files/Download`), which
/// needs no runtime permission on any supported Android version and is visible
/// to the customer's file manager.
Future<StatementSaveResult> saveStatementFile({
  required String fileName,
  required Uint8List bytes,
}) async {
  try {
    final base = await getExternalStorageDirectory() ??
        await getApplicationDocumentsDirectory();
    final dir = Directory('${base.path}/Download');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$fileName');
    await file.writeAsBytes(bytes, flush: true);
    return StatementSaveResult.saved(file.path);
  } catch (e) {
    return StatementSaveResult.failed(
      'The statement could not be saved on this device.',
    );
  }
}

// ── Sidebar rail preference ──────────────────────────────────────────────
//
// Whether the customer left the sidebar collapsed. A presentation preference
// only (no tenant or credential data), stored in the app-private support dir
// beside the savings goals so the rail keeps its state across launches.
const _railFileName = 'sidebar_collapsed.txt';

/// Read the persisted sidebar-collapsed preference (false when unset).
Future<bool> loadSidebarCollapsed() async {
  try {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/$_railFileName');
    if (!await file.exists()) return false;
    return (await file.readAsString()).trim() == 'true';
  } catch (_) {
    return false;
  }
}

/// Persist the sidebar-collapsed preference.
Future<void> saveSidebarCollapsed(bool collapsed) async {
  try {
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final file = File('${dir.path}/$_railFileName');
    await file.writeAsString(collapsed.toString());
  } catch (_) {
    // Storage unavailable - the in-memory state still applies this session.
  }
}
