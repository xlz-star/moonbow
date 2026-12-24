import com.android.build.api.variant.FilterConfiguration
import java.util.Properties

plugins {
    id("com.android.application")
}

// mb 每次构建前写入 moonbow.properties（不提交）：版本号、构建号、ABI、MoonBit 编译出的
// libmoonbow.so 所在目录，以及 :moonbow 模块的位置（框架的 Android 宿主和插件，见
// settings.gradle.kts）。在 Android Studio 里构建时沿用上一次 mb 构建的值。
val moonbow = Properties().apply {
    val file = rootProject.file("moonbow.properties")
    if (file.isFile) file.inputStream().use { load(it) }
}
fun setting(key: String): String? = moonbow.getProperty(key)?.takeIf { it.isNotEmpty() }
val abis = (setting("moonbow.abis") ?: "arm64-v8a").split(",")

// release 签名按 Flutter 模板的惯例读 android/key.properties：storeFile、storePassword、
// keyAlias、keyPassword。没有时用 debug 证书签名（mb 会给出警告），这样的包不能上架。
val keystore = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.isFile) file.inputStream().use { load(it) }
}

android {
    namespace = "__ANDROID_ID__"
    compileSdk = 36

    defaultConfig {
        applicationId = "__ANDROID_ID__"
        minSdk = 29
        targetSdk = 36
        versionCode = (setting("moonbow.buildNumber") ?: "1").toInt()
        versionName = setting("moonbow.buildName") ?: "1.0.0"
        // 按 ABI 拆分时由 splits 选 ABI，Gradle 不允许两处同时设置。
        if (setting("moonbow.splitPerAbi") != "true") ndk { abiFilters += abis }
    }

    signingConfigs {
        if (!keystore.isEmpty) {
            create("release") {
                keyAlias = keystore.getProperty("keyAlias")
                keyPassword = keystore.getProperty("keyPassword")
                storeFile = keystore.getProperty("storeFile")?.let { file(it) }
                storePassword = keystore.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        getByName("release") {
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }

    // mb build apk --split-per-abi：每个 ABI 一个 APK，versionCode 按 Flutter 的规则加上 ABI 编号。
    splits {
        abi {
            isEnable = setting("moonbow.splitPerAbi") == "true"
            reset()
            include(*abis.toTypedArray())
            isUniversalApk = false
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets.named("main") {
        setting("moonbow.jniLibs")?.let { jniLibs.srcDir(it) }
    }
}

val abiCodes = mapOf("armeabi-v7a" to 1, "arm64-v8a" to 2, "x86_64" to 4)
androidComponents {
    onVariants { variant ->
        variant.outputs.forEach { output ->
            val abi = output.filters.find { it.filterType == FilterConfiguration.FilterType.ABI }?.identifier
            val code = abiCodes[abi] ?: return@forEach
            output.versionCode.set(code * 1000 + (output.versionCode.orNull ?: 0))
        }
    }
}

dependencies {
    // 框架的 Android 宿主和应用用到的插件（含它们的 Java 依赖）。
    implementation(project(":moonbow"))
}
