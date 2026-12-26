import java.util.Properties
import java.util.Base64
import java.io.FileInputStream

plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
}

// 与 Flutter 入口共用构建开关，常规包不合入支付 SDK 和它的 Manifest。
val laundryCheckout = providers.gradleProperty("dart-defines").orNull
    ?.split(",")?.any {
        String(Base64.getDecoder().decode(it)) == "UJING_CHECKOUT=true"
    } == true

android {
    sourceSets.getByName("main").java.srcDir(
        if (laundryCheckout) "src/checkout/kotlin" else "src/official/kotlin"
    )
    namespace = "com.example.shenliyuan"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    testOptions {
        unitTests.isIncludeAndroidResources = true
    }

    kotlinOptions {
        @Suppress("DEPRECATION")
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.example.shenliyuan"
        minSdk = flutter.minSdkVersion
        // UCropActivity from image_cropper is not edge-to-edge safe on Android 15+;
        // keeping targetSdk at 34 prevents its toolbar from being drawn under the status bar.
        targetSdk = 34
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["JPUSH_PKGNAME"] = "com.example.shenliyuan"
        manifestPlaceholders["JPUSH_APPKEY"] = "fbbd87f741e919f39519afe6"
        manifestPlaceholders["JPUSH_CHANNEL"] = "developer-default"
    }

    packaging {
        jniLibs {
            excludes += listOf(
                "lib/armeabi-v7a/**",
                "lib/x86/**",
            )
        }
    }

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(FileInputStream(keystorePropertiesFile))
    }

    signingConfigs {
        create("release") {
            storeFile = file(keystoreProperties.getProperty("storeFile") ?: "xiaoyuan.jks")
            storePassword = keystoreProperties.getProperty("storePassword") ?: System.getenv("ANDROID_STORE_PASSWORD")
            keyAlias = keystoreProperties.getProperty("keyAlias") ?: "xiaoyuan"
            keyPassword = keystoreProperties.getProperty("keyPassword") ?: System.getenv("ANDROID_KEY_PASSWORD")
        }
    }

    // 独立 APK 直接分发，压缩原生库以减少下载体积，由安装器解压。
    packaging {
        jniLibs.useLegacyPackaging = true
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            ndk {
                abiFilters.add("arm64-v8a")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
        debug {
            signingConfig = signingConfigs.getByName("debug")
            ndk {
                abiFilters.addAll(listOf("arm64-v8a", "x86_64"))
            }
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        variant.packaging.jniLibs.excludes.add("lib/x86_64/**")
            // 校园猫只显示公开目击点，不调用高德定位或地理围栏。
            variant.packaging.jniLibs.excludes.add("lib/arm64-v8a/libapssdk.so")
    }
}

flutter {
    source = "../.."
}

dependencies {
    if (laundryCheckout) implementation("com.alipay.sdk:alipaysdk-android:15.8.43")
    implementation("com.amap.api:3dmap-location-search:11.3.100_loc11.3.101_sea9.8.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:1.2.2")

    // WorkManager — 后台定时刷新
    implementation("androidx.core:core-ktx:1.18.0")
    implementation("androidx.work:work-runtime-ktx:2.11.2")
    // 更新下载明确锁定 HTTP 客户端版本，避免依赖 Flutter 插件的传递版本。
    implementation("com.squareup.okhttp3:okhttp:4.12.0")
    implementation("cn.jiguang.sdk:jpush:6.1.0")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    testImplementation("androidx.test:core:1.6.1")
    testImplementation("org.robolectric:robolectric:4.14.1")
}


tasks.withType<Test> {
    jvmArgs("-noverify")
}
