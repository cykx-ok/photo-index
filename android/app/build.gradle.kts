plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    androidResources {
        noCompress += listOf("onnx")
    }
    namespace = "com.photoindex.photo_index_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    // BuildConfig.DEBUG 用来把诊断日志关在 Debug 包里，发布包不往 logcat 写东西
    buildFeatures {
        buildConfig = true
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.photoindex.photo_index_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = 34
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // 自用分发：沿用 debug 签名（不打算上商店，重装升级不受证书变更影响）
            signingConfig = signingConfigs.getByName("debug")
            // ML Kit 依赖反射加载模型类，R8 裁剪后会抛 NPE，这里关掉压缩。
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

dependencies {
    testImplementation("junit:junit:4.13.2")
    implementation("androidx.exifinterface:exifinterface:1.3.7")

    implementation("com.google.mlkit:text-recognition-chinese:16.0.0")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.19.2")
}

flutter {
    source = "../.."
}
