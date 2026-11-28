// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-License-Identifier: Apache-2.0

// Unit tests for the push client's wire parsing.
//
// These pin the CONTRACT with Sentin8:Push: the JSON field names the deliver
// handler writes, and the SSE frame format the subscribe stream emits. Both are
// cheap to break and expensive to notice, because a mismatch shows up as "no
// notification appeared" with no error anywhere.

import 'package:flutter_test/flutter_test.dart';

import 'package:ebank/push_client.dart';

void main() {
  group('PushNotification.tryParse', () {
    test('parses the payload the deliver handler sends', () {
      // Exactly the shape PushPayload serialises in sentin8-push.
      final n = PushNotification.tryParse(
        '{"notification_id":"msg-1","title":"Approve sign-in request",'
        '"body":"A teller is requesting access","deep_link":"bank8://ciba/1"}',
      );

      expect(n, isNotNull);
      expect(n!.notificationId, 'msg-1');
      expect(n.title, 'Approve sign-in request');
      expect(n.body, 'A teller is requesting access');
      expect(n.deepLink, 'bank8://ciba/1');
    });

    test('tolerates a missing deep link', () {
      final n = PushNotification.tryParse(
        '{"notification_id":"m","title":"t","body":"b"}',
      );
      expect(n, isNotNull);
      expect(n!.deepLink, isNull);
    });

    test('rejects a payload with no notification_id', () {
      // Without the id the client cannot dedupe or open the record, so dropping
      // it is better than showing an alert that goes nowhere.
      expect(PushNotification.tryParse('{"title":"t","body":"b"}'), isNull);
      expect(PushNotification.tryParse('{"notification_id":""}'), isNull);
    });

    test('returns null rather than throwing on malformed JSON', () {
      // A throw here would escape into the stream loop and stop every future
      // delivery, which is far worse than skipping one bad frame.
      expect(PushNotification.tryParse('{not json'), isNull);
      expect(PushNotification.tryParse(''), isNull);
      expect(PushNotification.tryParse('[]'), isNull);
    });

    test('falls back for a missing title', () {
      final n = PushNotification.tryParse('{"notification_id":"m"}');
      expect(n, isNotNull);
      expect(n!.title, isNotEmpty);
    });
  });

  group('SSE frame parsing', () {
    /// The frame loop the client runs, extracted so it can be tested without a
    /// live socket. Mirrors PushSseClient.listen's body exactly.
    List<PushNotification> parseFrames(List<String> lines) {
      final out = <PushNotification>[];
      var event = '';
      final data = StringBuffer();
      for (final line in lines) {
        if (line.isEmpty) {
          if (event == 'notification' && data.isNotEmpty) {
            final n = PushNotification.tryParse(data.toString());
            if (n != null) out.add(n);
          }
          event = '';
          data.clear();
          continue;
        }
        if (line.startsWith(':')) continue;
        if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          data.write(line.substring(5).trim());
        }
      }
      return out;
    }

    test('extracts one delivery from a well-formed frame', () {
      final got = parseFrames([
        'event: notification',
        'data: {"notification_id":"m1","title":"t","body":"b"}',
        '',
      ]);
      expect(got, hasLength(1));
      expect(got.single.notificationId, 'm1');
    });

    test('ignores keep-alive comment frames', () {
      // The server sends a ':' comment every 15s to defeat idle timeouts; a
      // parser that treated it as a frame boundary would emit empty alerts.
      final got = parseFrames([
        ': keep-alive',
        '',
        'event: notification',
        'data: {"notification_id":"m2","title":"t","body":"b"}',
        '',
      ]);
      expect(got, hasLength(1));
      expect(got.single.notificationId, 'm2');
    });

    test('handles two deliveries in one stream', () {
      final got = parseFrames([
        'event: notification',
        'data: {"notification_id":"a","title":"t","body":"b"}',
        '',
        'event: notification',
        'data: {"notification_id":"b","title":"t","body":"b"}',
        '',
      ]);
      expect(got.map((n) => n.notificationId), ['a', 'b']);
    });

    test('ignores an unknown event name', () {
      // A future server-side addition must not be rendered as a notification.
      final got = parseFrames([
        'event: heartbeat',
        'data: {"notification_id":"x"}',
        '',
      ]);
      expect(got, isEmpty);
    });

    test('skips a notification frame with a bad payload but keeps going', () {
      final got = parseFrames([
        'event: notification',
        'data: {broken',
        '',
        'event: notification',
        'data: {"notification_id":"good","title":"t","body":"b"}',
        '',
      ]);
      expect(got, hasLength(1));
      expect(got.single.notificationId, 'good');
    });
  });
}
