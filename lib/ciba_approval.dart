// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// CIBA approval from the customer's DEVICE.
//
// This is the point of CIBA. When a teller asks for access, the
// authentication request goes to the customer's own device and they approve or
// deny it there - the teller's browser never sees the customer's credentials.
//
// HOW THE REQUEST REACHES US
// --------------------------
// The OP's `decoupled_device` delivery (the default) queues a Post notification
// containing the `auth_req_id` and a verification URI
// (`sentin8-auth/src/ciba.rs`). The app already reads that inbox
// (`GET /proxy/post/v1/messages?mine=true`), so a CIBA request arrives as an
// ordinary message and this file turns it into an Approve/Deny surface.
//
// WHY THERE IS NO PUSH DEPENDENCY HERE
// ------------------------------------
// Delivery to the notification shade is Post's `push` channel, which is still a
// stub (`sentin8-post/src/inbox_relay.rs`). Approval does NOT depend on it: the
// inbox pull is enough. Push only makes the request PROMPT - the user sees it
// without opening the app. Keeping approval independent of push means CIBA is
// testable today, and adding FCM later changes nothing here.
//
// APPROVAL AUTHORITY
// ------------------
// `POST /v1/ciba/approve` derives the approving user from the SESSION (cookie
// or Bearer) - the request body's user_id is ignored. So the security boundary
// is the session, not a token in the message. A stolen auth_req_id alone cannot
// approve anything, which is why parsing it out of a message body is safe.

import 'dart:convert';

/// A CIBA request lifted out of a Post message.
class CibaRequest {
  const CibaRequest({
    required this.authReqId,
    required this.bindingMessage,
    required this.verificationUri,
  });

  /// The OP's authorization request id.
  final String authReqId;

  /// What the teller is doing, shown verbatim to the customer.
  ///
  /// OIDC CIBA requires a binding message precisely so the customer can tell a
  /// legitimate request from one they did not expect.
  final String bindingMessage;

  /// Staff-shareable link (assisted_link delivery only); empty otherwise.
  final String verificationUri;

  /// Post's `auth.ciba.request` message type.
  static const messageType = 'auth.ciba.request';

  /// Extract a CIBA request from a Post message, or null when it is not one.
  ///
  /// Tolerant of shape: Post may deliver `metadata` as a JSON object or as a
  /// JSON string depending on how the producer serialised it, so both are
  /// accepted rather than silently failing to find the request.
  static CibaRequest? fromMessage(Map<String, dynamic> msg) {
    final type = (msg['message_type'] ?? msg['type'] ?? '').toString();
    if (type != messageType) return null;

    final metadata = _asMap(msg['metadata']);
    final id = (metadata?['auth_req_id'] ?? '').toString();
    if (id.isEmpty) return null;

    return CibaRequest(
      authReqId: id,
      bindingMessage: (metadata?['binding_message'] ?? '').toString(),
      verificationUri: (metadata?['verification_uri'] ?? '').toString(),
    );
  }

  static Map<String, dynamic>? _asMap(Object? v) {
    if (v is Map<String, dynamic>) return v;
    if (v is Map) return v.map((k, val) => MapEntry(k.toString(), val));
    if (v is String && v.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(v);
        if (decoded is Map<String, dynamic>) return decoded;
      } catch (_) {
        // Not JSON - treat as absent rather than throwing inside a list build.
      }
    }
    return null;
  }
}

/// Outcome of an approval attempt.
enum CibaApprovalOutcome { approved, denied, failed }

/// Calls `POST /v1/ciba/approve` on the customer Auth.
///
/// Kept as a small function so the UI stays a view and the logic is unit
/// testable without a widget tree.
///
/// CAN A CUSTOMER APP USE THIS? Not through its own BFF. That endpoint lives on
/// Sentin8:Auth and derives the approver from the AUTH session, and app BFFs
/// hard-reject `/proxy/{auth,app,sys,tls}` (sentin8-bff/src/proxy.rs:120). The
/// eBank app therefore routes approval through the Auth-hosted assisted page in
/// the notification's `verification_uri` instead - see `_decide` in
/// `pages/messages_page.dart`.
///
/// The helper stays because it is transport-agnostic (the caller supplies the
/// POST) and a caller that legitimately holds an Auth session - a platform-BFF
/// route, a test fixture, a future device-bound approval grant - still uses it.
Future<CibaApprovalOutcome> submitCibaDecision({
  required Future<Object?> Function(String path, Map<String, dynamic> body)
      postJson,
  required String authReqId,
  required bool approved,
}) async {
  try {
    final resp = await postJson('/v1/ciba/approve', {
      'auth_req_id': authReqId,
      'approved': approved,
    });
    final status = _statusOf(resp);
    if (status >= 200 && status < 300) {
      return approved
          ? CibaApprovalOutcome.approved
          : CibaApprovalOutcome.denied;
    }
    // Log the status and body: the UI can only show a generic line, and
    // without this a 401 (expired session), a 403 (CSRF/scope) and a 404
    // (expired auth_req_id) are indistinguishable from "it just failed".
    // ignore: avoid_print
    print('[App] ciba approve failed: status=$status body=${_bodyOf(resp)}');
    return CibaApprovalOutcome.failed;
  } catch (e) {
    // ignore: avoid_print
    print('[App] ciba approve threw: $e');
    return CibaApprovalOutcome.failed;
  }
}

/// Best-effort body of whatever the transport returned, for the log line.
String _bodyOf(Object? resp) {
  try {
    final dynamic d = resp;
    final data = d.data ?? d.body;
    return data?.toString() ?? '';
  } catch (_) {
    return '';
  }
}

/// Extract an HTTP status from whatever the transport returned.
///
/// The app's `ApiResponse` and the SDK's `BffResponse` are different types; the
/// only thing shared is a numeric `statusCode`. Duck-typing here keeps this
/// helper usable from both without importing either.
int _statusOf(Object? resp) {
  if (resp == null) return 0;
  try {
    final dynamic d = resp;
    final s = d.statusCode;
    if (s is int) return s;
  } catch (_) {
    // fall through
  }
  return 0;
}
