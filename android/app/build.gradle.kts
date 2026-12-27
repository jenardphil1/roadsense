import java.security.MessageDigest
import java.util.HexFormat

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    // Google services plugin for Firebase
    id("com.google.gms.google-services")
}

android {
    namespace = "com.example.my_flutter_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html)
        applicationId = "com.example.my_flutter_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // CRITICAL: TFLite models must NOT be compressed in the APK.
    // Android compresses assets by default; compressed .tflite files cannot be
    // memory-mapped by the TFLite runtime, causing silent zero-detection failures.
    aaptOptions {
        noCompress("tflite")
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}

// Pin both Android inference paths to the verified DPWH v7 (832x832) export.
val v3ModelHashes = mapOf(
    "best_float16.tflite" to "315f82551cb08544e28f4e0e4ea242b5d2ae85cf419f31453fa729776f7ba60c",
    "live_backbone.tflite" to "b9f5e92f99f53013644051581532bc990939ae9e901db5595f6d1b61099f1eae",
    "live_head.tflite" to "46740f2457734596e60fb1af046787539ba697684661154b78512367af98347d",
)
val v3ModelDirectory = file("../../assets/dpwh_thesis_optimized")
val verifyRoadSenseV3Model by tasks.registering {
    inputs.files(v3ModelHashes.keys.map(v3ModelDirectory::resolve))
    doLast {
        for ((name, expected) in v3ModelHashes) {
            val model = v3ModelDirectory.resolve(name)
            check(model.isFile) { "Missing RoadSense DPWH v3 model asset: $name" }
            val hash = HexFormat.of().formatHex(
                MessageDigest.getInstance("SHA-256").digest(model.readBytes())
            )
            check(hash == expected) {
                "RoadSense requires the verified DPWH v3 export for $name."
            }
        }
    }
}
tasks.named("preBuild") {
    dependsOn(verifyRoadSenseV3Model)
}

