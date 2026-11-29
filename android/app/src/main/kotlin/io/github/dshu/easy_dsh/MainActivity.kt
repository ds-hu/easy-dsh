package io.github.dshu.easy_dsh

import android.os.Build
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The Android native surface of Easy DSH.
 *
 * The local deployment asks where its PRoot runtime lives and which ABI this
 * APK is; the PRoot process itself is started by Dart (see
 * `lib/src/local/proot_runtime.dart`), so no plugin and no additional JNI are
 * involved. The About page's update flow is wired in [UpdateChannel].
 */
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "easy_dsh/native",
        )
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "nativeLibraryDir" -> result.success(applicationInfo.nativeLibraryDir)
                    "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull())
                    else -> result.notImplemented()
                }
            }
        // The app-update channel: supported ABIs and the package-installer
        // hand-off. Kept on its own channel so the local deployment's native
        // surface above stays untouched.
        UpdateChannel(this).register(flutterEngine)
    }
}
