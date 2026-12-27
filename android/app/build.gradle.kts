import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

// 固定签名（2026-12-24）：CI 每次新生成 debug keystore 会导致每版签名
// 不一致、覆盖安装被拒。仓库存 base64 固定 keystore
// （android/app/xiehe-signing.keystore.b64，仅自签分发用途），workflow
// 解码后经环境变量传入；本地也可用 key.properties 指向同一 keystore。
// 不要重新生成 keystore，否则所有用户又要卸载重装一次。
val envStoreFile = System.getenv("ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val signingStoreFile = envStoreFile ?: keystoreProperties.getProperty("storeFile")
val signingKeyAlias = System.getenv("ANDROID_KEY_ALIAS")?.takeIf { it.isNotBlank() }
    ?: keystoreProperties.getProperty("keyAlias")
val signingStorePassword = System.getenv("ANDROID_STORE_PASSWORD")?.takeIf { it.isNotBlank() }
    ?: keystoreProperties.getProperty("storePassword")
val signingKeyPassword = System.getenv("ANDROID_KEY_PASSWORD")?.takeIf { it.isNotBlank() }
    ?: keystoreProperties.getProperty("keyPassword")
val hasReleaseKeystore = signingStoreFile != null

android {
    namespace = "com.cuc.newclass"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                keyAlias = signingKeyAlias
                keyPassword = signingKeyPassword
                storeFile = file(signingStoreFile!!)
                storePassword = signingStorePassword
            }
        }
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.cuc.newclass"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Keep all three ABIs in one APK. Android extracts the device's libraries at install time.
    // 2026-12-21：优化批的 arm64-only + useLegacyPackaging=false 已回退，
    // 恢复 run12 成功形态，优先保证打包；体积优化日后单独一批验证。
    packaging {
        jniLibs.useLegacyPackaging = true
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                // Local builds without key.properties fall back to debug signing.
                signingConfigs.getByName("debug")
            }
            // 2026-12-21 CI run 50725172390：首次开启 minify+shrinkResources
            // 后 Build release APK 失败（Analyze/Test 均过）。R8 首次启用最常见
            // 失败是插件引用可选/缺失类报 missing class，或 shrinkResources
            // 与动态资源引用冲突；无日志正文无法定位到具体类。
            // 先回退保证能打包（体积优化全部放弃）；
            // proguard-rules.pro 已补宽松 dontwarn/keep，日后拿到 R8 日志
            // 再单独开启验证，不要与其它改动同批上线。
            isMinifyEnabled = false
            isShrinkResources = false
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.core:core:1.15.0")
    implementation("com.google.zxing:core:3.5.3")
    implementation("androidx.work:work-runtime:2.11.2")
    implementation("com.microsoft.onnxruntime:onnxruntime-android:1.20.0")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20250517")
}

flutter {
    source = "../.."
}
