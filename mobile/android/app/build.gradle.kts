import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val signingProperties = Properties()
val signingFile = rootProject.file("key-next.properties")
if (signingFile.exists()) signingFile.inputStream().use { signingProperties.load(it) }

android {
    namespace = "online.yuxiboy.lan_touch_pad"
    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // Leave the Kotlin namespace unchanged. A distinct app ID permits side-by-side installation.
        applicationId = "online.yuxiboy.lantouchpad.next"
        manifestPlaceholders["lanTouchPadLabel"] = "LanTouchPad 新版"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 23
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (signingFile.exists()) {
                keyAlias = signingProperties.getProperty("keyAlias")
                keyPassword = signingProperties.getProperty("keyPassword")
                storeFile = file(signingProperties.getProperty("storeFile"))
                storePassword = signingProperties.getProperty("storePassword")
            }
        }
    }
    buildTypes {
        debug {
            applicationIdSuffix = ".preview"
            manifestPlaceholders["lanTouchPadLabel"] = "LanTouchPad 预览"
        }
        release {
            if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
                check(signingFile.exists()) { "Restore the new app signing key and key-next.properties. Initialize it only for the first new-app release." }
            }
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

dependencies {
    implementation("androidx.core:core:1.13.1")
}

flutter {
    source = "../.."
}
