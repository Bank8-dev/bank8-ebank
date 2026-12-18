package com.bank8.ebank

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// The eBank activity.
///
/// APP-8 session protection lives here as well as in Dart: the platform
/// biometric prompt is a native dialog, and FLAG_SECURE (so the app never
/// appears in the recents thumbnail or a screenshot) is a window flag only the
/// activity can set. On API < 28, where the platform BiometricPrompt does not
/// exist, unlock answers `unsupported` and the Dart layer falls back to the
/// device credential / sign-in.
class MainActivity : FlutterActivity() {
    private val channelName = "com.bank8.ebank/secure"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A banking screen must never show in the recents thumbnail (APP-8).
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(biometricAvailable())
                    "authenticate" -> {
                        val title = call.argument<String>("title") ?: "Unlock eBank"
                        authenticate(title, result)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /// Whether the platform can show a biometric prompt on this device.
    private fun biometricAvailable(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) return false
        val manager = getSystemService(BiometricManager::class.java) ?: return false
        // The platform BiometricPrompt accepts BIOMETRIC_STRONG (the only
        // authenticator type the platform API exposes for BiometricPrompt).
        val error = manager.canAuthenticate(BiometricManager.Authenticators.BIOMETRIC_STRONG)
        return error == BiometricManager.BIOMETRIC_SUCCESS
    }

    /// Show the platform biometric prompt. The answer is a boolean: true when
    /// the prompt succeeded, false when the user cancelled or the prompt
    /// failed (Dart then offers the device credential / sign-in).
    private fun authenticate(title: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P) {
            result.success(false)
            return
        }
        val executor = mainExecutor
        val prompt = BiometricPrompt.Builder(this)
            .setTitle(title)
            .setDescription("Unlock your session with your biometric")
            .setAllowedAuthenticators(
                BiometricManager.Authenticators.BIOMETRIC_STRONG or
                    BiometricManager.Authenticators.DEVICE_CREDENTIAL,
            )
            .build()
        prompt.authenticate(
            android.os.CancellationSignal(),
            executor,
            object : BiometricPrompt.AuthenticationCallback() {
                override fun onAuthenticationSucceeded(
                    authResult: BiometricPrompt.AuthenticationResult,
                ) {
                    result.success(true)
                }

                override fun onAuthenticationError(errorCode: Int, errString: CharSequence) {
                    // User cancelled, or the prompt could not be shown: the
                    // Dart layer falls back to the device credential / sign-in.
                    result.success(false)
                }

                override fun onAuthenticationFailed() {
                    // A single failed attempt; the prompt stays up for a retry.
                }
            },
        )
    }
}
