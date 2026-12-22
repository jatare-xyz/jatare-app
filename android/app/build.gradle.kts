import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Подпись релиза. Файл `android/key.properties` (в .gitignore) задаёт keystore:
//
//   storeFile=jatare-release.jks      # путь относительно android/ или абсолютный
//   storePassword=...
//   keyAlias=jatare
//   keyPassword=...
//
// Без него release подписывается debug-ключом (чтобы `flutter run --release`
// работал локально), но такой APK нельзя обновить поверх релизного: Android
// требует совпадения подписи. В CI файл создаётся из GitHub-секретов.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "xyz.jatare.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "xyz.jatare.app"
        // Android 7.0 — разумный минимум для VpnService и современного TLS.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // Нативное ядро собираем только под 64-битные ABI: arm64 — телефоны,
        // x86_64 — эмулятор. 32-битные сборки не выпускаем.
        ndk {
            abiFilters += listOf("arm64-v8a", "x86_64")
        }
    }

    signingConfigs {
        // Настоящая релизная подпись — только если есть key.properties.
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                // Путь в key.properties — относительно каталога android/
                // (rootProject), где лежит сам key.properties.
                storeFile = rootProject.file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
            }
        }
    }

    buildTypes {
        release {
            // Подпись релиза задаётся в key.properties (см. README). Без файла
            // подписываем debug-ключом, чтобы `flutter run --release` работал
            // локально; такой APK не обновит релизную сборку.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }

    sourceSets {
        getByName("main") {
            // Нативные libwg-go.so лежат здесь и пакуются в APK автоматически.
            jniLibs.srcDirs("src/main/jniLibs")
        }
    }

    packaging {
        jniLibs {
            // Часть плагинов тащит 32-битные .so (jni/path_provider). Мы
            // поддерживаем только arm64 и x86_64 — лишние ABI не пакуем,
            // иначе APK рекламирует неподдерживаемые устройства.
            excludes += setOf("lib/armeabi-v7a/**", "lib/x86/**")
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
