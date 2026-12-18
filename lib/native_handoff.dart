// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Native session handoff (WS1) - the client half.
//
// WHY THIS EXISTS
// ---------------
// On web the browser owns the session cookie. Native has no cookie jar, so the
// identity has to cross from a browser tab into the app exactly once, as an
// opaque bearer token. The BFF already implements its half
// (`sentin8-bff/src/native_session.rs`, `docs/01-bff-native-session.md`); this
// file is the app half, and until it existed the app could bootstrap but could
// never sign in - which is why the Android suite could only assert "the host
// answers".
//
// THE FLOW
// --------
//   1. app  --POST /auth/native/start {device_id, challenge, ...}-->  BFF
//      challenge = base64url(sha256(SPKI of the device key))
//   2. app opens `authorize_url` in the SYSTEM browser (Custom Tab). The user
//      signs in there; the app never sees their password.
//   3. Auth --302 /auth/callback--> BFF, which mints a handoff code and
//      --302 com.bank8.ebank:/oauth2redirect?handoff=<code>--> the OS.
//   4. app captures the deep link, then
//      --POST /auth/native/exchange {handoff, device_id, public_key, proof}-->
//      BFF, where proof is an ECDSA P-256 signature over the handoff code.
//   5. BFF verifies the key matches the one committed to at step 1 AND the
//      signature verifies, then returns the session token.
//
// WHAT IS DELIBERATELY NOT HERE
//   * No password handling - the credential stays in the browser.
//   * No refresh logic - the BFF session is the credential; re-handoff is the
//     recovery path.
//   * No Keystore sealing of the device key yet. It lives in a plain file, like
//     the enrolled origin (see `platform_io.dart`). WS4 replaces both.

import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/export.dart' as pc;

import 'brand_identity.g.dart';

/// Scheme registered in AndroidManifest.xml (`${applicationId}`, which is the
/// brand's application identifier). MUST match the BFF's redirect
/// (`SENTIN8_BFF_NATIVE_APP_SCHEME`, the same identifier).
///
/// Read from the GENERATED identity (`brand_identity.g.dart`, rendered from
/// `brand/ebank.json`) so a brand change moves the manifest, the BFF value and
/// this constant together.
const handoffScheme = brandHandoffScheme;
const handoffPath = '/oauth2redirect';

/// Result of a completed handoff.
class NativeSession {
  const NativeSession({required this.token, required this.deviceId});

  /// Opaque BFF session credential. Sent as `Authorization: Bearer <token>`.
  final String token;

  /// Stable id of this install's device key. Bound into the flow on the BFF
  /// side, so a handoff minted for another device is rejected.
  final String deviceId;
}

/// Raised when the handoff cannot be completed. The message is user-safe.
class HandoffException implements Exception {
  const HandoffException(this.message);
  final String message;

  @override
  String toString() => 'HandoffException: $message';
}

/// The device's signing key, persisted across launches.
///
/// Regenerating on every launch would invalidate every in-flight flow, and
/// would silently un-enroll the device. One key per install.
class DeviceKey {
  DeviceKey._(this._private) : _params = _curve();

  final pc.ECPrivateKey _private;
  final pc.ECCurve_prime256v1 _params;

  static pc.ECCurve_prime256v1 _curve() => pc.ECCurve_prime256v1();

  static const _fileName = 'device_key.der';

  /// Create a fresh, unpersisted key.
  ///
  /// Separate from [loadOrCreate] so the crypto and the wire format can be
  /// tested without a platform channel (path_provider is unavailable in a unit
  /// test), and so a future "re-enroll this device" can mint a key without
  /// going through the filesystem.
  static DeviceKey generate() => DeviceKey._(_generate());

  /// Load the persisted key, or create and persist one on first run.
  ///
  /// Regenerating per launch would invalidate every in-flight flow and silently
  /// un-enroll the device, so the key is one per install.
  static Future<DeviceKey> loadOrCreate() async {
    final dir = await getApplicationSupportDirectory();
    final file = File('${dir.path}/$_fileName');

    if (await file.exists()) {
      final der = await file.readAsBytes();
      if (der.length == 32) {
        try {
          return DeviceKey._(_fromD(_bigFromBytes(der)));
        } catch (_) {
          // A corrupt file is not recoverable; replace it rather than leaving
          // the app permanently unable to sign in.
        }
      }
    }

    final key = _generate();
    await file.writeAsBytes(_toBytes(key.d!, 32));
    return DeviceKey._(key);
  }

  static pc.ECPrivateKey _generate() {
    final rng = _secureRandom();
    final generator = pc.ECKeyGenerator()
      ..init(
        pc.ParametersWithRandom(pc.ECKeyGeneratorParameters(_curve()), rng),
      );
    return generator.generateKeyPair().privateKey;
  }

  /// Seed PointyCastle from the platform CSPRNG.
  ///
  /// `Random.secure()` is the only safe source for key material; PointyCastle's
  /// own `FortunaRandom()` starts seeded from the clock and must not be used
  /// bare.
  static pc.SecureRandom _secureRandom() {
    final rnd = pc.FortunaRandom();
    final seed = Uint8List(32);
    final source = Random.secure();
    for (var i = 0; i < seed.length; i++) {
      seed[i] = source.nextInt(256);
    }
    rnd.seed(pc.KeyParameter(seed));
    return rnd;
  }

  static pc.ECPrivateKey _fromD(BigInt d) => pc.ECPrivateKey(d, _curve());

  /// SEC1-uncompressed public key (65 bytes, `04 || X || Y`).
  ///
  /// The BFF verifies a signature with this directly
  /// (`VerifyingKey::from_sec1_bytes` in `native_session.rs`), so it is the
  /// SEC1 encoding, NOT an X.509 SPKI wrapper - despite the BFF naming the
  /// field `challenge` in terms of SPKI.
  Uint8List publicKeySec1() {
    final q = _params.G * _private.d!;
    final out = Uint8List(65);
    out[0] = 0x04;
    out.setRange(1, 33, _toBytes(q!.x!.toBigInteger()!, 32));
    out.setRange(33, 65, _toBytes(q.y!.toBigInteger()!, 32));
    return out;
  }

  /// base64url(sha256(publicKey)) - the value committed to at `start`.
  String challenge() {
    final digest = sha256.convert(publicKeySec1());
    return base64UrlEncode(digest.bytes).replaceAll('=', '');
  }

  /// Stable, non-secret device identifier.
  String get deviceId => sha256.convert(publicKeySec1()).toString();

  /// ECDSA P-256 signature over [message], DER-encoded.
  ///
  /// The BFF accepts DER or raw (it tries `from_der` then `from_slice`); DER is
  /// what every other implementation emits, so DER is what we send.
  Uint8List sign(Uint8List message) {
    final signer =
        pc.ECDSASigner(pc.SHA256Digest(), pc.HMac(pc.SHA256Digest(), 64))
          ..init(true, pc.PrivateKeyParameter<pc.ECPrivateKey>(_private));
    final sig = signer.generateSignature(message) as pc.ECSignature;

    final body = <int>[..._derInteger(sig.r), ..._derInteger(sig.s)];
    return Uint8List.fromList([0x30, ..._derLength(body.length), ...body]);
  }

  static List<int> _derInteger(BigInt v) {
    var bytes = _toBytes(v, 33);
    // Strip redundant leading zeros, then re-add one if the high bit is set
    // (DER INTEGERs are signed).
    while (bytes.length > 1 && bytes[0] == 0 && (bytes[1] & 0x80) == 0) {
      bytes = bytes.sublist(1);
    }
    if ((bytes[0] & 0x80) != 0) bytes = Uint8List.fromList([0, ...bytes]);
    return [0x02, ..._derLength(bytes.length), ...bytes];
  }

  static List<int> _derLength(int n) => n < 0x80 ? [n] : [0x81, n];

  static Uint8List _toBytes(BigInt v, int width) {
    final hex = v.toRadixString(16).padLeft(width * 2, '0');
    final out = Uint8List(width);
    for (var i = 0; i < width; i++) {
      out[i] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
    }
    return out;
  }

  static BigInt _bigFromBytes(Uint8List bytes) {
    var v = BigInt.zero;
    for (final b in bytes) {
      v = (v << 8) | BigInt.from(b);
    }
    return v;
  }
}

/// Client for the BFF's native handoff endpoints.
class HandoffClient {
  HandoffClient({required this.bffBaseUrl, required this.deviceName});

  /// App-instance BFF, e.g. `https://bff.bank8-ebank.{env}.{org}.{domain}`.
  final String bffBaseUrl;
  final String deviceName;

  /// Step 1: ask the BFF to open a flow. Returns the URL to open in a browser.
  ///
  /// The browser must be the system browser, not an in-app WebView: the flow
  /// relies on the OS delivering the custom-scheme redirect back to us, and a
  /// WebView would swallow it.
  Future<String> start(DeviceKey key) async {
    final body = jsonEncode({
      'device_id': await _deviceId(key),
      'device_name': deviceName,
      'platform': Platform.operatingSystem,
      'challenge': key.challenge(),
    });

    final resp = await _post('/auth/native/start', body);
    final json = jsonDecode(resp) as Map<String, dynamic>;
    final url = json['authorize_url'] as String?;
    if (url == null || url.isEmpty) {
      throw const HandoffException('the bank did not return a sign-in link');
    }
    return url;
  }

  /// Step 4: redeem the deep-linked [handoff] code for a session token.
  Future<NativeSession> exchange(DeviceKey key, String handoff) async {
    final deviceId = await _deviceId(key);
    final publicKey = key.publicKeySec1();
    final proof = key.sign(Uint8List.fromList(utf8.encode(handoff)));

    final body = jsonEncode({
      'handoff': handoff,
      'device_id': deviceId,
      'public_key': _b64url(publicKey),
      'proof': _b64url(proof),
    });

    final resp = await _post('/auth/native/exchange', body);
    final json = jsonDecode(resp) as Map<String, dynamic>;
    final token = json['session_token'] as String?;
    if (token == null || token.isEmpty) {
      throw const HandoffException('the bank did not return a session');
    }
    return NativeSession(token: token, deviceId: deviceId);
  }

  /// `device_id` is the hex SHA-256 of the public key: stable across launches,
  /// and never reveals key material.
  Future<String> _deviceId(DeviceKey key) async {
    if (key.deviceId.isNotEmpty) return key.deviceId;
    return sha256.convert(key.publicKeySec1()).toString();
  }

  Future<String> _post(String path, String body) async {
    // Deliberately logged: a failed handoff is otherwise silent (the UI shows a
    // generic message), and every earlier diagnosis of this flow needed these
    // lines.
    // ignore: avoid_print
    print('[App] handoff POST $bffBaseUrl$path');
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('$bffBaseUrl$path'));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      req.write(body);
      final resp = await req.close();
      final text = await resp.transform(const Utf8Decoder()).join();
      if (resp.statusCode != HttpStatus.ok) {
        // ignore: avoid_print
        print('[App] handoff POST $path -> ${resp.statusCode}: $text');
        throw HandoffException(
          'the bank rejected the sign-in (${resp.statusCode})',
        );
      }
      // ignore: avoid_print
      print('[App] handoff POST $path -> ${resp.statusCode}');
      return text;
    } finally {
      client.close();
    }
  }

  static String _b64url(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');
}

/// Extract the handoff code from a `com.bank8.ebank:/oauth2redirect?handoff=`
/// URI, or null when the link is not a handoff.
///
/// Tolerant on purpose: the BFF emits ONE slash (`:/oauth2redirect`), which most
/// URI parsers are happy with but which is easy to break by "fixing" it to
/// `://`. Both are accepted so a future change on either side does not silently
/// produce an unparseable link.
String? handoffCodeFrom(Uri uri) {
  // TWO SHAPES reach this function, and both are the same callback:
  //
  //   com.bank8.ebank:/oauth2redirect?handoff=...   (the OS deep link)
  //   /oauth2redirect?handoff=...                   (Flutter's warm-start route)
  //
  // Android hands a custom-scheme intent to the ALREADY-RUNNING activity and
  // Flutter surfaces it as a route name, which has no scheme. Requiring the
  // scheme dropped exactly that case, so a code that had arrived was ignored
  // and the handoff waited out its timeout.
  final hasScheme = uri.scheme == handoffScheme;
  final isBareRoute = uri.scheme.isEmpty && uri.path.contains('oauth2redirect');
  if (!hasScheme && !isBareRoute) return null;

  final path = uri.path.isEmpty ? uri.host : uri.path;
  if (!path.contains('oauth2redirect')) return null;
  final code = uri.queryParameters['handoff'];
  return (code == null || code.isEmpty) ? null : code;
}
