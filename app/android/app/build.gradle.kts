import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.jouleon.jouleon"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // Permanent once the app is in the Play Store (V11-AND-01).
        applicationId = "dev.jouleon.jouleon"
        // Android 9. llama-cpp-sys-2 builds llama.cpp for API 28 unless ANDROID_API_LEVEL says
        // otherwise, so the app must not run below it; rust_builder/android/build.gradle (the
        // API level Cargokit compiles the Rust core for) uses the same value (V11-AND-01).
        minSdk = 28
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Upload key for Google Play (Play App Signing holds the app signing key), see
    // docs/releasing.md of the umbrella repo jouleon/jouleon. Read from the environment (CI:
    // secrets written by its release.yml) or from android/key.properties (local, git-ignored).
    // Without one, release builds are signed with the debug key, so a local `flutter build apk`
    // still installs; such builds are not for the Play Store.
    val upload = uploadKey(rootProject.file("key.properties"))
    signingConfigs {
        if (upload != null) {
            create("upload") {
                storeFile = file(upload.getValue("storeFile"))
                storePassword = upload.getValue("storePassword")
                keyAlias = upload.getValue("keyAlias")
                keyPassword = upload.getValue("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (upload != null) "upload" else "debug")
            // No R8 shrinking or obfuscation (Flutter turns it on for release builds): with R8
            // the v1.1.0 APK reported Gemini Nano as unavailable on a Pixel 10 Pro where the
            // CERETAU app, built without R8 and with the same ML Kit version, reaches AICore.
            // The Dart code is AOT-compiled either way; only the Java/Kotlin part grows.
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Gemini Nano through Android AICore for the local assistant (V11-AND-02, Lukas 2026-11-30,
    // same as the CERETAU app). ML Kit GenAI Prompt API: Google's proprietary SDK under the ML
    // Kit terms (https://developers.google.com/ml-kit/terms), Android only, not linked into the
    // Rust core; an exception to AGENTS.md rule 8 that Lukas asked for. Needs minSdk 26.
    implementation("com.google.mlkit:genai-prompt:1.0.0-beta4")
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-android:1.10.2")
    // Background sync of the Git workspace (SyncWorker.kt). AndroidX, Apache-2.0.
    implementation("androidx.work:work-runtime:2.11.2")
}

/**
 * Upload key settings from the environment (`ANDROID_KEYSTORE_PATH`, `ANDROID_KEYSTORE_PASSWORD`,
 * `ANDROID_KEY_ALIAS`, `ANDROID_KEY_PASSWORD`) or from [file] (`storeFile`, `storePassword`,
 * `keyAlias`, `keyPassword`); `null` if neither is complete.
 */
fun uploadKey(file: File): Map<String, String>? {
    val env = mapOf(
        "storeFile" to System.getenv("ANDROID_KEYSTORE_PATH"),
        "storePassword" to System.getenv("ANDROID_KEYSTORE_PASSWORD"),
        "keyAlias" to System.getenv("ANDROID_KEY_ALIAS"),
        "keyPassword" to System.getenv("ANDROID_KEY_PASSWORD"),
    )
    if (env.values.all { !it.isNullOrEmpty() }) return env.mapValues { it.value!! }
    if (!file.exists()) return null
    val props = Properties().apply { file.inputStream().use { load(it) } }
    val keys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    if (keys.any { props.getProperty(it).isNullOrEmpty() }) return null
    return keys.associateWith { props.getProperty(it) }
}
