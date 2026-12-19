import java.net.URI
import java.security.MessageDigest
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

// Keep the model out of Git and bundle it at build time so dictation also
// works on a LAN without Internet access. The checksum doubles as Vosk's UUID.
val modelName = "vosk-model-small-cn-0.22"
val modelHash = "3af8b0e7e0f835ae9d414ce5df580237a3cfb08d586c9fbbb0f7ff29ad5b14ba"
val modelZip = rootProject.file("../../.tools/vosk-chinese.zip")
val voiceAssets = layout.buildDirectory.dir("generated/voiceAssets")
val prepareVoiceModel = tasks.register("prepareVoiceModel") {
    inputs.property("modelHash", modelHash)
    outputs.dir(voiceAssets)
    doLast {
        fun verified(file: File): Boolean {
            if (!file.isFile) return false
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().buffered().use { input ->
                val buffer = ByteArray(65536)
                while (true) {
                    val n = input.read(buffer)
                    if (n == -1) break
                    digest.update(buffer, 0, n)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) } == modelHash
        }
        if (!verified(modelZip)) {
            modelZip.parentFile.mkdirs()
            val temp = temporaryDir.resolve("model.zip")
            val source = URI("https://alphacephei.com/vosk/models/$modelName.zip").toURL()
            source.openConnection().apply {
                connectTimeout = 15000
                readTimeout = 60000
            }.getInputStream().use { input ->
                temp.outputStream().use { input.copyTo(it) }
            }
            check(verified(temp)) { "Unexpected checksum for $modelName" }
            temp.copyTo(modelZip, overwrite = true)
        }
        project.sync {
            from(project.zipTree(modelZip))
            into(voiceAssets)
            eachFile { path = path.replaceFirst("$modelName/", "voice-cn/") }
            includeEmptyDirs = false
        }
        voiceAssets.get().file("voice-cn/uuid").asFile.writeText(modelHash)
    }
}
tasks.named("preBuild").configure { dependsOn(prepareVoiceModel) }

android {
    sourceSets.getByName("main").assets.srcDir(voiceAssets)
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
        if (providers.gradleProperty("target-platform").orNull == "android-arm64") {
            ndk.abiFilters += "arm64-v8a"
        }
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
            proguardFiles("proguard-rules.pro")
            if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
                check(signingFile.exists()) { "Restore the new app signing key and key-next.properties. Initialize it only for the first new-app release." }
            }
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

dependencies {
    implementation("androidx.core:core:1.13.1")
    implementation("com.alphacephei:vosk-android:0.3.75")
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    testImplementation("com.squareup.okhttp3:mockwebserver:4.12.0")
}

flutter {
    source = "../.."
}
