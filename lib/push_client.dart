// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Device registration and notification delivery for Sentin8:Push.
//
// THE TWO HALVES
// --------------
//   1. REGISTER - `POST /v1/devices` tells push this install exists, so a
//      delivery to this user reaches this device. An SSE-only client sends no
//      provider or token: it is registered so the server knows it is a device,
//      and it receives live deliveries over the stream.
//   2. LISTEN - `GET /subscribe` is the live transport. Each `notification`
//      event carries the payload, which this client renders as a LOCAL
//      notification so it appears in the shade whether the app is foreground or
//      background.
//
// WHY LOCAL NOTIFICATIONS
// -----------------------
// The delivery arrived over our own SSE stream, so there is no OS push message to
// display. Raising a local notification from the received event is what makes the
// alert visible to the user (and therefore assertable by Patrol's notification
// shade check) on every platform, with no provider credential.
//
// A provider (APNs/FCM) is only involved when the process is not running at all,
// which is a server-side decision the client does not make.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// A notification as delivered by Sentin8:Push.
class PushNotification {
  const PushNotification({
    required this.notificationId,
    required this.title,
    required this.body,
    this.deepLink,
  });

  /// Sentin8:Post message id.
  final String notificationId;

  /// Shade heading.
  final String title;

  /// Shade body.
  final String body;

  /// What tapping opens, for example a CIBA request.
  final String? deepLink;

  /// Parse the JSON the push service sends.
  ///
  /// Returns null for anything unrecognised rather than throwing: a malformed
  /// event must not kill the stream and silently stop all future deliveries.
  static PushNotification? tryParse(String data) {
    try {
      final json = jsonDecode(data);
      if (json is! Map<String, dynamic>) return null;
      final id = json['notification_id'];
      if (id is! String || id.isEmpty) return null;
      return PushNotification(
        notificationId: id,
        title: (json['title'] as String?) ?? 'Notification',
        body: (json['body'] as String?) ?? '',
        deepLink: json['deep_link'] as String?,
      );
    } catch (_) {
      return null;
    }
  }
}

/// Registers this device and turns delivered events into local notifications.
class PushClient {
  PushClient({
    required this.baseUrl,
    required this.deviceId,
    FlutterLocalNotificationsPlugin? plugin,
  }) : _plugin = plugin ?? FlutterLocalNotificationsPlugin();

  /// The app instance origin, which routes `/v1/*` to Sentin8:Push.
  final String baseUrl;

  /// Stable id for this install.
  final String deviceId;

  final FlutterLocalNotificationsPlugin _plugin;
  bool _initialised = false;

  /// Prepare the local-notification channel.
  ///
  /// Android needs an explicit channel below API 33 and a permission request at
  /// 33+; iOS needs an authorisation prompt. Both are done here so a caller only
  /// has one setup step.
  Future<void> initialise() async {
    if (_initialised) return;
    const android = AndroidInitializationSettings('@mipmap/ic_launcher');
    const ios = DarwinInitializationSettings();
    // v23 takes named parameters; the older positional form is gone.
    await _plugin.initialize(
      settings: const InitializationSettings(android: android, iOS: ios),
    );

    if (Platform.isAndroid) {
      final androidImpl = _plugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      await androidImpl?.createNotificationChannel(
        const AndroidNotificationChannel(
          _channelId,
          'Bank8 alerts',
          description: 'Sign-in approvals and security notifications',
          importance: Importance.high,
        ),
      );
      // API 33+ requires an explicit grant. A denial is not fatal: the app still
      // works, the alert just is not shown in the shade.
      await androidImpl?.requestNotificationsPermission();
    } else if (Platform.isIOS) {
      await _plugin
          .resolvePlatformSpecificImplementation<
              IOSFlutterLocalNotificationsPlugin>()
          ?.requestPermissions(alert: true, badge: true, sound: true);
    }
    _initialised = true;
  }

  /// Register (or refresh) this device with Sentin8:Push.
  ///
  /// Returns true on success. An SSE-only registration sends neither `provider`
  /// nor `token_ref`, because those exist only for the device-push path used when
  /// the app is not running.
  Future<bool> register({
    required String sessionToken,
    String platform = 'android',
  }) async {
    final client = HttpClient();
    try {
      final req = await client.postUrl(Uri.parse('$baseUrl/v1/devices'));
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      req.headers
          .set(HttpHeaders.authorizationHeader, 'Bearer $sessionToken');
      req.write(
        jsonEncode({
          'device_id': deviceId,
          'platform': platform,
          'app_version': '1.0.0',
        }),
      );
      final resp = await req.close();
      final body = await resp.transform(const Utf8Decoder()).join();
      if (resp.statusCode != HttpStatus.ok) {
        // ignore: avoid_print
        print('[Push] register failed ${resp.statusCode}: $body');
        return false;
      }
      return true;
    } catch (e) {
      // ignore: avoid_print
      print('[Push] register error: $e');
      return false;
    } finally {
      client.close();
    }
  }

  /// Show a notification in the shade (or the banner on iOS).
  Future<void> show(PushNotification n) async {
    await initialise();
    const android = AndroidNotificationDetails(
      _channelId,
      'Bank8 alerts',
      channelDescription: 'Sign-in approvals and security notifications',
      importance: Importance.high,
      priority: Priority.high,
    );
    const ios = DarwinNotificationDetails();
    await _plugin.show(
      id: n.notificationId.hashCode & 0x7fffffff,
      title: n.title,
      body: n.body,
      notificationDetails: const NotificationDetails(android: android, iOS: ios),
      payload: n.deepLink,
    );
  }

  static const _channelId = 'bank8_alerts';
}

/// Consume Sentin8:Push's SSE stream and surface each event.
///
/// A hand-rolled parser rather than an EventSource package: the frame format is
/// `event: <name>` / `data: <json>` and the app already speaks SSE elsewhere in
/// the fleet, so a dependency would buy nothing. The parser tolerates comment
/// frames (the server's keep-alive) and ignores unknown events so a future
/// addition cannot break this client.
class PushSseClient {
  PushSseClient({required this.baseUrl, required this.sessionToken});

  final String baseUrl;
  final String sessionToken;

  /// Connect and invoke [onNotification] per delivery.
  ///
  /// Returns when the connection closes. Reconnection is the caller's decision:
  /// a single long-lived reconnect loop here would keep running after sign-out.
  Future<void> listen({
    required void Function(PushNotification) onNotification,
    void Function(Object)? onError,
  }) async {
    final client = HttpClient();
    try {
      final req = await client.getUrl(Uri.parse('$baseUrl/subscribe'));
      req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      req.headers
          .set(HttpHeaders.authorizationHeader, 'Bearer $sessionToken');
      final resp = await req.close();
      if (resp.statusCode != HttpStatus.ok) {
        onError?.call(StateError('subscribe ${resp.statusCode}'));
        return;
      }

      var event = '';
      final data = StringBuffer();
      await for (final line
          in resp.transform(utf8.decoder).transform(const LineSplitter())) {
        if (line.isEmpty) {
          // Frame boundary.
          if (event == 'notification' && data.isNotEmpty) {
            final n = PushNotification.tryParse(data.toString());
            if (n != null) onNotification(n);
          }
          event = '';
          data.clear();
          continue;
        }
        // Keep-alive comments start with ':'.
        if (line.startsWith(':')) continue;
        if (line.startsWith('event:')) {
          event = line.substring(6).trim();
        } else if (line.startsWith('data:')) {
          data.write(line.substring(5).trim());
        }
      }
    } catch (e) {
      onError?.call(e);
    } finally {
      client.close();
    }
  }
}
