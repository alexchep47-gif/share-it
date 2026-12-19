plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.shareit.share_it"
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Signature stable : indispensable pour que chaque mise à jour (OTA ou d'un ami)
    // s'installe par-dessus la précédente. La clé vient des secrets de la CI.
    val keystorePath = System.getenv("SHAREIT_KEYSTORE")
    signingConfigs {
        if (keystorePath != null && file(keystorePath).exists()) {
            create("release") {
                storeFile = file(keystorePath)
                storePassword = System.getenv("SHAREIT_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("SHAREIT_KEY_ALIAS")
                keyPassword = System.getenv("SHAREIT_KEY_PASSWORD")
            }
        }
    }

    defaultConfig {
        applicationId = "com.shareit.share_it"
        minSdk = 28 // Android 9 et plus
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Sans clé (build local), on signe avec la clé de debug.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
            // Code Java/Kotlin réduit et ressources inutilisées retirées.
            isMinifyEnabled = true
            isShrinkResources = true
        }
    }

    // APK universel léger : les bibliothèques natives (une par architecture)
    // sont compressées dans l'APK au lieu d'y être stockées brutes.
    packaging {
        jniLibs {
            useLegacyPackaging = true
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
    // FileProvider : confier un fichier à une autre application (« Ouvrir avec »).
    implementation("androidx.core:core:1.13.1")
}
