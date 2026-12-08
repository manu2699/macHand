plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    id("org.jetbrains.kotlin.plugin.compose")
}

android {
    namespace = "app.machand.companion"
    compileSdk = 35
    defaultConfig {
        applicationId = "app.machand.companion"
        minSdk = 30
        targetSdk = 35
        versionCode = 10
        versionName = "0.1.0"
    }
    // Upload key for Play. Kept outside the repo: ~/.android-keys/machand-upload.jks by default, password
    // from MACHAND_UPLOAD_PASSWORD / the machandUploadPassword Gradle property, or else the macOS Keychain
    // item "machand-upload-keystore". Without a keystore, release builds are left unsigned.
    val uploadStore = file(
        providers.gradleProperty("machandUploadStore").orNull
            ?: System.getenv("MACHAND_UPLOAD_STORE")
            ?: "${System.getProperty("user.home")}/.android-keys/machand-upload.jks"
    )
    val uploadPassword: String? by lazy {
        providers.gradleProperty("machandUploadPassword").orNull
            ?: System.getenv("MACHAND_UPLOAD_PASSWORD")
            ?: runCatching {
                providers.exec {
                    commandLine("security", "find-generic-password", "-s", "machand-upload-keystore", "-w")
                }.standardOutput.asText.get().trim().ifEmpty { null }
            }.getOrNull()
    }
    signingConfigs {
        if (uploadStore.exists()) create("upload") {
            storeFile = uploadStore
            storePassword = uploadPassword
            keyAlias = "upload"
            keyPassword = uploadPassword
        }
    }
    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.findByName("upload")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    buildFeatures { compose = true }
    packaging {
        resources {
            excludes += setOf(
                "META-INF/INDEX.LIST", "META-INF/io.netty.versions.properties",
                "META-INF/DEPENDENCIES", "META-INF/LICENSE*", "META-INF/NOTICE*",
                "META-INF/*.kotlin_module", "META-INF/versions/**", "META-INF/AL2.0", "META-INF/LGPL2.1",
            )
        }
    }
}
kotlin { jvmToolchain(17) }

dependencies {
    implementation(project(":server-core"))
    implementation("com.google.zxing:core:3.5.3")
    implementation("com.journeyapps:zxing-android-embedded:4.3.0")
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.work:work-runtime-ktx:2.10.0")
    implementation("androidx.activity:activity-compose:1.9.3")
    implementation("androidx.lifecycle:lifecycle-runtime-compose:2.8.7")
    implementation(platform("androidx.compose:compose-bom:2024.12.01"))
    implementation("androidx.compose.material3:material3")
    implementation("androidx.compose.ui:ui")
}
