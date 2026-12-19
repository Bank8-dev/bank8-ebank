package com.bank8.ebank

import android.hardware.biometrics.BiometricManager
import android.hardware.biometrics.BiometricPrompt
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/// The eBank activity.
///
/// APP-8 session protection lives here as well as in Dart: the platform
/// biometric prompt is a native dialog, and FLAG_SECURE (so the app never
/// appears in the recents thumbnail or a screenshot) is a window flag only the
/// activity can set.
///
/// The platform BiometricPrompt's allowed-authenticator API
/// (`BiometricManager.Authenticators`, `setAllowedAuthenticators`) landed in
/// API 30, which is below the app's minSdk 26 but above the floor a device in
/// the field can be on. On API < 30 the prompt is not offered: `isAvailable`
/// answers false and the Dart layer offers signing in again rather than
/// pretending the UI was the lock.
class MainActivity : FlutterActivity() {
    // Namespaced by the application id (brand data, APP-1): the Dart side
    // builds the same name from `brandApplicationId`. Read lazily:
    // `Context.packageName` is only available once the activity is attached,
    // and a property initialiser runs before that.
    private val channelName by lazy { "$packageName/secure" }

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
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val manager = getSystemService(BiometricManager::class.java) ?: return false
        // BIOMETRIC_STRONG is what the platform BiometricPrompt accepts; the
        // device credential (PIN/pattern/password) is the fallback the prompt
        // is allowed to use.
        val error = manager.canAuthenticate(
            BiometricManager.Authenticators.BIOMETRIC_STRONG or
                BiometricManager.Authenticators.DEVICE_CREDENTIAL,
        )
        return error == BiometricManager.BIOMETRIC_SUCCESS
    }

    /// Show the platform biometric prompt. The answer is a boolean: true when
    /// the prompt succeeded, false when the user cancelled or the prompt
    /// failed (Dart then offers the device credential / sign-in).
    private fun authenticate(title: String, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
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
            CancellationSignal(),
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
