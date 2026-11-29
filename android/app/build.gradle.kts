plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}
android {
    namespace = "io.github.dshu.easy_dsh"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.dshu.easy_dsh"
        // The tailcat native library and the camera scanner both need a
        // modern platform; 24 is the floor they agree on.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        // The APKs are sideloaded from GitHub releases, not store-published, so
        // the signing identity is part of the public release contract rather
        // than a secret: the PKCS#12 file below is committed on purpose. Every
        // CI build must produce the same certificate, because Android refuses
        // to install an update signed by a different key and the only way out
        // is uninstalling the app. Losing this file has the same cost. The
        // update flow compares the APK's signature with the installed app's
        // before opening the installer (see UpdateChannel.kt).
        create("release") {
            storeFile = file("easy-dsh-release.p12")
            storeType = "PKCS12"
            storePassword = "easy-dsh-release"
            keyAlias = "easy-dsh"
            keyPassword = "easy-dsh-release"
        }
    }

    buildTypes {
        release {
            // `flutter build apk --release --split-per-abi` therefore ships
            // APKs that install over the previous release instead of a
            // debug-signed build whose certificate changed every time.
            signingConfig = signingConfigs.getByName("release")
        }
    }

    packaging {
        jniLibs {
            // The local DSH runtime executes libproot_exec.so straight from
            // applicationInfo.nativeLibraryDir (lib/src/local/proot_runtime.dart).
            // With the AGP default the libraries stay compressed inside the
            // APK and that directory has nothing to exec, so Android must
            // extract every .so at install time.
            useLegacyPackaging = true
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

dependencies {
    // The update channel shares the downloaded APK through a FileProvider.
    // `androidx.core:core` already reaches the compile classpath through the
    // Flutter embedding's API dependency; pinning it here keeps the hand-off
    // independent of that transitive resolution. 1.13.1 is the version the
    // Flutter 3.47 embedding itself declares.
    implementation("androidx.core:core:1.13.1")
}

// The pinned Termux PRoot runtime the local DSH deployment executes.
//
// The libraries are third-party GPLv2/LGPL/BSD binaries (see
// android/app/src/main/jniLibs/NOTICE), never committed: tool/fetch_proot.sh
// restores them from the checked-in archive dependencies/termux/, verifying the
// archive and every file against tool/proot_checksums.txt. The task is wired
// into preBuild and fails the build when a required library is still missing,
// instead of shipping an APK whose local deployment cannot start. It uses bash
// explicitly: Android release builds run on ubuntu-latest CI, and macOS has
// /bin/bash; Windows contributors need a POSIX bash on PATH (Git for Windows).
val requiredProotLibraries = listOf(
    "armeabi-v7a/libproot_exec.so",
    "armeabi-v7a/libproot_loader.so",
    "armeabi-v7a/libtalloc.so",
    "armeabi-v7a/libandroid-shmem.so",
    "arm64-v8a/libproot_exec.so",
    "arm64-v8a/libproot_loader.so",
    "arm64-v8a/libtalloc.so",
    "arm64-v8a/libandroid-shmem.so",
    "x86_64/libproot_exec.so",
    "x86_64/libproot_loader.so",
    "x86_64/libtalloc.so",
    "x86_64/libandroid-shmem.so",
)

val fetchProot = tasks.register<Exec>("fetchProot") {
    val repositoryRoot = rootProject.projectDir.parentFile
    commandLine("bash", "tool/fetch_proot.sh")
    workingDir(repositoryRoot)
    inputs.file(repositoryRoot.resolve("dependencies/termux/proot-5.1.107.92.tar.xz"))
    inputs.file(repositoryRoot.resolve("tool/proot_checksums.txt"))
    inputs.file(repositoryRoot.resolve("tool/fetch_proot.sh"))
    outputs.files(
        requiredProotLibraries.map { layout.projectDirectory.file("src/main/jniLibs/$it") },
    )
    doLast {
        val jniLibs = layout.projectDirectory.dir("src/main/jniLibs")
        val missing = requiredProotLibraries.filter { name ->
            val library = jniLibs.file(name).asFile
            !library.isFile || library.length() == 0L
        }
        if (missing.isNotEmpty()) {
            throw GradleException(
                "PRoot runtime libraries are missing after tool/fetch_proot.sh: " +
                    missing.joinToString(),
            )
        }
    }
}

tasks.whenTaskAdded {
    if (name == "preBuild") {
        dependsOn(fetchProot)
    }
}
tasks.findByName("preBuild")?.dependsOn(fetchProot)
