import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// RELEASE SIGNING.
//
// Release builds were signed with the DEBUG keystore, which Google Play refuses
// outright — and even sideloaded, a debug-signed build can be replaced by anyone
// (the debug key is public and identical on every machine). The upload key must
// be yours and must stay secret, so it is NOT in this repo: create it once with
//   android/make_upload_key.sh
// which writes android/upload-keystore.jks + android/key.properties (both
// gitignored). Without that file we fall back to debug signing so `flutter run
// --release` still works locally, but the build warns loudly.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKey = keystorePropertiesFile.exists()
if (hasReleaseKey) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
} else {
    // println at CONFIGURATION time (verified visible in `gradlew :app:properties`
    // output). Deliberately NOT logger.warn from inside buildTypes.release{}:
    // Gradle suppresses warn-level output at the default log level, so a "safety
    // net" placed there could easily never be seen by the person who needs it.
    println("")
    println("**********************************************************************")
    println("*  android/key.properties NOT FOUND.                                 *")
    println("*  A release build will be signed with the DEBUG key.                *")
    println("*  DO NOT upload or distribute that artifact.                        *")
    println("*  Create a real upload key:  bash android/make_upload_key.sh        *")
    println("**********************************************************************")
    println("")
}

android {
    namespace = "co.translationapp.translation_app"
    // Pinned (was flutter.compileSdkVersion) — modern plugins like
    // flutter_plugin_android_lifecycle require API 36+.
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "co.translationapp.translation_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
            create("release") {
                // Read defensively. A key.properties saved with a UTF-8 BOM (e.g.
                // PowerShell's Set-Content -Encoding utf8) makes Java see the
                // FIRST entry as "<BOM>storePassword", so the lookup returns null
                // and a bare `as String` fails with the useless message
                // "null cannot be cast to non-null type kotlin.String".
                fun req(name: String): String =
                    (keystoreProperties[name] as String?)
                        ?: throw GradleException(
                            "key.properties is missing '$name'. If you just created " +
                            "the file, check it has NO byte-order mark (BOM) — Java " +
                            "folds a BOM into the first key name. Expected keys: " +
                            "storePassword, keyPassword, keyAlias, storeFile.")
                keyAlias = req("keyAlias")
                keyPassword = req("keyPassword")
                // rootProject.file(), NOT file(). Inside app/build.gradle.kts a
                // bare file() resolves against the MODULE dir (android/app/), so
                // "upload-keystore.jks" was looked for in android/app/ and the
                // build died with "Keystore file ... not found". key.properties
                // and the keystore both live in android/, i.e. the root project.
                storeFile = rootProject.file(req("storeFile"))
                storePassword = req("storePassword")
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseKey) {
                signingConfig = signingConfigs.getByName("release")
            } else {
                // Local convenience only — NEVER distribute this artifact.
                // The user-facing warning is printed once at configuration time
                // above (a warn from inside this closure does not surface).
                signingConfig = signingConfigs.getByName("debug")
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

dependencies {
    // ML Kit text-recognition bundles only the Latin model by default; the
    // other scripts must be added explicitly or recognizing them crashes the
    // app natively (NoClassDefFoundError). These cover our CJK + Hindi langs.
    implementation("com.google.mlkit:text-recognition-chinese:16.0.1")
    implementation("com.google.mlkit:text-recognition-japanese:16.0.1")
    implementation("com.google.mlkit:text-recognition-korean:16.0.1")
    implementation("com.google.mlkit:text-recognition-devanagari:16.0.1")
}
