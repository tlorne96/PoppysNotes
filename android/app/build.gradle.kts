plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.notebook_pro"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.notebook_pro"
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
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
            // Current Flutter ignores its deprecated --no-shrink flag. Retain
            // native plugin descriptors for the compiled-APK registration gate.
            // Dart release-mode AOT remains enabled independently of Java R8.
            isMinifyEnabled = false
            isShrinkResources = false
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
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.14.1")
    testImplementation("org.mockito:mockito-core:5.14.2")
}

// Gradle's --offline flag alone does not control Robolectric's runtime resolver.
// Forward optional offline settings only to JVM tests, never shipping variants.
tasks.withType<org.gradle.api.tasks.testing.Test>().configureEach {
    for (key in listOf("robolectric.offline", "robolectric.dependency.dir")) {
        System.getProperty(key)?.let { value -> systemProperty(key, value) }
    }
}

// A successful Dart build alone does not prove native plugins were registered.
// An interrupted `flutter pub get` followed by `--no-pub` can omit this file.
val verifyFlutterPluginRegistration by tasks.registering {
    val registrant = layout.projectDirectory.file(
        "src/main/java/io/flutter/plugins/GeneratedPluginRegistrant.java"
    )
    inputs.file(registrant).optional()
    doLast {
        val file = registrant.asFile
        val source = if (file.isFile) file.readText() else ""
        val requiredPlugins = listOf(
            "SharedPreferencesPlugin", "JniPlugin", "JniFlutterPlugin",
            "ImagePickerPlugin", "FilePickerPlugin"
        )
        if (!source.contains("class GeneratedPluginRegistrant") ||
            requiredPlugins.any { !source.contains(it) }) {
            throw GradleException(
                "Android plugin registration is missing or incomplete. " +
                "Complete flutter pub get successfully before building. " +
                "On Windows, use tool/build_android.ps1; do not bypass failed " +
                "plugin preparation with --no-pub."
            )
        }
    }
}

tasks.named("preBuild") {
    dependsOn(verifyFlutterPluginRegistration)
}
