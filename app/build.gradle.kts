import java.util.Properties

plugins {
    id("com.android.application")
}

val signingProps = Properties()
val signingPropsFile = rootProject.file("signing.properties")
if (signingPropsFile.exists()) signingProps.load(signingPropsFile.inputStream())

android {
    namespace = "build.bytes.temproot"
    compileSdk = 37

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "build.bytes.temproot"
        minSdk = 32
        targetSdk = 37
        versionCode = 15
        versionName = "2.6"

        ndk {
            abiFilters += listOf("arm64-v8a")
        }
    }

    signingConfigs {
        if (signingPropsFile.exists()) {
            val ksFile = signingProps.getProperty("KEYSTORE_FILE")
            val ksPass = signingProps.getProperty("KEYSTORE_PASSWORD")
            val kAlias = signingProps.getProperty("KEY_ALIAS")
            val kPass = signingProps.getProperty("KEY_PASSWORD")
            if (ksFile != null && ksPass != null && kAlias != null && kPass != null) {
                create("release") {
                    storeFile = file(ksFile)
                    storePassword = ksPass
                    keyAlias = kAlias
                    keyPassword = kPass
                }
            }
        } else {
            // Stable in-repo keystore: the custom kernelsu.ko (kernelsu-manager/)
            // recognizes the SU manager by this certificate's SHA-256
            // (signing/manager-signature.env), so the APK must always be signed
            // with the same key. CI still overrides via signing.properties secrets.
            create("release") {
                storeFile = rootProject.file("signing/temproot-release.p12")
                storePassword = "temproot-manager"
                keyAlias = "temproot"
                keyPassword = "temproot-manager"
                storeType = "PKCS12"
            }
        }
    }

    buildTypes {
        debug {
            isDebuggable = true
            isMinifyEnabled = false
            signingConfig = signingConfigs.getByName("debug")
        }
        release {
            signingConfigs.findByName("release")?.let {
                signingConfig = it
            } ?: run {
                signingConfig = signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    externalNativeBuild {
        cmake {
            path("src/main/jni/CMakeLists.txt")
        }
    }

    packaging {
        dex { useLegacyPackaging = true }
        jniLibs {
            // libtemproot.so is exec'd straight from nativeLibraryDir, so it must be
            // extracted at install time. Do not switch to unextracted packaging.
            useLegacyPackaging = true
        }
    }
}

androidComponents {
    onVariants { variant ->
        variant.outputs.forEach { output ->
            output.outputFileName.set(output.versionName.map { vn -> "TemporaryRoot_${vn}.apk" })
        }
    }
}

dependencies {
    implementation("androidx.core:core:1.15.0")
    implementation(project(":profile-core"))
}
