// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-License-Identifier: Apache-2.0

// Unit tests for lifting a CIBA request out of a Post message.
//
// These pin the CONTRACT with the OP's notification, which is the fragile part:
// the producer is Rust (`sentin8-auth/src/ciba.rs`) and the consumer is Dart, so
// a rename or a serialisation change shows up here rather than as a silently
// empty Approve button on a device.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/ciba_approval.dart';

void main() {
  /// Exactly what the OP emits (see `emit_post_notification` in ciba.rs).
  Map<String, dynamic> message({
    Object? metadata,
    Object? messageType = 'auth.ciba.request',
  }) =>
      {
        'id': 'msg-1',
        'message_type': messageType,
        'metadata': metadata,
      };

  group('CibaRequest.fromMessage', () {
    test('extracts auth_req_id and binding_message', () {
      final r = CibaRequest.fromMessage(message(
        metadata: {
          'auth_req_id': 'areq-123',
          'binding_message': 'Teller Bob requests access',
          'verification_uri': 'https://auth.example/ciba/assisted/areq-123',
        },
      ));

      expect(r, isNotNull);
      expect(r!.authReqId, 'areq-123');
      expect(r.bindingMessage, 'Teller Bob requests access');
      expect(r.verificationUri, 'https://auth.example/ciba/assisted/areq-123');
    });

    test('accepts metadata delivered as a JSON string', () {
      // Post can serialise the column as text; a strict Map-only read would
      // find nothing and the customer would see a plain message with no action.
      final r = CibaRequest.fromMessage(message(
        metadata: jsonEncode({
          'auth_req_id': 'areq-456',
          'binding_message': 'Access requested',
        }),
      ));

      expect(r, isNotNull);
      expect(r!.authReqId, 'areq-456');
    });

    test('ignores messages that are not CIBA requests', () {
      expect(
        CibaRequest.fromMessage(message(
          messageType: 'transaction',
          metadata: {'auth_req_id': 'areq-1'},
        )),
        isNull,
        reason: 'only auth.ciba.request carries an approval action',
      );
    });

    test('returns null when auth_req_id is missing', () {
      expect(
        CibaRequest.fromMessage(message(metadata: {'binding_message': 'x'})),
        isNull,
        reason: 'without an auth_req_id there is nothing to approve',
      );
    });

    test('returns null when metadata is absent', () {
      expect(CibaRequest.fromMessage(message()), isNull);
    });

    test('returns null rather than throwing on malformed JSON metadata', () {
      // A throw here would break the whole messages list build.
      expect(
        CibaRequest.fromMessage(message(metadata: '{not json')),
        isNull,
      );
    });
  });

  group('submitCibaDecision', () {
    test('maps a 200 to approved', () async {
      final outcome = await submitCibaDecision(
        postJson: (path, body) async {
          expect(path, '/v1/ciba/approve');
          expect(body['auth_req_id'], 'areq-1');
          expect(body['approved'], isTrue);
          return _FakeResp(200);
        },
        authReqId: 'areq-1',
        approved: true,
      );
      expect(outcome, CibaApprovalOutcome.approved);
    });

    test('maps a 200 with approved:false to denied', () async {
      final outcome = await submitCibaDecision(
        postJson: (path, body) async {
          expect(body['approved'], isFalse);
          return _FakeResp(200);
        },
        authReqId: 'areq-1',
        approved: false,
      );
      expect(outcome, CibaApprovalOutcome.denied);
    });

    test('maps a non-2xx to failed, not to a false success', () async {
      // A 401 here is the common case (expired session). Reporting "approved"
      // would leave the teller waiting for a delegation that never lands.
      final outcome = await submitCibaDecision(
        postJson: (_, __) async => _FakeResp(401),
        authReqId: 'areq-1',
        approved: true,
      );
      expect(outcome, CibaApprovalOutcome.failed);
    });

    test('maps a transport exception to failed', () async {
      final outcome = await submitCibaDecision(
        postJson: (_, __) async => throw Exception('offline'),
        authReqId: 'areq-1',
        approved: true,
      );
      expect(outcome, CibaApprovalOutcome.failed);
    });
  });
}

class _FakeResp {
  _FakeResp(this.statusCode);
  final int statusCode;
}
