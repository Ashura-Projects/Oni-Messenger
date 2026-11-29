plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase : la configuration n'est appliquée que lorsque google-services.json est présent, pour que
// l'application compile et fonctionne aussi avant sa mise en place.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.ashura.oni_messenger"
    compileSdk = maxOf(37, flutter.compileSdkVersion)  // exigé par certains paquets (appels, scanner…)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true  // exigé par le module de mise à jour
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.ashura.oni_messenger"
        minSdk = 24  // appels (WebRTC), micro, scanner QR
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Signature : toujours la même clé (gardée sur le VPS, fournie par GitHub Actions) pour que chaque mise à
    // jour s'installe par-dessus la précédente. Sans clé (développement), la clé de débogage.
    val ks = System.getenv("ONI_KEYSTORE")
    signingConfigs {
        if (ks != null && file(ks).exists()) {
            create("oni") {
                storeFile = file(ks)
                storePassword = System.getenv("ONI_KEY_PASS")
                keyAlias = "oni"
                keyPassword = System.getenv("ONI_KEY_PASS")
            }
        }
    }

    lint {
        checkReleaseBuilds = false  // l'analyse lint plante avec certains paquets : elle ne bloque pas l'APK
        abortOnError = false
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("oni") ?: signingConfigs.getByName("debug")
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
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}
