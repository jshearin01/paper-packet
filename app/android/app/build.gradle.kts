plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("dev.flutter.flutter-gradle-plugin")
}

// Explicit imports (the Kotlin build-script prelude does not include
// java.util / java.io here — without these, Properties and
// FileInputStream are unresolved; Nov 1 CI failure).
import java.io.FileInputStream
import java.util.Properties

// Release signing (spec Appendix C.4, v1.9.6): the CI workflow writes
// key.properties next to this file from GitHub Secrets (storeFile,
// storePassword, keyAlias, keyPassword — never committed). When it is
// present the release build signs with the stable release keystore, so
// updates install over the previous version; without it the build
// falls back to debug signing (installable, but every build carries a
// fresh debug key on CI, so updates require an uninstall).
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "dev.paperpacket.app"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }

    defaultConfig {
        // Spec applicationId (recorded at provisioning time, spec 12.6 —
        // the dpm set-device-owner component is derived from this id).
        applicationId = "dev.paperpacket.app"
        // Device Owner + VpnService + sherpa-onnx all run comfortably at
        // 24+; the target device ships Android 15 (spec 2.1, 6.1: target
        // Android 15 APIs as shipped only).
        minSdk = 24
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = keystoreProperties.getProperty("storeFile")
                    ?.let { path -> file(path) }
                storePassword = keystoreProperties.getProperty("storePassword")
                storeType = "PKCS12"
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
}
