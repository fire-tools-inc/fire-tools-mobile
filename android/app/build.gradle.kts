plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// The release key, on a maintainer's computer. See docs/development.md.
val signingFolder = providers.environmentVariable("SIGNING_DIR")
    .orElse(providers.environmentVariable("HOME").map { "$it/.signing" })
    .map { File(it, "fire-tools-mobile") }.orNull
// The certificate of the published releases. The app updates itself only when it is signed with it.
val releaseCertificate = rootProject.file("../scripts/release-certificate.sha256").readText().trim()
val releaseKeystore = signingFolder?.resolve("release.jks")?.takeIf { it.exists() }

android {
    namespace = "dev.mbconsulting.firetools"
    // androidx.core 1.20 needs API 37, which is newer than Flutter's default.
    compileSdk = maxOf(37, flutter.compileSdkVersion)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "dev.mbconsulting.firetools"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        buildConfigField("String", "RELEASE_CERTIFICATE", "\"$releaseCertificate\"")
    }

    buildFeatures {
        buildConfig = true
    }

    testOptions {
        unitTests.isReturnDefaultValues = true
    }

    signingConfigs {
        if (releaseKeystore != null) {
            create("release") {
                storeFile = releaseKeystore
                storePassword = releaseKeystore.resolveSibling("release.password").readText().trim()
                keyAlias = "fire-tools"
                keyPassword = storePassword
            }
        }
    }

    buildTypes {
        release {
            // Without the release key, builds are signed with the debug key and are for local
            // testing only.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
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
    implementation("androidx.core:core:1.20.0")
    implementation("androidx.work:work-runtime:2.12.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20261213")
}
