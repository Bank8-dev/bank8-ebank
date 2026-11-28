plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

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
        applicationId = "com.bank8.ebank"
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

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
