import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
    id("com.google.firebase.crashlytics")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}


android {

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties["keyAlias"] as String?
            keyPassword = keystoreProperties["keyPassword"] as String?
            storeFile = keystoreProperties["storeFile"]?.let { file(it as String) }
            storePassword = keystoreProperties["storePassword"] as String?
        }
    }

    namespace = "com.example.proyecto_himnario"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "org.iump.himnario2026"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("release")
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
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
    implementation("com.google.android.play:app-update:2.1.0")
}

// Copia automática de artefactos Release con el nombre del proyecto (HimnarioIUMP)
// sin romper los nombres estándar que espera Flutter CLI (app-release.apk / .aab).
afterEvaluate {
    val verName = android.defaultConfig.versionName ?: "1.0.0"
    val verCode = android.defaultConfig.versionCode ?: 1
    val projectPrefix = "HimnarioIUMP"
    val desktopReleasesDir = File(System.getProperty("user.home"), "Desktop/Releases_Apps")

    tasks.findByName("assembleRelease")?.doLast {
        val apkDir = rootProject.layout.buildDirectory.dir("app/outputs/apk/release").get().asFile
        val sourceApk = File(apkDir, "app-release.apk")
        if (sourceApk.exists()) {
            val namedApk = File(apkDir, "$projectPrefix-Release.apk")
            val versionedApk = File(apkDir, "$projectPrefix-v$verName+$verCode-Release.apk")
            sourceApk.copyTo(namedApk, overwrite = true)
            sourceApk.copyTo(versionedApk, overwrite = true)
            if (desktopReleasesDir.exists()) {
                sourceApk.copyTo(File(desktopReleasesDir, "$projectPrefix-Release.apk"), overwrite = true)
            }
            println(">>> APK nombrado generado: ${namedApk.name} y ${versionedApk.name}")
        }
    }

    tasks.findByName("bundleRelease")?.doLast {
        val aabDir = rootProject.layout.buildDirectory.dir("app/outputs/bundle/release").get().asFile
        val sourceAab = File(aabDir, "app-release.aab")
        if (sourceAab.exists()) {
            val namedAab = File(aabDir, "$projectPrefix-Release.aab")
            val versionedAab = File(aabDir, "$projectPrefix-v$verName+$verCode-Release.aab")
            sourceAab.copyTo(namedAab, overwrite = true)
            sourceAab.copyTo(versionedAab, overwrite = true)
            if (desktopReleasesDir.exists()) {
                sourceAab.copyTo(File(desktopReleasesDir, "$projectPrefix-Release.aab"), overwrite = true)
            }
            println(">>> AAB nombrado generado: ${namedAab.name} y ${versionedAab.name}")
        }
    }
}
