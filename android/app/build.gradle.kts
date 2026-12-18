import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The application identity is BRAND DATA (brand/ebank.json, rendered to
// android/brand.properties by `make brand-android`). `namespace` stays the
// fixed Kotlin/Java package the sources are declared in; `applicationId` is
// what the OS installs and what the BFF's native redirect scheme names.
val brand = Properties().apply {
    val file = rootProject.file("brand.properties")
    require(file.isFile) {
        "android/brand.properties is missing - run `make brand-android` in the app root"
    }
    file.inputStream().use { load(it) }
}
val brandApplicationId: String = brand.getProperty("applicationId")

android {
    namespace = "com.bank8.ebank"
    // Pinned to 37 rather than flutter.compileSdkVersion (36): the
    // flutter_local_notifications plugin ships an AAR that declares a 37
    // minimum. Android SDKs are backward compatible, so compiling against the
    // highest required level is the documented fix and keeps Flutter's own
    // targetSdk/minSdk values untouched.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Required by flutter_local_notifications: its AAR is built against
        // java.time and friends, which do not exist on minSdk 26. Desugaring
        // backports them, so the plugin works without raising the floor.
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // `namespace` is the fixed source package; this is the BRAND identity
        // an install carries (and the handoff scheme the OS routes back).
        applicationId = brandApplicationId
        // WS4 (D7): 26 is the floor for BiometricPrompt + auth-bound Keystore
        // keys (`setUserAuthenticationRequired`), which the session-token
        // sealing depends on. Flutter's default is lower.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Patrol: the e2e leg runs as an Android instrumentation test so it can
        // reach OUTSIDE the Flutter view - the system back gesture, the
        // notification shade, permission dialogs. `integration_test` cannot do
        // any of that; see `patrol_test/e2e_android_test.dart`.
        testInstrumentationRunner = "pl.leancode.patrol.PatrolJUnitRunner"
        // Each Dart test becomes its own instrumentation test, so a fresh
        // process per test. Without this, one test's app state leaks into the
        // next and a `clearAppOrigin()` in test N is undone by test N-1's
        // in-flight bootstrap.
        testInstrumentationRunnerArguments["clearPackageData"] = "true"
    }

    testOptions {
        // Runs each instrumentation test in its own process with package data
        // cleared - the Android-side equivalent of a fresh install.
        execution = "ANDROIDX_TEST_ORCHESTRATOR"
    }

    // Release signing comes from the environment, never from the repository:
    // `ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`
    // and `ANDROID_KEY_PASSWORD` (the file is also accepted base64-encoded in
    // `ANDROID_KEYSTORE_BASE64`, decoded by `make sign-prep`). A release build
    // without a configured keystore FAILS rather than quietly shipping a
    // debug-signed artifact under a bank's application id.
    val releaseKeystorePath: String? =
        System.getenv("ANDROID_KEYSTORE_PATH")
            ?: System.getenv("ANDROID_KEYSTORE_FILE")
    val releaseKeystorePassword: String? = System.getenv("ANDROID_KEYSTORE_PASSWORD")
    val releaseKeyAlias: String? = System.getenv("ANDROID_KEY_ALIAS")
    val releaseKeyPassword: String? = System.getenv("ANDROID_KEY_PASSWORD")
    val hasReleaseSigning =
        !releaseKeystorePath.isNullOrBlank() && !releaseKeystorePassword.isNullOrBlank() &&
            !releaseKeyAlias.isNullOrBlank() && !releaseKeyPassword.isNullOrBlank()

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseKeystorePath!!)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        // One application id for both build types: the native handoff scheme
        // IS this id (BFF `SENTIN8_BFF_NATIVE_APP_SCHEME`), so a debug suffix
        // would make a debug build unable to complete sign-in against the
        // instance the release build uses.
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                // Left null on purpose: `flutter build appbundle --release`
                // then fails at the signing step with the AGP message rather
                // than producing an unsigned or debug-signed release.
                null
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    // Required by `testOptions.execution = ANDROIDX_TEST_ORCHESTRATOR` above.
    androidTestUtil("androidx.test:orchestrator:1.5.1")
    // Backports java.time to minSdk 26; see isCoreLibraryDesugaringEnabled.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

flutter {
    source = "../.."
}
