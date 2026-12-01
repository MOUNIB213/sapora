import com.android.build.api.dsl.ApplicationExtension
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: if android/key.properties exists (created by CI from
// the ANDROID_KEYSTORE_BASE64 / KEYSTORE_PASSWORD / KEY_ALIAS /
// KEY_PASSWORD secrets, or locally by the developer), the release build
// is signed with that keystore; otherwise it falls back to debug keys.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// AGP 9: the legacy `android { }` accessor (`Project.android` over
// BaseAppModuleExtension) is deprecated-as-error; configure the new public
// DSL interface explicitly instead (same approach as Nuqta Studio).
extensions.configure<ApplicationExtension> {
    namespace = "com.smartboard.ai"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.smartboard.ai"
        minSdk = 33
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Android Lint crashes on this toolchain during lintVitalRelease
    // (internal NoSuchMethodError in its JavaDoc parser, on plugin
    // sources — not on app code). Static analysis is covered by
    // `flutter analyze` (run in CI before the build), so the release
    // build does not gate on lint.
    lint {
        checkReleaseBuilds = false
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Signed with the release keystore when key.properties
            // exists, otherwise debug keys (so `flutter run --release`
            // and unsigned CI builds still work).
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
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
