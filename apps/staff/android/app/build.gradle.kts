import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}


// Firebase is optional until the Staff application is registered in the existing project.
if (file("google-services.json").exists() || file("src/release/google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}
// Explicit CI-only opt-in; local release builds still require the real keystore.
val unsignedCiBuild = System.getenv("PHARMAFLOW_UNSIGNED_CI") == "1" &&
    System.getenv("GITHUB_ACTIONS") == "true"
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")

val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
} else if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) } && !unsignedCiBuild) {
    throw GradleException("android/key.properties is required for PharmaFlow release signing.")
}
android {
    namespace = "com.example.pharmaflow.staff"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.pharmaflow.staff"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKeystore) create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String
            keyPassword = keystoreProperties["keyPassword"] as String
            storeFile = keystoreProperties["storeFile"]?.let { file(it) }
            storePassword = keystoreProperties["storePassword"] as String
        }
    }
    buildTypes {
        getByName("debug") {
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
            manifestPlaceholders["appName"] = "PharmaFlow Staff Dev"
        }
        release {
            manifestPlaceholders["appName"] = "PharmaFlow Staff"
            if (hasReleaseKeystore) {
                signingConfig = signingConfigs.getByName("release")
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
