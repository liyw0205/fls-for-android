plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseStorePath = providers.environmentVariable("FLS_RELEASE_STORE_FILE").orNull
val releaseStorePassword = providers.environmentVariable("FLS_RELEASE_STORE_PASSWORD").orNull
val releaseKeyAlias = providers.environmentVariable("FLS_RELEASE_KEY_ALIAS").orNull
val releaseKeyPassword = providers.environmentVariable("FLS_RELEASE_KEY_PASSWORD").orNull
val releaseSigningInputs = listOf(releaseStorePath, releaseStorePassword, releaseKeyAlias, releaseKeyPassword)
val hasReleaseSigning = releaseSigningInputs.all { !it.isNullOrEmpty() }
val signingRequired = providers.environmentVariable("FLS_RELEASE_SIGNING_REQUIRED").orElse("false").get()
require(signingRequired == "true" || signingRequired == "false") {
    "FLS_RELEASE_SIGNING_REQUIRED must be true or false."
}
require(releaseSigningInputs.all { it.isNullOrEmpty() } || hasReleaseSigning) {
    "Release signing configuration is incomplete."
}
require(signingRequired != "true" || hasReleaseSigning) {
    "Release signing configuration is required for this build."
}
if (hasReleaseSigning) {
    require(file(releaseStorePath!!).isFile) { "Configured release signing store is missing." }
}

android {
    namespace = "top.fls.fls_for_android"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "top.fls.fls_for_android"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = 35
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStorePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (hasReleaseSigning) "release" else "debug")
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
