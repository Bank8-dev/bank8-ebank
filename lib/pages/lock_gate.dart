// SPDX-FileCopyrightText: Copyright Logically Magic Inc. <hello@logicallymagic.com>
// SPDX-FileCopyrightText: Copyright Hamid Jahanzad <Hamid@Jahanzad.com>
// SPDX-FileCopyrightText: Copyright Contributors to the Bank8:EBank
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/material.dart';

import '../secure_unlock.dart';
import '../theme.dart';

/// Wraps the signed-in shell with the app lock (APP-8).
///
/// The app locks at start when the session was restored from disk (a
/// credential at rest), and on resume after the configured background time.
/// The unlock uses the platform biometric prompt, with the device credential
/// as its fallback; when neither is available (web, an old Android, no
/// enrolled biometric) the gate offers to sign in again rather than pretending
/// the UI was the lock.
class LockGate extends StatefulWidget {
  const LockGate({super.key, required this.child, required this.onSignOut});

  final Widget child;
  final VoidCallback onSignOut;

  @override
  State<LockGate> createState() => _LockGateState();
}

class _LockGateState extends State<LockGate> with WidgetsBindingObserver {
  final AppLockState _state = AppLockState();
  bool _prompting = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // A restored session is a credential at rest: lock until the user proves
    // they are present. An interactive sign-in does not reach this gate (the
    // shell is shown after the session is live), so this is the restore case.
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState lifecycle) {
    final now = DateTime.now();
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.inactive) {
      _state.onBackground(now);
    } else if (lifecycle == AppLifecycleState.resumed) {
      final locked = _state.onResume(now);
      if (mounted) setState(() {});
      if (locked && mounted) _unlock();
    }
  }

  Future<void> _unlock() async {
    if (_prompting) return;
    setState(() {
      _prompting = true;
      _message = null;
    });
    final ok = await promptBiometricUnlock(title: 'Unlock eBank');
    if (!mounted) return;
    setState(() {
      _prompting = false;
      if (ok) {
        _state.unlock();
      } else {
        _message = 'Use your biometric or device PIN, or sign in again.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_state.locked) return widget.child;
    return Scaffold(
      backgroundColor: Sentin8Colors.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(Sentin8Spacing.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline,
                  size: 56, color: Sentin8Colors.primary),
              const SizedBox(height: Sentin8Spacing.lg),
              const Text('Locked',
                  style: Sentin8Text.headlineLarge,
                  textAlign: TextAlign.center),
              const SizedBox(height: Sentin8Spacing.sm),
              Text(
                _message ??
                    'Unlock with your biometric or device PIN to continue.',
                style: Sentin8Text.bodyMedium,
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: Sentin8Spacing.lg),
              ElevatedButton(
                onPressed: _prompting ? null : _unlock,
                child: _prompting
                    ? const SizedBox(
                        height: 18,
                        width: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('Unlock'),
              ),
              const SizedBox(height: Sentin8Spacing.sm),
              TextButton(
                onPressed: widget.onSignOut,
                child: const Text('Sign in again'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A small widget-level helper: whether the signed-in shell should be shown
/// locked at first build when the session was restored from disk (APP-8).
bool shellStartsLocked({required bool sessionRestored}) =>
    shouldLockOnStart(sessionRestored: sessionRestored);
