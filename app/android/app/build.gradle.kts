import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing for Google Play (Play App Signing: this is the upload key).
// Only a store build asks for it, with BLACKHOLECAST_UPLOAD_SIGNING=1; it then
// reads android/key.properties (git-ignored, never committed), which names the
// keystore outside the repository and its passwords, and fails if the file is
// missing. Every other release build (CI, `flutter run --release`, installs on
// our own phones) stays signed with the debug key, so it can still update the
// app already on a device in place. See docs/architecture.md.
val uploadSigning = System.getenv("BLACKHOLECAST_UPLOAD_SIGNING") == "1"
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (uploadSigning) {
        check(keystorePropertiesFile.exists()) {
            "BLACKHOLECAST_UPLOAD_SIGNING=1 needs android/key.properties (see docs/architecture.md)"
        }
        FileInputStream(keystorePropertiesFile).use { load(it) }
    }
}

android {
    namespace = "com.blackholecast.app"
    // flutter_local_notifications and androidx.core 1.19 need API 37 to compile
    // (compileSdk does not change runtime behavior; targetSdk stays Flutter's).
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs Java library desugaring.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.blackholecast.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26 // Android 8.0; see docs/architecture.md
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (uploadSigning) {
            create("upload") {
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload") ?: signingConfigs.getByName("debug")
            // The native symbol tables that are available (Flutter engine,
            // whisper_engine, the plugins' libraries) ride in the AAB, so Play
            // symbolicates native crashes in Android vitals. R8 is on in
            // release (Flutter Gradle plugin default); its mapping file rides
            // in the AAB too. Dart code is not obfuscated.
            ndk {
                debugSymbolLevel = "SYMBOL_TABLE"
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    // JVM unit tests of the pure routing rules (src/test).
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}
