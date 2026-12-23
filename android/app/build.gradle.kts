import java.util.Properties
import org.jetbrains.kotlin.gradle.dsl.JvmTarget

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// START: FlutterFire Configuration
// Roxy: the google-services plugin is applied only when google-services.json
// has a client for Roxy's application id. The upstream file lists Moonfin's
// ids only, and the plugin fails the build with "No matching client found"
// for any other id. Skipping it is safe because the initializeApp call is
// try/caught, so the app just runs without push. A test build under
// MOONFIN_TEST_ID_SUFFIX (see productFlavors) skips it for the same reason.
// Neutral id (no personal handle); override with -ProxyAppId=<id>.
val roxyAppId = (project.findProperty("roxyAppId") as String?)?.takeIf { it.isNotBlank() }
    ?: "app.roxy.holonet"
val googleServicesJson = file("google-services.json")
if (System.getenv("MOONFIN_TEST_ID_SUFFIX").isNullOrEmpty() &&
    googleServicesJson.exists() &&
    googleServicesJson.readText().contains("\"$roxyAppId\"")
) {
    apply(plugin = "com.google.gms.google-services")
}
// END: FlutterFire Configuration

val keystoreProperties = Properties().apply {
    val file = rootProject.file("keystore.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}
val keystoreStoreType = keystoreProperties
    .getProperty("storeType")
    ?.trim()
    ?.takeIf { it.isNotEmpty() }

val hasReleaseKeystore = rootProject.file("app/release.keystore").exists() &&
    (keystoreProperties.getProperty("keyAlias")?.isNotBlank() == true)

android {
    namespace = "org.moonfin.androidtv"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    defaultConfig {
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // The https host Roxy setup links open from (an Android App Link, so
        // it needs that host's /.well-known/assetlinks.json to name this
        // app's signing key). Override with -ProxyJoinHost=... and keep the
        // Dart side's --dart-define=ROXY_JOIN_HOSTS in step.
        manifestPlaceholders["roxyJoinHost"] =
            (project.findProperty("roxyJoinHost") as String?) ?: "roxy-holonet.pages.dev"
    }

    // Built-in Tailscale engine (native/tailnet, built per ABI into
    // native/tailnet/out/<abi>/). Shipped in the APK so a phone set up from a
    // setup link can join before any server is reachable. Turn off with
    // -ProxyBundleTailnet=false to have it downloaded from the server instead.
    val bundleTailnet = (project.findProperty("roxyBundleTailnet") as String?) != "false"
    val tailnetOut = rootProject.file("../native/tailnet/out")
    if (bundleTailnet && tailnetOut.isDirectory) {
        sourceSets.getByName("main").jniLibs.srcDir(tailnetOut)
    }

    flavorDimensions += "device"
    productFlavors {
        // Roxy installs alongside the official Moonfin, so it needs its own
        // application id. The Kotlin namespace stays org.moonfin.androidtv.
        val baseAppId = roxyAppId
        val baseAppName = "Roxy"
        // Optional application-id suffix for on-device testing, set through the
        // environment so an unset build is byte-identical to before:
        //   MOONFIN_TEST_ID_SUFFIX=.hwtest flutter build apk --flavor mobile --debug
        //
        // Why this exists: a debug-signed test build cannot install over a
        // release-signed build of the same flavor, and uninstalling to make room
        // deletes that package's data directory - which holds the cartridge
        // saves (SRAM/EEPROM). Those are stored locally and are NOT backed up to
        // the server, so an uninstall can lose real game progress. A distinct id
        // installs alongside instead and touches nothing.
        val testIdSuffix = System.getenv("MOONFIN_TEST_ID_SUFFIX").orEmpty()
        val abis = listOf("arm64-v8a", "armeabi-v7a", "x86_64")
        // Phones, tablets and TVs share this package, and the app picks the TV
        // UI and the renderer at runtime.
        create("mobile") {
            dimension = "device"
            applicationId = baseAppId + testIdSuffix
            versionCode = flutter.versionCode
            versionName = flutter.versionName
            ndk { abiFilters += abis }
            manifestPlaceholders["appName"] =
                if (testIdSuffix.isEmpty()) baseAppName else "$baseAppName Test"
        }
        create("mobile-beta") {
            dimension = "device"
            applicationId = "$baseAppId.beta"
            versionCode = flutter.versionCode
            versionName = flutter.versionName
            ndk { abiFilters += abis }
            manifestPlaceholders["appName"] = "$baseAppName Beta"
        }
    }

    signingConfigs {
        create("release") {
            if (hasReleaseKeystore) {
                storeFile = file("release.keystore")
                storeType = keystoreStoreType
                storePassword = keystoreProperties["storePassword"] as String?
                keyAlias = keystoreProperties["keyAlias"] as String?
                keyPassword = keystoreProperties["keyPassword"] as String?
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }

    packaging {
        jniLibs {
            useLegacyPackaging = true
            pickFirsts += setOf("**/libc++_shared.so")
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

}

kotlin {
    compilerOptions {
        jvmTarget = JvmTarget.JVM_11
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.json:json:20240303")
    implementation("com.google.android.gms:play-services-cast-framework:22.3.1")
    implementation("eu.simonbinder:sqlite3-native-library:3.52.0")
    implementation("androidx.tvprovider:tvprovider:1.1.0")
    implementation("androidx.work:work-runtime-ktx:2.12.0")
    // The car's "Roxy TV" app (car/RoxyCarAppService).
    implementation("androidx.car.app:app:1.8.0")
    // Its launcher entry on cars with Android built in (API 29+ only, so
    // the manifest overrides its minSdk; it's off everywhere else).
    implementation("androidx.car.app:app-automotive:1.8.0")
    implementation("androidx.lifecycle:lifecycle-runtime-ktx:2.9.4")
}

val flutterApkOutputDir = layout.buildDirectory.dir("app/outputs/flutter-apk")

tasks.register<Copy>("copyMobileDebugApkForFlutter") {
    from(flutterApkOutputDir.map { it.file("app-mobile-debug.apk") })
    into(flutterApkOutputDir)
    rename { "app-debug.apk" }
}

tasks.matching { it.name == "assembleDebug" }.configureEach {
    finalizedBy("copyMobileDebugApkForFlutter")
}
