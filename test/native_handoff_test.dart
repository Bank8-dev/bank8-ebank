// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Unit tests for the native handoff client.
//
// These do NOT talk to a BFF. They pin the WIRE FORMAT the BFF expects, because
// every one of these is silent when wrong: the request is well-formed JSON, the
// server answers 401, and the app shows "sign-in failed" with no clue why.
//
// The contract being pinned (sentin8-bff/src/native_session.rs):
//   * public_key = SEC1 uncompressed (65 bytes, 0x04 || X || Y), base64url
//   * challenge  = base64url(sha256(public_key))
//   * proof      = ECDSA P-256 DER signature over the handoff code as UTF-8
//   * the key in `exchange` must hash to the challenge committed to at `start`

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/export.dart' as pc;

import 'package:ebank/native_handoff.dart';

void main() {
  group('DeviceKey', () {
    test('public key is SEC1-uncompressed (65 bytes, 0x04 prefix)', () async {
      // DeviceKey is only reachable via loadOrCreate (it touches disk), so the
      // shape is asserted through the value it exposes for the wire.
      final key = DeviceKey.generate();
      final pub = key.publicKeySec1();

      expect(pub.length, 65,
          reason: 'SEC1 uncompressed is 1 + 32 + 32; the BFF calls '
              'VerifyingKey::from_sec1_bytes, which rejects anything else');
      expect(pub[0], 0x04, reason: 'uncompressed point prefix');
    });

    test('challenge is base64url(sha256(public key)), 43 chars unpadded',
        () async {
      final key = DeviceKey.generate();
      final expected =
          base64UrlEncode(sha256.convert(key.publicKeySec1()).bytes)
              .replaceAll('=', '');

      expect(key.challenge(), expected);
      expect(key.challenge().length, 43,
          reason: 'sha256 is 32 bytes -> 43 base64 chars unpadded. The BFF '
              'enforces exactly 32 decoded bytes.');
      expect(key.challenge().contains('='), isFalse,
          reason: 'URL_SAFE_NO_PAD on the Rust side');
    });

    test('proof is a DER signature that verifies under the public key',
        () async {
      final key = DeviceKey.generate();
      final message = Uint8List.fromList(utf8.encode('handoff-code-abc123'));
      final proof = key.sign(message);

      // DER SEQUENCE
      expect(proof[0], 0x30, reason: 'DER SEQUENCE tag');

      final verifier = pc.ECDSASigner(pc.SHA256Digest(), null)
        ..init(
          false,
          pc.PublicKeyParameter<pc.ECPublicKey>(_publicKeyOf(key)),
        );
      final ok = verifier.verifySignature(message, _parseDer(proof));
      expect(ok, isTrue,
          reason: 'the BFF verifies with VerifyingKey::verify, so the bytes '
              'must be a valid P-256 signature over the raw message');
    });

    test('signature is deterministic for the same message (RFC 6979)', () async {
      final key = DeviceKey.generate();
      final message = Uint8List.fromList(utf8.encode('same-input'));

      expect(key.sign(message), key.sign(message),
          reason: 'HMAC-SHA256 deterministic k avoids the nonce-reuse footgun');
    });

    test('a different message does not verify', () async {
      final key = DeviceKey.generate();
      final proof = key.sign(Uint8List.fromList(utf8.encode('one')));

      final verifier = pc.ECDSASigner(pc.SHA256Digest(), null)
        ..init(
          false,
          pc.PublicKeyParameter<pc.ECPublicKey>(_publicKeyOf(key)),
        );

      expect(
        verifier.verifySignature(
          Uint8List.fromList(utf8.encode('two')),
          _parseDer(proof),
        ),
        isFalse,
      );
    });

    test('device id is the hex sha256 of the public key', () async {
      final key = DeviceKey.generate();
      expect(
        key.deviceId,
        sha256.convert(key.publicKeySec1()).toString(),
        reason: 'the BFF binds the flow to this id and rejects a mismatch',
      );
    });
  });

  group('handoffCodeFrom', () {
    test('extracts the code from the BFF redirect (single slash)', () {
      // Exactly what handlers.rs emits: `com.bank8.ebank:/oauth2redirect?...`
      final uri = Uri.parse('com.bank8.ebank:/oauth2redirect?handoff=deadbeef');
      expect(handoffCodeFrom(uri), 'deadbeef');
    });

    test('also accepts the double-slash form', () {
      // Not what the BFF sends today, but "fixing" the URL to `://` is the
      // obvious future edit - accept both rather than break silently.
      final uri = Uri.parse('com.bank8.ebank://oauth2redirect?handoff=deadbeef');
      expect(handoffCodeFrom(uri), 'deadbeef');
    });

    test('ignores links for other schemes', () {
      final uri = Uri.parse('https://evil.example/oauth2redirect?handoff=x');
      expect(handoffCodeFrom(uri), isNull);
    });

    test('ignores a matching scheme with no handoff parameter', () {
      final uri = Uri.parse('com.bank8.ebank:/oauth2redirect');
      expect(handoffCodeFrom(uri), isNull);
    });

    test('ignores an empty handoff parameter', () {
      final uri = Uri.parse('com.bank8.ebank:/oauth2redirect?handoff=');
      expect(handoffCodeFrom(uri), isNull);
    });
  });
}

/// Rebuild the public key from the SEC1 encoding, mirroring what the BFF does.
pc.ECPublicKey _publicKeyOf(DeviceKey key) {
  final pub = key.publicKeySec1();
  final params = pc.ECCurve_prime256v1();
  final x = _big(pub.sublist(1, 33));
  final y = _big(pub.sublist(33, 65));
  return pc.ECPublicKey(params.curve.createPoint(x, y), params);
}

BigInt _big(List<int> bytes) {
  var v = BigInt.zero;
  for (final b in bytes) {
    v = (v << 8) | BigInt.from(b);
  }
  return v;
}

/// Minimal DER SEQUENCE{INTEGER,INTEGER} parser - enough to hand the parts back
/// to PointyCastle's verifier.
pc.ECSignature _parseDer(Uint8List der) {
  var i = 2; // skip 0x30 and the total length byte
  if (der[1] & 0x80 != 0) i = 2 + (der[1] & 0x7f); // long form

  int readLen(int at) => der[at] & 0x80 != 0
      ? int.parse(
          der.sublist(at + 1, at + 1 + (der[at] & 0x7f))
              .map((b) => b.toRadixString(16).padLeft(2, '0'))
              .join(),
          radix: 16,
        )
      : der[at];

  int readIntOffset(int at) => der[at] & 0x80 != 0 ? at + 1 + (der[at] & 0x7f) : at + 1;

  expect(der[i], 0x02, reason: 'first INTEGER (r)');
  final rLen = readLen(i + 1);
  final rOff = readIntOffset(i + 1);
  final r = _big(der.sublist(rOff, rOff + rLen));

  var j = rOff + rLen;
  expect(der[j], 0x02, reason: 'second INTEGER (s)');
  final sLen = readLen(j + 1);
  final sOff = readIntOffset(j + 1);
  final s = _big(der.sublist(sOff, sOff + sLen));

  return pc.ECSignature(r, s);
}
