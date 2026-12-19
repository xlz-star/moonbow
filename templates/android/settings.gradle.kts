pluginManagement {
    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("com.android.application") version "8.11.1" apply false
    id("com.android.library") version "8.11.1" apply false
}

dependencyResolutionManagement {
    repositories {
        google()
        mavenCentral()
    }
}

rootProject.name = "__DISPLAY_NAME__"
include(":app")

// mb 生成的 :moonbow 模块：框架的 Android 宿主和应用用到的插件，路径见 moonbow.properties。
val moonbowModule = java.util.Properties().apply {
    val file = file("moonbow.properties")
    if (file.isFile) file.inputStream().use { load(it) }
}.getProperty("moonbow.module") ?: error("缺少 android/moonbow.properties，请先用 mb build apk 构建一次")
include(":moonbow")
project(":moonbow").projectDir = file(moonbowModule)
