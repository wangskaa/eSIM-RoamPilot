plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Community builds always use the committed public key. Local properties and
// NLPA_* signing overrides belong to private brand builds, not this recipe.

android {
    namespace = "io.github.wangskaa.esimroampilot"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures {
        buildConfig = true
        // The QRTR user service is described by an AIDL interface.
        aidl = true
    }


    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    // AGP encrypts this optional record with a fresh nonce. It is outside the
    // signed payload and makes otherwise identical APKs differ between builds.
    // Public Community APKs must be reproducible without Google Play metadata.
    dependenciesInfo {
        includeInApk = false
        includeInBundle = false
    }

    packagingOptions {
        jniLibs {
            // Compressed native libs: the APK is sideloaded / self-updated, so
            // download size matters more than install size. Measured on
            // v1.0.0: 65.5 MB stored → ~33 MB deflated. Do not re-add
            // android:extractNativeLibs="false" to the manifest; it silently
            // overrides this and stores every .so uncompressed again.
            // QrtrUserService loads from nativeLibraryDir first, so extraction
            // keeps the Shizuku/root path working.
            useLegacyPackaging = true
            // Exclude non-target ABIs from AAR dependencies (e.g. mobilecore.aar,
            // mlkit/barhopper, sentry) when Flutter builds for specific --target-platform
            // values. FlutterPlugin overwrites defaultConfig.ndk.abiFilters in
            // afterEvaluate, so packaging excludes is the reliable filter point.
            val flutterTargetPlatforms = (project.findProperty("target-platform") as? String)
                ?.split(",")
                ?.map { it.trim() }
                ?.filter { it.isNotEmpty() }
                .orEmpty()
            if (flutterTargetPlatforms.isNotEmpty()) {
                val allowedAbis = flutterTargetPlatforms.mapNotNull {
                    when (it) {
                        "android-arm" -> "armeabi-v7a"
                        "android-arm64" -> "arm64-v8a"
                        "android-x86" -> "x86"
                        "android-x64" -> "x86_64"
                        else -> null
                    }
                }.toSet()
                if (allowedAbis.isNotEmpty()) {
                    listOf("armeabi-v7a", "arm64-v8a", "x86", "x86_64")
                        .filterNot { it in allowedAbis }
                        .forEach { excludes += "lib/$it/**" }
                }
            }
        }
    }

    signingConfigs {
        create("community") {
            storeFile = file("community.jks")
            storePassword = "CommunityKey"
            keyAlias = "communitykey"
            keyPassword = "CommunityKey"
        }
        create("esim9") {
            storeFile = file("9eSIMCommunityKey.jks")
            storePassword = "147258369"
            keyAlias = "key0"
            keyPassword = "147258369"
        }
    }

    val hasEsim9Keystore = file("9eSIMCommunityKey.jks").exists()

    flavorDimensions += "version"

    productFlavors {
        create("community") {
            dimension = "version"
            applicationId = "io.github.wangskaa.esimroampilot.community"
            manifestPlaceholders["appName"] = "SimPilot"
            signingConfig = signingConfigs.getByName("community")
        }

        create("nexus") {
            dimension = "version"
            applicationId = "io.github.wangskaa.esimroampilot.nexus"
            manifestPlaceholders["appName"] = "SimPilot"
            signingConfig = signingConfigs.getByName("community")
        }
        create("m") {
            dimension = "version"
            applicationId = "io.github.wangskaa.esimroampilot.multi"
            manifestPlaceholders["appName"] = "SimPilot"
            // Fall back to the tracked community keystore when 9eSIMCommunityKey.jks
            // is absent (e.g. isolated CI build job before the 3-cert apksigner step).
            signingConfig = signingConfigs.getByName(if (hasEsim9Keystore) "esim9" else "community")
        }

        create("privileged") {
            dimension = "version"
            applicationId = "io.github.wangskaa.esimroampilot.privileged"
            manifestPlaceholders["appName"] = "SimPilot Root"
            signingConfig = signingConfigs.getByName("community")
        }

    }

    // Public rooted builds share the Community dolphin artwork.
    sourceSets {
        getByName("privileged") {
            res.setSrcDirs(listOf("src/community/res"))
        }
        getByName("nexus") {
            res.setSrcDirs(listOf("src/community/res"))
        }
        getByName("m") {
            res.setSrcDirs(listOf("src/community/res"))
        }
    }

    defaultConfig {
        applicationId = "io.github.wangskaa.esimroampilot"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        getByName("release") {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
            
            // Force version code to match flutter.versionCode, preventing ABI splitting logic from changing it
            applicationVariants.all {
                outputs.all {
                    (this as? com.android.build.gradle.internal.api.ApkVariantOutputImpl)?.versionCodeOverride = flutter.versionCode
                }
            }
        }
        debug {
            signingConfig = signingConfigs.getByName(if (hasEsim9Keystore) "esim9" else "community")
        }
    }
    lint {
        checkReleaseBuilds = true
        abortOnError = false
        checkDependencies = false
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")

    val mobilecoreAar = file("../../local_packages/proletarius_vowifi/android/libs/mobilecore.aar")
    if (mobilecoreAar.exists()) {
        implementation(files(mobilecoreAar))
    }

    // Only the `shell` user may open a QRTR socket, so the app asks Shizuku to
    // run a service there and takes the descriptor back over Binder.
    implementation("dev.rikka.shizuku:api:13.1.5")
    implementation("dev.rikka.shizuku:provider:13.1.5")

    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
}
