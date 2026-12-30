plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

android {
    namespace = "io.github.jinhuqi.pawpet"
    compileSdk = 35

    defaultConfig {
        applicationId = "io.github.jinhuqi.pawpet"
        minSdk = 26
        targetSdk = 35
        versionCode = 2
        versionName = "1.0.2-beta.1"
    }

    signingConfigs {
        create("beta") {
            val ks = file("beta.keystore")
            if (ks.exists()) {
                storeFile = ks
                storePassword = System.getenv("PAWPET_KS_PASS") ?: "pawpetbeta"
                keyAlias = "pawpet"
                keyPassword = System.getenv("PAWPET_KS_PASS") ?: "pawpetbeta"
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = false
            val ks = file("beta.keystore")
            if (ks.exists()) {
                signingConfig = signingConfigs.getByName("beta")
            }
        }
    }

    androidResources {
        // Store media uncompressed in APK so AssetFileDescriptor zero-copy HTTP 206 Range seeking works!
        noCompress += listOf("webm", "webp")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.appcompat:appcompat:1.7.0")
    testImplementation("junit:junit:4.13.2")
}
