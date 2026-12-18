// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

// Biometric unlock and session protection (APP-8).
//
// The native activity shows the platform BiometricPrompt (with a device
// credential fallback) and sets FLAG_SECURE so the app never appears in the
// recents thumbnail or a screenshot. This file is the Dart half: a small
// MethodChannel to that activity, the lock triggers (app start, resume after
// the timeout), and the pure decision logic.
//
// On web the channel is absent: the browser has no biometric prompt and the
// session is an HttpOnly cookie, so `unlock` answers `unsupported` and the
// caller signs in normally.

import 'package:flutter/services.dart';

import 'brand_identity.g.dart';

/// How long the app may sit in the background before it locks again.
const Duration defaultLockAfter = Duration(seconds: 60);

// Namespaced by the brand application id (APP-1), the same value the
// manifest registers and the native activity builds from `packageName`.
const MethodChannel _channel = MethodChannel('$brandApplicationId/secure');

/// Whether the native side can show a biometric prompt.
Future<bool> biometricAvailable() async {
  try {
    final available = await _channel.invokeMethod<bool>('isAvailable');
    return available ?? false;
  } on MissingPluginException {
    return false;
  } catch (_) {
    return false;
  }
}

/// Show the biometric prompt (with the device-credential fallback).
///
/// Returns true when the user unlocked. Anything else - cancelled, failed,
/// unsupported (web, old Android, no enrolled biometric) - returns false so
/// the caller can fall back to signing in.
Future<bool> promptBiometricUnlock({String title = 'Unlock your bank'}) async {
  try {
    final unlocked = await _channel.invokeMethod<bool>('authenticate', {
      'title': title,
    });
    return unlocked ?? false;
  } on MissingPluginException {
    return false;
  } catch (_) {
    return false;
  }
}

/// The lock state: whether the app is locked, and when it was backgrounded.
class AppLockState {
  bool _locked = false;
  DateTime? _backgroundedAt;

  bool get locked => _locked;

  /// Called on resume: lock when the app was backgrounded for at least
  /// [lockAfter]. A first resume with no background time never locks.
  bool onResume(DateTime now, {Duration lockAfter = defaultLockAfter}) {
    final since = _backgroundedAt;
    _backgroundedAt = null;
    if (since != null && now.difference(since) >= lockAfter) {
      _locked = true;
    }
    return _locked;
  }

  /// Called when the app goes to the background.
  void onBackground(DateTime now) {
    _backgroundedAt = now;
  }

  /// Mark the app locked (app start on a restored session).
  void lock() {
    _locked = true;
  }

  /// Mark the app unlocked after a successful prompt.
  void unlock() {
    _locked = false;
  }

  /// Sign-out clears the lock: there is no session left to protect.
  void signOut() {
    _locked = false;
    _backgroundedAt = null;
  }
}

/// Whether the app should lock on resume for the given elapsed background
/// time: the pure rule the lock state applies. A session restored at app
/// start also locks (the token is on disk, not in the user's hand).
bool shouldLockAfter(Duration backgrounded,
        {Duration lockAfter = defaultLockAfter}) =>
    backgrounded >= lockAfter;

/// Whether a restored session must be unlocked before it is used. A session
/// loaded from disk is a credential at rest: it locks until the user proves
/// they are present. A session just issued by an interactive sign-in does not.
bool shouldLockOnStart({required bool sessionRestored}) => sessionRestored;
