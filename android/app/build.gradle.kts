import java.io.File
import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firma de release: android/key.properties (NO se versiona). Ver https://flutter.dev/to/reference-keystore
// Formato:
//   storePassword=...
//   keyPassword=...
//   keyAlias=upload
//   storeFile=C:/ruta/fuera/del/repo/upload-keystore.jks   (ruta relativa a android/app o absoluta)
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.example.flutter_reproductor_mp3"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.flutter_reproductor_mp3"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            storeFile = keystoreProperties.getProperty("storeFile")?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        release {
            // Nunca se firma un release con la clave de depuración.
            signingConfig = signingConfigs.getByName("release")
        }
    }
}

// Falla el build de release con un mensaje claro si falta la configuración de firma.
val verificarFirmaRelease by tasks.registering {
    val propsFile = keystorePropertiesFile
    val props = keystoreProperties
    val appDir = projectDir
    doLast {
        if (!propsFile.exists()) {
            throw GradleException(
                "Falta android/key.properties: el build de release necesita la clave de subida (upload keystore). " +
                    "Crea el keystore y key.properties siguiendo https://flutter.dev/to/reference-keystore " +
                    "(no se usa la clave de depuración para release)."
            )
        }
        val faltan = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
            .filter { props.getProperty(it).isNullOrBlank() }
        if (faltan.isNotEmpty()) {
            throw GradleException("android/key.properties incompleto, faltan: ${faltan.joinToString()}")
        }
        val storePath = props.getProperty("storeFile")
        val store = File(storePath).let { if (it.isAbsolute) it else File(appDir, storePath) }
        if (!store.exists()) {
            throw GradleException("No se encuentra el keystore indicado en key.properties: ${store.path}")
        }
    }
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    dependsOn(verificarFirmaRelease)
}

flutter {
    source = "../.."
}
